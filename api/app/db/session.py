from __future__ import annotations

from collections.abc import Generator
from contextlib import contextmanager
from pathlib import Path
import sqlite3

from app.config import settings

IS_SQLITE = settings.db_dsn.startswith('sqlite:///')

pool = None
if not IS_SQLITE:
    from psycopg_pool import ConnectionPool

    pool = ConnectionPool(
        conninfo=settings.db_dsn,
        min_size=settings.db_pool_min_size,
        max_size=settings.db_pool_max_size,
        open=False,
    )


def _sqlite_path_from_dsn(dsn: str) -> Path:
    raw = dsn[len('sqlite:///') :]
    p = Path(raw)
    if p.is_absolute():
        return p
    api_dir = Path(__file__).resolve().parents[2]
    return (api_dir / p).resolve()


def is_sqlite_backend() -> bool:
    return IS_SQLITE


def start_pool() -> None:
    if IS_SQLITE:
        db_path = _sqlite_path_from_dsn(settings.db_dsn)
        db_path.parent.mkdir(parents=True, exist_ok=True)
        return
    assert pool is not None
    pool.open(wait=True)


def close_pool() -> None:
    if IS_SQLITE:
        return
    assert pool is not None
    pool.close()


@contextmanager
def get_conn() -> Generator:
    if IS_SQLITE:
        db_path = _sqlite_path_from_dsn(settings.db_dsn)
        conn = sqlite3.connect(db_path)
        conn.row_factory = sqlite3.Row
        conn.execute('PRAGMA foreign_keys = ON')
        try:
            yield conn
        finally:
            conn.close()
        return

    assert pool is not None
    with pool.connection() as conn:
        yield conn
