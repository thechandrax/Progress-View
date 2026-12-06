# Progress Plus Central Server

Centralized Python **FastAPI** server for **Binance Crypto WebSocket**, **US Stocks (Finnhub / Yahoo Cache)**, **Angel One SmartAPI WebSocket v2 + REST**, continuous **Cross & Reset** alert scanning, **Supabase Cloud Sync**, and **Firebase FCM Push Notifications**.

---

## 1. Run Locally on Your PC & Test on Phone (₹0)

1. Double-click or run in PowerShell from the `stock_tracker` folder:
   ```powershell
   .\server\run_server.ps1
   ```
2. Check health in your browser: `http://localhost:8000/health`
3. Find your PC's Wi-Fi IP (`ipconfig`, e.g. `192.168.1.15`).
4. In the **Progress Plus** app:
   - Open **Premium Alert** -> top-right **Settings (tune icon)** (`Angel One SmartAPI`)
   - Under **Central Market & Alert Server**, turn ON **Use Central Server Feed & Cloud Sync**
   - Enter `http://192.168.1.15:8000` (replace with your PC IP) and tap **Test Connection** -> **Push Sync Now**!

*(Optional)* Copy `server/.env.example` to `server/.env` to set your server-side Angel One SmartAPI, Finnhub, Supabase, or Firebase credentials.

---

## 2. Connect Supabase Cloud Sync (Free Tier)

1. Create a free project on **supabase.com**.
2. Open **SQL Editor** and run `server/supabase_schema.sql`.
3. Put `SUPABASE_URL` and `SUPABASE_SERVICE_KEY` (Project Settings -> API) in `server/.env` (or Render Environment Variables).

---

## 3. Connect Firebase Cloud Messaging (FCM Push Notifications)

1. Create a free Firebase project on **console.firebase.google.com**.
2. Project Settings -> **Service accounts** -> **Generate new private key** (`.json`).
3. Put the file path or raw JSON content into `FIREBASE_SERVICE_ACCOUNT_JSON` in `.env` / Render env vars.

---

## 4. Deploy Free to Render.com (When Ready for Cloud Testing)

1. Push `server/` to a private GitHub repo (never commit `.env` or Firebase keys!).
2. On **render.com** -> **New +** -> **Web Service** -> select the repo & `server/render.yaml`.
3. Add a free pinger at **cron-job.org** every `1` or `5` minutes hitting `https://your-service.onrender.com/health` to prevent free-tier sleeping.
