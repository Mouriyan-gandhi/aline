import asyncio
import gzip
import io
import json
import logging
import os
import time
from typing import Optional

import httpx
from fastapi import FastAPI, HTTPException, Request, Response
from fastapi.middleware.cors import CORSMiddleware
from fastapi.middleware.gzip import GZipMiddleware
from fastapi.responses import StreamingResponse
from pydantic import BaseModel, Field

from app.auth import AccountAuthMiddleware
from app.push import router as push_router, configured as push_configured, run_push_delivery
from app.database import is_postgres
from starlette.concurrency import run_in_threadpool
from app.adapters import amazon, ashby, greenhouse, lever, smartrecruiters, workable, workday, workday_sitemap
from app.community import router as community_router
from app.community_db import (
    get_or_create_user, record_matching_opportunities, list_opportunity_notifications, list_resumes, list_job_dismissals, list_job_marks, list_job_marks_raw, set_job_dismissed, set_job_mark,
)
from app.recommend import UserFeatures, recommend
from app.community_db import init_db as init_community_db
from app.demo_questions import seed_demo_questions
from app.interview_catalog import seed_interview_catalog
from app.companies import COMPANIES, NEEDS_REVIEW
from app.feedback import router as feedback_router
from app.files import router as files_router
from app.interview import router as interview_router
from app.job_enrich import enrich
from app.profile import router as profile_router
from app.resumes import router as resumes_router
from app.schemas import Job
from app.job_feed_store import load_completed_feed, save_completed_feed

logging.basicConfig(level=logging.INFO)
logger = logging.getLogger("aline")

app = FastAPI(title="Aline Backend", version="0.1.0")

app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_methods=["*"],
    allow_headers=["*"],
)

# The job feed is ~12 MB of JSON uncompressed, ~1.8 MB gzipped — every client refresh paid
# the full 12 MB before this. URLSession and browsers decompress transparently.
app.add_middleware(GZipMiddleware, minimum_size=1024)
app.add_middleware(AccountAuthMiddleware)

app.include_router(community_router)
app.include_router(profile_router)
app.include_router(feedback_router)
app.include_router(files_router)
app.include_router(interview_router)
app.include_router(resumes_router)
app.include_router(push_router)

ADAPTERS = {
    "greenhouse": greenhouse.scrape,
    "lever": lever.scrape,
    "ashby": ashby.scrape,
    "workday": workday.scrape,  # legacy, blocked-endpoint based — unused, no companies route here
    "workday_sitemap": workday_sitemap.scrape,  # active Workday path — see its module docstring
    "smartrecruiters": smartrecruiters.scrape,
    "workable": workable.scrape,
    "amazon": amazon.scrape,  # genuinely public search.json API — see amazon.py docstring
}

# Workable rate-limits aggressively (429 after a couple of back-to-back requests from one
# IP — confirmed live during Milestone 0). Everything else can run with more headroom.
#
# workday_sitemap gets real but deliberately moderate concurrency: each company already paces
# itself internally (1.5s between its own job-page fetches — see workday_sitemap.py), so this
# number controls how many DIFFERENT companies' sitemap+job-page loops run at once, not
# per-request speed. Verified live (2026-10-08): zero blocking across dozens of requests to
# this endpoint at light-to-moderate concurrency, a completely different code path from the
# old `wday/cxs/.../jobs` search API that got blocked (see workday.py's module docstring) —
# but 40 companies is still new territory for this method, so staying moderate (8) rather than
# matching the other fast platforms' 15, until a full production cycle is observed.
#
# "workday" (legacy) is NOT in this map — no companies route to it (see companies.py), kept
# only for reference/history.
PLATFORM_CONCURRENCY = {
    "greenhouse": 15, "lever": 15, "ashby": 15,
    "smartrecruiters": 15, "workable": 3, "workday_sitemap": 8,
}

INITIAL_JOBS_TIMEOUT_SECONDS = 450

CACHE_TTL_SECONDS = 10 * 60  # periodic refresh, not re-scraped on every request

# A company's last-known-good jobs survive this many consecutive failed refresh cycles before
# being dropped from the feed. Without this, a single transient failure (DNS blip, a one-off
# 500 from the source, a rate limit) wiped that company's jobs out of /jobs immediately —
# indistinguishable from those jobs actually closing, and a real risk of a user missing a
# still-open opportunity for a reason that has nothing to do with the job itself. 3 cycles
# (~30 min at the current 10-minute TTL) tolerates a transient blip while still eventually
# reflecting a source that's genuinely down or discontinued, rather than caching it forever.
MAX_CONSECUTIVE_FAILURES = 3


def _company_key(company: dict) -> tuple:
    # (name, platform, slug-or-url_base) — verified unique across the full registry; name
    # alone collides (several companies share a display name across platforms) and slug alone
    # collides even more (workday_sitemap entries key off url_base, not slug).
    return (company["name"], company["platform"], company.get("slug") or company.get("url_base"))


class JobsCache:
    def __init__(self):
        self.jobs: list[Job] = []
        self.jobs_by_id: dict[str, Job] = {}
        self.last_refreshed: float = 0
        self.last_error: Optional[str] = None
        self.refreshing = False
        self.feed_lock = None  # created on the serving event loop, not during import
        self.feed_version = None
        self.feed_gzip = None
        # Initial requests wait for a completed, durable catalog. No per-company
        # startup batch is published as if it were the whole feed.
        self._ready_event = None  # bind lazily to the serving event loop
        # Per-company last-known-good jobs + consecutive failure count — see
        # MAX_CONSECUTIVE_FAILURES and refresh_cache's merge logic below.
        self.company_jobs: dict[tuple, list[Job]] = {}
        self.company_fail_streak: dict[tuple, int] = {}
        # Companies currently mid-failure-streak (but not yet dropped) as of the last refresh —
        # surfaced on /companies so a scraper problem is visible, not silently indistinguishable
        # from "those companies just have zero open jobs right now."
        self.companies_degraded: list[str] = []

    @property
    def ready_event(self):
        if self._ready_event is None:
            self._ready_event = asyncio.Event()
        return self._ready_event

    def is_stale(self) -> bool:
        return (time.time() - self.last_refreshed) > CACHE_TTL_SECONDS


cache = JobsCache()


async def restore_completed_feed():
    try:
        saved = await run_in_threadpool(load_completed_feed)
    except Exception:
        logger.exception("Unable to restore completed job feed")
        return
    if saved is None:
        return
    company_jobs, failures, completed_at = saved
    current_keys = {_company_key(company) for company in COMPANIES}
    cache.company_jobs = {key: jobs for key, jobs in company_jobs.items() if key in current_keys}
    cache.company_fail_streak = {key: count for key, count in failures.items() if key in current_keys}
    cache.jobs_by_id = {job.id: job for jobs in cache.company_jobs.values() for job in jobs}
    cache.jobs = list(cache.jobs_by_id.values())
    cache.last_refreshed = completed_at
    cache.companies_degraded = sorted({key[0] for key, count in cache.company_fail_streak.items() if count})
    cache.ready_event.set()
    logger.info("Restored completed job feed: %d jobs", len(cache.jobs))


async def scrape_all() -> dict[tuple, tuple[list[Job], bool]]:
    """
    Every active platform (including workday_sitemap) tolerates real concurrency — see
    PLATFORM_CONCURRENCY above for per-platform limits and why. The old fully-serial,
    heavily-spaced Workday path is gone: no companies route to the legacy "workday" adapter
    that needed it (see companies.py) — workday_sitemap hits a fundamentally different,
    unblocked endpoint.

    Returns {company_key: (jobs, succeeded)} rather than a flat job list — refresh_cache needs
    to tell a company that scraped to a genuine empty result apart from one whose scrape
    outright failed, so a failure never gets merged in as if it were real "zero jobs" data.
    """
    sems = {platform: asyncio.Semaphore(n) for platform, n in PLATFORM_CONCURRENCY.items()}
    # Free compute has 0.1 CPU: bound simultaneous response parsing across platforms.
    total = asyncio.Semaphore(int(os.environ.get("ALINE_MAX_CONCURRENT_COMPANIES", "4" if os.environ.get("RENDER") else "32")))

    async def scrape_one(company: dict, client: httpx.AsyncClient) -> tuple[tuple, list[Job], bool]:
        key = _company_key(company)
        adapter = ADAPTERS.get(company["platform"])
        if adapter is None:
            return key, [], True  # unroutable platform, not a failure — genuinely nothing to show
        sem = sems.get(company["platform"], asyncio.Semaphore(10))
        async with sem, total:
            try:
                jobs = await adapter(company, client)
                return key, jobs, True
            except Exception as exc:  # noqa: BLE001 — one bad source shouldn't break the rest
                logger.warning("Scrape failed for %s (%s): %s", company["name"], company["platform"], exc)
                return key, [], False

    async with httpx.AsyncClient(follow_redirects=True) as client:
        results = await asyncio.gather(*(scrape_one(c, client) for c in COMPANIES))

    return {key: (jobs, ok) for key, jobs, ok in results}


async def refresh_cache():
    if cache.refreshing:
        return
    cache.refreshing = True
    if cache.last_refreshed == 0:
        cache.ready_event.clear()
    started = time.time()
    try:
        results = await scrape_all()
        if not results or not any(ok for _, ok in results.values()):
            raise RuntimeError("No company source completed successfully")
        company_jobs = dict(cache.company_jobs)
        fail_streak = dict(cache.company_fail_streak)
        degraded: list[str] = []
        current_keys = {_company_key(c) for c in COMPANIES}
        name_by_key = {_company_key(c): c["name"] for c in COMPANIES}

        for key, (jobs, ok) in results.items():
            if ok:
                company_jobs[key] = jobs
                fail_streak[key] = 0
            else:
                streak = fail_streak.get(key, 0) + 1
                fail_streak[key] = streak
                if streak > MAX_CONSECUTIVE_FAILURES:
                    # Genuinely treat as gone only after repeated failures — a real signal the
                    # source is down/discontinued, not a one-off blip.
                    company_jobs[key] = []
                else:
                    # Keep the prior cycle's jobs as-is; this company's contribution to /jobs
                    # doesn't change just because this one cycle's fetch failed.
                    degraded.append(name_by_key.get(key, str(key)))

        # Drop any company no longer in the registry (e.g. removed from companies.py) so its
        # stale jobs don't linger in the cache forever.
        for stale_key in list(company_jobs.keys()):
            if stale_key not in current_keys:
                del company_jobs[stale_key]
                fail_streak.pop(stale_key, None)

        enriched = {key: [enrich(job) for job in jobs] for key, jobs in company_jobs.items()}
        completed_at = time.time()
        # Persist before publication. Failures keep the previous complete feed intact.
        await run_in_threadpool(save_completed_feed, enriched, fail_streak, completed_at)
        cache.company_jobs = enriched
        cache.company_fail_streak = fail_streak
        cache.jobs_by_id = {job.id: job for jobs in enriched.values() for job in jobs}
        cache.jobs = list(cache.jobs_by_id.values())
        cache.companies_degraded = degraded
        cache.last_refreshed = completed_at
        cache.last_error = None
        cache.ready_event.set()
        logger.info(
            "Refreshed cache: %d jobs from %d companies in %.1fs (%d degraded, kept from last cycle)",
            len(cache.jobs), len(COMPANIES), time.time() - started, len(degraded),
        )
    except Exception as exc:  # noqa: BLE001
        cache.last_error = str(exc)
        logger.error("Cache refresh failed: %s", exc)
    finally:
        cache.refreshing = False
        # Wake waiters on failures too, so requests receive a retryable error.
        cache.ready_event.set()


@app.on_event("startup")
async def on_startup():
    init_community_db()
    imported = seed_interview_catalog()
    if imported:
        logger.info("Imported %d attributed interview practice exercises", imported)
    seeded = seed_demo_questions()
    if seeded:
        logger.info("Seeded %d DEMO interview questions (set SEED_DEMO_QUESTIONS=0 to stop)", seeded)
    await restore_completed_feed()
    asyncio.create_task(refresh_cache())
    if os.environ.get("RENDER"):
        app.state.feed_task = asyncio.create_task(run_feed_scheduler())
    if push_configured():
        app.state.push_task = asyncio.create_task(run_push_delivery())
    if os.environ.get("SUPABASE_SECRET_KEY"):
        from app.account_deletion import retry_pending_deletions
        app.state.deletion_task = asyncio.create_task(retry_pending_deletions())


@app.on_event("shutdown")
async def on_shutdown():
    for name in ("deletion_task", "feed_task", "push_task"):
        task = getattr(app.state, name, None)
        if task:
            task.cancel()
            try: await task
            except asyncio.CancelledError: pass


@app.get("/")
async def root():
    return {
        "service": "aline-backend",
        "auth_mode": os.environ.get("ALINE_AUTH_MODE", "supabase"),
        "data_store": "postgresql" if is_postgres() else "sqlite-development",
        "try": ["/health", "/jobs", "/companies", "/community/discussions", "/interview/questions", "/profile"],
    }


@app.get("/health")
def health():
    if is_postgres():
        from app.community_db import _connection
        try:
            with _connection() as connection:
                connection.execute("SET LOCAL statement_timeout TO '2s'")
                connection.execute("SELECT 1").fetchone()
        except Exception:
            raise HTTPException(503, "Database temporarily unavailable")
    return {"status": "ok", "auth_mode": os.environ.get("ALINE_AUTH_MODE", "supabase"),
            "data_store": "postgresql" if is_postgres() else "sqlite-development"}


@app.get("/companies")
async def companies_status():
    return {
        "registered": len(COMPANIES),
        "needs_review": len(NEEDS_REVIEW),
        "by_platform": _count_by_platform(COMPANIES),
        "cache_last_refreshed": cache.last_refreshed,
        "cache_job_count": len(cache.jobs),
        "cache_complete": cache.last_refreshed > 0,
        "cache_refreshing": cache.refreshing,
        "cache_last_error": cache.last_error,
        # Companies whose last scrape failed but whose jobs are still being shown from a
        # prior successful cycle (see MAX_CONSECUTIVE_FAILURES) — a scraper problem should be
        # visible here, never silently indistinguishable from "that company has 0 jobs."
        "companies_degraded": cache.companies_degraded,
    }


def _job_json_parts(jobs):
    yield b"["
    for index, job in enumerate(jobs):
        if index:
            yield b","
        yield job.model_dump_json().encode("utf-8")
    yield b"]"


def _compress_jobs(jobs):
    # Incremental encoding avoids building a second large list/dict/JSON tree.
    output = io.BytesIO()
    with gzip.GzipFile(fileobj=output, mode="wb", compresslevel=3, mtime=0) as compressed:
        for part in _job_json_parts(jobs):
            compressed.write(part)
    return output.getvalue()


@app.get("/jobs", response_model=list[Job])
async def get_jobs(request: Request, response: Response):
    """
    Serves from an in-memory cache, refreshed in the background every CACHE_TTL_SECONDS —
    NOT a live scrape on every request, which would be both slow (100+ companies) and
    discourteous to the source sites. If nothing's cached yet (cold start, or a request that
    arrives while the very first scrape is still in flight), this actually waits for it
    rather than racing it and returning an empty list.
    """
    if cache.last_refreshed == 0:
        if not cache.refreshing:
            asyncio.create_task(refresh_cache())
        try:
            await asyncio.wait_for(cache.ready_event.wait(), timeout=INITIAL_JOBS_TIMEOUT_SECONDS)
        except asyncio.TimeoutError:
            raise HTTPException(503, "Job feed is still initializing; retry shortly", headers={"Retry-After": "30"})
        if cache.last_error and not cache.jobs:
            raise HTTPException(503, "Job feed is temporarily unavailable", headers={"Retry-After": "30"})
    elif cache.is_stale():
        asyncio.create_task(refresh_cache())  # serve stale cache, refresh in background
    # The feed only changes when the cache refreshes (every CACHE_TTL_SECONDS at most), so a
    # client that already has this version gets a 304 with no body instead of the whole feed.
    etag = f'"{int(cache.last_refreshed)}-{len(cache.jobs)}"'
    if request.headers.get("if-none-match") == etag:
        return Response(status_code=304, headers={"ETag": etag})
    headers = {"ETag": etag, "Cache-Control": "no-cache", "Vary": "Accept-Encoding"}
    if "gzip" not in request.headers.get("accept-encoding", "").lower():
        return StreamingResponse(_job_json_parts(cache.jobs), media_type="application/json", headers=headers)
    if cache.feed_lock is None:
        cache.feed_lock = asyncio.Lock()
    async with cache.feed_lock:
        version = f'"{int(cache.last_refreshed)}-{len(cache.jobs)}"'
        if cache.feed_version != version:
            snapshot = cache.jobs
            payload = await run_in_threadpool(_compress_jobs, snapshot)
            cache.feed_gzip = payload
            cache.feed_version = version
        headers["ETag"] = cache.feed_version
        headers["Content-Encoding"] = "gzip"
        return Response(content=cache.feed_gzip, media_type="application/json", headers=headers)


class JobMark(BaseModel):
    job_id: str
    liked: bool
    applied: bool
    applied_at: Optional[str] = None
    # Snapshot of the job when it was marked — lets Liked/Applied keep showing a posting
    # after it closes and leaves /jobs.
    job: Optional[Job] = None


class JobMarkRequest(BaseModel):
    device_id: str = Field(min_length=1)
    liked: Optional[bool] = None
    applied: Optional[bool] = None


@app.get("/jobs/marks", response_model=list[JobMark])
def get_job_marks(device_id: str) -> list[JobMark]:
    user = get_or_create_user(device_id)
    marks = []
    for row in list_job_marks(user["id"]):
        # Prefer the live (freshest) copy of the job; fall back to the stored snapshot.
        live = cache.jobs_by_id.get(row["job_id"])
        snapshot = Job(**json.loads(row["job_json"])) if row["job_json"] else None
        marks.append(JobMark(
            job_id=row["job_id"], liked=bool(row["liked"]), applied=bool(row["applied"]),
            applied_at=row["applied_at"], job=live or snapshot,
        ))
    return marks


@app.put("/jobs/{job_id}/mark", response_model=JobMark)
def put_job_mark(job_id: str, request: JobMarkRequest) -> JobMark:
    """Partial update: send `liked` and/or `applied`; omitted fields keep their current value."""
    if request.liked is None and request.applied is None:
        raise HTTPException(400, "Send liked and/or applied")
    user = get_or_create_user(request.device_id)
    live = cache.jobs_by_id.get(job_id)
    result = set_job_mark(
        user["id"], job_id, live.model_dump_json() if live else None, liked=request.liked, applied=request.applied,
    )
    return JobMark(**result, job=live)


class Recommendation(BaseModel):
    job_id: str
    score: int
    eligible: bool
    level: Optional[str] = None
    role_family: str
    matched_skills: list[str] = []
    missing_skills: list[str] = []
    reasons: list[str] = []


class RecommendationsResponse(BaseModel):
    results: list[Recommendation]
    dismissed_job_ids: list[str]


def _user_features(device_id: str) -> UserFeatures:
    user = dict(get_or_create_user(device_id))
    # A selected master resume supplies source-backed skills even if profile sections
    # were not manually filled. Explicit career/role/location preferences still apply.
    for stored in list_resumes(user["id"]):
        data = json.loads(stored["data"])
        if not data.get("is_default") or not data.get("analysis_version"):
            continue
        skills = json.loads(user["skills"]) if user["skills"] else []
        for skill in data.get("skills", []):
            if isinstance(skill, str) and skill.lower() not in {s.lower() for s in skills}: skills.append(skill)
        user["skills"] = json.dumps(skills)
        if not user["experience"]:
            user["experience"] = json.dumps([{**entry, "date_range": entry.get("period", "")} for entry in data.get("experiences", [])])
        if not user["projects"]: user["projects"] = json.dumps(data.get("projects", []))
        break
    dismissed = []
    for row in list_job_dismissals(user["id"]):
        snapshot = Job(**json.loads(row["job_json"])) if row["job_json"] else None
        dismissed.append({"job_id": row["job_id"], "job": snapshot})
    return UserFeatures(user, list_job_marks_raw(user["id"]), dismissed, cache.jobs_by_id)


@app.get("/recommendations", response_model=RecommendationsResponse)
async def get_recommendations(device_id: str) -> RecommendationsResponse:
    """Every job in the feed scored for this user (see app/recommend.py), best first, with
    "Not relevant" jobs left out. Waits for the first scrape on a cold start, like /jobs."""
    if cache.last_refreshed == 0:
        if not cache.refreshing:
            asyncio.create_task(refresh_cache())
        try:
            await asyncio.wait_for(cache.ready_event.wait(), timeout=INITIAL_JOBS_TIMEOUT_SECONDS)
        except asyncio.TimeoutError:
            raise HTTPException(503, "Job feed is still initializing; retry shortly", headers={"Retry-After": "30"})
        if cache.last_error and not cache.jobs:
            raise HTTPException(503, "Job feed is temporarily unavailable", headers={"Retry-After": "30"})
    def calculate():
        user = _user_features(device_id)
        values = recommend(cache.jobs, user)
        if cache.last_refreshed > 0:
            record_matching_opportunities(user.user_id, values, cache.jobs_by_id, user.alerts_enabled)
        return RecommendationsResponse(
            results=[Recommendation(**r) for r in values],
            dismissed_job_ids=sorted(user.dismissed_ids),
        )
    return await run_in_threadpool(calculate)


class DismissRequest(BaseModel):
    device_id: str = Field(min_length=1)
    dismissed: bool = True


@app.put("/jobs/{job_id}/dismiss")
def put_job_dismissal(job_id: str, request: DismissRequest) -> dict:
    """"Not relevant" — hides the job for this user and steers their recommendations.
    dismissed=false undoes it."""
    user = get_or_create_user(request.device_id)
    live = cache.jobs_by_id.get(job_id)
    set_job_dismissed(user["id"], job_id, request.dismissed, live.model_dump_json() if live else None)
    return {"job_id": job_id, "dismissed": request.dismissed}


def _count_by_platform(companies: list[dict]) -> dict:
    counts: dict = {}
    for c in companies:
        counts[c["platform"]] = counts.get(c["platform"], 0) + 1
    return counts



@app.get("/notifications/opportunities")
def opportunity_notifications(device_id: str) -> list[dict]:
    user = get_or_create_user(device_id)
    return list_opportunity_notifications(user["id"])


def sync_opportunity_alerts():
    from app.community_db import alert_candidate_users
    for row in alert_candidate_users():
        try:
            user = _user_features(row["device_id"])
            record_matching_opportunities(user.user_id, recommend(cache.jobs, user), cache.jobs_by_id, user.alerts_enabled)
        except Exception:
            pass  # Deleted accounts are never recreated; failures retry next snapshot.


async def run_feed_scheduler():
    version = 0
    while True:
        await asyncio.sleep(60)
        if cache.is_stale() and not cache.refreshing:
            await refresh_cache()
        if cache.last_refreshed > version:
            await run_in_threadpool(sync_opportunity_alerts)
            version = cache.last_refreshed
