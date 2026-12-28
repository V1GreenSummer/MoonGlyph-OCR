#!/bin/sh
set -eu

if [ "$#" -ne 2 ]; then
  echo 'Usage: sh tools/stage_pdfjs.sh PDFJS_DIST DESTINATION' >&2
  exit 2
fi

source=$1
dest=$2
mkdir -- "$dest"
install -m 644 -- "$source/legacy/build/pdf.mjs" "$source/legacy/build/pdf.worker.mjs" "$source/LICENSE" "$dest/"
for name in cmaps iccs wasm; do
  if [ -d "$source/$name" ]; then
    cp -R -- "$source/$name" "$dest/"
  fi
done

# Keep only the four faces with a verified corresponding source package.
root=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
fonts=$dest/standard_fonts
mkdir -p -- "$fonts/source"
for name in LICENSE_LIBERATION LiberationSans-Regular.ttf LiberationSans-Italic.ttf LiberationSans-Bold.ttf LiberationSans-BoldItalic.ttf; do
  install -m 644 -- "$source/standard_fonts/$name" "$fonts/"
done
install -m 644 -- "$root/licenses/liberation/"* "$fonts/source/"
while read -r digest path; do
  case "$path" in
    source/fonts-liberation_*)
      if [ -n "${LIBERATION_SOURCE_DIR:-}" ]; then
        install -m 644 -- "$LIBERATION_SOURCE_DIR/${path#source/}" "$fonts/$path"
      else
        curl -fsSL --retry 3 --max-time 90 -o "$fonts/$path" \
          "https://deb.debian.org/debian/pool/main/f/fonts-liberation/${path#source/}"
      fi
      ;;
  esac
done < "$fonts/source/SHA256SUMS"
(cd "$fonts" && sha256sum -c source/SHA256SUMS)
