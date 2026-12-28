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

moon run --target native --deny-warn tools/fetch_models.mbtx "$output/models" --with-table --with-table-detector --with-picodet-table --with-small-detector --with-small-recognizer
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
  "$output/ort-notices" "$output/moonglyph-ocr-web.tar.gz" "$output/node_modules/pdfjs-dist"

mkdir -- "$output/native-package" "$output/web-package"
tar -xzf "$output/moonglyph-ocr-linux-x86_64.tar.gz" -C "$output/native-package"
tar -xzf "$output/moonglyph-ocr-web.tar.gz" -C "$output/web-package"
native=$output/native-package/moonglyph-ocr-linux-x86_64
web=$output/web-package
fonts=$web/pdfjs/standard_fonts
cmp licenses/liberation/SHA256SUMS "$fonts/source/SHA256SUMS"
cmp licenses/liberation/README.txt "$fonts/source/README.txt"
cmp licenses/liberation/index.html "$fonts/source/index.html"
(cd "$fonts" && sha256sum -c source/SHA256SUMS)
# Only the four verified Liberation Sans files may be distributed.
find "$web" "$native" \
  \( -iname '*.ttf' -o -iname '*.otf' -o -iname '*.ttc' -o -iname '*.pfb' -o -iname '*.woff*' \) \
  -print > "$output/fonts.list"
while IFS= read -r font; do
  if [ "$(dirname "$font")" != "$fonts" ] || [ -L "$font" ] ||
     ! grep -Fqx "$(sha256sum "$font" | cut -d' ' -f1)  $(basename "$font")" licenses/liberation/SHA256SUMS; then
    echo "Unexpected font in release archive: $font" >&2
    exit 1
  fi
done < "$output/fonts.list"
for notice in LICENSE cmaps/LICENSE iccs/LICENSE wasm/LICENSE_JBIG2 wasm/LICENSE_OPENJPEG wasm/LICENSE_QCMS wasm/LICENSE_QUICKJS; do
  test -s "$web/pdfjs/$notice" || { echo "Missing PDF.js notice: $notice" >&2; exit 1; }
done
(cd "$native" && sha256sum -c SHA256SUMS)
(cd "$web" && sha256sum -c SHA256SUMS)
python - "$output" <<'PY'
import sys
import json
import zlib
from io import BytesIO
from pathlib import Path
import onnx
from onnx import TensorProto, helper
from PIL import Image, ImageDraw, ImageFont

output = Path(sys.argv[1])
image = Image.new("RGB", (700, 180), "white")
font = ImageFont.truetype("/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf", 54)
ImageDraw.Draw(image).text((38, 56), "Open text 2026", font=font, fill="black")
image.save(output / "smoke.png")
progressive = BytesIO()
image.save(progressive, format="JPEG", progressive=True)
encoded = progressive.getvalue()
last_scan = encoded.rindex(b"\xff\xda")
header = int.from_bytes(encoded[last_scan + 2:last_scan + 4], "big")
# Keep the scan header and a single entropy byte, then close the JPEG file.
(output / "progressive-partial.jpg").write_bytes(encoded[:last_scan + 2 + header + 1] + b"\xff\xd9")
line_font = ImageFont.truetype("/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf", 42)
line = Image.new("RGB", (345, 58), "white")
line.save(output / "recovery-blank.png")
ImageDraw.Draw(line).text((8, 3), "Open text 2026", font=line_font, fill="black")
line.save(output / "recovery-line.png")
line.transpose(Image.Transpose.ROTATE_90).save(output / "recovery-line-sideways.png")
tiny = Image.new("RGB", (1440, 896), (7, 7, 7))
tiny_draw = ImageDraw.Draw(tiny)
tiny_font = ImageFont.truetype("/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf", 18)
for row, label in enumerate(("Small label 47", "Open Gate", "Parcel 250")):
    tiny_draw.text((176, 120 + 48 * row), label, font=tiny_font, fill=(80, 80, 80))
tiny.resize((360, 224), Image.Resampling.LANCZOS).save(output / "recovery-tiny.png")
sideways = Image.new("RGB", (750, 600), "white")
sideways_draw = ImageDraw.Draw(sideways)
sideways_font = ImageFont.truetype("/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf", 36)
for row in range(6):
    sideways_draw.text((45, 45 + row * 72), f"Page orientation check {row + 1}",
                       font=sideways_font, fill="black")
sideways = sideways.transpose(Image.Transpose.ROTATE_90)
sideways.save(output / "recovery-sideways.png")
sideways.resize((1200, 1500), Image.Resampling.LANCZOS).save(output / "recovery-sideways-large.png")
stamp_font = ImageFont.truetype("/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf", 42)
ImageDraw.Draw(sideways).text((470, 46), "OK", font=stamp_font, fill="black")
sideways.save(output / "recovery-sideways-stamp.png")
# A deterministic detector with no detections exercises the real recognizer fallback.
det_input = helper.make_tensor_value_info("image", TensorProto.FLOAT, [1, 3, "height", "width"])
det_output = helper.make_tensor_value_info("map", TensorProto.FLOAT, [1, 1, 32, 32])
zero = helper.make_tensor("zeros", TensorProto.FLOAT, [1, 1, 32, 32], [0] * 1024)
graph = helper.make_graph(
    [helper.make_node("Constant", [], ["map"], value=zero)],
    "empty_detector", [det_input], [det_output],
)
onnx.save(helper.make_model(graph, opset_imports=[helper.make_operatorsetid("", 13)], ir_version=8),
          output / "empty-detector.onnx")
small_print = Image.new("RGB", (2600, 2200), "white")
small_font = ImageFont.truetype("/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf", 12)
ImageDraw.Draw(small_print).text((545, 851), "Recovery check", font=small_font, fill="black")
small_print.save(output / "small-print.png")
table = Image.new("RGB", (640, 360), "white")
draw = ImageDraw.Draw(table)
for x in (20, 320, 620):
    draw.line((x, 30, x, 330), fill="black", width=3)
for y in (30, 130, 230, 330):
    draw.line((20, y, 620, y), fill="black", width=3)
font = ImageFont.truetype("/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf", 40)
for row, labels in enumerate((("Item", "Price"), ("Apple", "4.50"), ("Pear", "6.25"))):
    for col, label in enumerate(labels):
        draw.text((55 + 300 * col, 55 + 100 * row), label, font=font, fill="black")
table.save(output / "table.png")
dense = Image.new("RGB", (558, 1063), "white")
dense_draw = ImageDraw.Draw(dense)
dense_font = ImageFont.truetype("/usr/share/fonts/truetype/dejavu/DejaVuSerif.ttf", 14)
for row in range(46):
    y = 14 + 23 * row
    if row in (0, 1, 45) or row % 6 == 1:
        dense_draw.line((14, y, 544, y), fill="black", width=2 if row in (0, 1, 45) else 1)
for row in range(45):
    for col in range(10):
        text = f"C{col + 1:02}" if row == 0 else str(100 * row + col)
        dense_draw.text((20 + 53 * col, 18 + 23 * row), text, fill="black", font=dense_font)
dense.save(output / "dense-table.png")
page = Image.new("RGB", (930, 600), "white")
ImageDraw.Draw(page).text((38, 20), "Monthly sales", font=font, fill="black")
page.paste(table, (147, 93))
page.save(output / "table-page.png")
two_tables = Image.new("RGB", (930, 1220), "white")
two_tables.paste(page)
two_tables.paste(table, (147, 680))
ImageDraw.Draw(two_tables).text((45, 600), "Appendix: Remaining Inventory", font=font, fill="black")
two_tables.save(output / "two-tables.png")
Image.init()
image.save(output / "image-only.pdf", save_all=True, append_images=[image])
blank_page = Image.new("RGB", image.size, "white")
image.save(output / "blank-page-check.pdf", save_all=True, append_images=[blank_page, image])
jpeg = BytesIO()
image.save(jpeg, format="JPEG")

def stream(data, attributes=b""):
    return b"<< /Length %d %s >>\nstream\n" % (len(data), attributes) + data + b"\nendstream"

page = b"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 700 240] /Resources << /Font << /F 6 0 R >> /XObject << /Im 7 0 R >> >> /Contents %d 0 R >>"
scan = b"q 700 0 0 180 0 0 cm /Im Do Q\n"
objects = [
    b"<< /Type /Catalog /Pages 2 0 R >>",
    b"<< /Type /Pages /Kids [3 0 R 4 0 R 5 0 R] /Count 3 >>",
    page % 8, page % 9, page % 10,
    b"<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>",
    stream(jpeg.getvalue(), b"/Type /XObject /Subtype /Image /Width 700 /Height 180 /ColorSpace /DeviceRGB /BitsPerComponent 8 /Filter /DCTDecode"),
    stream(b"0 0 0 RG BT /F 34 Tf 38 170 Td (Embedded text 2026) Tj ET"),
    stream(scan + b"BT /F 26 Tf 38 202 Td (Visible caption) Tj ET"),
    stream(scan),
]
def write_pdf(name, objects):
    pdf = bytearray(b"%PDF-1.4\n")
    offsets = []
    for number, body in enumerate(objects, 1):
        offsets.append(len(pdf))
        pdf += b"%d 0 obj\n" % number + body + b"\nendobj\n"
    xref = len(pdf)
    pdf += b"xref\n0 %d\n0000000000 65535 f \n" % (len(objects) + 1)
    for offset in offsets:
        pdf += b"%010d 00000 n \n" % offset
    pdf += b"trailer\n<< /Size %d /Root 1 0 R >>\nstartxref\n%d\n%%%%EOF\n" % (len(objects) + 1, xref)
    (output / name).write_bytes(pdf)

write_pdf("mixed.pdf", objects)
damaged = objects.copy()
damaged[7] = stream(scan)
# The middle branch declares one page but has an invalid Kids entry.
damaged[3] = b"<< /Type /Pages /Parent 2 0 R /Count 1 /Kids 9 >>"
write_pdf("damaged-page.pdf", damaged)
objects[2] = objects[2].replace(b"/Contents", b"/Rotate 90 /Contents")
write_pdf("mixed-rotated.pdf", objects)

with Image.open(output / "table-page.png") as table_page:
    table_pixels = zlib.compress(table_page.tobytes())
table_sheet = b"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 930 600] /Resources << /XObject << /Im 5 0 R >> >> /Contents %d 0 R >>"
write_pdf("table-page.pdf", [
    b"<< /Type /Catalog /Pages 2 0 R >>",
    b"<< /Type /Pages /Kids [3 0 R 4 0 R] /Count 2 >>",
    table_sheet % 6, table_sheet % 7,
    stream(table_pixels, b"/Type /XObject /Subtype /Image /Width 930 /Height 600 /ColorSpace /DeviceRGB /BitsPerComponent 8 /Filter /FlateDecode"),
    stream(b""),
    stream(b"q 930 0 0 600 0 0 cm /Im Do Q"),
])
two_table_sheet = b"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 930 1220] /Resources << /XObject << /Im 5 0 R >> >> /Contents %d 0 R >>"
write_pdf("two-tables.pdf", [
    b"<< /Type /Catalog /Pages 2 0 R >>",
    b"<< /Type /Pages /Kids [3 0 R 4 0 R] /Count 2 >>",
    two_table_sheet % 6, two_table_sheet % 7,
    stream(zlib.compress(two_tables.tobytes()), b"/Type /XObject /Subtype /Image /Width 930 /Height 1220 /ColorSpace /DeviceRGB /BitsPerComponent 8 /Filter /FlateDecode"),
    stream(b""),
    stream(b"q 930 0 0 1220 0 0 cm /Im Do Q"),
])

# ActualText supplies deterministic Chinese transcripts without a system CJK font.
def invoice_text(lines):
    content = []
    for index, line in enumerate(lines):
        actual = (b"\xfe\xff" + line.encode("utf-16-be")).hex().encode()
        content.append(b"/Span << /ActualText <%s> >> BDC BT /F 24 Tf 30 %d Td (%s) Tj ET EMC" % (
            actual, 190 - 45 * index, b"x" * len(line),
        ))
    return stream(b"\n".join(content))

invoice_page = b"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 700 240] /Resources << /Font << /F 5 0 R >> >> /Contents %d 0 R >>"
write_pdf("invoice-fields.pdf", [
    b"<< /Type /Catalog /Pages 2 0 R >>",
    b"<< /Type /Pages /Kids [3 0 R 4 0 R] /Count 2 >>",
    invoice_page % 6, invoice_page % 7,
    b"<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>",
    invoice_text(["发票号码：00123456", "开票日期：2025年7月22日", "合计金额：123.45元"]),
    invoice_text(["票据号码：00987654", "收费日期：2024-02-29", "合计金额：8.00元"]),
])
(output / "broken.pdf").write_bytes(b"%PDF-1.7\ninvalid")
Image.new("P", (4200, 4000)).save(output / "oversize.gif")
with (output / "oversize.bin").open("wb") as f:
    f.truncate(64 * 1024 * 1024 + 1)
(output / "batch.json").write_text(json.dumps([
    str(output / "oversize.gif"), str(output / "image-only.pdf"), str(output / "smoke.png"),
]))
(output / "mixed-batch.json").write_text(json.dumps([
    str(output / "mixed.pdf"), str(output / "smoke.png"),
]))
(output / "invoice-batch.json").write_text(json.dumps([
    str(output / "broken.pdf"), str(output / "smoke.png"), str(output / "invoice-fields.pdf"),
]))
PY
"$native/moonglyph-ocr" "$output/smoke.png" | grep -F 'Open text 2026'
"$native/moonglyph-ocr" "$output/progressive-partial.jpg" --words | grep -F 'Open text 2026'
"$native/moonglyph-ocr" "$output/small-print.png" --preset fast --json | grep -Fx '[]'
"$native/moonglyph-ocr" "$output/small-print.png" --preset fast --recover-empty --json | grep -F 'Recovery check'
check_line() {
  "$native/ocr-bin" --model "$native/libonnxruntime.so" "$output/empty-detector.onnx" \
    "$native/PP-OCRv6_rec_tiny.ort" "$@" --preset line --words --json
}
check_line "$output/recovery-line.png" | grep -Fx '[]'
check_line "$output/recovery-line.png" --recover-empty | grep -F 'Open text 2026'
check_line "$output/recovery-line-sideways.png" --recover-empty --rotate 90 | grep -F 'Open text 2026'
check_line "$output/recovery-blank.png" --recover-empty | grep -Fx '[]'
"$native/moonglyph-ocr" "$output/recovery-sideways.png" --preset document --json | grep -Fx '[]'
"$native/moonglyph-ocr" "$output/recovery-sideways.png" --preset document --recover-empty --words --json \
  > "$output/recovery-sideways.json"
"$native/moonglyph-ocr" "$output/recovery-sideways-stamp.png" --preset document --recover-empty --json \
  > "$output/recovery-sideways-stamp-baseline.json"
"$native/moonglyph-ocr" "$output/recovery-sideways-stamp.png" --preset document --recover-sideways --words --json \
  > "$output/recovery-sideways-stamp.json"
MOONBIT_OCR_PROFILE=1 "$native/moonglyph-ocr" "$output/recovery-sideways-large.png" \
  --preset document --recover-sideways --words --json \
  > "$output/recovery-sideways-large.json" 2> "$output/recovery-sideways-large.log"
grep -F 'sideways probe confirmed' "$output/recovery-sideways-large.log"
python - "$output/recovery-sideways-stamp-baseline.json" "$output/recovery-sideways.json" \
  "$output/recovery-sideways-stamp.json" "$output/recovery-sideways-large.json" <<'PYVERIFY'
import json
import sys

with open(sys.argv[1]) as source:
    assert [region["text"] for region in json.load(source)] == ["OK"]
for path, width, height in zip(sys.argv[2:], [600, 600, 1200], [750, 750, 1500]):
    with open(path) as source:
        regions = json.load(source)
    assert [region["text"] for region in regions] == [f"Page orientation check {i}" for i in range(1, 7)]
    for region in regions:
        assert region["words"]
        for part in [region, *region["words"]]:
            bounds = part["bounds"]
            assert 0 <= bounds["left"] < bounds["right"] <= width
            assert 0 <= bounds["top"] < bounds["bottom"] <= height
        b = region["bounds"]
        assert b["bottom"] - b["top"] > b["right"] - b["left"]
PYVERIFY
"$native/moonglyph-ocr" "$output/recovery-tiny.png" --preset document --json | grep -Fx '[]'
"$native/moonglyph-ocr" "$output/recovery-tiny.png" --preset document --recover-empty --words --json \
  > "$output/recovery-tiny.json"
python - "$output/recovery-tiny.json" <<'PYVERIFY'
import json
import sys

with open(sys.argv[1]) as source:
    regions = json.load(source)
line = next(region for region in regions if region["text"] == "Open Gate")
assert [word["text"] for word in line["words"]] == ["Open", "Gate"]
for part in [line, *line["words"]]:
    bounds = part["bounds"]
    assert 0 <= bounds["left"] < bounds["right"] <= 360
    assert 0 <= bounds["top"] < bounds["bottom"] <= 224
PYVERIFY
cp -- "$output/models/PP-OCRv6_det_small.onnx" "$output/PP-OCRv6_det_small.onnx"
cp -- "$output/models/PP-OCRv6_rec_small.onnx" "$output/PP-OCRv6_rec_small.onnx"
# The packaged command selects the custom detector through the public flag.
"$native/moonglyph-ocr" "$output/smoke.png" --detector-model "$output/PP-OCRv6_det_small.onnx" \
  --detector-limit 896 --ocr-threads 2 |
  grep -F 'Open text 2026'
if "$native/moonglyph-ocr" "$output/smoke.png" --detector-model "$output/missing-detector.onnx" >/dev/null 2>&1; then
  echo "OCR accepted a nonexistent detector override" >&2
  exit 1
fi
for option in --detector-limit --ocr-threads; do
  if "$native/moonglyph-ocr" "$output/smoke.png" "$option" 0 >/dev/null 2>&1; then
    echo "OCR accepted an invalid value for $option" >&2
    exit 1
  fi
done
"$native/moonglyph-ocr" "$output/smoke.png" --recognizer-model "$output/PP-OCRv6_rec_small.onnx" |
  grep -F 'Open text 2026'
table_model=$output/slanet-plus-portable.onnx
table_detector=$output/models/pp-doclayout-s.onnx
cp -- "$table_detector" "$output/pp-doclayout-s.onnx"
picodet_table=$output/picodet_layout_1x_table.onnx
cp -- "$output/models/picodet_layout_1x_table.onnx" "$picodet_table"
python tools/prepare_table_model.py "$output/models/slanet-plus.onnx" "$table_model"
long_table_model=$output/slanet-plus-long.onnx
python tools/prepare_table_model.py "$output/models/slanet-plus.onnx" "$long_table_model" --long-sequence
"$native/moonglyph-ocr" "$output/table.png" --preset form --table-model "$table_model" \
  >"$output/table.json" 2>"$output/table.log"
"$native/moonglyph-ocr" "$output/dense-table.png" --preset form --table-model "$table_model" \
  >"$output/dense-table.json"
"$native/moonglyph-ocr" "$output/dense-table.png" --preset form --table-model "$long_table_model" \
  >"$output/dense-table-long.json"
cmp "$output/dense-table.json" "$output/dense-table-long.json"
node --input-type=module - "$web" "$output/dense-table.png" "$output/dense-table.f32" <<'JS'
import { readFile, writeFile } from "node:fs/promises";
import { resolve } from "node:path";
import { pathToFileURL } from "node:url";

const [bundle, image, tensors] = process.argv.slice(2);
const core = await import(pathToFileURL(resolve(bundle, "vision.mjs")));
const { data } = core.tableInput(core.decodePage(new Uint8Array(await readFile(image))));
await writeFile(tensors, Buffer.from(data.buffer, data.byteOffset, data.byteLength));
JS
python - "$table_model" "$long_table_model" "$output/dense-table.f32" <<'PY'
import sys
import numpy as np
import onnxruntime as ort

options = ort.SessionOptions()
options.intra_op_num_threads = 1
old = ort.InferenceSession(sys.argv[1], sess_options=options, providers=["CPUExecutionProvider"])
new = ort.InferenceSession(sys.argv[2], sess_options=options, providers=["CPUExecutionProvider"])
pixels = np.fromfile(sys.argv[3], dtype="<f4").reshape(1, 3, 488, 488)
before = old.run(None, {old.get_inputs()[0].name: pixels})
def infer(limit):
    return new.run(None, {
        new.get_inputs()[0].name: pixels,
        "table_sequence_positions": np.array([limit], dtype=np.int64),
    })
assert all(np.array_equal(a, b) for a, b in zip(before, infer(501), strict=True))
scores = next(tensor for tensor in infer(1024) if tensor.shape[-1] == 50)
assert 512 < scores.shape[1] <= 1024 and np.any(scores.argmax(axis=-1) == 49)
PY
python - "$output/dense-table.json" <<'PY'
import json
import sys

with open(sys.argv[1]) as source:
    table = json.load(source)
assert (table["rows"], table["columns"], len(table["cells"])) == (45, 10, 450)
assert [cell["text"] for cell in table["cells"] if cell["row"] == 44] == [
    str(4400 + col) for col in range(10)
]
PY
"$native/moonglyph-ocr" "$output/table-page.png" --preset form --table-model "$table_model" \
  --table-region 147,93,787,453 >"$output/table-page.json"
if "$native/moonglyph-ocr" "$output/table-page.png" --preset form --table-model "$table_model" \
    --table-region 147,93,931,453 >"$output/table-invalid.json" 2>"$output/table-invalid.log"; then
  echo 'Native OCR accepted a table region outside the image' >&2
  exit 1
fi
grep -F 'table region must be nonempty and inside the image' "$output/table-invalid.log"
python - "$output/table.json" "$output/table-page.json" <<'PY'
import json
import sys

with open(sys.argv[1]) as source:
    table = json.load(source)
assert (table["rows"], table["columns"]) == (3, 2)
assert len(table["cells"]) == 6
assert next(cell for cell in table["cells"] if (cell["row"], cell["column"]) == (1, 0))["text"] == "Apple"
with open(sys.argv[2]) as source:
    from_page = json.load(source)
for cell in table["cells"]:
    if cell["bounds"] is not None:
        for key, offset in (("left", 147), ("right", 147), ("top", 93), ("bottom", 93)):
            cell["bounds"][key] += offset
assert from_page == table
PY
"$native/moonglyph-ocr" "$output/table-page.pdf" --preset form --table-model "$table_model" \
  --table-page 2 --pdf-raster-long-edge 930 --table-region 147,93,787,453 >"$output/pdf-table.json"
pdftoppm -f 2 -l 2 -scale-to 930 -singlefile -png "$output/table-page.pdf" >"$output/pdf-table-reference.png"
"$native/moonglyph-ocr" "$output/pdf-table-reference.png" --preset form --table-model "$table_model" \
  --table-region 147,93,787,453 >"$output/pdf-table-reference.json"
python - "$output/pdf-table.json" "$output/pdf-table-reference.json" <<'PY'
import json
import sys

with open(sys.argv[1]) as source, open(sys.argv[2]) as reference:
    result = json.load(source)
    assert result == {"page": 2, "width": 930, "height": 600, "table": json.load(reference)}
assert next(cell for cell in result["table"]["cells"] if (cell["row"], cell["column"]) == (1, 0))["text"] == "Apple"
PY
if "$native/moonglyph-ocr" "$output/table-page.pdf" --table-model "$table_model" --table-page 3 \
    >"$output/pdf-table-invalid.json" 2>"$output/pdf-table-invalid.log"; then
  echo 'Native OCR accepted a nonexistent table page' >&2
  exit 1
fi
grep -F "table page 3 is outside the PDF's 2 pages" "$output/pdf-table-invalid.log"
"$native/moonglyph-ocr" "$output/two-tables.png" --preset form --table-model "$table_model" \
  --table-detector "$table_detector" > "$output/auto-tables.json" 2>"$output/auto-tables.log"
"$native/moonglyph-ocr" "$output/two-tables.pdf" --preset form --table-model "$table_model" \
  --table-detector "$table_detector" --table-page 2 --pdf-raster-long-edge 1220 \
  > "$output/auto-tables-pdf.json" 2>"$output/auto-tables-pdf.log"
"$native/moonglyph-ocr" "$output/smoke.png" --table-model "$table_model" \
  --table-detector "$table_detector" >"$output/auto-tables-empty.json" 2>"$output/auto-tables-empty.log"
"$native/moonglyph-ocr" "$output/two-tables.pdf" --preset form --table-model "$table_model" \
  --table-detector "$picodet_table" --table-page 2 --pdf-raster-long-edge 1220 \
  > "$output/picodet-tables-pdf.json" 2>"$output/picodet-tables-pdf.log"
"$native/moonglyph-ocr" "$output/smoke.png" --table-model "$table_model" \
  --table-detector "$picodet_table" >"$output/picodet-tables-empty.json" 2>"$output/picodet-tables-empty.log"
cmp "$output/auto-tables-empty.json" "$output/picodet-tables-empty.json"
python - "$output" <<'PY'
import json
from pathlib import Path
import sys

root = Path(sys.argv[1])
image, pdf, empty, picodet_pdf = (json.loads((root / name).read_text()) for name in
    ("auto-tables.json", "auto-tables-pdf.json", "auto-tables-empty.json", "picodet-tables-pdf.json"))
assert empty == {"tables": []}
for result in (pdf, picodet_pdf):
    assert [result[k] for k in ("page", "width", "height")] == [2, 930, 1220]
for result in (image, pdf, picodet_pdf):
    assert len(result["tables"]) == 2
    for table in result["tables"]:
        assert table["error"] is None
        assert [cell["text"] for cell in table["table"]["cells"]] == ["Item", "Price", "Apple", "4.50", "Pear", "6.25"]
    assert result["tables"][0]["bounds"]["bottom"] < result["tables"][1]["bounds"]["top"]
PY
"$native/moonglyph-ocr" "$output/blank-page-check.pdf" \
  --pdf-raster-long-edge 896 --recover-sideways --words > "$output/blank-page-check.json"
python - "$output/blank-page-check.json" <<'PYVERIFY'
import json
import sys

with open(sys.argv[1]) as source:
    pages = json.load(source)["pages"]
assert [page["page"] for page in pages] == [1, 2, 3]
assert pages[1]["regions"] == []
assert all(any(r["text"] == "Open text 2026" for r in page["regions"]) for page in (pages[0], pages[2]))
PYVERIFY
"$native/moonglyph-ocr" "$output/image-only.pdf" --words >"$output/pdf.json"
"$native/moonglyph-ocr" --words <"$output/image-only.pdf" >"$output/pdf-stdin.json"
cmp "$output/pdf.json" "$output/pdf-stdin.json"
{ printf '\n'; cat "$output/image-only.pdf"; } |
  "$native/moonglyph-ocr" --words >"$output/pdf-prefixed.json"
cmp "$output/pdf.json" "$output/pdf-prefixed.json"
if "$native/moonglyph-ocr" "$output/broken.pdf" --json >"$output/broken.json" 2>"$output/pdf.log"; then
  echo 'Native OCR accepted a broken PDF' >&2
  exit 1
fi
test ! -s "$output/broken.json"
grep -F 'pdfinfo:' "$output/pdf.log"
python - "$output/pdf.json" <<'PY'
import json
import sys

with open(sys.argv[1]) as result:
    pages = json.load(result)["pages"]
assert [page["page"] for page in pages] == [1, 2]
for page in pages:
    line = next(region for region in page["regions"] if "Open text 2026" in region["text"])
    assert line["words"]
    assert line["bounds"]["right"] <= page["width"]
    assert line["bounds"]["bottom"] <= page["height"]
PY
"$native/moonglyph-ocr" --words --pdf-raster-long-edge 1600 "$output/mixed.pdf" >"$output/mixed-ocr.json"
"$native/moonglyph-ocr" --words --pdf-raster-long-edge 1600 --prefer-pdf-text-layer \
  "$output/mixed.pdf" >"$output/mixed-hybrid.json"
"$native/moonglyph-ocr" --words --pdf-raster-long-edge 1600 --prefer-pdf-text-layer \
  "$output/mixed-rotated.pdf" >"$output/mixed-rotated.json"
"$native/moonglyph-ocr" --words --pdf-raster-long-edge 1600 --prefer-pdf-text-layer \
  <"$output/mixed.pdf" >"$output/mixed-stdin.json"
cmp "$output/mixed-hybrid.json" "$output/mixed-stdin.json"
"$native/moonglyph-ocr" --words --pdf-raster-long-edge 1600 --prefer-pdf-text-layer \
  --batch "$output/mixed-batch.json" >"$output/mixed-batch.ndjson"
python - "$output" <<'PY'
import json
from pathlib import Path
import sys

output = Path(sys.argv[1])
ocr, hybrid, rotated = [json.loads((output / f"{name}.json").read_text())["pages"]
                        for name in ("mixed-ocr", "mixed-hybrid", "mixed-rotated")]
assert hybrid[1:] == ocr[1:] == rotated[1:]
with (output / "mixed-batch.ndjson").open() as batch:
    pdf_row, image_row = map(json.loads, batch)
assert pdf_row["pages"] == hybrid
assert any("Open text 2026" in region["text"] for region in image_row["regions"])
assert (hybrid[0]["width"], hybrid[0]["height"]) == (1600, 549)
assert (rotated[0]["width"], rotated[0]["height"]) == (549, 1600)
for page in (hybrid[0], rotated[0]):
    assert len(page["regions"]) == 1
    line = page["regions"][0]
    assert line["confidence"] == 1
    assert line["text"] == "Embedded text 2026"
    assert [word["text"] for word in line["words"]] == ["Embedded", "text", "2026"]
    for value in [line, *line["words"]]:
        bounds = value["bounds"]
        assert 0 <= bounds["left"] < bounds["right"] <= page["width"]
        assert 0 <= bounds["top"] < bounds["bottom"] <= page["height"]
PY
mkdir -- "$output/no-pdf-text"
printf '#!/bin/sh\nexit 42\n' > "$output/no-pdf-text/pdftotext"
chmod +x "$output/no-pdf-text/pdftotext"
PATH="$output/no-pdf-text:$PATH" "$native/moonglyph-ocr" --words \
  --pdf-raster-long-edge 1600 --prefer-pdf-text-layer "$output/mixed.pdf" >"$output/mixed-fallback.json"
cmp "$output/mixed-ocr.json" "$output/mixed-fallback.json"
"$native/moonglyph-ocr" --invoice-fields "$output/smoke.png" >"$output/invoice-image.json"
"$native/moonglyph-ocr" --invoice-fields --prefer-pdf-text-layer \
  "$output/invoice-fields.pdf" >"$output/invoice-fields.json"
if "$native/moonglyph-ocr" --invoice-fields --prefer-pdf-text-layer \
  --batch "$output/invoice-batch.json" >"$output/invoice-batch.ndjson"; then
  echo 'Invoice batch returned success despite a broken PDF' >&2
  exit 1
fi
python - "$output" <<'PY'
import json
from pathlib import Path
import sys

path = Path(sys.argv[1])
image = json.loads((path / "invoice-image.json").read_text())
pdf = json.loads((path / "invoice-fields.json").read_text())
with (path / "invoice-batch.ndjson").open() as batch:
    error, batch_image, batch_pdf = map(json.loads, batch)
assert image["fields"] == {}
assert any("Open text 2026" in row["text"] for row in image["regions"])
assert [p["fields"] for p in pdf["pages"]] == [
    {"发票号码": "00123456", "开票日期": "2025-07-22", "合计金额": "123.45"},
    {"票据号码": "00987654", "收费日期": "2024-02-29", "合计金额": "8.00"},
]
assert "error" in error and "fields" not in error
assert all(batch_image[key] == image[key] for key in image)
assert batch_pdf["pages"] == pdf["pages"]
PY
for preset in fast document form line; do
  "$native/moonglyph-ocr" "$output/smoke.png" --preset "$preset" | grep -F 'Open text 2026'
done
if "$native/moonglyph-ocr" "$output/image-only.pdf" --preset line 2>"$output/line-pdf.log"; then
  echo 'The line preset accepted a PDF' >&2
  exit 1
fi
grep -F 'expects an image cropped to one text line' "$output/line-pdf.log"
if "$native/moonglyph-ocr" --preset line --batch "$output/batch.json" >"$output/line-batch.ndjson"; then
  echo 'A line batch containing a PDF returned success' >&2
  exit 1
fi
grep -F 'expects an image cropped to one text line' "$output/line-batch.ndjson"
grep -F 'Open text 2026' "$output/line-batch.ndjson"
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
if "$native/moonglyph-ocr" --pdf-raster-long-edge 1600 --batch "$output/batch.json" >"$output/batch.ndjson"; then
  echo 'Native OCR returned success for a batch containing an invalid image' >&2
  exit 1
fi
python - "$output/batch.ndjson" <<'PY'
import json
import sys

with open(sys.argv[1]) as output:
    first, second, third = map(json.loads, output)
assert "4200" in first["error"]
assert [page["page"] for page in second["pages"]] == [1, 2]
assert all(1600 <= max(page["width"], page["height"]) <= 1601 for page in second["pages"])
assert any("Open text 2026" in region["text"] for region in third["regions"])
PY
node tools/smoke_release.mjs "$output/node_modules" "${MOONBIT_OCR_CHROMIUM:--}" \
  "$web" "$output/smoke.png" 'Open text 2026' "$output/oversize.gif" "$output/oversize.bin" \
  "$output/image-only.pdf" "$output/mixed.pdf" "$output"
sh tools/build_browser_example.sh "$web" "$output/browser-client"
MOONBIT_OCR_TEST_TABLE_MODEL="$table_model" MOONBIT_OCR_TEST_TABLE_IMAGE="$output/table.png" \
  MOONBIT_OCR_TEST_DENSE_TABLE="$output/dense-table.png" \
  MOONBIT_OCR_TEST_TABLE_PAGE="$output/table-page.png" \
  MOONBIT_OCR_TEST_TABLE_PDF="$output/table-page.pdf" \
  MOONBIT_OCR_TEST_TABLE_DETECTOR="$table_detector" MOONBIT_OCR_TEST_AUTO_TABLE_IMAGE="$output/two-tables.png" \
  MOONBIT_OCR_TEST_AUTO_TABLE_PDF="$output/two-tables.pdf" \
  MOONBIT_OCR_TEST_RECOVERY_IMAGE="$output/small-print.png" \
MOONBIT_OCR_TEST_DAMAGED_PDF="$output/damaged-page.pdf" \
  node tools/smoke_browser_client.mjs "$output/node_modules" "${MOONBIT_OCR_CHROMIUM:--}" \
  "$output/browser-client" "$output/smoke.png" 'Open text 2026' "$output/image-only.pdf"
MOONBIT_OCR_TEST_TABLE_MODEL="$table_model" MOONBIT_OCR_TEST_TABLE_IMAGE="$output/table.png" \
  MOONBIT_OCR_TEST_TABLE_DETECTOR="$picodet_table" MOONBIT_OCR_TEST_AUTO_TABLE_IMAGE="$output/two-tables.png" \
  MOONBIT_OCR_TEST_AUTO_TABLE_PDF="$output/two-tables.pdf" \
  node tools/smoke_browser_client.mjs "$output/node_modules" "${MOONBIT_OCR_CHROMIUM:--}" \
  "$output/browser-client" "$output/smoke.png" 'Open text 2026'
MOONBIT_OCR_TEST_TABLE_MODEL="$long_table_model" MOONBIT_OCR_TEST_TABLE_IMAGE="$output/table.png" \
  MOONBIT_OCR_TEST_DENSE_TABLE="$output/dense-table.png" \
  node tools/smoke_browser_client.mjs "$output/node_modules" "${MOONBIT_OCR_CHROMIUM:--}" \
  "$output/browser-client" "$output/smoke.png" 'Open text 2026'

official_slanet="$output/models/SLANet-official.onnx"
# Allow the same pinned model to be preloaded for offline release checks.
if [ ! -f "$official_slanet" ]; then
  curl -fsSL --retry 2 --max-time 60 \
    'https://huggingface.co/PaddlePaddle/SLANet_onnx/resolve/94c4873d01ee3409d47801c8eef299aee9831b71/inference.onnx' \
    -o "$official_slanet"
fi
echo "5947d77711173bb782817fcc77fcb88f445f483a8bbcbbfd1924cf799d39ef70  $official_slanet" | sha256sum -c -
slanet_image_model="$output/models/SLANet-image-coordinates.onnx"
python tools/prepare_table_model.py "$official_slanet" "$slanet_image_model"
"$native/moonglyph-ocr" "$output/table.png" --preset form --table-model "$slanet_image_model" >"$output/slanet-official.json"
python - "$output/slanet-official.json" <<'PY'
import json
import sys

with open(sys.argv[1]) as source:
    table = json.load(source)
assert (table["rows"], table["columns"]) == (3, 2)
assert next(cell for cell in table["cells"] if (cell["row"], cell["column"]) == (1, 0))["text"] == "Apple"
PY
MOONBIT_OCR_TEST_TABLE_MODEL="$slanet_image_model" MOONBIT_OCR_TEST_TABLE_IMAGE="$output/table.png" \
  MOONBIT_OCR_TEST_TABLE_PAGE="$output/table-page.png" \
  node tools/smoke_browser_client.mjs "$output/node_modules" "${MOONBIT_OCR_CHROMIUM:--}" \
  "$output/browser-client" "$output/smoke.png" 'Open text 2026'
