#!/bin/sh
set -eu

if [ "$#" -lt 2 ] || [ "$#" -gt 3 ] || [ -e "$2" ] || [ -L "$2" ]; then
  echo 'Usage: sh tools/build_browser_example.sh EXTRACTED_WEB_BUNDLE NEW_DIRECTORY [PDFJS_DIST]' >&2
  exit 2
fi

root=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
bundle=$(realpath -- "$1")
output=$2
test -s "$bundle/browser.mjs"
test -s "$bundle/models/PP-OCRv6_det_tiny.ort"
test -s "$bundle/models/PP-OCRv6_rec_tiny.ort"
temp=$(mktemp -d -- "$(dirname -- "$output")/.moonglyph-ocr-example.XXXXXXXX")
trap 'rm -rf -- "$temp"' EXIT
trap 'exit 1' HUP INT TERM
temp=$(realpath -- "$temp")
mkdir -- "$temp/ocr" "$temp/site"
cp -a -- "$root/moon.mod" "$root/src" "$temp/ocr/"
cp -a -- "$root/examples/browser-client" "$temp/client"
printf 'members = ["./ocr", "./client"]\n' > "$temp/moon.work"
(cd "$temp/client" && moon build --target js --release --deny-warn)
install -m 644 -- "$temp/client/index.html" "$temp/site/index.html"
install -m 644 -- "$temp/_build/js/release/build/V1GreenSummer/moonglyph-ocr-browser-example/client/client.js" "$temp/site/client.mjs"
cp -a -- "$bundle" "$temp/site/ocr"
if [ "$#" -eq 3 ] && [ ! -f "$bundle/pdfjs/pdf.mjs" ]; then
  sh "$root/tools/stage_pdfjs.sh" "$3" "$temp/site/ocr/pdfjs"
fi
if [ -f "$temp/site/ocr/pdfjs/pdf.mjs" ]; then
  sed -i 's/<form>/<form data-pdf>/' "$temp/site/index.html"
fi
mv -T --no-clobber -- "$temp/site" "$output"
test ! -e "$temp/site"
printf '%s\n' "$output"
