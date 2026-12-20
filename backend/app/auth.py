"""Validate Supabase sessions before private API access; never trust client device IDs.
Development identity mode is explicit, loopback-only, and refused on Render.
"""
from __future__ import annotations

import os
from contextvars import ContextVar
from uuid import UUID

import httpx
from starlette.responses import JSONResponse

SUPABASE_URL = "https://zknhlogjjjeikeugsply.supabase.co"
SUPABASE_PUBLISHABLE_KEY = "sb_publishable_VmbH3vJwROny0h7LAhilyw_vr9J4m7n"
account_subject: ContextVar[str | None] = ContextVar("account_subject", default=None)


def account_identity(requested_identity: str) -> str:
    """Existing SQLite identity column now holds an account namespace for real sessions."""
    subject = account_subject.get()
    return "supabase:" + subject if subject else requested_identity


async def fetch_user(access_token: str) -> str:
    """Supabase validates the bearer and returns its account; no admin credential is needed."""
    base = os.environ.get("SUPABASE_URL", SUPABASE_URL).rstrip("/")
    key = os.environ.get("SUPABASE_PUBLISHABLE_KEY", SUPABASE_PUBLISHABLE_KEY)
    async with httpx.AsyncClient(timeout=12) as client:
        response = await client.get(base + "/auth/v1/user", headers={
            "apikey": key, "Authorization": "Bearer " + access_token,
        })
    if response.status_code >= 500:
        raise AuthUnavailable()
    if response.status_code != 200:
        raise InvalidSession()
    try:
        user = response.json()
        subject = str(UUID(user["id"]))
        if user.get("is_anonymous"):
            raise InvalidSession()
        return subject
    except (KeyError, ValueError, TypeError):
        raise InvalidSession()


class InvalidSession(Exception):
    pass


class AuthUnavailable(Exception):
    pass


class AccountAuthMiddleware:
    def __init__(self, app):
        self.app = app

    async def __call__(self, scope, receive, send):
        if scope["type"] != "http":
            return await self.app(scope, receive, send)
        method, path = scope["method"], scope["path"]
        public = method in {"GET", "HEAD"} and path in {"/", "/health", "/jobs", "/companies", "/docs", "/redoc", "/openapi.json", "/docs/oauth2-redirect"}
        if method == "OPTIONS" or public:
            return await self.app(scope, receive, send)
        mode = os.environ.get("ALINE_AUTH_MODE", "supabase")
        if mode == "development":
            host = (scope.get("client") or ("", 0))[0]
            if not os.environ.get("RENDER") and host in {"127.0.0.1", "::1", "testclient"}:
                return await self.app(scope, receive, send)
            return await JSONResponse({"detail": "Development identity mode is restricted to local tests"}, status_code=503)(scope, receive, send)
        if mode != "supabase":
            return await JSONResponse({"detail": "Invalid authentication configuration"}, status_code=503)(scope, receive, send)
        headers = dict(scope["headers"])
        header = headers.get(b"authorization", b"").decode("latin-1")
        scheme, _, token = header.partition(" ")
        if scheme.lower() != "bearer" or not token or len(token) > 16_384:
            return await JSONResponse({"detail": "Sign in to access this resource"}, status_code=401, headers={"WWW-Authenticate": "Bearer"})(scope, receive, send)
        try:
            subject = await fetch_user(token)
        except InvalidSession:
            return await JSONResponse({"detail": "Your session is invalid or expired"}, status_code=401, headers={"WWW-Authenticate": "Bearer"})(scope, receive, send)
        except (httpx.HTTPError, AuthUnavailable):
            return await JSONResponse({"detail": "Authentication service is temporarily unavailable"}, status_code=503)(scope, receive, send)
        if not (method == "DELETE" and path == "/profile"):
            from app.community_db import account_deletion_requested
            from starlette.concurrency import run_in_threadpool
            if await run_in_threadpool(account_deletion_requested, subject):
                return await JSONResponse({"detail": "Account deletion is in progress"}, status_code=410)(scope, receive, send)
        context = account_subject.set(subject)
        scope.setdefault("state", {})["auth_subject"] = subject
        async def private_send(message):
            if message["type"] == "http.response.start":
                headers = [(k, v) for k, v in message.get("headers", []) if k.lower() != b"cache-control"]
                message = dict(message, headers=headers + [(b"cache-control", b"no-store")])
            await send(message)
        try:
            await self.app(scope, receive, private_send)
        finally:
            account_subject.reset(context)
