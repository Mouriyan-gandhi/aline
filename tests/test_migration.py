"""Explicit PostgreSQL migration/restart checks using disposable schemas only."""
import os
import tempfile
import unittest
import uuid
from pathlib import Path
from unittest.mock import patch

from app import community_db as db
from app.database import connect_postgres
from app.migrate_sqlite import migrate


@unittest.skipUnless(os.environ.get("ALINE_TEST_POSTGRES_URL"), "PostgreSQL contract URL not provided")
class MigrationTests(unittest.TestCase):
    def test_copy_bytes_restart_idempotence_privileges_and_topic_filter(self):
        schema = "aline_test_" + uuid.uuid4().hex
        with tempfile.TemporaryDirectory() as folder:
            snapshot = Path(folder) / "snapshot.db"
            with patch.dict(os.environ, {"DATABASE_URL": ""}), patch.object(db, "DB_PATH", snapshot):
                db.init_db()
                user = db.get_or_create_user("supabase:" + str(uuid.uuid4()))
                db.import_resume(user["id"], "resume", '{"title":"Migration fixture"}', "resume.pdf", "application/pdf", b"%PDF-1.4\x00source")
                db.put_file(user["id"], "attachment", "proof.pdf", "application/pdf", b"%PDF-1.4\x00attachment")
                db.create_discussion(user["id"], "General Discussion", None, "Topic fixture", "Fixture body", ["DSA"])
            with patch.dict(os.environ, {"DATABASE_URL": os.environ["ALINE_TEST_POSTGRES_URL"], "ALINE_DATABASE_SCHEMA": schema}):
                try:
                    result = migrate(snapshot)
                    self.assertEqual(result["resumes"], 1)
                    self.assertEqual(result["files"], 1)
                    self.assertEqual(migrate(snapshot), {"already_imported": True})
                    # Repeat startup, then read through new transactions/connections.
                    db.init_db()
                    self.assertEqual(db.get_resume_file(user["id"], "resume")["content"], b"%PDF-1.4\x00source")
                    self.assertEqual(db.get_file(user["id"], "attachment")["data"], b"%PDF-1.4\x00attachment")
                    self.assertEqual(len(db.list_discussions(None, "newest", user["id"], topics=["DSA"])), 1)
                    self.assertEqual(db.list_discussions(None, "newest", user["id"], topics=["Salary"]), [])
                    with db._connection() as connection:
                        self.assertFalse(connection.execute("SELECT has_schema_privilege('anon', ?, 'USAGE') AS allowed", (schema,)).fetchone()["allowed"])
                        self.assertFalse(connection.execute("SELECT has_schema_privilege('authenticated', ?, 'USAGE') AS allowed", (schema,)).fetchone()["allowed"])
                        self.assertEqual(connection.execute("SELECT COUNT(*) AS n FROM pg_tables WHERE schemaname = ? AND NOT rowsecurity", (schema,)).fetchone()["n"], 0)
                    with patch.dict(os.environ, {"DATABASE_URL": ""}), patch.object(db, "DB_PATH", snapshot):
                        db.create_feedback(user["device_id"], "General", "Second snapshot")
                    with self.assertRaisesRegex(RuntimeError, "Destination contains existing records"):
                        migrate(snapshot)
                finally:
                    with connect_postgres() as connection:
                        connection.execute(f"DROP SCHEMA {schema} CASCADE")
