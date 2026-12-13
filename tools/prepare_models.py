"""Download the open embedding models from Hugging Face and turn them into
small, single-output ONNX graphs the app can run with ONNX Runtime.

Every output model takes `pixel_values` [N,3,H,W] float32 (RGB, normalised with
the mean/std in manifest.json) and returns `embedding` [N,D] float32
(not L2-normalised; the app normalises).

    python tools/prepare_models.py            # writes assets/models/
"""
import json
import pathlib
import urllib.request

import onnx
from onnx import helper, TensorProto
from onnxruntime.quantization import quantize_dynamic, QuantType

ROOT = pathlib.Path(__file__).resolve().parent.parent
CACHE = ROOT / "models"            # raw downloads (git-ignored)
OUT = ROOT / "app" / "assets" / "models"

IMAGENET = {"mean": [0.485, 0.456, 0.406], "std": [0.229, 0.224, 0.225]}

SOURCES = {
    # timm MobileNetV4-conv-small, ImageNet-1k, Apache-2.0, 3.8M params
    "mobilenetv4_small": "https://huggingface.co/onnx-community/mobilenetv4_conv_small.e2400_r224_in1k/resolve/main/onnx/model.onnx",
    # Meta DINOv2 ViT-S/14, self-supervised, Apache-2.0, 22M params
    "dinov2_small": "https://huggingface.co/onnx-community/dinov2-small/resolve/main/onnx/model.onnx",
    # Meta DINOv2 ViT-B/14, Apache-2.0, 86M params (desktop "accurate" tier)
    "dinov2_base": "https://huggingface.co/onnx-community/dinov2-base/resolve/main/onnx/model.onnx",
}


def fetch(name: str) -> pathlib.Path:
    CACHE.mkdir(exist_ok=True)
    path = CACHE / f"{name}.onnx"
    if not path.exists():
        print(f"downloading {name} ...")
        urllib.request.urlretrieve(SOURCES[name], path)
    return path


def mobilenet_embedding(src: pathlib.Path, dst: pathlib.Path) -> int:
    """Drop conv_head + classifier; expose the global-average-pooled features."""
    m = onnx.load(src)
    g = m.graph
    pool = next(n for n in g.node if n.op_type == "GlobalAveragePool")
    flat = helper.make_node("Flatten", [pool.output[0]], ["embedding"], name="embedding_flatten", axis=1)
    g.node.append(flat)
    del g.output[:]
    g.output.append(helper.make_tensor_value_info("embedding", TensorProto.FLOAT, ["batch_size", None]))
    m = onnx.utils.Extractor(m).extract_model(["pixel_values"], ["embedding"])
    onnx.save(m, dst)
    return 960


def dino_embedding(src: pathlib.Path, dst: pathlib.Path) -> int:
    """Return the CLS token of last_hidden_state (already layer-normed)."""
    m = onnx.load(src)
    g = m.graph
    hidden = g.output[0].name
    g.initializer.append(helper.make_tensor("cls_index", TensorProto.INT64, [], [0]))
    g.node.append(helper.make_node("Gather", [hidden, "cls_index"], ["embedding"], name="cls_gather", axis=1))
    dim = g.output[0].type.tensor_type.shape.dim[2].dim_value
    del g.output[:]
    g.output.append(helper.make_tensor_value_info("embedding", TensorProto.FLOAT, ["batch_size", dim]))
    onnx.save(m, dst)
    return dim


def quantize_matmuls(src: pathlib.Path, dst: pathlib.Path) -> None:
    # Only MatMul: the ConvInteger op that full dynamic quantisation emits for the
    # patch embedding has no CPU kernel in ONNX Runtime (mobile or desktop).
    quantize_dynamic(src, dst, op_types_to_quantize=["MatMul"], weight_type=QuantType.QInt8)


def main() -> None:
    OUT.mkdir(parents=True, exist_ok=True)
    manifest = {}

    dim = mobilenet_embedding(fetch("mobilenetv4_small"), OUT / "mobilenetv4_small.onnx")
    # weak/strong: cosine thresholds (see GroupingParams), calibrated with
    # tools/eval_similarity.py and kept conservative.
    manifest["mobile"] = {"file": "mobilenetv4_small.onnx", "size": 224, "dim": dim, **IMAGENET,
                          "weak": 0.72, "strong": 0.90,
                          "source": "timm/mobilenetv4_conv_small.e2400_r224_in1k", "license": "apache-2.0"}

    tmp = CACHE / "dinov2_small_cls.onnx"
    dim = dino_embedding(fetch("dinov2_small"), tmp)
    quantize_matmuls(tmp, OUT / "dinov2_small_q8.onnx")
    manifest["balanced"] = {"file": "dinov2_small_q8.onnx", "size": 224, "dim": dim, **IMAGENET,
                            "weak": 0.70, "strong": 0.88,
                            "source": "facebook/dinov2-small", "license": "apache-2.0"}

    # The base model is too big to bundle; desktop downloads the unmodified
    # Hugging Face export on demand and takes the CLS row of last_hidden_state.
    fetch("dinov2_base")
    manifest["accurate"] = {"file": "dinov2_base.onnx", "url": SOURCES["dinov2_base"], "output": "last_hidden_state",
                            "size": 224, "dim": 768, **IMAGENET, "weak": 0.82, "strong": 0.92,
                            "source": "facebook/dinov2-base", "license": "apache-2.0"}

    (OUT / "manifest.json").write_text(json.dumps(manifest, indent=2))
    for f in sorted(OUT.iterdir()):
        print(f"{f.name:28s} {f.stat().st_size / 1e6:6.1f} MB")


if __name__ == "__main__":
    main()
