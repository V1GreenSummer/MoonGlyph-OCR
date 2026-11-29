#!/bin/sh
set -eu

if [ "$#" -ne 1 ]; then
  echo 'Usage: sh benchmarks/stage_paddle_browser.sh OUTPUT_DIRECTORY' >&2
  exit 2
fi

output=$1
npm install --prefix "$output" --save-exact --no-audit --no-fund \
  @paddleocr/paddleocr-js@0.4.2 esbuild@0.27.2 onnxruntime-web@1.31.1
modules=$output/node_modules
dist=$modules/@paddleocr/paddleocr-js/dist
site=$output/site
mkdir -p -- "$site/assets" "$site/ort" "$site/models"
"$modules/.bin/esbuild" "$dist/index.mjs" --bundle --platform=browser --format=esm \
  --minify --external:fs --external:path --outfile="$site/paddle.mjs"
find "$dist/assets" -maxdepth 1 -type f -name '*.js' -exec cp -t "$site/assets" -- {} +
cp -- "$modules/onnxruntime-web/dist/ort-wasm-simd-threaded.mjs" \
  "$modules/onnxruntime-web/dist/ort-wasm-simd-threaded.wasm" "$site/ort"

base=https://paddle-model-ecology.bj.bcebos.com/paddlex/official_inference_model/paddle3.0.0
for type in det rec; do
  model=PP-OCRv6_tiny_${type}_onnx_infer
  archive=$site/models/$model.tar
  if [ ! -s "$archive" ]; then
    curl -fLsS --retry 2 "$base/$model.tar" -o "$archive.part"
    mv -- "$archive.part" "$archive"
  fi
  tar -xOf "$archive" "$model/inference.onnx" | sha256sum
done
