"""Evaluate an example receipt pipeline that uses only full-page OCR output."""

import argparse
from collections import Counter
from datetime import date
from decimal import Decimal, InvalidOperation
from io import BytesIO
import json
from pathlib import Path
import re
import subprocess
import unicodedata

from PIL import Image, ImageOps
import pyarrow.parquet as parquet


DATE = re.compile(r"(?<!\d)(\d{1,4})\s*[/.-]\s*(\d{1,2})\s*[/.-]\s*(\d{1,4})(?!\d)")
DATE_LABEL = re.compile(r"\bDATE\b")
AMOUNT = re.compile(r"(?<![\d.,])(?:\d{1,3}(?:,\d{3})+|\d+)\.\d{2}(?![\d.])")
TOTAL_LABEL = re.compile(r"\b(?:GRAND\s*TOTAL|NET\s*TOTAL|AMOUNT\s*DUE|TOTAL\s*DUE|TOTAL)\b")
OTHER_TOTAL = re.compile(r"\b(?:SUB\s*TOTAL|TAX|SAVINGS|DISCOUNT|CHANGE|QTY|ROUNDING)\b")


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


def amount_value(text):
    try:
        value = Decimal(normalize(text).removeprefix("RM").strip().replace(",", ""))
    except InvalidOperation:
        return None
    return value if value.is_finite() else None


def regions_to_right(regions, index):
    """Find OCR fragments to the right of the current label on its visual row."""
    label = regions[index]["bounds"]
    for j, region in enumerate(regions):
        box = region["bounds"]
        overlap = min(label["bottom"], box["bottom"]) - max(label["top"], box["top"])
        height = min(label["bottom"] - label["top"], box["bottom"] - box["top"])
        if j != index and box["left"] >= label["right"] and height > 0 and 2 * overlap >= height:
            yield region


def extract(regions):
    best_date = None
    best_total = None
    for region in regions:
        text = normalize(region["text"])
        for match in DATE.finditer(text):
            value = date_value(match)
            if value is None:
                continue
            rank = (bool(DATE_LABEL.search(text)), -region["bounds"]["top"])
            if best_date is None or rank > best_date[0]:
                best_date = rank, value

    for i, region in enumerate(regions):
        text = normalize(region["text"])
        label = TOTAL_LABEL.search(text)
        if not label or OTHER_TOTAL.search(text[:label.end()]):
            continue
        priority = label.group() != "TOTAL"
        candidates = [(text[label.end():], region, True)]
        candidates.extend((normalize(item["text"]), item, False) for item in regions_to_right(regions, i))
        for candidate, source, same_region in candidates:
            amounts = AMOUNT.findall(candidate)
            if not amounts:
                continue
            rank = (priority, same_region, source["bounds"]["top"], source["bounds"]["right"])
            if best_total is None or rank > best_total[0]:
                best_total = rank, amount_value(amounts[-1])

    return {"date": best_date[1] if best_date else None, "total": best_total[1] if best_total else None}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("test_parquet", type=Path)
    parser.add_argument("ocr", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--fit-large", action="store_true",
                        help="scale scans beyond the OCR page limits to a 2400-pixel long edge")
    args = parser.parse_args()
    args.output.mkdir()
    pages = {}
    resized = 0
    dataset = parquet.ParquetFile(args.test_parquet)
    for batch in dataset.iter_batches(batch_size=8, columns=["image", "entities"]):
        for row in batch.to_pylist():
            path = args.output.resolve() / f"{len(pages):04d}.png"
            with Image.open(BytesIO(row["image"]["bytes"])) as source:
                image = ImageOps.exif_transpose(source).convert("RGB")
                if args.fit_large and (max(image.size) > 32768 or image.width * image.height > 16_000_000):
                    image.thumbnail((2400, 2400), Image.Resampling.LANCZOS)
                    resized += 1
                image.save(path)
            pages[str(path)] = row["entities"]
    manifest = args.output / "paths.json"
    manifest.write_text(json.dumps(list(pages)), encoding="utf-8")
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
        date = DATE.fullmatch(normalize(entities["date"]))
        truth = {"date": date_value(date) if date else None, "total": amount_value(entities["total"])}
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
