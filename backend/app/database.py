"""PostgreSQL deployment support; SQLite remains available for local disposable tests.

All SQL is application-owned. Values always remain bound parameters. The private
schema is deliberately absent from Supabase's public Data API schemas.
"""
import os
import re
from functools import lru_cache
from psycopg_pool import ConnectionPool

import psycopg
from psycopg.rows import dict_row


def schema_name():
    name = os.environ.get("ALINE_DATABASE_SCHEMA", "aline")
    if not re.fullmatch(r"aline(?:_test_[a-f0-9]+)?", name):
        raise ValueError("Invalid application database schema")
    return name


def is_postgres():
    return bool(os.environ.get("DATABASE_URL"))


class PostgresConnection:
    def __init__(self, connection):
        self.raw = connection

    def execute(self, statement, parameters=None):
        # Repository SQL uses SQLite's qmark notation; never interpolate values.
        if parameters is None:
            return self.raw.execute(statement, prepare=False)
        if isinstance(parameters, dict):
            statement = re.sub(r"(?<!:):([A-Za-z_]\w*)", r"%(\1)s", statement)
            return self.raw.execute(statement, parameters, prepare=False)
        return self.raw.execute(statement.replace("?", "%s"), parameters, prepare=False)

    def executescript(self, script):
        # Only the static application DDL is passed here, without bound parameters.
        return self.raw.execute(script.replace(" BLOB", " BYTEA"), prepare=False)


@lru_cache(maxsize=2)
def _pool(database_url):
    return ConnectionPool(database_url, min_size=0, max_size=4, timeout=12,
                          kwargs={"sslmode": "require", "connect_timeout": 10,
                                  "prepare_threshold": None, "row_factory": dict_row},
                          check=ConnectionPool.check_connection)


def connect_postgres():
    # Transaction-pooler compatible: no session state or prepared statements.
    return _pool(os.environ["DATABASE_URL"]).connection()


def table_columns(connection, table):
    if isinstance(connection, PostgresConnection):
        return {r["column_name"] for r in connection.execute(
            "SELECT column_name FROM information_schema.columns WHERE table_schema = current_schema() AND table_name = ?",
            (table,))}
    # table is a hardcoded application table name, never a request parameter.
    return {r["name"] for r in connection.execute(f"PRAGMA table_info({table})")}
