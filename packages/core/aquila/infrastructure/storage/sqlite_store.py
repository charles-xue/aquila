"""SQLite-backed history and glossary stores (infrastructure layer)."""
from __future__ import annotations

import re
import sqlite3
import threading
import time
from pathlib import Path
from typing import Optional

from aquila.domain import HistoryStore, GlossaryStore


class _SQLiteBase:
    """Shared connection management: one connection + lock, WAL for concurrency."""

    def __init__(self, db_path: Path, table_sql: str):
        db_path.parent.mkdir(parents=True, exist_ok=True)
        self._db_path = str(db_path)
        self._lock = threading.RLock()
        self._conn = sqlite3.connect(self._db_path, check_same_thread=False)
        self._conn.row_factory = sqlite3.Row
        with self._lock:
            self._conn.execute("PRAGMA journal_mode=WAL")
            self._conn.execute("PRAGMA busy_timeout=3000")
            self._conn.execute(table_sql)
            self._conn.commit()

    def close(self) -> None:
        with self._lock:
            self._conn.close()


class SQLiteHistoryStore(_SQLiteBase, HistoryStore):
    """Persist every translation attempt for later review / audit."""

    def __init__(self, db_path: Path):
        super().__init__(
            db_path,
            """
            CREATE TABLE IF NOT EXISTS history (
                id          INTEGER PRIMARY KEY AUTOINCREMENT,
                created_at  REAL NOT NULL,
                source_lang TEXT NOT NULL,
                target_lang TEXT NOT NULL,
                original    TEXT NOT NULL,
                translated  TEXT NOT NULL,
                mode        TEXT NOT NULL,
                provider    TEXT NOT NULL DEFAULT ''
            )
            """,
        )

    def add(self, source_lang, target_lang, original, translated, mode, provider="") -> dict:
        row = {
            "created_at": time.time(),
            "source_lang": source_lang,
            "target_lang": target_lang,
            "original": original,
            "translated": translated,
            "mode": mode,
            "provider": provider,
        }
        with self._lock:
            cur = self._conn.execute(
                """INSERT INTO history
                   (created_at, source_lang, target_lang, original, translated, mode, provider)
                   VALUES (:created_at, :source_lang, :target_lang, :original,
                           :translated, :mode, :provider)""",
                row,
            )
            self._conn.commit()
            row["id"] = cur.lastrowid
        return row

    def list(self, limit: int = 50, offset: int = 0) -> list[dict]:
        limit = max(1, min(int(limit), 500))
        offset = max(0, int(offset))
        with self._lock:
            rows = self._conn.execute(
                "SELECT * FROM history ORDER BY id DESC LIMIT ? OFFSET ?",
                (limit, offset),
            ).fetchall()
        return [dict(r) for r in rows]

    def clear(self) -> int:
        with self._lock:
            cur = self._conn.execute("DELETE FROM history")
            self._conn.commit()
            return cur.rowcount


class SQLiteGlossaryStore(_SQLiteBase, GlossaryStore):
    """Per-language-pair glossary. Terms are applied as masked placeholders so
    cloud translation engines do not rewrite proper nouns before restoration."""

    _PLACEHOLDER_RE = re.compile(r"AQTRM(\d+)ZZ")

    def __init__(self, db_path: Path):
        super().__init__(
            db_path,
            """
            CREATE TABLE IF NOT EXISTS glossary (
                id          INTEGER PRIMARY KEY AUTOINCREMENT,
                source      TEXT NOT NULL,
                target      TEXT NOT NULL,
                source_lang TEXT NOT NULL,
                target_lang TEXT NOT NULL,
                created_at  REAL NOT NULL,
                UNIQUE(source, target, source_lang, target_lang)
            )
            """,
        )
        self._mask_to_target: dict[str, str] = {}
        self._load_masks()

    def _load_masks(self) -> None:
        with self._lock:
            rows = self._conn.execute("SELECT id, target FROM glossary ORDER BY id").fetchall()
        self._mask_to_target = {
            f"AQTRM{r['id']}ZZ": r["target"] for r in rows
        }

    def add(self, source: str, target: str, source_lang: str, target_lang: str) -> dict:
        source, target = source.strip(), target.strip()
        if not source or not target:
            raise ValueError("source 和 target 不能为空")
        row = {
            "source": source,
            "target": target,
            "source_lang": source_lang,
            "target_lang": target_lang,
            "created_at": time.time(),
        }
        with self._lock:
            cur = self._conn.execute(
                """INSERT OR IGNORE INTO glossary
                   (source, target, source_lang, target_lang, created_at)
                   VALUES (:source, :target, :source_lang, :target_lang, :created_at)""",
                row,
            )
            self._conn.commit()
            row["id"] = cur.lastrowid if cur.rowcount else None
            if row["id"] is None:
                found = self._conn.execute(
                    """SELECT id FROM glossary WHERE source=? AND target=?
                       AND source_lang=? AND target_lang=?""",
                    (source, target, source_lang, target_lang),
                ).fetchone()
                row["id"] = found["id"] if found else None
        self._load_masks()
        return row

    def list(self, source_lang: Optional[str] = None, target_lang: Optional[str] = None) -> list[dict]:
        sql = "SELECT * FROM glossary WHERE 1=1"
        params: list[str] = []
        if source_lang:
            sql += " AND source_lang=?"
            params.append(source_lang)
        if target_lang:
            sql += " AND target_lang=?"
            params.append(target_lang)
        sql += " ORDER BY id DESC"
        with self._lock:
            rows = self._conn.execute(sql, params).fetchall()
        return [dict(r) for r in rows]

    def delete(self, term_id: int) -> bool:
        with self._lock:
            cur = self._conn.execute("DELETE FROM glossary WHERE id=?", (int(term_id),))
            self._conn.commit()
            deleted = cur.rowcount > 0
        if deleted:
            self._load_masks()
        return deleted

    def _terms_for_pair(self, source_lang: str, target_lang: str) -> dict[str, str]:
        with self._lock:
            rows = self._conn.execute(
                "SELECT id, source, target FROM glossary WHERE source_lang=? AND target_lang=? ORDER BY LENGTH(source) DESC",
                (source_lang, target_lang),
            ).fetchall()
        return {f"AQTRM{r['id']}ZZ": r["source"] for r in rows}

    def apply(self, text: str, source_lang: str, target_lang: str) -> tuple[str, list[str]]:
        """Mask source terms as AQTRM<id>ZZ tokens before translation."""
        pairs = self._terms_for_pair(source_lang, target_lang)
        if not pairs:
            return text, []
        used: list[str] = []
        for mask, source in pairs.items():
            if source in text:
                text = text.replace(source, mask)
                used.append(mask)
        return text, used

    def restore(self, text: str, placeholders: list[str]) -> str:
        for mask in placeholders:
            target = self._mask_to_target.get(mask)
            if target is not None:
                text = text.replace(mask, target)
        # Also catch any mask the engine echoed back but we didn't pre-register.
        for mask, target in self._mask_to_target.items():
            if mask in text:
                text = text.replace(mask, target)
        return text
