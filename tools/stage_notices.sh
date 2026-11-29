#!/bin/sh
set -eu

if [ "$#" -ne 3 ]; then
  echo 'Usage: sh tools/stage_notices.sh BUNDLE_DIR RUNTIME_LICENSE_DIR native|web' >&2
  exit 2
fi

root=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
bundle=$1
runtime_notices=$2
target=$3
moon_home=${MOON_HOME:-$(dirname -- "$(command -v moon)")/..}
dest=$bundle/licenses

require_install() {
  if [ ! -s "$1" ]; then
    echo "Required notice missing: $1" >&2
    exit 2
  fi
  install -m 644 -- "$1" "$2"
}

mkdir -m 755 -- "$dest"
require_install "$root/LICENSE" "$bundle/LICENSE"
require_install "$root/NOTICE" "$bundle/NOTICE"
require_install "$root/LICENSE" "$dest/Apache-2.0.txt"
for name in THIRD_PARTY.md rapidocr-models.md models.txt; do
  require_install "$root/licenses/$name" "$dest/$name"
done
require_install "$moon_home/lib/core/NOTICE" "$dest/moonbit-core-NOTICE.txt"
require_install "$runtime_notices/onnxruntime-MIT.txt" "$dest/onnxruntime-MIT.txt"
require_install "$runtime_notices/onnxruntime-third-party.txt" "$dest/onnxruntime-third-party.txt"
case "$target" in
  native)
    moon_ort=$root/.mooncakes/HuLunTunTao/moon-ort
    require_install "$moon_ort/LICENSE" "$dest/moon-ort-MIT.txt"
    require_install "$moon_ort/THIRD_PARTY_NOTICES.md" "$dest/moon-ort-third-party.md"
    ;;
  web) ;;
  *) exit 2 ;;
esac
