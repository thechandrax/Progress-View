"""Configuration loader for the Progress Plus Central Server."""

from __future__ import annotations

import os
from dataclasses import dataclass
from pathlib import Path

from dotenv import load_dotenv

BASE_DIR = Path(__file__).resolve().parent
load_dotenv(BASE_DIR / ".env")


@dataclass(frozen=True)
class ServerSettings:
    host: str
    port: int
    alert_poll_seconds: int
    zero_fake_guard_default: bool
    market_hours_only_default: bool

    # Angel One SmartAPI (central feed/testing)
    angel_api_key: str
    angel_client_id: str
    angel_password: str
    angel_totp_secret: str

    # Optional US market key (falls back to Yahoo Finance automatically)
    finnhub_api_key: str

    # Optional Supabase Postgres sync (falls back to server/data/store.json)
    supabase_url: str
    supabase_service_key: str

    # Optional Firebase FCM HTTP v1 push notifications
    firebase_service_account_json: str

    @property
    def has_angel(self) -> bool:
        return bool(
            self.angel_api_key
            and self.angel_client_id
            and self.angel_password
            and self.angel_totp_secret
        )

    @property
    def has_supabase(self) -> bool:
        return bool(self.supabase_url and self.supabase_service_key)

    @property
    def has_firebase(self) -> bool:
        return bool(self.firebase_service_account_json)


def load_settings() -> ServerSettings:
    return ServerSettings(
        host=os.getenv("SERVER_HOST", "0.0.0.0"),
        port=int(os.getenv("PORT", os.getenv("SERVER_PORT", "8000"))),
        alert_poll_seconds=max(10, int(os.getenv("ALERT_POLL_SECONDS", "30"))),
        zero_fake_guard_default=os.getenv("ZERO_FAKE_GUARD_DEFAULT", "true").lower() == "true",
        market_hours_only_default=os.getenv("MARKET_HOURS_ONLY_DEFAULT", "true").lower() == "true",
        angel_api_key=os.getenv("ANGEL_API_KEY", "").strip(),
        angel_client_id=os.getenv("ANGEL_CLIENT_ID", "").strip(),
        angel_password=os.getenv("ANGEL_PASSWORD", "").strip(),
        angel_totp_secret=os.getenv("ANGEL_TOTP_SECRET", "").strip(),
        finnhub_api_key=os.getenv("FINNHUB_API_KEY", "").strip(),
        supabase_url=os.getenv("SUPABASE_URL", "").strip().rstrip("/"),
        supabase_service_key=os.getenv("SUPABASE_SERVICE_KEY", "").strip(),
        firebase_service_account_json=os.getenv("FIREBASE_SERVICE_ACCOUNT_JSON", "").strip(),
    )
