"""
Profile API — the real identity fields (name, education, links, skills, experience,
projects), distinct from Community's anonymous username even though both live on the same
device-scoped users row (see community_db.py's module docstring). Same device_id-based
pseudo-identity, same limitations.
"""
import json

from fastapi import APIRouter, HTTPException
from app.auth import account_subject
from app.account_deletion import request_and_complete

from app.community_db import PROFILE_FIELDS, delete_account, get_or_create_user, update_profile
from app.profile_schemas import Achievement, ExperienceEntry, ProfileData, ProfileUpdateRequest, ProjectEntry

router = APIRouter(prefix="/profile", tags=["profile"])

# These three columns hold JSON-encoded TEXT in the DB (see community_db.py's migration
# comment) — everything else on the users row is a plain scalar column.
JSON_FIELDS = {"skills", "experience", "projects", "achievements", "preferences"}


def _row_to_profile(row) -> ProfileData:
    scalar_fields = {f: row[f] for f in PROFILE_FIELDS if f not in JSON_FIELDS}
    skills = json.loads(row["skills"]) if row["skills"] else []
    experience = [ExperienceEntry(**e) for e in json.loads(row["experience"])] if row["experience"] else []
    projects = [ProjectEntry(**p) for p in json.loads(row["projects"])] if row["projects"] else []
    achievements = [Achievement(**a) for a in json.loads(row["achievements"])] if row["achievements"] else []
    preferences = json.loads(row["preferences"]) if row["preferences"] else None
    return ProfileData(
        username=row["username"], avatar=row["avatar"], skills=skills, experience=experience, projects=projects,
        achievements=achievements, preferences=preferences, **scalar_fields,
    )


@router.get("", response_model=ProfileData)
def get_profile(device_id: str) -> ProfileData:
    user = get_or_create_user(device_id)
    return _row_to_profile(user)


@router.put("", response_model=ProfileData)
def put_profile(request: ProfileUpdateRequest) -> ProfileData:
    fields = request.model_dump(exclude={"device_id"}, exclude_unset=True)
    for key in JSON_FIELDS:
        if key in fields:
            fields[key] = json.dumps(fields[key])
    row = update_profile(request.device_id, fields)
    return _row_to_profile(row)


@router.delete("")
def delete_profile(device_id: str) -> dict:
    """Full account deletion — forgets the identity row and everything tied to it (community
    posts/comments/likes/saves/follows, see community_db.delete_account's cascade). No
    confirmation step here; the client (Account & Privacy's delete flow) owns that UX."""
    if account_subject.get() is not None:
        request_and_complete(account_subject.get())
        return {"deleted": True}
    delete_account(device_id)
    return {"deleted": True}

