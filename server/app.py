import os
import secrets
import tempfile
from pathlib import Path
from threading import Lock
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
        return {"text": " ".join(s.text.strip() for s in segments).strip()}

@app.post("/transcribe")
async def transcribe(request: Request):
    if not secrets.compare_digest(request.headers.get("authorization", ""), "Bearer " + TOKEN):
        raise HTTPException(401, "Unauthorized")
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
            return await run_in_threadpool(infer, str(path))
        except Exception:
            raise HTTPException(422, "Could not transcribe audio")
