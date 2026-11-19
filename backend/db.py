"""Async PostgreSQL database layer for the BrightMaps backend."""
from __future__ import annotations

import asyncio
import logging
import os
import ssl
from collections.abc import AsyncGenerator
from urllib.parse import urlparse

from dotenv import load_dotenv
from sqlalchemy import text
from sqlalchemy.ext.asyncio import AsyncSession, async_sessionmaker, create_async_engine
from sqlalchemy.orm import declarative_base

logger = logging.getLogger("brightmaps.db")

load_dotenv()


def _database_url() -> str:
    raw_url = os.environ.get("DATABASE_URL")
    if not raw_url:
        raise RuntimeError("DATABASE_URL environment variable is not set. PostgreSQL is required.")

    url = raw_url.replace("postgresql://", "postgresql+asyncpg://", 1)
    url = url.replace("?sslmode=require", "")
    url = url.replace("&sslmode=require", "")
    return url


def _ssl_context() -> ssl.SSLContext:
    context = ssl.create_default_context()
    verify_ssl = os.environ.get("DATABASE_SSL_VERIFY", "true").lower() not in {"0", "false", "no"}
    if not verify_ssl or os.environ.get("ENVIRONMENT", "").lower() != "production":
        context.check_hostname = False
        context.verify_mode = ssl.CERT_NONE
    return context


DATABASE_URL = _database_url()
_PARSED_DATABASE_URL = urlparse(DATABASE_URL)


def _int_env(name: str, default: int, *, minimum: int = 0) -> int:
    raw = os.environ.get(name)
    if raw is None or raw.strip() == "":
        return default
    try:
        return max(minimum, int(raw))
    except ValueError:
        logger.warning("Invalid %s=%r; using default %s", name, raw, default)
        return default


DB_POOL_SIZE = _int_env("DB_POOL_SIZE", 5, minimum=1)
DB_MAX_OVERFLOW = _int_env("DB_MAX_OVERFLOW", 2, minimum=0)
DB_POOL_TIMEOUT = _int_env("DB_POOL_TIMEOUT", 30, minimum=1)
DB_POOL_RECYCLE = _int_env("DB_POOL_RECYCLE", 300, minimum=30)
DB_CONNECT_RETRIES = _int_env("DB_CONNECT_RETRIES", 5, minimum=1)
DB_CONNECT_RETRY_DELAY = _int_env("DB_CONNECT_RETRY_DELAY", 2, minimum=1)

engine = create_async_engine(
    DATABASE_URL,
    pool_size=DB_POOL_SIZE,
    max_overflow=DB_MAX_OVERFLOW,
    pool_timeout=DB_POOL_TIMEOUT,
    pool_recycle=DB_POOL_RECYCLE,
    pool_pre_ping=True,
    echo=False,
    connect_args={"ssl": _ssl_context()},
)
AsyncSessionLocal = async_sessionmaker(
    engine,
    class_=AsyncSession,
    expire_on_commit=False,
)
Base = declarative_base()


async def get_db() -> AsyncGenerator[AsyncSession, None]:
    """FastAPI dependency yielding an async SQLAlchemy session."""
    async with AsyncSessionLocal() as session:
        try:
            yield session
            await session.commit()
        except Exception:
            await session.rollback()
            raise


async def init_db() -> None:
    """Verify PostgreSQL connectivity. Alembic owns schema creation."""
    last_exc: Exception | None = None
    for attempt in range(1, DB_CONNECT_RETRIES + 1):
        try:
            postgis_version = "unavailable"
            async with engine.connect() as conn:
                await conn.execute(text("SELECT 1"))
                await conn.execute(text("ALTER TABLE users ADD COLUMN IF NOT EXISTS apple_refresh_token TEXT"))
                await conn.commit()
                try:
                    result = await conn.execute(text("SELECT postgis_version()"))
                    postgis_version = str(result.scalar_one())
                except Exception as exc:
                    logger.warning(
                        "[BrightMaps DB] PostGIS unavailable. Phase 2 spatial tables require it: %s",
                        exc,
                    )

            host = _PARSED_DATABASE_URL.hostname or "unknown-host"
            logger.info(
                "[BrightMaps DB] Connected to PostgreSQL at %s | PostGIS %s | pool_size=%s max_overflow=%s",
                host,
                postgis_version,
                DB_POOL_SIZE,
                DB_MAX_OVERFLOW,
            )
            return
        except Exception as exc:
            last_exc = exc
            if attempt >= DB_CONNECT_RETRIES:
                break
            logger.warning(
                "[BrightMaps DB] Connection attempt %s/%s failed; retrying in %ss: %s",
                attempt,
                DB_CONNECT_RETRIES,
                DB_CONNECT_RETRY_DELAY,
                exc,
            )
            await asyncio.sleep(DB_CONNECT_RETRY_DELAY)
    raise last_exc if last_exc is not None else RuntimeError("Database initialization failed")


async def close_db() -> None:
    """Dispose pooled DB connections on shutdown so rolling deploys release slots promptly."""
    await engine.dispose()


def get_db_stats() -> dict:
    """Return SQLAlchemy connection pool stats for monitoring endpoints."""
    pool = engine.pool
    stats = {
        "backend": "postgresql",
        "host": _PARSED_DATABASE_URL.hostname or "unknown-host",
    }
    for attr in ("size", "checkedout", "overflow", "checkedin"):
        value = getattr(pool, attr, None)
        if callable(value):
            try:
                stats[attr] = value()
            except Exception:
                stats[attr] = None
    return stats
