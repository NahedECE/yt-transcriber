# YouTube Verbatim Transcriber

Full-stack YouTube audio transcription system with multi-pass verbatim verification and multilingual `.docx` / `.pdf` export (supporting LTR, RTL, and complex scripts such as English, Bangla, Arabic, Urdu, Hindi, Chinese, Japanese, and more).

Designed as a **client–server architecture** so the Android APK works from **any Wi-Fi or mobile data network** worldwide.

---

## Project Structure

```text
yt-transcriber/
├── .gitignore
├── README.md
├── backend/                  # Dockerized FastAPI service (Render free tier)
│   ├── Dockerfile
│   ├── render.yaml
│   ├── requirements.txt
│   ├── .env.example
│   ├── config.py
│   ├── models.py
│   ├── audio_extractor.py
│   ├── transcriber.py
│   ├── exporter.py
│   └── main.py
└── mobile/                   # Flutter Android app (Material 3)
    ├── pubspec.yaml
    ├── android/
    └── lib/
        ├── config.dart
        ├── main.dart
        ├── models/
        ├── services/
        └── screens/
```

---

## 1. Deploy Backend to Render (Free Tier)

1. Push the `yt-transcriber/` repository to **GitHub** (public or private).
2. Log in to [Render](https://render.com) and click **New + → Blueprint** (or **New + → Web Service**).
   - If using **Blueprint**, select your repo and point to `backend/render.yaml`.
   - If using **Web Service**, select **Docker** as the runtime, set **Root Directory** to `backend`, and **Dockerfile Path** to `Dockerfile`.
3. Add the required Environment Variables in Render:
   - `GROQ_API_KEY` — Your Groq API key
   - `GEMINI_API_KEY` — Your Google Gemini API key
   - `GEMINI_MODEL` — `gemini-2.5-flash` (default)
4. Click **Deploy**. Once live, copy your HTTPS URL (for example: `https://yt-transcriber-api.onrender.com`).
5. Verify it works by opening `https://<your-render-url>/` in a browser — you should see `{"status":"ok","service":"yt-transcriber-api","version":"1.0.0"}`.

---

## 2. Local Backend Development (Windows PowerShell)

```powershell
cd yt-transcriber\backend
python -m venv .venv
.\.venv\Scripts\Activate.ps1
pip install -r requirements.txt
Copy-Item .env.example .env
# Edit .env and add your GROQ_API_KEY and GEMINI_API_KEY
uvicorn main:app --host 0.0.0.0 --port 8000 --reload
```

> **Note:** Local PDF generation with WeasyPrint on Windows requires GTK/Pango libraries, whereas the Docker image (`backend/Dockerfile`) installs all system dependencies and Noto fonts automatically.

---

## 3. Configure & Build the Android APK (Windows PowerShell)

1. Open `mobile/lib/config.dart` and replace `defaultBackendUrl` with your live Render HTTPS URL (no trailing slash):
   ```dart
   static const String defaultBackendUrl =
       'https://your-service-name.onrender.com';
   ```
2. Build the release APK:
   ```powershell
   cd yt-transcriber\mobile
   flutter pub get
   flutter build apk --release
   ```
3. Your installable APK will be at:
   ```text
   yt-transcriber\mobile\build\app\outputs\flutter-apk\app-release.apk
   ```
4. Send `app-release.apk` to your father's Android phone (via WhatsApp, Telegram, Google Drive, or USB) and tap it to install (allow "Install from unknown sources" if prompted).
