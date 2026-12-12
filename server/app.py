import os
import sqlite3
from datetime import datetime, timezone
from pathlib import Path

from fastapi import FastAPI, Header, HTTPException
from pydantic import BaseModel, Field

DB = Path(os.getenv("LAPTOP_DB", "battery.db"))
TOKEN = os.getenv("LAPTOP_API_TOKEN", "")
app = FastAPI(title="Laptop Charger API", version="0.1.0")


def connect():
    con = sqlite3.connect(DB)
    con.row_factory = sqlite3.Row
    return con


@app.on_event("startup")
def startup():
    with connect() as con:
        con.execute("""CREATE TABLE IF NOT EXISTS telemetry (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            level INTEGER NOT NULL,
            state TEXT NOT NULL,
            updated_at TEXT NOT NULL
        )""")


def authorize(x_api_token: str | None):
    if not TOKEN:
        raise HTTPException(503, "Server token is not configured")
    if not x_api_token or x_api_token != TOKEN:
        raise HTTPException(401, "Invalid device token")


class Telemetry(BaseModel):
    level: int = Field(ge=0, le=100)
    state: str
    updated_at: datetime | None = None


@app.get("/health")
def health():
    return {"status": "ok", "service": "laptop-charger-api"}


@app.post("/api/v1/telemetry")
def add_telemetry(payload: Telemetry, x_api_token: str | None = Header(default=None)):
    authorize(x_api_token)
    stamp = payload.updated_at or datetime.now(timezone.utc)
    with connect() as con:
        con.execute("INSERT INTO telemetry(level,state,updated_at) VALUES(?,?,?)",
                    (payload.level, payload.state, stamp.isoformat()))
    return {"accepted": True}


@app.get("/api/v1/latest")
def latest(x_api_token: str | None = Header(default=None)):
    authorize(x_api_token)
    with connect() as con:
        row = con.execute("SELECT level,state,updated_at FROM telemetry ORDER BY id DESC LIMIT 1").fetchone()
    return dict(row) if row else {"level": None, "state": "unknown", "updated_at": None}


@app.get("/api/v1/history")
def history(limit: int = 100, x_api_token: str | None = Header(default=None)):
    authorize(x_api_token)
    limit = max(1, min(limit, 500))
    with connect() as con:
        rows = con.execute("SELECT level,state,updated_at FROM telemetry ORDER BY id DESC LIMIT ?", (limit,)).fetchall()
    return [dict(row) for row in rows]
