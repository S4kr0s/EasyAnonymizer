"""Converts the face detector YuNet (OpenCV model zoo, MIT) from ONNX to Core ML. It reads the boxes and the eyes out of the network's raw values as well.

Source: https://github.com/opencv/opencv_zoo/tree/main/models/face_detection_yunet (face_detection_yunet_2023mar.onnx)
uv run --python 3.12 --with onnx --with onnxruntime --with onnx2torch --with 'torch==2.7.0' --with torchvision --with coremltools --with pillow \
    python scripts/convert-face-model.py face_detection_yunet_2023mar.onnx FaceDetector.mlpackage [photo]
xcrun coremlcompiler compile FaceDetector.mlpackage Resources/
"""
import sys

import coremltools as ct
import numpy as np
import onnx
import onnxruntime
import torch
from onnx2torch import convert
from PIL import Image

source, target = sys.argv[1:3]
SIZES = (8, 16, 32)
names = [o.name for o in onnx.load(source).graph.output]


class Faces(torch.nn.Module):
    def __init__(self):
        super().__init__(); self.net = convert(source)
        for s in SIZES:
            n = 640 // s; y, x = torch.meshgrid(torch.arange(n), torch.arange(n), indexing="ij"); self.register_buffer(f"grid{s}", torch.stack([x.flatten(), y.flatten()], 1).float()[None])

    def forward(self, image):
        out = dict(zip(names, self.net(image))); all = []
        for s in SIZES:
            g = getattr(self, f"grid{s}"); box, points = out[f"bbox_{s}"], out[f"kps_{s}"]
            score = torch.sqrt(torch.clamp(out[f"cls_{s}"], 0, 1) * torch.clamp(out[f"obj_{s}"], 0, 1))
            all.append(torch.cat([(g + box[..., :2]) * s, torch.exp(box[..., 2:]) * s, score] + [(g + points[..., 2 * k:2 * k + 2]) * s for k in range(5)], 2))
        return torch.cat(all, 1).transpose(1, 2)


model = Faces().eval()
with torch.no_grad(): traced = torch.jit.trace(model, torch.rand(1, 3, 640, 640) * 255, check_trace=False)
ml = ct.convert(traced, inputs=[ct.ImageType(name="image", shape=(1, 3, 640, 640), color_layout=ct.colorlayout.BGR)], outputs=[ct.TensorType(name="faces")], minimum_deployment_target=ct.target.macOS13, compute_precision=ct.precision.FLOAT16)
ml.short_description = "Finds faces. Output: 15 x 8400 (center x, center y, width, height, score, then right eye, left eye, nose, mouth corners) in pixels."
ml.author = "YuNet by Shiqi Yu and others, converted for EasyAnonymizer"
ml.license = "MIT"
ml.save(target)

pixels = (np.random.default_rng(1).random((640, 640, 3)) * 255).astype(np.uint8) if len(sys.argv) < 4 else np.asarray(Image.open(sys.argv[3]).convert("RGB").resize((640, 640)))
raw = dict(zip(names, onnxruntime.InferenceSession(source).run(names, {"input": pixels[..., ::-1].transpose(2, 0, 1)[None].astype(np.float32)})))
score = np.concatenate([np.sqrt(np.clip(raw[f"cls_{s}"], 0, 1) * np.clip(raw[f"obj_{s}"], 0, 1)) for s in SIZES], 1)[0, :, 0]
mine = ml.predict({"image": Image.fromarray(pixels)})["faces"]
print("shape", mine.shape, "faces surer than 0.8:", (score > .8).sum(), (mine[0, 4] > .8).sum(), "largest difference of a score", np.abs(score - mine[0, 4]).max())
