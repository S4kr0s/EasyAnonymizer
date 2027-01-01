"""Converts the license plate detector (open-image-models, MIT) from ONNX to Core ML.

uv run --python 3.12 --with onnx --with onnxruntime --with onnx2torch --with 'torch==2.7.0' --with torchvision --with coremltools \
    python scripts/convert-plate-model.py yolo-v9-t-640-license-plates-end2end.onnx Resources/PlateDetector.mlpackage
"""
import sys

import coremltools as ct
import numpy as np
import onnx
import onnxruntime
import torch
from onnx2torch import convert

source, target = sys.argv[1:3]
import os, tempfile
CUT_FILE = os.path.join(tempfile.mkdtemp(), "cut.onnx")
CUT = "/model/model.22/Concat_5_output_0"  # boxes and scores, before the box filter (done in Swift)

onnx.utils.extract_model(source, CUT_FILE, ["images"], [CUT])
model = convert(CUT_FILE).eval()
example = torch.rand(1, 3, 640, 640)
traced = torch.jit.trace(model, example, check_trace=False)
ml = ct.convert(
    traced,
    inputs=[ct.ImageType(name="image", shape=(1, 3, 640, 640), scale=1 / 255.0, color_layout=ct.colorlayout.RGB)],
    outputs=[ct.TensorType(name="boxes")],
    minimum_deployment_target=ct.target.macOS13,
    compute_precision=ct.precision.FLOAT16,
)
ml.short_description = "Finds vehicle license plates. Output: 5 x 8400 (center x, center y, width, height, score) in pixels."
ml.author = "open-image-models by ankandrew, converted for EasyAnonymizer"
ml.license = "MIT"
ml.save(target)

from PIL import Image

pixels = (np.random.default_rng(1).random((640, 640, 3)) * 255).astype(np.uint8)
if len(sys.argv) > 3:
    pixels = np.asarray(Image.open(sys.argv[3]).convert("RGB").resize((640, 640)))
reference = onnxruntime.InferenceSession(CUT_FILE).run(None, {"images": pixels.transpose(2, 0, 1)[None].astype(np.float32) / 255})[0]
mine = ml.predict({"image": Image.fromarray(pixels)})["boxes"]
print("shape", mine.shape, "largest score", reference[0, 4].max(), mine[0, 4].max(), "largest box difference (px)", np.abs(reference[0, :4] - mine[0, :4]).max(), "score", np.abs(reference[0, 4] - mine[0, 4]).max())
