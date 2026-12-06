# Progress View — Cloud Server, Railway, Supabase & Firebase FCM Guide

Complete reference for the **Progress View** cloud backend (`server/`), how **Railway**, **Supabase**, **Firebase (FCM)**, and the **Android App** work together, every configuration setting applied, and how to test or update the system.

---

## 1. Architecture Overview & What Each Service Does

```
┌───────────────────────────┐        HTTPS / WSS         ┌─────────────────────────────────────┐
│   Progress View Android   │ ─────────────────────────► │   Railway Cloud Server (Singapore)  │
│  com.example.stock_tracker│ ◄───────────────────────── │   FastAPI + Uvicorn (Port 8080)     │
└─────────────▲─────────────┘   Live WS Alert Stream     │   • Binance WS (Crypto 24/7)        │
              │                                          │   • Angel One SmartAPI (NSE)        │
              │ High-Priority Push (App Closed)          │   • Yahoo Finance (NSE/US Fallback)   │
              │                                          │   • 30s Alert & Group Scanner       │
┌─────────────┴─────────────┐        FCM HTTP v1         └──────────────────┬──────────────────┘
│   Firebase Cloud Messaging│ ◄─────────────────────────────────────────────┤
│   Project: progress-view  │                                               │ PostgREST Sync
└───────────────────────────┘                                               ▼
                                                         ┌─────────────────────────────────────┐
                                                         │   Supabase Postgres (Cloud State)   │
                                                         │   • user_sync_state (Alerts/Groups) │
                                                         │   • alert_history (Trigger Logs)    │
                                                         └─────────────────────────────────────┘
```

### Why Each Service Exists
1. **Railway (`https://progress-view-production.up.railway.app`)**
   - Hosts the Python **FastAPI** backend (`server/Dockerfile`) 24/7 in **Southeast Asia (Singapore)**.
   - Evaluates Price, RSI, EMA, MTF Combo, and Stock Group alerts every 30 seconds (`ALERT_POLL_SECONDS=30`).
   - Streams live quotes/candles to the app (`/api/v1/quotes`, `/api/v1/candles/{symbol}`) and broadcasts triggered alerts over WebSocket (`/ws/stream`).
2. **Supabase (`https://mrxgmhgvyluowkxdemyc.supabase.co`)**
   - Acts as durable cloud Postgres storage (`storage: "supabase+local"`).
   - Automatically restores your registered device, FCM token, alerts, stock groups, and alert trigger history on Railway container restarts or redeploys (`ServerStorage.load_all_from_supabase()` in `server/storage.py`).
   - *Security note:* Angel One broker credentials (`angel_config`) are intentionally **not** persisted in Supabase Postgres unless added to Railway Variables.
3. **Firebase Cloud Messaging / FCM (`progress-view`)**
   - Sends high-priority Android notifications to channel `progress_plus_stock_alerts_channel` via Google's FCM HTTP v1 API (`server/push_fcm.py`) so alerts arrive immediately even when the Progress View app is closed or swiped away.
4. **No Sticky Foreground Notification in Cloud Mode**
   - When **Central Server** is toggled **ON** in the phone app, `TechnicalAlertService.syncToNative()` automatically stops Android's local `TechnicalAlertMonitorService` foreground scanner so the permanent silent `"SmartAPI Alert Scanner"` notification disappears, while Railway handles 24/7 scanning with zero delay.

---

## 2. Railway Configuration (All Applied Settings)

- **GitHub Repository**: `https://github.com/thechandrax/Progress-View` (Branch: `main`)
- **Service Name**: `Progress-View`
- **Public URL**: `https://progress-view-production.up.railway.app`

### Service Settings (`Settings` Tab on Railway)
| Setting | Applied Value | Why It Must Be Set This Way |
| :--- | :--- | :--- |
| **Root Directory** | `/server` | Repo root contains the Flutter app; `/server` points Railway to `server/Dockerfile` and `server/requirements.txt`. |
| **Builder** | `Dockerfile` (`server/Dockerfile`) | Runs `uvicorn server.main:app --host 0.0.0.0 --port ${PORT:-8000}`. |
| **Healthcheck Path** | `/health` | Lets Railway verify FastAPI startup and workers are healthy before routing traffic. |
| **Deploy Region** | `Southeast Asia (Singapore)` (`1 Replica`) | US East IPs receive `HTTP 451` from `stream.binance.com`; **Singapore** enables `binance_ws_connected: true` and minimizes latency to India/NSE & Supabase. |
| **Public Networking Target Port** | `8080` | Railway injects `PORT=8080` into the container; Public Networking must target `8080` (targeting `8000` causes `HTTP 502 Application failed to respond`). |

### Railway Environment Variables (`Variables` Tab)
Never commit real secret values to GitHub. Store these in **Railway → Service → Variables** (local copies live in git-ignored `server/.env` and `server/firebase-service-account.json`):

| Variable | Value / Format | Purpose |
| :--- | :--- | :--- |
| `SUPABASE_URL` | `https://mrxgmhgvyluowkxdemyc.supabase.co` | Supabase project REST endpoint. |
| `SUPABASE_SERVICE_KEY` | Your Supabase secret key (`sb_secret_...` from `server/.env`) | Authenticates PostgREST sync (`apikey` header) with `service_role` permissions. |
| `FIREBASE_SERVICE_ACCOUNT_JSON` | Single-line minified JSON from `server/firebase-service-account.json` | Used by `server/push_fcm.py` to mint Google OAuth2 tokens for FCM HTTP v1 push. |
| `ALERT_POLL_SECONDS` | `30` | Cloud alert evaluation interval in seconds. |
| `ZERO_FAKE_GUARD_DEFAULT` | `true` | Evaluates closed candles by default for indicator alerts unless overridden per alert. |
| `MARKET_HOURS_ONLY_DEFAULT` | `true` | Respects NSE/US market sessions (Crypto always runs 24/7). |
| `ANGEL_API_KEY` *(Optional)* | Angel One SmartAPI Key | Keeps NSE SmartAPI feed authenticated automatically across container restarts without re-tapping Push Sync. |
| `ANGEL_CLIENT_ID` *(Optional)* | Angel One Client ID | Same as above. |
| `ANGEL_PASSWORD` *(Optional)* | Angel One MPIN / Password | Same as above. |
| `ANGEL_TOTP_SECRET` *(Optional)* | Angel One Base32 TOTP Secret | Same as above. |
| `FINNHUB_API_KEY` *(Optional)* | Finnhub API Token | Optional US quote feed; US stocks automatically fall back to Yahoo Finance if left blank. |

### Deploying Code Updates to Railway
Whenever you push changes to `server/` on GitHub `main`:
1. Open Railway → `Progress-View` → **Settings → Source → Upstream Repo**.
2. Click **Check for updates** → **Update** (if auto-deploy did not trigger automatically).
3. Wait until status turns **Active (`Deployment successful`)** and verify `https://progress-view-production.up.railway.app/health`.

---

## 3. Supabase Configuration & Schema

- **Project**: `Progress View Project`
- **Project URL**: `https://mrxgmhgvyluowkxdemyc.supabase.co`
- **Schema SQL File**: [`server/supabase_schema.sql`](../server/supabase_schema.sql)

### Tables Used
1. **`public.user_sync_state`**
   - Primary Key: `device_id` (generated on phone as `pp_<timestamp>_<rand>`)
   - Stores: `fcm_token`, `bg_monitor_enabled`, `market_hours_only`, `zero_fake_guard_enabled`, `alerts` (`jsonb`), `groups` (`jsonb`), `backup_snapshot` (`jsonb`), `updated_at`.
2. **`public.alert_history`**
   - Primary Key: `id`, Foreign Key: `device_id` → `user_sync_state(device_id)`
   - Stores triggered alert history logs (`alert_id`, `symbol`, `title`, `message`, `timeframe`, `triggered_value`, `triggered_at`, `source`).

Both tables have Row Level Security (RLS) enabled and grant access to `service_role`. Remember that `sb_secret_*` keys authenticate via the `apikey` header (do not force `Authorization: Bearer sb_secret_...`).

---

## 4. Firebase Cloud Messaging (FCM) Configuration

- **Firebase Project ID**: `progress-view`
- **Android Package Name**: `com.example.stock_tracker`
- **Firebase Android App ID**: `1:989041947916:android:8c2b86dfee46d531a48529`
- **Notification Channel ID**: `progress_plus_stock_alerts_channel` (High Importance, sound + vibration enabled in `MainActivity.kt` and `AndroidManifest.xml`)

### Required Files (All Git-Ignored for Security)
1. **Android App (`android/app/google-services.json`)**
   - Required at APK build time by Gradle plugin `com.google.gms.google-services`.
2. **FastAPI Server (`server/firebase-service-account.json` locally / `FIREBASE_SERVICE_ACCOUNT_JSON` on Railway)**
   - Service account JSON (`firebase-adminsdk-fbsvc@progress-view.iam.gserviceaccount.com`) with Firebase Messaging permissions.

### How FCM Registration Works in the App
- `FcmPushService` (`lib/core/sync/fcm_push_service.dart`) initializes Firebase at app startup (`main.dart`), requests Android notification permission, retrieves the FCM registration token via `FirebaseMessaging.instance.getToken()` + `onTokenRefresh`, and uploads it to `POST /api/v1/fcm-token`.
- Notifications arriving while the app is open use WebSocket (`wss://progress-view-production.up.railway.app/ws/stream`) + Android grouping (`progress_view_alerts_group`); notifications arriving while the app is killed/backgrounded are delivered by FCM directly via `push_fcm.py`.

---

## 5. Android App Setup & How to Test Everything

### Zero-Setup Automatic Sync (Built-In)
- **Progress View** ships with **Central Server ON by default** pointing to `https://progress-view-production.up.railway.app` and **Background Alerts & Group Scanner** ON by default.
- On every app launch (`main.dart`), the app automatically connects to Railway, uploads your FCM token, syncs your alerts/groups/SmartAPI session, and hides the sticky local foreground scanner notification — **no manual Settings setup or Push Sync tap required**.
- Synced SmartAPI credentials are also backed up inside RLS-protected Supabase (`public.user_sync_state`) so Railway automatically restores your live SmartAPI WebSocket session even after a server restart or redeploy.

### Optional Verification in Settings
1. Open **Progress View → Settings → Angel One SmartAPI**.
2. Tap **Test** to confirm the status banner shows:
   - `Connected`
   - `Storage: supabase+local`
   - `Binance WS: Live (10)`
   - `SmartAPI: Active` (if Angel One is configured)
   - `FCM Server: Ready`
   - `Phone Token: Active`
3. Use **Push Sync** only if you want to force an immediate manual sync after changing local settings.

### Step 2: 1-Tap Notification Verification (Works 24/7)
- Tap **"Send Test Alert Notification (Verify Push + WS)"** directly below the **Push Sync** button.
- Expected result:
  - Toast message: `Test FCM Push & Live Alert sent! Check notification bar.`
  - Phone notification shade shows TradingView-style notification:
    - Title: `Alert on BTCUSDT`
    - Body: `RSI 1M > 55.0 on BTCUSDT at 45000.0 Up: 0.5%`
- **App-Closed FCM Test**: Swipe **Progress View** completely closed from Recent Apps, then trigger `POST https://progress-view-production.up.railway.app/api/v1/alerts/test-push` (from browser/Postman/PowerShell). Your phone must still receive the push notification within 1–2 seconds.

### Step 3: Live Market Alert Verification (Crypto 24/7 or NSE Mon–Fri 09:15–15:30 IST)
1. In **Alerts → Create Alert**, choose **`BTCUSDT`** (`CRYPTO`, `1m`).
2. Set Condition: **Price → Greater Than** slightly below current BTC price, Frequency: **Only Once** or **Cross & Reset**, **Zero Fake Guard: OFF** (so it fires immediately on live ticks).
3. Save and tap **Push Sync** (also auto-syncs on save).
4. Within 30 seconds, the Railway server triggers the alert and sends the stacked **TradingView-style notification** (`Alert on ...`) to your phone.

---

## 6. Cloud API Endpoints Reference

| Method & Path | Description |
| :--- | :--- |
| `GET /health` | Server health, active WebSocket/feed flags, storage mode, FCM status, `devices_count`, and last alert cycle timestamp. |
| `GET /api/v1/quotes?symbols=...&exchanges=...` | Live merged quotes from Binance WS, Angel One SmartAPI, and Yahoo Finance. |
| `GET /api/v1/candles/{symbol}?tf=m1&exchange=NSE` | Historical + live OHLCV bars (`m1`, `m3`, `m5`, `m15`, `h1`, `d1`). |
| `POST /api/v1/sync` | Uploads `device_id`, `fcm_token`, monitor flags, `alerts`, `groups`, and optional `angel_config`. |
| `GET /api/v1/sync/{device_id}` | Restores synced alerts, groups, and alert trigger history from server/Supabase. |
| `POST /api/v1/fcm-token` | Updates only the device's FCM registration token without overwriting alerts/groups. |
| `GET /api/v1/history/{device_id}` | Returns cloud alert trigger logs. |
| `POST /api/v1/alerts/check-now` | Forces an immediate alert evaluation cycle (`?device_id=...` optional). |
| `POST /api/v1/alerts/test-push` | Sends an immediate WebSocket + Firebase FCM test notification (`?device_id=...` optional). |
| `WS /ws/stream?device_id=...` | Live bidirectional WebSocket stream for instant in-app alerts. |

---

## 7. Troubleshooting Reference

| Symptom | Cause | Fix |
| :--- | :--- | :--- |
| `HTTP 502 Application failed to respond` | Public Networking Target Port mismatch (`8000` vs `8080`). | Set Railway **Settings → Networking → Public Networking** Target Port to **`8080`**. |
| `binance_ws_connected: false` (`HTTP 451` in logs) | Server running in a US region blocked by `stream.binance.com`. | Switch Railway **Settings → Deploy → Region** to **Southeast Asia (Singapore)** or **EU**. |
| `Phone Token: Pending` or `has_fcm_token: false` | Old APK or Play Services token not yet fetched. | Install latest `ProgressView.apk`, ensure `google-services.json` matches `com.example.stock_tracker`, and tap **Test** + **Push Sync**. |
| Alerts not firing in cloud even during open market | `Background Alerts & Group Scanner (App Closed)` is OFF (`bg_monitor_enabled: false`). | Turn **ON** **Background Alerts & Group Scanner** in Settings and tap **Push Sync**. |
| `angel_has_credentials: false` after Railway redeploy | Container restarted and `ANGEL_*` vars are not set in Railway Variables. | Either tap **Push Sync** on the phone after redeploy, or add `ANGEL_API_KEY`, `ANGEL_CLIENT_ID`, `ANGEL_PASSWORD`, `ANGEL_TOTP_SECRET` in Railway **Variables**. |
