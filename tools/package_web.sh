#!/bin/sh
set -eu

if [ "$#" -lt 5 ] || [ "$#" -gt 6 ]; then
  echo 'Usage: sh tools/package_web.sh WEB_BUILD DETECTOR.ort RECOGNIZER.ort RUNTIME_LICENSE_DIR OUT.tar.gz [PDFJS_DIST]' >&2
  exit 2
fi

tools=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)
build=$1
output=$5
case "$(basename -- "$output")" in
  ?*.tar.gz) ;;
  *) echo 'Output path must end in .tar.gz' >&2; exit 2 ;;
esac
if [ -e "$output" ] || [ -L "$output" ]; then
  echo "Output already exists: $output" >&2
  exit 2
fi
for file in "$2" "$3"; do
  if [ ! -s "$file" ] || [ ! -f "$file" ]; then
    echo "Expected a nonempty weight file: $file" >&2
    exit 2
  fi
done

stage=$(mktemp -d -- "$(dirname -- "$output")/.moonglyph-ocr-web.XXXXXXXX")
trap 'rm -rf -- "$stage"' EXIT
trap 'exit 1' HUP INT TERM
bundle=$stage/bundle
mkdir -m 755 -- "$bundle" "$bundle/models"
for name in browser.mjs ocr-worker.mjs vision.mjs jpeg-decode.wasm ocr.mjs onnx-metadata.mjs ort.wasm.min.mjs ort-wasm-simd-threaded.mjs ort-wasm-simd-threaded.wasm; do
  if [ ! -s "$build/$name" ]; then
    echo "Incomplete web build: $build/$name" >&2
    exit 2
  fi
  install -m 644 -- "$build/$name" "$bundle/$name"
done
install -m 644 -- "$tools/../web/index.html" "$tools/../web/demo.mjs" "$bundle"
if [ "$#" -eq 6 ]; then
  sh "$tools/stage_pdfjs.sh" "$6" "$bundle/pdfjs"
  install -m 644 -- "$tools/../benchmarks/mobile_pdf.html" "$bundle/mobile_pdf.html"
  sed -i 's/<form>/<form data-pdf>/
    /<\/main>/i\
    <small><a href="./pdfjs/standard_fonts/source/index.html">Liberation Sans license and source</a></small>' "$bundle/index.html"
fi
install -m 644 -- "$2" "$bundle/models/PP-OCRv6_det_tiny.ort"
install -m 644 -- "$3" "$bundle/models/PP-OCRv6_rec_tiny.ort"
sh "$tools/stage_notices.sh" "$bundle" "$4" web
cat > "$bundle/README.txt" <<'README'
From the extracted directory, run python3 -m http.server 8000 --bind 127.0.0.1
and open http://127.0.0.1:8000/. The page and its OCR models are served locally.
Choose an image or PDF, when available, and select Recognize.

For SDK integration, import createBrowserOcr from browser.mjs.
See demo.mjs and licenses/THIRD_PARTY.md.
If PDF.js is included, keep pdfjs/standard_fonts/ intact and publicly
accessible with the fonts. See its LICENSE_LIBERATION and source/README.txt.
README
chmod 644 -- "$bundle/README.txt"
(cd "$bundle" && find . -type f ! -name SHA256SUMS -print0 |
  sort -z | xargs -0 sha256sum -- > SHA256SUMS)
tar --sort=name --mtime=@0 --owner=0 --group=0 --numeric-owner \
  -C "$bundle" -cf "$stage/package.tar" .
gzip -n -6 -- "$stage/package.tar"
ln -T -- "$stage/package.tar.gz" "$output"
sha256sum -- "$output"
