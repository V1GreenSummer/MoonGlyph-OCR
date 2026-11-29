#!/bin/sh
set -eu

if [ "$#" -ne 1 ]; then
  echo 'Usage: sh tools/check_release.sh DIRECTORY_WITH_NODE_MODULES' >&2
  exit 2
fi

output=$(realpath -- "$1")
mkdir -p -- "$output/ort-input" "$output/ort-notices"
libdir=$(python -c 'import pathlib, onnxruntime; print(pathlib.Path(onnxruntime.__file__).parent)')
runtime=$libdir/capi/libonnxruntime.so.1.30.0
cp -- "$libdir/LICENSE" "$output/ort-notices/onnxruntime-MIT.txt"
cp -- "$libdir/ThirdPartyNotices.txt" "$output/ort-notices/onnxruntime-third-party.txt"
node -e 'if (require(process.argv[1]).version !== "1.30.0") process.exit(1)' \
  "$output/node_modules/onnxruntime-web/package.json"

moon run --target native --deny-warn tools/fetch_models.mbtx "$output/models"
cp -- "$output/models/PP-OCRv6_det_tiny.onnx" "$output/models/PP-OCRv6_rec_tiny.onnx" "$output/ort-input/"
python -m onnxruntime.tools.convert_onnx_models_to_ort --optimization_style Fixed \
  --output_dir "$output/ort-weights" "$output/ort-input"
moon run --target native --deny-warn tools/build_compact.mbtx "$output/compact"
moon run --target native --deny-warn tools/build_web.mbtx \
  "$output/node_modules/onnxruntime-web/dist" "$output/web-build"

failures=$output/build-failures
mkdir -- "$failures" "$failures/bin"
for name in moon patch moon-wasm-opt; do
  printf '#!/bin/sh\nexit 42\n' > "$failures/bin/$name"
  chmod 755 -- "$failures/bin/$name"
done
web_builder=$PWD/tools/_build/build_web.mbtx/native/debug/build/single/single.exe
native_builder=$PWD/tools/_build/build_compact.mbtx/native/debug/build/single/single.exe
dist=$output/node_modules/onnxruntime-web/dist
if PATH="$failures/bin:$PATH" "$web_builder" "$dist" "$failures/bad-build" >"$failures/build.log" 2>&1; then
  echo 'Web build reported success after the compiler failed' >&2
  exit 1
fi
test ! -e "$failures/bad-build"
grep -F 'exit code 42' "$failures/build.log"
mv -- "$failures/bin/moon" "$failures/failed-moon"
if PATH="$failures/bin:$PATH" "$web_builder" "$dist" "$failures/bad-wasm" --optimize-size >"$failures/wasm.log" 2>&1; then
  echo 'Web build reported success after optimisation failed' >&2
  exit 1
fi
test ! -e "$failures/bad-wasm"
grep -F 'exit code 42' "$failures/wasm.log"
if PATH="$failures/bin:$PATH" "$native_builder" "$failures/bad-patch" >"$failures/patch.log" 2>&1; then
  echo 'Native build reported success after patching failed' >&2
  exit 1
fi
test ! -e "$failures/bad-patch"
grep -F 'exit code 42' "$failures/patch.log"

ocr=$output/compact/_build/native/release/build/V1GreenSummer/moonglyph-ocr/cmd/ocr/ocr.exe
det=$output/ort-weights/PP-OCRv6_det_tiny.ort
rec=$output/ort-weights/PP-OCRv6_rec_tiny.ort
sh tools/package_native.sh "$ocr" "$runtime" "$det" "$rec" \
  "$output/ort-notices" "$output/moonglyph-ocr-linux-x86_64.tar.gz"
sh tools/package_web.sh "$output/web-build" "$det" "$rec" \
  "$output/ort-notices" "$output/moonglyph-ocr-web.tar.gz"

mkdir -- "$output/native-package" "$output/web-package"
tar -xzf "$output/moonglyph-ocr-linux-x86_64.tar.gz" -C "$output/native-package"
tar -xzf "$output/moonglyph-ocr-web.tar.gz" -C "$output/web-package"
native=$output/native-package/moonglyph-ocr-linux-x86_64
web=$output/web-package
(cd "$native" && sha256sum -c SHA256SUMS)
(cd "$web" && sha256sum -c SHA256SUMS)
python - "$output" <<'PY'
import sys
import json
from pathlib import Path
from PIL import Image, ImageDraw, ImageFont

output = Path(sys.argv[1])
image = Image.new("RGB", (700, 180), "white")
font = ImageFont.truetype("/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf", 54)
ImageDraw.Draw(image).text((38, 56), "Open text 2026", font=font, fill="black")
image.save(output / "smoke.png")
Image.new("P", (4200, 4000)).save(output / "oversize.gif")
with (output / "oversize.bin").open("wb") as f:
    f.truncate(64 * 1024 * 1024 + 1)
(output / "batch.json").write_text(json.dumps([
    str(output / "oversize.gif"), str(output / "smoke.png"),
]))
PY
"$native/moonglyph-ocr" "$output/smoke.png" | grep -F 'Open text 2026'
for preset in fast document; do
  "$native/moonglyph-ocr" "$output/smoke.png" --preset "$preset" | grep -F 'Open text 2026'
done
if "$native/moonglyph-ocr" "$output/oversize.gif" 2>"$output/oversize-gif.log"; then
  echo 'Native OCR accepted an oversized GIF' >&2
  exit 1
fi
grep -F '4200' "$output/oversize-gif.log"
if "$native/moonglyph-ocr" < "$output/oversize.bin" 2>"$output/oversize-stdin.log"; then
  echo 'Native OCR accepted an oversized encoded image from stdin' >&2
  exit 1
fi
grep -E 'EncodedImageTooLarge|64 MiB' "$output/oversize-stdin.log"
if "$native/moonglyph-ocr" --batch "$output/batch.json" >"$output/batch.ndjson"; then
  echo 'Native OCR returned success for a batch containing an invalid image' >&2
  exit 1
fi
python - "$output/batch.ndjson" <<'PY'
import json
import sys

with open(sys.argv[1]) as output:
    first, second = map(json.loads, output)
assert "4200" in first["error"]
assert any("Open text 2026" in region["text"] for region in second["regions"])
PY
node tools/smoke_release.mjs "$output/node_modules" "${MOONBIT_OCR_CHROMIUM:--}" \
  "$web" "$output/smoke.png" 'Open text 2026' "$output/oversize.gif" "$output/oversize.bin"
sh tools/build_browser_example.sh "$web" "$output/browser-client"
node tools/smoke_browser_client.mjs "$output/node_modules" "${MOONBIT_OCR_CHROMIUM:--}" \
  "$output/browser-client" "$output/smoke.png" 'Open text 2026'
