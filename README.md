# Progress View

Personal multi-market portfolio tracker, F&O paper trading simulator, live SmartAPI/Crypto/US technical screener & chart studio, and 24/7 FastAPI + Supabase + Firebase FCM cloud alert server.

## Central Server Deployment (Render)

1. Connect this repository in Render via **Blueprint** (`render.yaml`) or **New Web Service**.
2. Configure environment variables:
   - `SUPABASE_URL`
   - `SUPABASE_SERVICE_KEY`
   - `FIREBASE_SERVICE_ACCOUNT_JSON` (full Firebase Admin SDK service-account JSON)
   - Optional: `ANGEL_API_KEY`, `ANGEL_CLIENT_ID`, `ANGEL_PASSWORD`, `ANGEL_TOTP_SECRET`, `FINNHUB_API_KEY`
3. Build command: `pip install -r server/requirements.txt`
4. Start command: `uvicorn server.main:app --host 0.0.0.0 --port $PORT`
5. Health check path: `/health`
