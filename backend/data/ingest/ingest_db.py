"""Direct PostgreSQL connection helpers for bulk spatial ingest jobs.

FastAPI runtime uses backend.db / DATABASE_URL, which may point at a pooler.
Bulk ingest jobs need DATABASE_DIRECT_URL so write transactions go to the direct
Supabase database host.
"""
from __future__ import annotations

import os
import ssl
from contextlib import asynccontextmanager
from typing import AsyncIterator

from dotenv import load_dotenv
from sqlalchemy import text
from sqlalchemy.ext.asyncio import AsyncSession, async_sessionmaker, create_async_engine

load_dotenv()

_engine = None
_sessionmaker: async_sessionmaker[AsyncSession] | None = None


def _direct_database_url() -> str:
    raw_url = os.environ.get("DATABASE_DIRECT_URL")
    if not raw_url:
        raise RuntimeError(
            "DATABASE_DIRECT_URL environment variable is not set. "
            "Spatial ingest requires the direct Supabase PostgreSQL connection."
        )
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


def ingest_sessionmaker() -> async_sessionmaker[AsyncSession]:
    global _engine, _sessionmaker
    if _sessionmaker is None:
        _engine = create_async_engine(
            _direct_database_url(),
            pool_size=2,
            max_overflow=3,
            pool_pre_ping=True,
            echo=False,
            connect_args={"ssl": _ssl_context()},
        )
        _sessionmaker = async_sessionmaker(
            _engine,
            class_=AsyncSession,
            expire_on_commit=False,
        )
    return _sessionmaker


@asynccontextmanager
async def ingest_session() -> AsyncIterator[AsyncSession]:
    session_factory = ingest_sessionmaker()
    async with session_factory() as session:
        try:
            await session.execute(text("SET default_transaction_read_only = off"))
            await session.execute(text("SET transaction_read_only = off"))
            yield session
            await session.commit()
        except Exception:
            await session.rollback()
            raise


async def close_ingest_engine() -> None:
    global _engine, _sessionmaker
    if _engine is not None:
        await _engine.dispose()
    _engine = None
    _sessionmaker = None
