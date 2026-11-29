"""Evaluate an example receipt pipeline that uses only full-page OCR output."""

import argparse
from collections import Counter
from datetime import date
from decimal import Decimal, InvalidOperation
from hashlib import sha256
from io import BytesIO
import json
from pathlib import Path
import re
import subprocess
import sys
import unicodedata

DATE = re.compile(r"(?<!\d)(\d{1,4})\s*[/.-]\s*(\d{1,2})\s*[/.-]\s*(\d{1,4})(?!\d)")
WORD_DATE = re.compile(r"(?<!\d)(\d{1,2})[\s/.-]+([A-Z]{3,9})[\s/.-]+(\d{4}|\d{2})(?!\d)")
MONTHS = {form: i for i, name in enumerate(
    ("JANUARY", "FEBRUARY", "MARCH", "APRIL", "MAY", "JUNE", "JULY", "AUGUST",
     "SEPTEMBER", "OCTOBER", "NOVEMBER", "DECEMBER"), 1) for form in (name, name[:3])}
MONTHS["SEPT"] = 9
DATE_LABEL = re.compile(r"\bDATE\b")
AMOUNT = re.compile(r"(?<![\d.,])(?:\d{1,3}(?:,\d{3})+|\d+)\.\d{2}(?![\d.])")
TOTAL_LABEL = re.compile(r"\b(?:(?:GRAND|NET)\s*TOTAL|NET\s*AMOUNT|AMOUNT\s*(?:PAYABLE|DUE)|TOTAL\s*(?:PAYABLE|DUE)|TOTAL)\b")
OTHER_TOTAL = re.compile(
    r"\b(?:SUB\s*TOTAL|SAVINGS|DISCOUNT|CHANGE|QTY|QUANTITY|ROUNDING|"
    r"BEFORE\s*(?:TAX|GST)|EXCL\.?\s*(?:TAX|GST|SST)|(?:TAX|GST|SST)\s*TOTAL|"
    r"TOTAL\s*(?:TAX|GST|SST|ITEMS?|QTY|QUANTITY))\b"
)
PAID_LABEL = re.compile(r"\b(?:(?:CREDIT|DEBIT)\s*CARD|CARD\s*PAYMENT|AMOUNT\s*PAID)\b")
AMOUNT_LINE = re.compile(r"^(?:RM|MYR)?[\s:$]*(?:\d{1,3}(?:,\d{3})+|\d+)\.\d{2}$")


def normalize(text):
    return unicodedata.normalize("NFKC", text).strip().upper()


def date_value(match):
    first, second, third = match.groups()
    day, month, year = (third, second, first) if len(first) == 4 else (first, second, third)
    if len(day) > 2 or len(year) not in (2, 4):
        return None
    try:
        return date(int(year) + (2000 if len(year) == 2 else 0), int(month), int(day))
    except ValueError:
        return None


def word_date_value(match):
    day, month, year = match.groups()
    month = MONTHS.get(month)
    if month is None:
        return None
    try:
        return date(int(year) + (2000 if len(year) == 2 else 0), month, int(day))
    except ValueError:
        return None


def reference_date(text):
    text = normalize(text)
    for pattern, decode in ((DATE, date_value), (WORD_DATE, word_date_value)):
        match = pattern.fullmatch(text)
        if match:
            return decode(match)
    return None


def amount_value(text):
    try:
        value = Decimal(normalize(text).removeprefix("RM").strip().replace(",", ""))
    except InvalidOperation:
        return None
    return value if value.is_finite() else None


def linked_amounts(lines, index, label):
    """Find amounts in the label region, on the same visual row or directly below."""
    text, box, _ = lines[index]
    same = AMOUNT.findall(text[label.end():])
    if same:
        yield amount_value(same[-1]), 100, box
    line_height = max(1, box["bottom"] - box["top"])
    center = (box["top"] + box["bottom"]) / 2
    for other_index, (other, other_box, amount) in enumerate(lines):
        if other_index == index or amount is None or TOTAL_LABEL.search(other) or OTHER_TOTAL.search(other):
            continue
        other_height = max(1, other_box["bottom"] - other_box["top"])
        other_center = (other_box["top"] + other_box["bottom"]) / 2
        offset = (other_center - center) / max(line_height, other_height)
        if abs(offset) <= 0.7 and other_box["left"] >= box["right"] - min(line_height, other_height) / 4:
            yield amount, 90 - 15 * abs(offset), other_box
        elif 0.7 < offset <= 1.45 and AMOUNT_LINE.fullmatch(other) and other_box["right"] >= box["right"] - other_height:
            yield amount, 42 - 8 * offset, other_box


def extract_total(regions):
    lines = []
    for region in regions:
        text = normalize(region["text"])
        amounts = AMOUNT.findall(text)
        lines.append((text, region["bounds"], amount_value(amounts[-1]) if amounts else None))
    paid = set()
    candidates = []
    for i, (text, _, _) in enumerate(lines):
        total = TOTAL_LABEL.search(text)
        label = total or PAID_LABEL.search(text)
        if not label:
            continue
        next_amount = AMOUNT.search(text, label.end())
        if total and OTHER_TOTAL.search(text[:next_amount.start()] if next_amount else text):
            continue
        bonus = 24 if total and total.group() != "TOTAL" else 0
        for value, quality, box in linked_amounts(lines, i, label):
            if total:
                candidates.append((value, quality + bonus, box["top"], box["right"]))
            else:
                paid.add(value)
    if not candidates:
        return next(iter(paid)) if len(paid) == 1 else None
    repeats = Counter(value for value, _, _, _ in candidates)

    def rank(candidate):
        value, quality, top, right = candidate
        return quality + min(18, (repeats[value] - 1) * 8) + (18 if value in paid else 0), top, right

    return max(candidates, key=rank)[0]


def extract(regions):
    best_date = None
    for region in regions:
        text = normalize(region["text"])
        rank = (bool(DATE_LABEL.search(text)), -region["bounds"]["top"])
        for pattern, decode in ((DATE, date_value), (WORD_DATE, word_date_value)):
            for match in pattern.finditer(text):
                value = decode(match)
                if value is not None and (best_date is None or rank > best_date[0]):
                    best_date = rank, value

    return {"date": best_date[1] if best_date else None, "total": extract_total(regions)}


def extract_json(arguments):
    parser = argparse.ArgumentParser(description="Read one receipt's OCR regions and emit date and total candidates")
    parser.add_argument("regions_json", help="JSON from moonglyph-ocr --json, or - for stdin")
    args = parser.parse_args(arguments)
    if args.regions_json == "-":
        result = json.load(sys.stdin)
    else:
        result = json.loads(Path(args.regions_json).read_text(encoding="utf-8"))
    regions = result.get("regions") if isinstance(result, dict) else result
    if not isinstance(regions, list) or (isinstance(result, dict) and "error" in result):
        parser.error("expected one receipt's OCR regions")
    fields = extract(regions)
    print(json.dumps({name: str(value) if value is not None else None for name, value in fields.items()}))


def image_hashes(dataset):
    return {sha256(row["image"]["bytes"]).digest()
            for batch in dataset.iter_batches(batch_size=8, columns=["image"])
            for row in batch.to_pylist()}


def main():
    if sys.argv[1:2] == ["extract"]:
        extract_json(sys.argv[2:])
        return
    from PIL import Image, ImageOps
    import pyarrow.parquet as parquet
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("test_parquet", type=Path)
    parser.add_argument("ocr", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--fit-large", action="store_true",
                        help="scale scans beyond the OCR page limits to a 2400-pixel long edge")
    parser.add_argument("--limit", type=int, help="evaluate the first N receipts in archive order")
    parser.add_argument("--exclude-images-in", type=Path,
                        help="skip byte-identical images in another Parquet split and duplicate inputs")
    args = parser.parse_args()
    if args.limit is not None and args.limit < 1:
        parser.error("limit must be positive")
    args.output.mkdir()
    pages = {}
    resized = 0
    excluded = image_hashes(parquet.ParquetFile(args.exclude_images_in)) if args.exclude_images_in else None
    dataset = parquet.ParquetFile(args.test_parquet)
    for batch in dataset.iter_batches(batch_size=8, columns=["image", "entities"]):
        for row in batch.to_pylist():
            data = row["image"]["bytes"]
            if excluded is not None:
                signature = sha256(data).digest()
                if signature in excluded:
                    continue
                excluded.add(signature)
            path = args.output.resolve() / f"{len(pages):04d}.png"
            with Image.open(BytesIO(data)) as source:
                image = ImageOps.exif_transpose(source).convert("RGB")
                if args.fit_large and (max(image.size) > 32768 or image.width * image.height > 16_000_000):
                    image.thumbnail((2400, 2400), Image.Resampling.LANCZOS)
                    resized += 1
                image.save(path)
            pages[str(path)] = {field: row["entities"][field] for field in ("date", "total")}
            if args.limit == len(pages):
                break
        if args.limit == len(pages):
            break
    manifest = args.output / "paths.json"
    if not pages or (args.limit is not None and args.limit != len(pages)):
        raise ValueError(f"only {len(pages)} receipts available after selection")
    manifest.write_text(json.dumps(list(pages)), encoding="utf-8")
    (args.output / "references.json").write_text(json.dumps(pages, ensure_ascii=False), encoding="utf-8")
    log = args.output / "ocr.ndjson"
    with log.open("w", encoding="utf-8") as sink:
        # The batch format reports page errors as rows and exits nonzero if any failed.
        exit_code = subprocess.run([args.ocr, "--preset", "form", "--batch", manifest], stdout=sink).returncode
    with log.open(encoding="utf-8") as source:
        rows = {row["image"]: row for row in map(json.loads, source)}
    if rows.keys() != pages.keys() or (exit_code and not any("error" in row for row in rows.values())):
        raise ValueError("OCR batch results do not match the SROIE images")
    counts = {"date": Counter(), "total": Counter()}
    for path, entities in pages.items():
        truth = {"date": reference_date(entities["date"]), "total": amount_value(entities["total"])}
        prediction = extract(rows[path].get("regions", []))
        for field, value in truth.items():
            counts[field]["unscored_reference"] += value is None
            if value is not None:
                counts[field].update(scored=1, exact=prediction[field] == value,
                                     missing=prediction[field] is None)
    print(json.dumps({"pages": len(pages), "resized": resized,
                      "ocr_errors": sum("error" in row for row in rows.values()), "fields": counts}, indent=2))


if __name__ == "__main__":
    main()
