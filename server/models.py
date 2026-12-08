"""Pydantic schemas shared between FastAPI routes, alert engine, and Flutter sync."""

from __future__ import annotations

from typing import Any, Optional
from pydantic import BaseModel, Field


class AngelConfigPayload(BaseModel):
    api_key: str = Field(default="", alias="apiKey")
    client_id: str = Field(default="", alias="clientId")
    password: str = ""
    totp_secret: str = Field(default="", alias="totpSecret")
    is_enabled: bool = Field(default=False, alias="isEnabled")

    model_config = {"populate_by_name": True}


class SyncDeviceRequest(BaseModel):
    device_id: str
    install_id: Optional[str] = None
    fcm_token: Optional[str] = None
    bg_monitor_enabled: bool = True
    market_hours_only: bool = True
    zero_fake_guard_enabled: bool = True
    angel_config: Optional[AngelConfigPayload] = None
    alert_format: Optional[dict[str, Any]] = None
    alerts: list[dict[str, Any]] = Field(default_factory=list)
    groups: list[dict[str, Any]] = Field(default_factory=list)
    backup_snapshot: Optional[dict[str, Any]] = None


class RegisterFcmTokenRequest(BaseModel):
    device_id: str
    fcm_token: str
    install_id: Optional[str] = None
    device_label: Optional[str] = None


class RemoveFcmTokenRequest(BaseModel):
    device_id: str
    fcm_token: str = ""
    install_id: Optional[str] = None


class AuthSignupRequest(BaseModel):
    email: str
    password: str
    display_name: str = ""
    install_id: Optional[str] = None
    device_label: Optional[str] = None


class AuthLoginRequest(BaseModel):
    email: str
    password: str
    install_id: Optional[str] = None
    device_label: Optional[str] = None


class AuthRefreshRequest(BaseModel):
    refresh_token: str
    install_id: Optional[str] = None


class RemoveSessionRequest(BaseModel):
    install_id: str


class QuoteOut(BaseModel):
    symbol: str
    ltp: float
    prev_close: float
    change_pct: float
    open: Optional[float] = None
    day_high: Optional[float] = None
    day_low: Optional[float] = None
    volume: Optional[int] = None
    source: str
    updated_at: str


class CandleOut(BaseModel):
    timestamp: str
    open: float
    high: float
    low: float
    close: float
    volume: int = 0
