"""Supabase Auth client & JWT verifier for per-user accounts and multi-device sync."""

from __future__ import annotations

import hashlib
import logging
import time
from typing import Any, Optional

import httpx

from .config import ServerSettings

log = logging.getLogger("progress_plus.auth")


class AuthError(Exception):
    """Raised when authentication or registration fails with a user-safe message."""

    def __init__(self, message: str, status_code: int = 400) -> None:
        super().__init__(message)
        self.message = message
        self.status_code = status_code


class SupabaseAuthClient:
    """Wraps Supabase GoTrue Auth REST API using server-side service credentials."""

    def __init__(self, settings: ServerSettings) -> None:
        self.settings = settings
        self._token_cache: dict[str, tuple[float, dict[str, Any]]] = {}

    @property
    def configured(self) -> bool:
        return self.settings.has_supabase

    def _headers(self, bearer: Optional[str] = None) -> dict[str, str]:
        key = self.settings.supabase_service_key
        hdrs = {
            "apikey": key,
            "Content-Type": "application/json",
        }
        token = bearer or key
        if token.startswith("eyJ") or bearer is not None:
            hdrs["Authorization"] = f"Bearer {token}"
        return hdrs

    @staticmethod
    def _extract_user(raw_user: dict[str, Any]) -> dict[str, Any]:
        meta = raw_user.get("user_metadata") if isinstance(raw_user.get("user_metadata"), dict) else {}
        email = str(raw_user.get("email") or "").strip().lower()
        name = str(meta.get("display_name") or meta.get("full_name") or "").strip()
        if not name and email:
            name = email.split("@", 1)[0]
        return {
            "id": str(raw_user.get("id") or ""),
            "email": email,
            "display_name": name or "Investor",
        }

    @staticmethod
    def _parse_error(resp: httpx.Response, fallback: str) -> str:
        try:
            data = resp.json()
            if isinstance(data, dict):
                msg = data.get("msg") or data.get("error_description") or data.get("message") or data.get("error")
                if msg:
                    return str(msg)
        except Exception:
            pass
        return fallback

    async def sign_up(self, *, email: str, password: str, display_name: str = "") -> dict[str, Any]:
        if not self.configured:
            raise AuthError("Cloud Auth is not configured on the server.", status_code=503)
        clean_email = email.strip().lower()
        clean_name = display_name.strip() or clean_email.split("@", 1)[0]
        if "@" not in clean_email or "." not in clean_email.split("@")[-1]:
            raise AuthError("Please enter a valid email address.", status_code=400)
        if len(password) < 6:
            raise AuthError("Password must be at least 6 characters.", status_code=400)

        url = f"{self.settings.supabase_url}/auth/v1/admin/users"
        payload = {
            "email": clean_email,
            "password": password,
            "email_confirm": True,
            "user_metadata": {"display_name": clean_name},
        }
        async with httpx.AsyncClient(timeout=12.0) as client:
            resp = await client.post(url, headers=self._headers(), json=payload)
        if resp.status_code not in (200, 201):
            err = self._parse_error(resp, "Could not create account.")
            low = err.lower()
            if "already" in low or "exists" in low or resp.status_code == 422:
                raise AuthError("An account with this email already exists. Please Sign In.", status_code=409)
            raise AuthError(err, status_code=400)

        return await self.sign_in(email=clean_email, password=password)

    async def sign_in(self, *, email: str, password: str) -> dict[str, Any]:
        if not self.configured:
            raise AuthError("Cloud Auth is not configured on the server.", status_code=503)
        clean_email = email.strip().lower()
        if not clean_email or not password:
            raise AuthError("Email and password are required.", status_code=400)

        url = f"{self.settings.supabase_url}/auth/v1/token"
        async with httpx.AsyncClient(timeout=12.0) as client:
            resp = await client.post(
                url,
                params={"grant_type": "password"},
                headers=self._headers(),
                json={"email": clean_email, "password": password},
            )
        if resp.status_code != 200:
            raise AuthError(self._parse_error(resp, "Invalid email or password."), status_code=401)

        data = resp.json()
        user = self._extract_user(data.get("user") or {})
        access_token = str(data.get("access_token") or "")
        if access_token and user["id"]:
            self._cache_user(access_token, user)
        return {
            "access_token": access_token,
            "refresh_token": str(data.get("refresh_token") or ""),
            "expires_in": int(data.get("expires_in") or 3600),
            "user": user,
        }

    async def refresh_session(self, refresh_token: str) -> dict[str, Any]:
        if not self.configured:
            raise AuthError("Cloud Auth is not configured on the server.", status_code=503)
        clean_rt = refresh_token.strip()
        if not clean_rt:
            raise AuthError("Missing refresh token.", status_code=401)

        url = f"{self.settings.supabase_url}/auth/v1/token"
        async with httpx.AsyncClient(timeout=12.0) as client:
            resp = await client.post(
                url,
                params={"grant_type": "refresh_token"},
                headers=self._headers(),
                json={"refresh_token": clean_rt},
            )
        if resp.status_code != 200:
            raise AuthError(self._parse_error(resp, "Session expired. Please sign in again."), status_code=401)

        data = resp.json()
        user = self._extract_user(data.get("user") or {})
        access_token = str(data.get("access_token") or "")
        if access_token and user["id"]:
            self._cache_user(access_token, user)
        return {
            "access_token": access_token,
            "refresh_token": str(data.get("refresh_token") or clean_rt),
            "expires_in": int(data.get("expires_in") or 3600),
            "user": user,
        }

    def _cache_user(self, access_token: str, user: dict[str, Any]) -> None:
        digest = hashlib.sha256(access_token.encode("utf-8")).hexdigest()
        self._token_cache[digest] = (time.monotonic() + 90.0, user)
        if len(self._token_cache) > 512:
            now = time.monotonic()
            self._token_cache = {k: v for k, v in self._token_cache.items() if v[0] > now}

    async def verify_token(self, access_token: str) -> Optional[dict[str, Any]]:
        clean = access_token.strip()
        if clean.lower().startswith("bearer "):
            clean = clean[7:].strip()
        if not clean or not self.configured:
            return None

        digest = hashlib.sha256(clean.encode("utf-8")).hexdigest()
        cached = self._token_cache.get(digest)
        if cached and cached[0] > time.monotonic():
            return cached[1]

        url = f"{self.settings.supabase_url}/auth/v1/user"
        try:
            async with httpx.AsyncClient(timeout=10.0) as client:
                resp = await client.get(url, headers=self._headers(bearer=clean))
            if resp.status_code != 200:
                return None
            user = self._extract_user(resp.json())
            if not user.get("id"):
                return None
            self._cache_user(clean, user)
            return user
        except Exception as exc:
            log.warning("Supabase token verification failed: %s", exc)
            return None
