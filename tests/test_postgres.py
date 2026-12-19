"""Run the HTTP contracts against an isolated Supabase PostgreSQL schema.

Set ALINE_TEST_POSTGRES_URL explicitly. Never truncates the live aline schema.
"""
import os
import unittest
import uuid
from unittest.mock import patch

from test_integration import IntegrationTests
from app.database import connect_postgres


@unittest.skipUnless(os.environ.get("ALINE_TEST_POSTGRES_URL"), "PostgreSQL contract URL not provided")
class PostgresIntegrationTests(IntegrationTests):
    def setUp(self):
        self.schema = "aline_test_" + uuid.uuid4().hex
        self.pgpatch = patch.dict(os.environ, {
            "DATABASE_URL": os.environ["ALINE_TEST_POSTGRES_URL"],
            "ALINE_DATABASE_SCHEMA": self.schema,
        })
        self.pgpatch.start()
        try:
            super().setUp()
        except BaseException:
            self.pgpatch.stop()
            raise

    def tearDown(self):
        try:
            super().tearDown()
            with connect_postgres() as connection:
                connection.execute(f"DROP SCHEMA {self.schema} CASCADE")
        finally:
            self.pgpatch.stop()


def load_tests(loader, tests, pattern):
    return loader.loadTestsFromTestCase(PostgresIntegrationTests)
