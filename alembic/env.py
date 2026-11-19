from __future__ import annotations

import asyncio
import os
import ssl
from logging.config import fileConfig

from alembic import context
from dotenv import load_dotenv
from sqlalchemy.ext.asyncio import create_async_engine

load_dotenv()

config = context.config

if config.config_file_name is not None:
    fileConfig(config.config_file_name)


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


from backend.db import Base  # noqa: E402
from backend.models.db_models import *  # noqa: E402,F401,F403
from backend.models.spatial_models import *  # noqa: E402,F401,F403

target_metadata = Base.metadata


def run_migrations_offline() -> None:
    context.configure(
        url=_database_url(),
        target_metadata=target_metadata,
        literal_binds=True,
        dialect_opts={"paramstyle": "named"},
    )

    with context.begin_transaction():
        context.run_migrations()


def do_run_migrations(connection) -> None:
    context.configure(connection=connection, target_metadata=target_metadata)

    with context.begin_transaction():
        context.run_migrations()


async def run_async_migrations() -> None:
    connectable = create_async_engine(
        _database_url(),
        connect_args={"ssl": _ssl_context()},
        pool_pre_ping=True,
    )
    async with connectable.connect() as connection:
        await connection.run_sync(do_run_migrations)
    await connectable.dispose()


def run_migrations_online() -> None:
    asyncio.run(run_async_migrations())


if context.is_offline_mode():
    run_migrations_offline()
else:
    run_migrations_online()
