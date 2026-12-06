"""Firebase Cloud Messaging (FCM HTTP v1) push sender with local WS queue fallback."""

from __future__ import annotations

import base64
import json
import logging
from pathlib import Path
import time
from typing import Any, Optional

from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import padding
import httpx

from .config import ServerSettings

log = logging.getLogger("progress_plus.fcm")

_FCM_SCOPE = "https://www.googleapis.com/auth/firebase.messaging"
_GOOGLE_TOKEN_URL = "https://oauth2.googleapis.com/token"


def _b64url(data: bytes) -> str:
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode("ascii")


class FcmPushSender:
    """Sends high-priority Android push alerts via Firebase HTTP v1 when configured."""

    def __init__(self, settings: ServerSettings) -> None:
        self.settings = settings
        self._sa: Optional[dict[str, Any]] = self._load_service_account(
            settings.firebase_service_account_json
        )
        self._access_token: Optional[str] = None
        self._token_exp: float = 0.0

    @property
    def configured(self) -> bool:
        return self._sa is not None and bool(self._sa.get("project_id"))

    def _load_service_account(self, raw_or_path: str) -> Optional[dict[str, Any]]:
        val = raw_or_path.strip()
        if not val:
            return None
        try:
            if val.startswith("{"):
                return json.loads(val)
            for candidate in (
                Path(val),
                Path(__file__).resolve().parent.parent / val,
                Path(__file__).resolve().parent / val,
            ):
                if candidate.exists():
                    return json.loads(candidate.read_text(encoding="utf-8"))
        except Exception as exc:
            log.warning("Invalid Firebase service account config: %s", exc)
        return None

    async def _get_access_token(self, client: httpx.AsyncClient) -> Optional[str]:
        if self._access_token and time.time() < self._token_exp - 60:
            return self._access_token
        if not self._sa:
            return None

        now = int(time.time())
        header = _b64url(json.dumps({"alg": "RS256", "typ": "JWT"}).encode("utf-8"))
        claim = _b64url(
            json.dumps(
                {
                    "iss": self._sa["client_email"],
                    "scope": _FCM_SCOPE,
                    "aud": _GOOGLE_TOKEN_URL,
                    "iat": now,
                    "exp": now + 3600,
                }
            ).encode("utf-8")
        )
        signing_input = f"{header}.{claim}".encode("ascii")
        private_key = serialization.load_pem_private_key(
            self._sa["private_key"].encode("utf-8"),
            password=None,
        )
        signature = private_key.sign(signing_input, padding.PKCS1v15(), hashes.SHA256())
        jwt_assertion = f"{header}.{claim}.{_b64url(signature)}"

        resp = await client.post(
            _GOOGLE_TOKEN_URL,
            data={
                "grant_type": "urn:ietf:params:oauth:grant-type:jwt-bearer",
                "assertion": jwt_assertion,
            },
            timeout=10.0,
        )
        if resp.status_code == 200:
            data = resp.json()
            self._access_token = data.get("access_token")
            self._token_exp = now + int(data.get("expires_in", 3500))
            return self._access_token
        log.warning("Google OAuth token exchange failed: %s %s", resp.status_code, resp.text)
        return None

    async def send_alert_push(
        self,
        fcm_token: Optional[str],
        *,
        title: str,
        body: str,
        symbol: str,
        exchange: str,
        timeframe: str,
    ) -> bool:
        ok, _ = await self.send_alert_push_detailed(
            fcm_token,
            title=title,
            body=body,
            symbol=symbol,
            exchange=exchange,
            timeframe=timeframe,
        )
        return ok

    async def send_alert_push_detailed(
        self,
        fcm_token: Optional[str],
        *,
        title: str,
        body: str,
        symbol: str,
        exchange: str,
        timeframe: str,
    ) -> tuple[bool, bool]:
        """Sends FCM HTTP v1 push and returns (sent_ok, token_unregistered)."""
        if not self.configured or not fcm_token:
            return False, False

        project_id = self._sa["project_id"]
        try:
            async with httpx.AsyncClient(timeout=10.0) as client:
                access = await self._get_access_token(client)
                if not access:
                    return False, False
                resp = await client.post(
                    f"https://fcm.googleapis.com/v1/projects/{project_id}/messages:send",
                    headers={
                        "Authorization": f"Bearer {access}",
                        "Content-Type": "application/json",
                    },
                    json={
                        "message": {
                            "token": fcm_token,
                            "notification": {
                                "title": title,
                                "body": body,
                            },
                            "android": {
                                "priority": "HIGH",
                                "ttl": "300s",
                                "direct_boot_ok": True,
                                "notification": {
                                    "channel_id": "progress_plus_stock_alerts_channel",
                                    "sound": "default",
                                    "icon": "ic_stat_pv",
                                    "color": "#16A34A",
                                },
                            },
                            "data": {
                                "open_chart_symbol": symbol,
                                "open_chart_exchange": exchange,
                                "open_chart_timeframe": timeframe,
                            },
                        }
                    },
                )
                if resp.status_code == 200:
                    return True, False
                is_unreg = resp.status_code in (404, 410) or "UNREGISTERED" in resp.text
                log.warning("FCM HTTP %s: %s", resp.status_code, resp.text[:300])
                return False, is_unreg
        except Exception as exc:
            log.warning("FCM push failed: %s", exc)
            return False, False
