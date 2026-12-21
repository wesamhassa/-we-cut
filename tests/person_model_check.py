"""Execute the pinned model on CPU without a mobile device."""
from pathlib import Path
import numpy as np
from ai_edge_litert.interpreter import Interpreter

model = Path(__file__).resolve().parents[1] / "android/app/src/main/assets/wecut_selfie_segmenter.tflite"
interpreter = Interpreter(model_path=str(model), num_threads=2)
interpreter.allocate_tensors()
inputs = interpreter.get_input_details()
outputs = interpreter.get_output_details()
assert len(inputs) == 1 and len(outputs) == 1
inp, out = inputs[0], outputs[0]
assert tuple(inp["shape"]) == (1, 256, 256, 3)
assert inp["dtype"] == np.float32
assert tuple(out["shape"]) == (1, 256, 256, 1)
assert out["dtype"] == np.float32

for rgb in (np.zeros((1, 256, 256, 3), dtype=np.float32),
            np.random.default_rng(42).uniform(0, 1, (1, 256, 256, 3)).astype(np.float32)):
    interpreter.set_tensor(inp["index"], rgb)
    interpreter.invoke()
    mask = interpreter.get_tensor(out["index"])
    assert mask.shape == (1, 256, 256, 1)
    assert np.isfinite(mask).all()
    assert np.min(mask) >= -1e-5 and np.max(mask) <= 1.00001
print("Verified real MediaPipe selfie model CPU inference, confidence-mask dimensions and range.")
