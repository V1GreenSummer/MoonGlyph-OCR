"""Evaluate Chinese identifier extraction on the SIBR medical-invoice split."""

import argparse
from collections import Counter, defaultdict
import json
from pathlib import Path
import re
import shutil
import subprocess
import sys
import time
import unicodedata
import zipfile

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "examples"))
from chinese_invoice_fields import extract


LABELS = {
    "发票代码": "发票代码",
    "发票号码": "发票号码",
    "发票号": "发票号码",
    "票据代码": "票据代码",
    "票据号码": "票据号码",
    "票据号": "票据号码",
    "电子票据代码": "电子票据代码",
    "电子票据号码": "电子票据号码",
}


def normalized(text):
    return "".join(unicodedata.normalize("NFKC", text).split())


def reference_fields(document):
    entities = {entry["id"]: entry for entry in document["form"]}
    references = defaultdict(set)
    for entity in entities.values():
        field = LABELS.get(normalized(entity["text"]).rstrip(":"))
        if field is None or entity["label"] != "question":
            continue
        values = references[field]
        for link in entity["linking"]:
            if link["type"] != "inter" or entity["id"] not in link["id"]:
                continue
            for linked_id in link["id"]:
                linked = entities.get(linked_id)
                if linked is not None and linked["label"] == "answer":
                    values.add(normalized(linked["text"]))
    # Masked, nonnumeric and conflicting answers have no single exact numeric reference.
    eligible = {}
    for field, values in references.items():
        if len(values) == 1:
            value = next(iter(values))
            if re.fullmatch(r"[0-9]+", value):
                eligible[field] = value
    return eligible, len(references) - len(eligible)


def cases(dataset, split):
    names = (dataset / f"{split}.txt").read_text(encoding="utf-8").splitlines()
    references = {}
    excluded = 0
    with zipfile.ZipFile(dataset / "label.zip") as archive:
        for name in names:
            member = Path(name.strip())
            if not member.name.startswith("med-"):
                continue
            references[member.stem], omissions = reference_fields(json.loads(archive.read(member.as_posix())))
            excluded += omissions
    if not references:
        raise ValueError("No medical invoices in the requested SIBR split")
    return references, excluded


def run_ocr(ocr, recognizer, output, dataset, references):
    paths = []
    with zipfile.ZipFile(dataset / "images.zip") as archive:
        members = {Path(name).stem: name for name in archive.namelist()
                   if Path(name).suffix.lower() in {".jpg", ".jpeg", ".png"}}
        images = output / "images"
        images.mkdir(exist_ok=True)
        for name in references:
            member = members[name]
            path = images / Path(member).name
            if not path.exists():
                with archive.open(member) as source, path.open("wb") as target:
                    shutil.copyfileobj(source, target)
            paths.append(str(path.resolve()))
    manifest = output / "paths.json"
    manifest.write_text(json.dumps(paths), encoding="utf-8")
    command = [str(ocr.resolve()), "--preset", "form", "--batch", str(manifest.resolve())]
    if recognizer:
        command.extend(["--recognizer-model", str(recognizer.resolve())])
    started = time.monotonic()
    with (output / "ocr.ndjson").open("w", encoding="utf-8") as target:
        completed = subprocess.run(command, stdout=target)
    if completed.returncode not in (0, 1):
        completed.check_returncode()
    return time.monotonic() - started


def score(references, records, predictions=None):
    result = defaultdict(Counter)
    for name, expected in references.items():
        lines = records[name].get("regions", [])
        fields = extract(lines) if predictions is None else predictions[name]
        text = [normalized(line["text"]) for line in lines]
        for field, value in expected.items():
            count = result[field]
            count["reference"] += 1
            value_in_ocr = any(re.search(r"(?<![0-9])" + value + r"(?![0-9])", line) for line in text)
            count["value_in_ocr"] += value_in_ocr
            actual = fields.get(field)
            outcome = "missing" if actual is None else "exact" if actual == value else "incorrect"
            count[outcome] += 1
            if value_in_ocr:
                count[f"{outcome}_when_value_in_ocr"] += 1
        for field in fields.keys() - expected.keys():
            result[field]["unscored_prediction"] += 1
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("dataset", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--ocr", type=Path, help="run the native OCR binary before scoring")
    parser.add_argument("--recognizer-model", type=Path)
    parser.add_argument("--split", choices=("train", "test"), default="test")
    parser.add_argument("--fields-ndjson", type=Path,
                        help="score external {image, fields} records instead of the Python example")
    args = parser.parse_args()
    references, excluded = cases(args.dataset, args.split)
    elapsed = None
    if args.ocr:
        args.output.mkdir(parents=True, exist_ok=True)
        elapsed = run_ocr(args.ocr, args.recognizer_model, args.output, args.dataset, references)
    with (args.output / "ocr.ndjson").open(encoding="utf-8") as source:
        rows = list(map(json.loads, source))
    records = {Path(row["image"]).stem: row for row in rows}
    if (len(rows) != len(references) or records.keys() != references.keys()
            or any("error" not in row and "regions" not in row for row in rows)):
        raise ValueError("OCR results do not match the requested SIBR split")
    predictions = None
    if args.fields_ndjson:
        with args.fields_ndjson.open(encoding="utf-8") as source:
            rows_with_fields = list(map(json.loads, source))
        predictions = {Path(row["image"]).stem: row["fields"] for row in rows_with_fields}
        if len(rows_with_fields) != len(references) or predictions.keys() != references.keys():
            raise ValueError("Field predictions do not match the requested SIBR split")
    fields = score(references, records, predictions)
    total = sum(fields.values(), Counter())
    print(json.dumps({
        "split": args.split, "images": len(references),
        "images_with_reference": sum(bool(fields) for fields in references.values()),
        "ineligible_reference_values": excluded,
        "ocr_errors": sum("error" in row for row in rows),
        "ocr_seconds": elapsed, "total": total, "fields": fields,
    }, ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()
