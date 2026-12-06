$ErrorActionPreference = "Stop"
Set-Location (Split-Path -Parent $PSScriptRoot)

if (!(Test-Path "server\.venv\Scripts\python.exe")) {
    Write-Host "Creating Python virtual environment and installing requirements..."
    python -m venv server\.venv
    .\server\.venv\Scripts\pip.exe install -r server\requirements.txt
}

Write-Host "Starting Progress Plus Central Server on http://0.0.0.0:8000 ..."
.\server\.venv\Scripts\python.exe -m uvicorn server.main:app --host 0.0.0.0 --port 8000 --reload
