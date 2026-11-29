"""Measure exact transcription and localization of annotated CORD receipt amounts."""

import argparse
from collections import Counter
import json
from pathlib import Path
import re
import subprocess
import unicodedata

import pyarrow.parquet as parquet


FIELDS = {
    "total.total_price", "sub_total.subtotal_price", "sub_total.tax_price",
    "total.cashprice", "total.changeprice", "total.creditcardprice",
}


def amount(text):
    return "".join(unicodedata.normalize("NFKC", text).split())


def bbox(quad):
    xs = [quad[f"x{i}"] for i in range(1, 5)]
    ys = [quad[f"y{i}"] for i in range(1, 5)]
    return min(xs), min(ys), max(xs), max(ys)


def read_cases(dataset, images):
    cases = {}
    for batch in parquet.ParquetFile(dataset).iter_batches(batch_size=16, columns=["ground_truth"]):
        for row in batch.to_pylist():
            truth = json.loads(row["ground_truth"])
            meta = truth["meta"]
            if meta["split"] != "test":
                raise ValueError("Expected the CORD v2 test split")
            path = str(images.resolve() / f"{meta['image_id']:03d}-0.png")
            fields = []
            for line in truth["valid_line"]:
                if line["category"] not in FIELDS:
                    continue
                tokens = [word for word in line["words"] if word["text"].strip()]
                if not tokens:
                    continue
                token = tokens[-1]
                reference = amount(token["text"])
                if re.fullmatch(r"-?\d[\d.,]*", reference):
                    fields.append((line["category"], reference, bbox(token["quad"])))
            cases[path] = fields
    return cases


def overlap(a, b):
    left, top, right, bottom = a
    x, y, r, d = b
    intersection = max(0, min(right, r) - max(left, x)) * max(0, min(bottom, d) - max(top, y))
    union = (right - left) * (bottom - top) + (r - x) * (d - y) - intersection
    return intersection / union if union > 0 else 0.0


def score(cases, records):
    counts = {name: Counter() for name in sorted(FIELDS)}
    for path, fields in cases.items():
        words = [
            (word["text"], tuple(word["bounds"][side] for side in ("left", "top", "right", "bottom")))
            for region in records[path].get("regions", [])
            for word in region.get("words", [])
        ]
        for name, reference, bounds in fields:
            left, top, right, bottom = bounds
            found = [(box[0], text, box) for text, box in words
                     if left <= (box[0] + box[2]) / 2 < right and top <= (box[1] + box[3]) / 2 < bottom]
            predicted = amount("".join(text for _, text, _ in sorted(found)))
            counts[name].update(fields=1, located=bool(found), exact=predicted == reference,
                                box_iou_50=any(overlap(bounds, box) >= 0.5 for _, _, box in found))
    return counts


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("test_parquet", type=Path)
    parser.add_argument("upright_images", type=Path)
    parser.add_argument("ocr", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--beam", action="store_true")
    args = parser.parse_args()
    cases = read_cases(args.test_parquet, args.upright_images)
    args.output.mkdir(parents=True, exist_ok=True)
    paths = args.output / "paths.json"
    paths.write_text(json.dumps(list(cases)), encoding="utf-8")
    command = [args.ocr, "--words", "--batch", paths]
    if args.beam:
        command.append("--beam")
    output = subprocess.run(command, check=True, text=True,
                            stdout=subprocess.PIPE).stdout
    (args.output / "ocr.ndjson").write_text(output, encoding="utf-8")
    records = {row["image"]: row for row in map(json.loads, output.splitlines())}
    if records.keys() != cases.keys():
        raise ValueError("OCR results do not match the receipt manifest")
    print(json.dumps(score(cases, records), indent=2))


if __name__ == "__main__":
    main()
