"""
Resumes — the Resume tab's documents (master + tailored copies). The app owns the document
shape (sections, template, tailoring target), so each resume is stored as an opaque JSON
object per device identity; the server never interprets it.
"""
import base64
import binascii
import io
import zipfile
import json
from urllib.parse import quote
from typing import Any

from fastapi import APIRouter, HTTPException, Response
from pydantic import BaseModel, Field

from app.community_db import delete_resume, get_or_create_user, list_resumes, upsert_resume, import_resume, get_resume_file, set_master_resume

router = APIRouter(prefix="/resumes", tags=["resumes"])

MAX_RESUME_BYTES = 512 * 1024


class StoredResume(BaseModel):
    id: str
    data: dict[str, Any]
    created_at: str
    updated_at: str


class SaveResumeRequest(BaseModel):
    device_id: str = Field(min_length=1)
    data: dict[str, Any]


def _to_model(row: dict) -> StoredResume:
    return StoredResume(id=row["id"], data=json.loads(row["data"]), created_at=row["created_at"], updated_at=row["updated_at"])


@router.get("", response_model=list[StoredResume])
def get_resumes(device_id: str) -> list[StoredResume]:
    user = get_or_create_user(device_id)
    return [_to_model(r) for r in list_resumes(user["id"])]


@router.put("/{resume_id}", response_model=StoredResume)
def put_resume(resume_id: str, request: SaveResumeRequest) -> StoredResume:
    encoded = json.dumps(request.data)
    if len(encoded.encode()) > MAX_RESUME_BYTES:
        raise HTTPException(413, "Resume document too large")
    user = get_or_create_user(request.device_id)
    return _to_model(upsert_resume(user["id"], resume_id, encoded))


@router.delete("/{resume_id}")
def remove_resume(resume_id: str, device_id: str) -> dict:
    user = get_or_create_user(device_id)
    if not delete_resume(user["id"], resume_id):
        raise HTTPException(404, "Resume not found")
    return {"deleted": True}



MAX_SOURCE_BYTES = 50 * 1024 * 1024
DOCX_TYPE = "application/vnd.openxmlformats-officedocument.wordprocessingml.document"


class ImportResumeRequest(SaveResumeRequest):
    filename: str = Field(min_length=1, max_length=255)
    content_type: str
    data_base64: str


@router.put("/{resume_id}/source", response_model=StoredResume)
def upload_source(resume_id: str, request: ImportResumeRequest) -> StoredResume:
    if request.content_type not in {"application/pdf", DOCX_TYPE}:
        raise HTTPException(415, "Select a PDF or DOCX file")
    if len(request.data_base64) > ((MAX_SOURCE_BYTES + 2) // 3) * 4:
        raise HTTPException(413, "Resume file is larger than 50 MiB")
    try:
        content = base64.b64decode(request.data_base64, validate=True)
    except (binascii.Error, ValueError):
        raise HTTPException(400, "Invalid file encoding")
    if not content or len(content) > MAX_SOURCE_BYTES:
        raise HTTPException(413 if content else 400, "Invalid resume file size")
    if request.content_type == "application/pdf":
        if b"%PDF-" not in content[:1024]:
            raise HTTPException(400, "Invalid PDF file")
        extension = ".pdf"
    else:
        try:
            with zipfile.ZipFile(io.BytesIO(content)) as archive:
                if not {"[Content_Types].xml", "word/document.xml"}.issubset(archive.namelist()):
                    raise ValueError()
        except (zipfile.BadZipFile, ValueError):
            raise HTTPException(400, "Invalid DOCX file")
        extension = ".docx"
    filename = request.filename.replace("\\", "/").split("/")[-1]
    if not filename.lower().endswith(extension) or any(ord(c) < 32 for c in filename):
        raise HTTPException(400, "Invalid resume filename")
    data = dict(request.data, id=resume_id, file_name=filename, source_content_type=request.content_type)
    encoded = json.dumps(data)
    if len(encoded.encode()) > MAX_RESUME_BYTES:
        raise HTTPException(413, "Resume document too large")
    user = get_or_create_user(request.device_id)
    return _to_model(import_resume(user["id"], resume_id, encoded, filename, request.content_type, content))


@router.get("/{resume_id}/source")
def download_source(resume_id: str, device_id: str) -> Response:
    user = get_or_create_user(device_id)
    row = get_resume_file(user["id"], resume_id)
    if row is None:
        raise HTTPException(404, "Resume file not found")
    return Response(content=row["content"], media_type=row["content_type"], headers={
        "Content-Disposition": "inline; filename*=UTF-8''" + quote(row["filename"], safe=""),
        "Cache-Control": "no-store",
    })


class SelectResumeRequest(BaseModel):
    device_id: str = Field(min_length=1)


@router.put("/{resume_id}/default")
def select_master(resume_id: str, request: SelectResumeRequest) -> dict:
    user = get_or_create_user(request.device_id)
    if not set_master_resume(user["id"], resume_id): raise HTTPException(404, "Resume not found")
    return {"selected": True}
