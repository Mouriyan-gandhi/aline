"""Pinned, attributed coding practice. No network calls or fabricated user experiences.

One durable question per exercise; normalized company associations live separately.
Reimports update content only, preserving saves, votes, private AI answers and IDs.
The system owner is not an app account, and importing never invokes account identity.
"""
import hashlib
import json
import os
from pathlib import Path

from app.community_db import _connection, _now
from app.database import is_postgres

CATALOG_PATH = Path(__file__).resolve().parent.parent / 'catalog/interviews.json'
OWNER = 'catalog:kdn251-interviews'
SOURCE = 'kdn251/interviews'


def load_catalog(path=CATALOG_PATH):
    raw = Path(path).read_bytes()
    data = json.loads(raw)
    if data.get('format_version') != 1 or data.get('license') != 'MIT':
        raise ValueError('Unsupported interview catalogue format or license')
    entries = data['entries']
    ids = set()
    for entry in entries:
        if not entry['id'].startswith('catalog:kdn251:') or entry['id'] in ids:
            raise ValueError('Invalid or duplicate catalogue ID')
        ids.add(entry['id'])
        if not entry['companies'] or len(entry['companies']) != len(set(entry['companies'])):
            raise ValueError('Invalid company associations')
        if entry['source_id'] != SOURCE or entry['source_revision'] != data['revision']:
            raise ValueError('Catalogue provenance mismatch')
        if data['license_text'] not in entry['answer'] or entry['source_url'] not in entry['answer']:
            raise ValueError('Missing visible source attribution or license')
        if entry['topic'] != 'Array & DSA' or not entry['question'] or not entry['answer']:
            raise ValueError('Invalid exercise content')
    return data, hashlib.sha256(raw).hexdigest()


def seed_interview_catalog(path=CATALOG_PATH):
    if os.environ.get('SEED_INTERVIEW_CATALOG', '1') == '0':
        return 0
    data, digest = load_catalog(path)
    now = _now()
    with _connection() as conn:
        if is_postgres():
            conn.execute('SELECT pg_advisory_xact_lock(hashtextextended(?, 0))', (OWNER,))
        previous = conn.execute('SELECT content_hash FROM interview_catalog_sources WHERE source_id = ?', (SOURCE,)).fetchone()
        if previous and previous['content_hash'] == digest:
            return 0
        conn.execute('''INSERT INTO users (id, device_id, username, created_at)
                        VALUES (?, ?, ?, ?) ON CONFLICT (id) DO NOTHING''',
                     (OWNER, OWNER, 'AlineReferenceCatalog', now))
        entries = data['entries']
        ids = [e['id'] for e in entries]
        if not ids:
            raise ValueError('Empty catalogue requires an explicit reviewed migration')
        slots = ','.join('?' for _ in ids)
        collisions = conn.execute(f'SELECT id FROM interview_questions WHERE id IN ({slots}) AND user_id <> ?', ids+[OWNER]).fetchall()
        if collisions:
            raise ValueError('Catalogue ID collides with a user contribution')
        _insert_rows(conn, """INSERT INTO interview_questions
            (id,user_id,company,role,topic,question,difficulty,hint,approach,answer,upvotes_count,created_at) VALUES """,
            [(e['id'],OWNER,e['company'],e['role'],e['topic'],e['question'],e['difficulty'],
              e.get('hint'),e.get('approach'),e['answer'],0,now) for e in entries],
            """ ON CONFLICT(id) DO UPDATE SET company=excluded.company, role=excluded.role,
                topic=excluded.topic, question=excluded.question, difficulty=excluded.difficulty,
                hint=excluded.hint, approach=excluded.approach, answer=excluded.answer""")
        _insert_rows(conn, """INSERT INTO interview_catalog_entries
            (question_id,source_id,source_url,source_revision,source_license) VALUES """,
            [(e['id'],SOURCE,e['source_url'],e['source_revision'],e['source_license']) for e in entries],
            """ ON CONFLICT(question_id) DO UPDATE SET source_url=excluded.source_url,
                source_revision=excluded.source_revision,source_license=excluded.source_license""")
        conn.execute(f'DELETE FROM interview_question_companies WHERE question_id IN ({slots})', ids)
        _insert_rows(conn, 'INSERT INTO interview_question_companies (question_id,company) VALUES ',
                     [(e['id'],company) for e in entries for company in e['companies']])
        # Never silently delete previously imported exercises: their saved IDs remain usable.
        conn.execute('''INSERT INTO interview_catalog_sources (source_id,source_revision,content_hash,imported_at)
                        VALUES (?,?,?,?) ON CONFLICT(source_id) DO UPDATE SET
                        source_revision=excluded.source_revision,content_hash=excluded.content_hash,
                        imported_at=excluded.imported_at''', (SOURCE,data['revision'],digest,now))
    return len(data['entries'])


def _insert_rows(conn, prefix, rows, suffix=''):
    # Bounded batches avoid one remote round-trip per row and SQLite bind limits.
    for offset in range(0,len(rows),40):
        batch = rows[offset:offset+40]
        values = ','.join('('+','.join('?' for _ in row)+')' for row in batch)
        conn.execute(prefix+values+suffix, [value for row in batch for value in row])
