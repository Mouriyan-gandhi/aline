"""Durable, retryable Auth + app-data deletion. Never report partial success."""
import asyncio
import os
from uuid import UUID

import httpx
from fastapi import HTTPException
from starlette.concurrency import run_in_threadpool
from app.auth import SUPABASE_URL
from app.community_db import request_account_deletion, complete_account_deletion, pending_account_deletions


def delete_auth_user(subject):
    subject = str(UUID(subject))
    key = os.environ.get('SUPABASE_SECRET_KEY')
    if not key:
        raise HTTPException(503, 'Account deletion is not configured; no data was deleted')
    try:
        with httpx.Client(timeout=10) as client:
            response = client.delete(os.environ.get('SUPABASE_URL', SUPABASE_URL).rstrip('/') + '/auth/v1/admin/users/' + subject,
                                     headers={'apikey': key})
        if response.status_code not in {200, 204, 404}:
            raise HTTPException(503, 'Account deletion is pending; please try again shortly')
    except httpx.HTTPError:
        raise HTTPException(503, 'Account deletion is pending; please try again shortly')


def request_and_complete(subject):
    if not os.environ.get('SUPABASE_SECRET_KEY'):
        raise HTTPException(503, 'Account deletion is not configured; no data was deleted')
    subject = str(UUID(subject))
    # Record intent before the external operation. A restart/failure cannot lose cleanup.
    request_account_deletion(subject)
    delete_auth_user(subject)
    complete_account_deletion(subject)


async def retry_pending_deletions():
    # Runs inside the existing free web process while awake, not a paid worker.
    while True:
        try:
            subjects = await run_in_threadpool(pending_account_deletions)
            for subject in subjects:
                try:
                    await run_in_threadpool(delete_auth_user, subject)
                    await run_in_threadpool(complete_account_deletion, subject)
                except Exception:
                    # Keep the durable request for a later attempt, without logging keys/data.
                    pass
        except Exception:
            pass
        await asyncio.sleep(60)
