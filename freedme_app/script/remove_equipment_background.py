"""Offline U2Netp segmentation. Only the alpha channel is changed."""
import os
import sys
from PIL import Image, ImageOps
import numpy as np
import onnxruntime as ort

Image.MAX_IMAGE_PIXELS = 25_000_000
ort.disable_telemetry_events()
source, destination = sys.argv[1:3]
if os.path.getsize(source) > 5 * 1024 * 1024:
    raise ValueError("Photo exceeds input limit")
with Image.open(source) as original:
    if original.format not in ("JPEG", "PNG") or getattr(original, "n_frames", 1) != 1:
        raise ValueError("Unsupported image")
    image = ImageOps.exif_transpose(original).convert("RGB")
    image.thumbnail((1600, 1600))
options = ort.SessionOptions()
options.intra_op_num_threads = 1
options.inter_op_num_threads = 1
session = ort.InferenceSession(os.path.join(os.environ.get("U2NET_HOME", "/opt/models"), "u2netp.onnx"), sess_options=options, providers=["CPUExecutionProvider"])
# U2Netp's documented 320px RGB normalization, matching rembg's U2netpSession.
pixels = np.asarray(image.resize((320, 320), Image.Resampling.LANCZOS), dtype=np.float32)
pixels /= max(float(pixels.max()), 1.0)
pixels = (pixels - np.array([0.485, 0.456, 0.406], dtype=np.float32)) / np.array([0.229, 0.224, 0.225], dtype=np.float32)
tensor = pixels.transpose(2, 0, 1)[None, ...]
mask = session.run(None, {session.get_inputs()[0].name: tensor})[0][0, 0]
low, high = float(mask.min()), float(mask.max())
if high - low < 1e-6:
    raise ValueError("No reliable foreground mask")
mask = np.clip((mask - low) / (high - low) * 255, 0, 255).astype(np.uint8)
alpha = Image.fromarray(mask).resize(image.size, Image.Resampling.LANCZOS)
image.putalpha(alpha)
image.save(destination, format="PNG", optimize=True)
if os.path.getsize(destination) > 5 * 1024 * 1024:
    os.unlink(destination)
    raise ValueError("Result exceeds output limit")
