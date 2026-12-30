#!/usr/bin/env bash
set -euo pipefail

DEST="android/ai_pack/src/main/assets"
BASE_URL="${CUTOUT_MODEL_BASE_URL:-https://huggingface.co/chongzhou/EdgeSAM/resolve/main}"

mkdir -p "$DEST"
curl -fL "$BASE_URL/edge_sam_3x_encoder.onnx" -o "$DEST/edge_sam_3x_encoder.onnx"
curl -fL "$BASE_URL/edge_sam_3x_decoder.onnx" -o "$DEST/edge_sam_3x_decoder.onnx"
ls -lh "$DEST"
