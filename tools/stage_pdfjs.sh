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
for name in cmaps iccs standard_fonts wasm; do
  if [ -d "$source/$name" ]; then
    cp -R -- "$source/$name" "$dest/"
  fi
done
