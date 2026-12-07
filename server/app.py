import os
import json
import urllib.request
import secrets
import tempfile
from pathlib import Path
from threading import Lock
from asyncio import Semaphore
from fastapi import FastAPI, HTTPException, Request
from starlette.concurrency import run_in_threadpool
from faster_whisper import WhisperModel

app = FastAPI()
MAX_BYTES = 100 * 1024 * 1024
TOKEN = os.environ.get("WECUT_TOKEN", "")
if len(TOKEN) < 32:
    raise RuntimeError("Set WECUT_TOKEN to a strong random token of at least 32 characters")
model = None
lock = Lock()
capacity = Semaphore(1)

@app.get("/health")
def health():
    return {"status": "ok", "model_loaded": model is not None}

def infer(path):
    global model
    with lock:
        if model is None:
            device = os.getenv("WECUT_DEVICE", "cpu")
            model = WhisperModel(os.getenv("WECUT_MODEL", "small"), device=device,
                                 compute_type=os.getenv("WECUT_COMPUTE", "int8"))
        segments, _ = model.transcribe(path, language="ar", task="transcribe", vad_filter=True, beam_size=3)
        items = [{"start": s.start, "end": s.end, "text": s.text.strip()} for s in segments if s.text.strip()]
        return {"text": " ".join(s["text"] for s in items), "segments": items, "language": "ar"}

def infer_openai(path, extension):
    key = os.getenv("OPENAI_API_KEY", "")
    if not key:
        raise HTTPException(503, "OpenAI transcription is not configured")
    if extension not in {"mp3", "wav", "m4a", "ogg", "flac", "mp4", "webm"}:
        raise HTTPException(415, "Unsupported OpenAI audio format")
    if Path(path).stat().st_size > 25_000_000:
        raise HTTPException(413, "OpenAI audio exceeds 25 MB")
    boundary = secrets.token_hex(24)
    fields = {"model": "gpt-transcribe", "languages[]": "ar"}
    body = bytearray()
    for name, value in fields.items():
        body.extend(f'--{boundary}\r\nContent-Disposition: form-data; name="{name}"\r\n\r\n{value}\r\n'.encode())
    body.extend(f'--{boundary}\r\nContent-Disposition: form-data; name="file"; filename="audio.{extension}"\r\nContent-Type: application/octet-stream\r\n\r\n'.encode())
    body.extend(Path(path).read_bytes())
    body.extend(f'\r\n--{boundary}--\r\n'.encode())
    req = urllib.request.Request("https://api.openai.com/v1/audio/transcriptions",
        data=bytes(body), headers={"Authorization": "Bearer " + key,
        "Content-Type": "multipart/form-data; boundary=" + boundary}, method="POST")
    with urllib.request.urlopen(req, timeout=180) as response:
        raw = response.read(2 * 1024 * 1024 + 1)
    if len(raw) > 2 * 1024 * 1024:
        raise ValueError("Response too large")
    result = json.loads(raw)
    text = result.get("text")
    if not isinstance(text, str) or not text.strip():
        raise ValueError("Empty transcription")
    return {"text": text.strip(), "segments": [], "language": "ar"}

@app.post("/transcribe")
async def transcribe(request: Request):
    if not secrets.compare_digest(request.headers.get("authorization", ""), "Bearer " + TOKEN):
        raise HTTPException(401, "Unauthorized")
    if capacity.locked():
        raise HTTPException(429, "Server busy; retry later", headers={"Retry-After": "30"})
    async with capacity:
        return await process_audio(request)

async def process_audio(request):
    declared = request.headers.get("content-length")
    if declared is not None:
        try:
            length = int(declared)
        except ValueError:
            raise HTTPException(400, "Invalid content length")
        if length <= 0:
            raise HTTPException(400, "Empty audio")
        if length > MAX_BYTES:
            raise HTTPException(413, "Audio too large")
    with tempfile.TemporaryDirectory() as directory:
        path = Path(directory) / "audio"
        size = 0
        with path.open("wb") as output:
            async for chunk in request.stream():
                size += len(chunk)
                if size > MAX_BYTES:
                    raise HTTPException(413, "Audio too large")
                output.write(chunk)
        if not size:
            raise HTTPException(400, "Empty audio")
        try:
            if request.headers.get('x-transcription-provider') == 'openai':
                return await run_in_threadpool(infer_openai, str(path), request.headers.get('x-audio-extension', ''))
            return await run_in_threadpool(infer, str(path))
        except HTTPException:
            raise
        except Exception:
            raise HTTPException(422, "Could not transcribe audio")
