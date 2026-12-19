"""Copy a SQLite snapshot into an empty private PostgreSQL schema, atomically.

Run with DATABASE_URL configured:
    python -m app.migrate_sqlite /private/path/community-snapshot.db
Does not modify/delete the SQLite source. Refuses to merge into nonempty tables.
"""
import hashlib
import sqlite3
import sys
from pathlib import Path

from app import community_db as db
from app.database import is_postgres

TABLES = ["users", "discussions", "comments", "likes", "saved_posts", "followed_companies",
          "feedback", "comment_likes", "interview_questions", "question_upvotes", "question_saves",
          "question_ai_solutions", "resumes", "resume_files", "job_marks", "files", "job_dismissals", "notification_reads", "account_deletions", "opportunity_alert_state", "opportunity_notifications", "push_devices", "push_deliveries"]


def migrate(source_path):
    if not is_postgres():
        raise RuntimeError("DATABASE_URL is required")
    path = Path(source_path).resolve(strict=True)
    fingerprint = hashlib.sha256(path.read_bytes()).hexdigest()
    # Read-only source; caller creates an upgraded snapshot before invoking migration.
    with sqlite3.connect(path.as_uri() + "?mode=ro", uri=True) as source:
        source.row_factory = sqlite3.Row
        db.init_db()
        with db._connection() as destination:
            destination.execute("SELECT pg_advisory_xact_lock(714027184)")
            destination.execute("CREATE TABLE IF NOT EXISTS import_history (fingerprint TEXT PRIMARY KEY, imported_at TEXT NOT NULL)")
            if destination.execute("SELECT 1 FROM import_history WHERE fingerprint = ?", (fingerprint,)).fetchone():
                return {"already_imported": True}
            for table in TABLES:
                if destination.execute(f"SELECT 1 FROM {table} LIMIT 1").fetchone():
                    raise RuntimeError("Destination contains existing records; refusing an automatic merge")
            counts = {}
            for table in TABLES:
                rows = source.execute(f"SELECT * FROM {table}").fetchall()
                columns = [r["name"] for r in source.execute(f"PRAGMA table_info({table})")]
                fields = ", ".join(columns)
                slots = ", ".join("?" for _ in columns)
                for row in rows:
                    destination.execute(f"INSERT INTO {table} ({fields}) VALUES ({slots})", tuple(row))
                # Compare every field, including original file bytes, inside the transaction.
                pk = [r["name"] for r in source.execute(f"PRAGMA table_info({table})") if r["pk"]]
                def key(row):
                    return tuple(row[name] for name in pk)
                expected = {key(row): dict(row) for row in rows}
                actual = {key(row): {name: row[name] for name in columns}
                          for row in destination.execute(f"SELECT * FROM {table}")}
                if actual != expected:
                    raise RuntimeError("Migration verification failed; transaction will roll back")
                counts[table] = len(rows)
            destination.execute("INSERT INTO import_history (fingerprint, imported_at) VALUES (?, ?)", (fingerprint, db._now()))
            return counts


if __name__ == "__main__":
    print(migrate(sys.argv[1]))
