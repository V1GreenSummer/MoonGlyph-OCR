#!/bin/sh
set -eu

if [ "$#" -ne 6 ]; then
  echo 'Usage: sh tools/package_native.sh OCR_BINARY RUNTIME DETECTOR.ort RECOGNIZER.ort RUNTIME_LICENSE_DIR OUT.tar.gz' >&2
  exit 2
fi

binary=$1
runtime=$2
detector=$3
recognizer=$4
licenses=$5
tools=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)
output=$6
name=$(basename -- "$output")

case "$name" in
  *.tar.gz) name=${name%.tar.gz} ;;
  *) echo 'Output path must end in .tar.gz' >&2; exit 2 ;;
esac
case "$name" in
  ''|.|..) echo 'Output archive needs a package name' >&2; exit 2 ;;
esac
if [ -e "$output" ] || [ -L "$output" ]; then
  echo "Output already exists: $output" >&2
  exit 2
fi
if [ ! -x "$binary" ] || [ ! -d "$licenses" ]; then
  echo 'Expected an executable OCR binary and a license directory' >&2
  exit 2
fi
for file in "$binary" "$runtime" "$detector" "$recognizer"; do
  if [ ! -s "$file" ] || [ ! -f "$file" ]; then
    echo "Expected a nonempty file: $file" >&2
    exit 2
  fi
done

stage=$(mktemp -d -- "$(dirname -- "$output")/.moonglyph-ocr-package.XXXXXXXX")
trap 'rm -rf -- "$stage"' EXIT
trap 'exit 1' HUP INT TERM

bundle=$stage/files/$name
mkdir -m 755 -- "$stage/files" "$bundle"
install -m 755 -- "$binary" "$bundle/ocr-bin"
install -m 644 -- "$runtime" "$bundle/libonnxruntime.so"
install -m 644 -- "$detector" "$bundle/PP-OCRv6_det_tiny.ort"
install -m 644 -- "$recognizer" "$bundle/PP-OCRv6_rec_tiny.ort"
sh "$tools/stage_notices.sh" "$bundle" "$licenses" native
cat > "$bundle/moonglyph-ocr" <<'LAUNCHER'
#!/bin/sh
set -eu
bundle=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)
export MOONBIT_OCR_DETECTOR_CENTERED=1
export MOONBIT_OCR_PRESET="${MOONBIT_OCR_PRESET:-document}"
exec "$bundle/ocr-bin" --model "$bundle/libonnxruntime.so" \
  "$bundle/PP-OCRv6_det_tiny.ort" "$bundle/PP-OCRv6_rec_tiny.ort" "$@"
LAUNCHER
chmod 755 -- "$bundle/moonglyph-ocr"
versions=$(readelf --version-info "$binary" "$runtime")
glibc=$(printf '%s\n' "$versions" | grep -Eo 'GLIBC_[0-9]+(\.[0-9]+)+' | sort -V | tail -1)
glibcxx=$(printf '%s\n' "$versions" | grep -Eo 'GLIBCXX_[0-9]+(\.[0-9]+)+' | sort -V | tail -1)
if [ -z "$glibc" ]; then
  echo 'Could not determine the GNU/Linux ABI requirements' >&2
  exit 2
fi
{
  printf 'Linux x86-64. Required symbols: %s%s.\n\n' "$glibc" "${glibcxx:+, $glibcxx}"
  cat <<'README'
Run ./moonglyph-ocr image.png --json to recognize an image.
Add --words to include word rectangles or use --png to draw the boxes.

Run ./moonglyph-ocr document.pdf --words to get page-by-page results.
PDF inputs require Poppler tools (pdfinfo and pdftoppm) on PATH.

The Document preset is used by default. For faster OCR on simple images:
./moonglyph-ocr image.png --preset fast --words

Each strip spans the full image width. Set MOONBIT_OCR_STRIP_HEIGHT=256 for
shorter strips, or use MOONBIT_OCR_TILE_SIZE for overlapping square tiles.
See ./moonglyph-ocr --help for more options.
README
} > "$bundle/README.txt"
chmod 644 -- "$bundle/README.txt"

(cd "$bundle" && sha256sum ocr-bin libonnxruntime.so PP-OCRv6_det_tiny.ort PP-OCRv6_rec_tiny.ort > SHA256SUMS)
tar --sort=name --mtime=@0 --owner=0 --group=0 --numeric-owner \
  -C "$stage/files" -cf "$stage/package.tar" -- "$name"
gzip -n -6 -- "$stage/package.tar"
ln -T -- "$stage/package.tar.gz" "$output"
sha256sum -- "$output"
