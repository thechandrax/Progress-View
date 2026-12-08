"""Persistent storage with instant local JSON store + optional Supabase PostgREST sync."""

from __future__ import annotations

import asyncio
from datetime import datetime, timezone
import json
import logging
from pathlib import Path
from typing import Any, Optional

import httpx

from .config import BASE_DIR, ServerSettings

log = logging.getLogger("progress_plus.storage")

DEFAULT_STORE_PATH = BASE_DIR / "data" / "state.json"
MAX_SESSIONS_PER_ACCOUNT = 2


class ServerStorage:
    """Stores devices, stock groups, alerts, trigger logs, and backup snapshots."""

    def __init__(self, settings: ServerSettings, store_path: Path = DEFAULT_STORE_PATH) -> None:
        self.settings = settings
        self.store_path = store_path
        self.store_path.parent.mkdir(parents=True, exist_ok=True)
        self._lock = asyncio.Lock()
        self._state: dict[str, Any] = {"devices": {}, "history": {}}
        self._load_local()

    def _load_local(self) -> None:
        if self.store_path.exists():
            try:
                raw = json.loads(self.store_path.read_text(encoding="utf-8"))
                if isinstance(raw, dict):
                    self._state = {
                        "devices": dict(raw.get("devices") or {}),
                        "history": dict(raw.get("history") or {}),
                    }
            except Exception as exc:
                log.warning("Failed to load local store: %s", exc)

    def _save_local(self) -> None:
        self.store_path.write_text(
            json.dumps(self._state, indent=2, ensure_ascii=False),
            encoding="utf-8",
        )

    def _supabase_headers(self) -> dict[str, str]:
        key = self.settings.supabase_service_key
        headers = {
            "apikey": key,
            "Content-Type": "application/json",
            "Prefer": "resolution=merge-duplicates,return=minimal",
        }
        # Legacy JWT service_role keys use Bearer header; sb_secret_* keys authenticate via apikey header
        if key.startswith("eyJ"):
            headers["Authorization"] = f"Bearer {key}"
        return headers

    @staticmethod
    def _unpack_supabase_device(row: dict[str, Any]) -> dict[str, Any]:
        merged = dict(row)
        snap = merged.get("backup_snapshot")
        if isinstance(snap, dict):
            clean_snap = dict(snap)
            if isinstance(clean_snap.get("_angel_config"), dict):
                merged["angel_config"] = clean_snap.pop("_angel_config")
            if isinstance(clean_snap.get("_alert_format"), dict):
                merged["alert_format"] = clean_snap.pop("_alert_format")
            if isinstance(clean_snap.get("_fcm_tokens"), list):
                merged["fcm_tokens"] = [str(t).strip() for t in clean_snap.pop("_fcm_tokens") if str(t).strip()]
            if isinstance(clean_snap.get("_active_sessions"), list):
                merged["active_sessions"] = [
                    dict(s) for s in clean_snap.pop("_active_sessions")
                    if isinstance(s, dict) and str(s.get("install_id") or "").strip()
                ][:MAX_SESSIONS_PER_ACCOUNT]
            if clean_snap.get("_history_cleared_at"):
                merged["history_cleared_at"] = clean_snap.pop("_history_cleared_at")
            merged["backup_snapshot"] = clean_snap or None
        toks = list(merged.get("fcm_tokens") or [])
        prim = str(merged.get("fcm_token") or "").strip()
        if prim and prim not in toks:
            toks.insert(0, prim)
        merged["fcm_tokens"] = toks[:10]
        merged["active_sessions"] = list(merged.get("active_sessions") or [])[:MAX_SESSIONS_PER_ACCOUNT]
        return merged

    async def load_all_from_supabase(self) -> int:
        """Restores persisted devices and alert history from Supabase after cold start."""
        if not self.settings.has_supabase:
            return 0
        loaded_count = 0
        try:
            async with httpx.AsyncClient(timeout=10.0) as client:
                dev_resp = await client.get(
                    f"{self.settings.supabase_url}/rest/v1/user_sync_state",
                    headers=self._supabase_headers(),
                    params={"select": "*", "order": "updated_at.desc", "limit": "500"},
                )
                if dev_resp.status_code == 200:
                    rows = dev_resp.json()
                    if isinstance(rows, list):
                        async with self._lock:
                            for row in rows:
                                dev_id = str(row.get("device_id") or "").strip()
                                if not dev_id:
                                    continue
                                existing = self._state["devices"].get(dev_id)
                                merged = self._unpack_supabase_device(row)
                                if isinstance(existing, dict):
                                    if existing.get("angel_config") and not merged.get("angel_config"):
                                        merged["angel_config"] = existing.get("angel_config")
                                    if existing.get("alert_format") and not merged.get("alert_format"):
                                        merged["alert_format"] = existing.get("alert_format")
                                    ex_toks = list(existing.get("fcm_tokens") or [])
                                    for t in ex_toks:
                                        if t not in merged["fcm_tokens"]:
                                            merged["fcm_tokens"].append(t)
                                    merged["fcm_tokens"] = merged["fcm_tokens"][:10]
                                    if existing.get("fcm_token") and not merged.get("fcm_token"):
                                        merged["fcm_token"] = existing.get("fcm_token")
                                    if existing.get("active_sessions") and not merged.get("active_sessions"):
                                        merged["active_sessions"] = list(existing.get("active_sessions") or [])[:MAX_SESSIONS_PER_ACCOUNT]
                                self._state["devices"][dev_id] = merged
                                loaded_count += 1

                hist_resp = await client.get(
                    f"{self.settings.supabase_url}/rest/v1/alert_history",
                    headers=self._supabase_headers(),
                    params={"select": "*", "order": "triggered_at.desc", "limit": "500"},
                )
                if hist_resp.status_code == 200:
                    hist_rows = hist_resp.json()
                    if isinstance(hist_rows, list):
                        async with self._lock:
                            by_dev: dict[str, list[dict[str, Any]]] = {}
                            for hr in hist_rows:
                                d = str(hr.get("device_id") or "").strip()
                                if not d:
                                    continue
                                by_dev.setdefault(d, []).append(hr)
                            for d, items in by_dev.items():
                                existing_h = list(self._state["history"].get(d) or [])
                                seen = {str(x.get("id")) for x in existing_h}
                                merged_h = existing_h + [x for x in items if str(x.get("id")) not in seen]
                                self._state["history"][d] = merged_h[:200]

                async with self._lock:
                    self._save_local()
        except Exception as exc:
            log.warning("Supabase bulk load failed: %s", exc)
        return loaded_count

    async def upsert_device_sync(self, payload: dict[str, Any]) -> dict[str, Any]:
        device_id = str(payload["device_id"]).strip()
        now_iso = datetime.now(timezone.utc).isoformat()
        new_tok = str(payload.get("fcm_token") or "").strip() or None
        record = {
            "device_id": device_id,
            "fcm_token": new_tok,
            "fcm_tokens": [new_tok] if new_tok else [],
            "bg_monitor_enabled": bool(payload.get("bg_monitor_enabled", True)),
            "market_hours_only": bool(payload.get("market_hours_only", True)),
            "zero_fake_guard_enabled": bool(payload.get("zero_fake_guard_enabled", True)),
            "angel_config": payload.get("angel_config"),
            "alert_format": payload.get("alert_format"),
            "alerts": list(payload.get("alerts") or []),
            "groups": list(payload.get("groups") or []),
            "backup_snapshot": payload.get("backup_snapshot"),
            "updated_at": now_iso,
        }

        async with self._lock:
            existing = self._state["devices"].get(device_id)
            if record["backup_snapshot"] is None and isinstance(existing, dict):
                record["backup_snapshot"] = existing.get("backup_snapshot")
            if record["alert_format"] is None and isinstance(existing, dict):
                record["alert_format"] = existing.get("alert_format")
            if isinstance(existing, dict):
                merged_toks = list(record["fcm_tokens"])
                for t in list(existing.get("fcm_tokens") or []):
                    ts = str(t).strip()
                    if ts and ts not in merged_toks:
                        merged_toks.append(ts)
                old_prim = str(existing.get("fcm_token") or "").strip()
                if old_prim and old_prim not in merged_toks:
                    merged_toks.append(old_prim)
                record["fcm_tokens"] = merged_toks[:10]
                if not record["fcm_token"] and merged_toks:
                    record["fcm_token"] = merged_toks[0]
                record["active_sessions"] = list(existing.get("active_sessions") or [])[:MAX_SESSIONS_PER_ACCOUNT]
                if existing.get("history_cleared_at"):
                    record["history_cleared_at"] = existing.get("history_cleared_at")
            else:
                record["active_sessions"] = []
            inst_id = str(payload.get("install_id") or "").strip()
            if inst_id:
                self._upsert_session_entry(record, inst_id=inst_id, fcm_token=new_tok or "")
            self._state["devices"][device_id] = record
            self._save_local()

        if self.settings.has_supabase:
            await self._push_device_to_supabase(record)
        return record

    async def update_fcm_token(
        self,
        device_id: str,
        fcm_token: str,
        install_id: str = "",
        device_label: str = "",
    ) -> dict[str, Any]:
        clean_id = device_id.strip()
        clean_tok = fcm_token.strip()
        clean_inst = install_id.strip()
        now_iso = datetime.now(timezone.utc).isoformat()
        async with self._lock:
            dev = self._state["devices"].get(clean_id)
            if isinstance(dev, dict):
                toks = [t for t in list(dev.get("fcm_tokens") or []) if t and t != clean_tok]
                if clean_tok:
                    toks.insert(0, clean_tok)
                record = {**dev, "fcm_token": clean_tok, "fcm_tokens": toks[:10], "updated_at": now_iso}
            else:
                record = {
                    **self._default_device_record(clean_id, now_iso),
                    "fcm_token": clean_tok,
                    "fcm_tokens": [clean_tok] if clean_tok else [],
                }
            if clean_inst:
                self._upsert_session_entry(record, inst_id=clean_inst, label=device_label, fcm_token=clean_tok)
            self._state["devices"][clean_id] = record
            self._save_local()

        if self.settings.has_supabase:
            await self._push_device_to_supabase(record)
        return record

    async def clear_fcm_token(self, device_id: str, dead_token: Optional[str] = None) -> None:
        clean_id = device_id.strip()
        async with self._lock:
            dev = self._state["devices"].get(clean_id)
            if not isinstance(dev, dict):
                return
            toks = list(dev.get("fcm_tokens") or [])
            prim = str(dev.get("fcm_token") or "").strip()
            if prim and prim not in toks:
                toks.insert(0, prim)
            if dead_token:
                dead = dead_token.strip()
                if dead not in toks and prim != dead:
                    return
                toks = [t for t in toks if t != dead]
                dev["fcm_tokens"] = toks
                dev["fcm_token"] = toks[0] if toks else None
            else:
                if not prim and not toks:
                    return
                dev["fcm_token"] = None
                dev["fcm_tokens"] = []
            dev["updated_at"] = datetime.now(timezone.utc).isoformat()
            self._save_local()
            snapshot = dict(dev)
        if self.settings.has_supabase:
            await self._push_device_to_supabase(snapshot)

    async def get_device(self, device_id: str) -> Optional[dict[str, Any]]:
        async with self._lock:
            local = self._state["devices"].get(device_id)
        if local is not None:
            return local
        if self.settings.has_supabase:
            remote = await self._pull_device_from_supabase(device_id)
            if remote is not None:
                async with self._lock:
                    self._state["devices"][device_id] = remote
                    self._save_local()
                return remote
        return None

    async def list_devices(self) -> list[dict[str, Any]]:
        async with self._lock:
            return list(self._state["devices"].values())

    async def save_device_alerts(self, device_id: str, alerts: list[dict[str, Any]]) -> None:
        async with self._lock:
            dev = self._state["devices"].get(device_id)
            if dev is None:
                return
            dev["alerts"] = alerts
            dev["updated_at"] = datetime.now(timezone.utc).isoformat()
            self._save_local()
            snapshot = dict(dev)
        if self.settings.has_supabase:
            await self._push_device_to_supabase(snapshot)

    @staticmethod
    def _default_device_record(device_id: str, now_iso: str) -> dict[str, Any]:
        return {
            "device_id": device_id,
            "fcm_token": None,
            "fcm_tokens": [],
            "active_sessions": [],
            "bg_monitor_enabled": True,
            "market_hours_only": True,
            "zero_fake_guard_enabled": True,
            "angel_config": None,
            "alerts": [],
            "groups": [],
            "backup_snapshot": None,
            "updated_at": now_iso,
        }

    @staticmethod
    def _upsert_session_entry(
        record: dict[str, Any],
        inst_id: str,
        label: str = "",
        fcm_token: str = "",
    ) -> list[dict[str, Any]]:
        clean_inst = inst_id.strip()
        if not clean_inst:
            return list(record.get("active_sessions") or [])
        now_iso = datetime.now(timezone.utc).isoformat()
        sessions = [
            dict(s) for s in list(record.get("active_sessions") or [])
            if isinstance(s, dict) and str(s.get("install_id") or "").strip()
        ]
        found = False
        for s in sessions:
            if s["install_id"] == clean_inst:
                s["last_seen_at"] = now_iso
                if label.strip():
                    s["label"] = label.strip()[:48]
                if fcm_token.strip():
                    s["fcm_token"] = fcm_token.strip()
                found = True
                break
        if not found:
            sessions.append({
                "install_id": clean_inst,
                "label": (label.strip() or f"Phone {len(sessions) + 1}")[:48],
                "fcm_token": fcm_token.strip(),
                "last_seen_at": now_iso,
            })
        record["active_sessions"] = sessions[:MAX_SESSIONS_PER_ACCOUNT]
        return list(record["active_sessions"])

    async def get_user_sessions(self, device_id: str) -> list[dict[str, Any]]:
        dev = await self.get_device(device_id)
        if not isinstance(dev, dict):
            return []
        return [
            dict(s) for s in list(dev.get("active_sessions") or [])
            if isinstance(s, dict) and str(s.get("install_id") or "").strip()
        ][:MAX_SESSIONS_PER_ACCOUNT]

    async def register_user_session(
        self,
        device_id: str,
        install_id: str,
        *,
        label: str = "",
        fcm_token: str = "",
        create_if_missing: bool = True,
    ) -> tuple[bool, list[dict[str, Any]]]:
        clean_id = device_id.strip()
        clean_inst = install_id.strip()
        if not clean_inst or not clean_id.startswith("user_"):
            return True, await self.get_user_sessions(clean_id)

        # Ensure Supabase state is hydrated first on cold start before checking the 2-device cap
        if clean_id not in self._state["devices"] and self.settings.has_supabase:
            pulled = await self._pull_device_from_supabase(clean_id)
            if pulled is not None:
                async with self._lock:
                    self._state["devices"].setdefault(clean_id, pulled)

        now_iso = datetime.now(timezone.utc).isoformat()
        snapshot: Optional[dict[str, Any]] = None
        allowed = True
        async with self._lock:
            dev = self._state["devices"].get(clean_id)
            if not isinstance(dev, dict):
                if not create_if_missing:
                    return False, []
                dev = self._default_device_record(clean_id, now_iso)
            else:
                dev = dict(dev)
            sessions = [
                dict(s) for s in list(dev.get("active_sessions") or [])
                if isinstance(s, dict) and str(s.get("install_id") or "").strip()
            ]
            is_known = any(s["install_id"] == clean_inst for s in sessions)
            if not is_known and len(sessions) >= MAX_SESSIONS_PER_ACCOUNT:
                return False, sessions[:MAX_SESSIONS_PER_ACCOUNT]
            self._upsert_session_entry(dev, inst_id=clean_inst, label=label, fcm_token=fcm_token)
            dev["updated_at"] = dev.get("updated_at") or now_iso
            self._state["devices"][clean_id] = dev
            self._save_local()
            snapshot = dict(dev)
            out_sessions = list(dev.get("active_sessions") or [])

        if allowed and snapshot is not None and self.settings.has_supabase:
            await self._push_device_to_supabase(snapshot)
        return True, out_sessions

    async def check_user_session(
        self,
        device_id: str,
        install_id: Optional[str],
        *,
        label: str = "",
        fcm_token: str = "",
    ) -> tuple[bool, list[dict[str, Any]]]:
        clean_inst = (install_id or "").strip()
        if not clean_inst or not device_id.strip().startswith("user_"):
            return True, await self.get_user_sessions(device_id.strip())
        return await self.register_user_session(
            device_id.strip(),
            clean_inst,
            label=label,
            fcm_token=fcm_token,
            create_if_missing=True,
        )

    async def remove_user_session(
        self,
        device_id: str,
        install_id: str = "",
        fcm_token: str = "",
    ) -> list[dict[str, Any]]:
        clean_id = device_id.strip()
        clean_inst = install_id.strip()
        clean_tok = fcm_token.strip()
        if clean_id not in self._state["devices"] and self.settings.has_supabase:
            pulled = await self._pull_device_from_supabase(clean_id)
            if pulled is not None:
                async with self._lock:
                    self._state["devices"].setdefault(clean_id, pulled)

        snapshot: Optional[dict[str, Any]] = None
        async with self._lock:
            dev = self._state["devices"].get(clean_id)
            if not isinstance(dev, dict):
                return []
            sessions = list(dev.get("active_sessions") or [])
            removed_tokens: list[str] = []
            kept_sessions: list[dict[str, Any]] = []
            for s in sessions:
                if not isinstance(s, dict):
                    continue
                sid = str(s.get("install_id") or "").strip()
                stok = str(s.get("fcm_token") or "").strip()
                match_inst = bool(clean_inst and sid == clean_inst)
                match_tok = bool(not clean_inst and clean_tok and stok == clean_tok)
                if match_inst or match_tok:
                    if stok:
                        removed_tokens.append(stok)
                    continue
                kept_sessions.append(dict(s))
            dev["active_sessions"] = kept_sessions

            if clean_tok:
                removed_tokens.append(clean_tok)
            if removed_tokens:
                dead_set = set(removed_tokens)
                toks = [t for t in list(dev.get("fcm_tokens") or []) if t not in dead_set]
                prim = str(dev.get("fcm_token") or "").strip()
                if prim in dead_set:
                    dev["fcm_token"] = toks[0] if toks else None
                dev["fcm_tokens"] = toks
            self._state["devices"][clean_id] = dev
            self._save_local()
            snapshot = dict(dev)
            out = list(kept_sessions)

        if snapshot is not None and self.settings.has_supabase:
            await self._push_device_to_supabase(snapshot)
        return out

    async def append_history(self, device_id: str, new_logs: list[dict[str, Any]]) -> None:
        if not new_logs:
            return
        async with self._lock:
            hist = self._state["history"].setdefault(device_id, [])
            existing_ids = {h.get("id") for h in hist}
            fresh = [lg for lg in new_logs if lg.get("id") not in existing_ids]
            if not fresh:
                return
            self._state["history"][device_id] = (fresh + hist)[:200]
            self._save_local()

        if self.settings.has_supabase:
            await self._push_history_to_supabase(device_id, new_logs)

    async def get_history(self, device_id: str, limit: int = 100) -> list[dict[str, Any]]:
        async with self._lock:
            return list((self._state["history"].get(device_id) or [])[:limit])

    async def clear_history(self, device_id: str) -> str:
        now_iso = datetime.now(timezone.utc).isoformat()
        snapshot: Optional[dict[str, Any]] = None
        async with self._lock:
            self._state["history"][device_id] = []
            dev = self._state["devices"].get(device_id)
            if isinstance(dev, dict):
                dev["history_cleared_at"] = now_iso
                dev["updated_at"] = now_iso
                snapshot = dict(dev)
            self._save_local()
        if self.settings.has_supabase and snapshot is not None:
            await self._push_device_to_supabase(snapshot)
        if self.settings.has_supabase:
            url = f"{self.settings.supabase_url}/rest/v1/alert_history"
            try:
                async with httpx.AsyncClient(timeout=8.0) as client:
                    await client.delete(
                        url,
                        headers=self._supabase_headers(),
                        params={"device_id": f"eq.{device_id}"},
                    )
            except Exception as exc:
                log.warning("Supabase history clear failed: %s", exc)
        return now_iso

    async def _push_device_to_supabase(self, record: dict[str, Any]) -> None:
        url = f"{self.settings.supabase_url}/rest/v1/user_sync_state"
        snap_payload = dict(record.get("backup_snapshot") or {}) if isinstance(record.get("backup_snapshot"), dict) else None
        angel_cfg = record.get("angel_config")
        if (
            isinstance(angel_cfg, dict)
            and angel_cfg.get("isEnabled")
            and all(str(angel_cfg.get(k) or "").strip() for k in ("apiKey", "clientId", "password", "totpSecret"))
        ):
            snap_payload = {**(snap_payload or {}), "_angel_config": angel_cfg}
        alert_fmt = record.get("alert_format")
        if isinstance(alert_fmt, dict) and alert_fmt:
            snap_payload = {**(snap_payload or {}), "_alert_format": alert_fmt}
        fcm_toks = list(record.get("fcm_tokens") or [])
        if fcm_toks:
            snap_payload = {**(snap_payload or {}), "_fcm_tokens": fcm_toks}
        active_sessions = list(record.get("active_sessions") or [])
        if active_sessions:
            snap_payload = {**(snap_payload or {}), "_active_sessions": active_sessions[:MAX_SESSIONS_PER_ACCOUNT]}
        if record.get("history_cleared_at"):
            snap_payload = {**(snap_payload or {}), "_history_cleared_at": record.get("history_cleared_at")}

        body = {
            "device_id": record["device_id"],
            "fcm_token": record.get("fcm_token"),
            "bg_monitor_enabled": record.get("bg_monitor_enabled", True),
            "market_hours_only": record.get("market_hours_only", True),
            "zero_fake_guard_enabled": record.get("zero_fake_guard_enabled", True),
            "alerts": record.get("alerts") or [],
            "groups": record.get("groups") or [],
            "backup_snapshot": snap_payload,
            "updated_at": record.get("updated_at"),
        }
        try:
            async with httpx.AsyncClient(timeout=8.0) as client:
                await client.post(url, headers=self._supabase_headers(), json=body)
        except Exception as exc:
            log.warning("Supabase upsert failed: %s", exc)

    async def _pull_device_from_supabase(self, device_id: str) -> Optional[dict[str, Any]]:
        url = f"{self.settings.supabase_url}/rest/v1/user_sync_state"
        try:
            async with httpx.AsyncClient(timeout=8.0) as client:
                resp = await client.get(
                    url,
                    headers=self._supabase_headers(),
                    params={"device_id": f"eq.{device_id}", "select": "*"},
                )
                if resp.status_code == 200:
                    rows = resp.json()
                    if isinstance(rows, list) and rows:
                        return self._unpack_supabase_device(rows[0])
        except Exception as exc:
            log.warning("Supabase fetch failed: %s", exc)
        return None

    async def _push_history_to_supabase(self, device_id: str, logs: list[dict[str, Any]]) -> None:
        url = f"{self.settings.supabase_url}/rest/v1/alert_history"
        rows = [
            {
                "id": str(lg.get("id")),
                "device_id": device_id,
                "alert_id": lg.get("alert_id"),
                "symbol": lg.get("symbol"),
                "title": lg.get("title"),
                "message": lg.get("message"),
                "timeframe": lg.get("timeframe"),
                "triggered_value": lg.get("triggered_value"),
                "triggered_at": lg.get("triggered_at"),
                "source": lg.get("source", "Central Server"),
            }
            for lg in logs
        ]
        try:
            async with httpx.AsyncClient(timeout=8.0) as client:
                await client.post(url, headers=self._supabase_headers(), json=rows)
        except Exception as exc:
            log.warning("Supabase history push failed: %s", exc)
