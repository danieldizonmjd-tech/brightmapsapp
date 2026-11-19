"""Run with: python -m backend.scripts.verify_db.

Verifies PostgreSQL + PostGIS connectivity and schema state.
"""
from __future__ import annotations

import asyncio
import os
import ssl
from urllib.parse import urlparse

from dotenv import load_dotenv


def _database_url() -> str:
    load_dotenv()
    raw_url = os.environ.get("DATABASE_URL")
    if not raw_url:
        raise RuntimeError("DATABASE_URL environment variable is not set. PostgreSQL is required.")
    return raw_url.replace("?sslmode=require", "").replace("&sslmode=require", "")


def _ssl_context() -> ssl.SSLContext:
    context = ssl.create_default_context()
    verify_ssl = os.environ.get("DATABASE_SSL_VERIFY", "true").lower() not in {"0", "false", "no"}
    if not verify_ssl or os.environ.get("ENVIRONMENT", "").lower() != "production":
        context.check_hostname = False
        context.verify_mode = ssl.CERT_NONE
    return context


async def _run() -> int:
    try:
        import asyncpg

        dsn = _database_url()
        host = urlparse(dsn).hostname or "unknown-host"
        conn = await asyncpg.connect(dsn=dsn, ssl=_ssl_context())
    except Exception as exc:
        print(f"[FAIL] Could not connect to PostgreSQL: {exc}")
        return 1

    try:
        print(f"[OK] Connected to PostgreSQL at {host}")

        try:
            version = await conn.fetchval("SELECT postgis_version()")
            print(f"[OK] PostGIS {version}")
        except Exception as exc:
            print(f"[FAIL] PostGIS unavailable: {exc}")
            return 1

        rows = await conn.fetch(
            """
            SELECT tablename
            FROM pg_tables
            WHERE schemaname = 'public'
            ORDER BY tablename
            """
        )
        tables = {row["tablename"] for row in rows}
        print("[OK] Public schema tables:")
        for name in sorted(tables):
            print(f"  - {name}")

        required = {"users", "sessions", "route_history", "comfort_profiles"}
        missing = sorted(required - tables)
        for table in sorted(required):
            status = "[OK]" if table in tables else "[MISSING]"
            print(f"{status} {table}")

        if missing:
            print(f"[FAIL] Missing required tables: {', '.join(missing)}")
            return 1

        count = await conn.fetchval("SELECT COUNT(*) FROM users")
        print(f"[OK] users count: {count}")
        print("[PASS] Database is ready")
        return 0
    finally:
        await conn.close()


def main() -> None:
    raise SystemExit(asyncio.run(_run()))


if __name__ == "__main__":
    main()
