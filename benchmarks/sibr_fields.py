"""Evaluate Chinese invoice fields on SIBR medical and hotel receipts."""

import argparse
from collections import Counter, defaultdict
from datetime import date, time as clock_time
from decimal import Decimal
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

TOTAL_FIELD = "合计金额"
TOTAL_LABELS = (
    {"价税合计(小写)", "价税合计小写", "合计金额(小写)", "金额合计(小写)", "合计(小写)", "合计小写"},
    {"价税合计", "合计金额", "金额合计", "费用合计", "收费总金额", "收款总金额", "总金额", "总合计"},
    {"合计"},
)

DATE_LABELS = {
    "开票日期": "开票日期", "开票时间": "开票日期", "开具日期": "开票日期",
    "开具时间": "开票日期", "发票日期": "开票日期",
    "收费日期": "收费日期", "收费时间": "收费日期",
}


def normalized(text):
    return "".join(unicodedata.normalize("NFKC", text).split())


def linked_answers(document):
    entities = {entry["id"]: entry for entry in document["form"]}
    for entity in entities.values():
        if entity["label"] != "question":
            continue
        values = set()
        for link in entity["linking"]:
            if link["type"] != "inter" or entity["id"] not in link["id"]:
                continue
            for linked_id in link["id"]:
                linked = entities.get(linked_id)
                if linked is not None and linked["label"] == "answer":
                    values.add(normalized(linked["text"]))
        yield normalized(entity["text"]).rstrip(":"), values


def reference_fields(document):
    references = defaultdict(set)
    for label, values in linked_answers(document):
        if label in LABELS:
            references[LABELS[label]].update(values)
    # Masked, nonnumeric and conflicting answers have no single exact numeric reference.
    eligible = {}
    for field, values in references.items():
        if len(values) == 1:
            value = next(iter(values))
            if re.fullmatch(r"[0-9]+", value):
                eligible[field] = value
    return eligible, len(references) - len(eligible)


def reference_total(document):
    links = list(linked_answers(document))
    for labels in TOTAL_LABELS:
        matches = [values for label, values in links if label.removesuffix("(元)") in labels]
        if not matches:
            continue
        answers = [value for values in matches for value in values]
        amounts = set()
        for answer in answers:
            amount = answer.replace("¥", "").removesuffix("元").replace("−", "-")
            if not re.fullmatch(r"-?(?:[0-9]+|[0-9]{1,3}(?:,[0-9]{3})+)(?:\.[0-9]{1,2})?", amount):
                return {}, 1
            value = Decimal(amount.replace(",", ""))
            amounts.add(format(value or Decimal(0), ".2f"))
        if len(amounts) == 1 and all(matches):
            return {TOTAL_FIELD: amounts.pop()}, 0
        return {}, 1
    return {}, 0


def date_answer(answer):
    month = re.fullmatch(r"([0-9]{4})(?:[-/.]([0-9]{1,2})|年([0-9]{1,2})月)", answer)
    if month:
        year, western, chinese = month.groups()
        try:
            return date(int(year), int(western or chinese), 1).isoformat()[:7]
        except ValueError:
            return None
    stamp = r"(?:T?([0-9]{2}:[0-9]{2}(?::[0-9]{2})?))?"
    for pattern in (r"([0-9]{4})([0-9]{2})([0-9]{2})",
                    r"([0-9]{4})年([0-9]{1,2})月([0-9]{1,2})日",
                    r"([0-9]{4})(?P<sep>[-/.])([0-9]{1,2})(?P=sep)([0-9]{1,2})"):
        parts = re.fullmatch(pattern + stamp, answer)
        if parts:
            year, month, day, timestamp = (part for part in parts.groups() if part not in ("-", "/", "."))
            try:
                if timestamp:
                    clock_time.fromisoformat(timestamp)
                return date(int(year), int(month), int(day)).isoformat()
            except ValueError:
                return None
    return None


def reference_dates(document):
    references = defaultdict(set)
    for label, answers in linked_answers(document):
        if label in DATE_LABELS:
            references[DATE_LABELS[label]].update({date_answer(answer) for answer in answers} or {None})
    eligible = {field: next(iter(values)) for field, values in references.items()
                if len(values) == 1 and None not in values}
    return eligible, len(references) - len(eligible)


def cases(dataset, split, read_reference=reference_fields, document_kind="medical"):
    prefix = {"medical": "med-", "hotel": "hot-"}[document_kind]
    names = (dataset / f"{split}.txt").read_text(encoding="utf-8").splitlines()
    references = {}
    excluded = 0
    with zipfile.ZipFile(dataset / "label.zip") as archive:
        for name in names:
            member = Path(name.strip())
            if not member.name.startswith(prefix):
                continue
            references[member.stem], omissions = read_reference(json.loads(archive.read(member.as_posix())))
            excluded += omissions
    if not references:
        raise ValueError(f"No {document_kind} receipts in the requested SIBR split")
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


def numeric_tokens(line):
    """Find decimal OCR tokens without joining digits across a space boundary."""
    pattern = r"(?<![0-9.,])[-−]?(?:[0-9]{1,3}(?:,[0-9]{3})+|[0-9]+)\.[0-9]{1,2}(?![0-9.,])"
    for token in re.findall(pattern, unicodedata.normalize("NFKC", line)):
        yield Decimal(token.replace(",", "").replace("−", "-"))


def score(references, records, predictions=None, totals=False, dates=False):
    result = defaultdict(Counter)
    for name, expected in references.items():
        lines = records[name].get("regions", [])
        fields = extract(lines) if predictions is None else predictions[name]
        text = [line["text"] for line in lines]
        amounts = {value for line in text for value in numeric_tokens(line)} if totals else set()
        for field, value in expected.items():
            count = result[field]
            count["reference"] += 1
            value_in_ocr = False
            if totals:
                value_in_ocr = Decimal(value) in amounts
                count["decimal_in_ocr"] += value_in_ocr
            elif not dates:
                pattern = r"(?<![0-9])" + re.escape(value) + r"(?![0-9])"
                value_in_ocr = any(re.search(pattern, normalized(line)) for line in text)
                count["value_in_ocr"] += value_in_ocr
            actual = fields.get(field)
            outcome = "missing" if actual is None else "exact" if actual == value else "incorrect"
            count[outcome] += 1
            if value_in_ocr:
                evidence = "decimal" if totals else "value"
                count[f"{outcome}_when_{evidence}_in_ocr"] += 1
        for field in fields.keys() - expected.keys():
            result[field]["unscored_prediction"] += 1
    return result


def read_predictions(path, references, totals, dates):
    with path.open(encoding="utf-8") as source:
        rows = list(map(json.loads, source))
    predictions = {
        Path(row["image"]).stem: {
            field: value for field, value in ({} if "error" in row else row["fields"]).items()
            if (field == TOTAL_FIELD) == totals and (field in DATE_LABELS.values()) == dates
        }
        for row in rows
    }
    if len(rows) != len(references) or predictions.keys() != references.keys():
        raise ValueError("Field predictions do not match the requested SIBR split")
    return predictions


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("dataset", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--ocr", type=Path, help="run the native OCR binary before scoring")
    parser.add_argument("--recognizer-model", type=Path)
    parser.add_argument("--split", choices=("train", "test"), default="test")
    parser.add_argument("--document-kind", choices=("medical", "hotel"), default="medical")
    parser.add_argument("--fields-ndjson", type=Path,
                        help="score external {image, fields} records instead of the Python example")
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--totals", action="store_true", help="score numeric invoice totals")
    mode.add_argument("--dates", action="store_true", help="score printed issue and charge dates")
    parser.add_argument("--verify-fields-ndjson", type=Path,
                        help="retain only values that agree with these independent predictions")
    args = parser.parse_args()
    if (args.totals or args.dates) and not args.fields_ndjson:
        parser.error("--totals and --dates require --fields-ndjson")
    if args.verify_fields_ndjson and not args.fields_ndjson:
        parser.error("--verify-fields-ndjson requires --fields-ndjson")
    reader = reference_dates if args.dates else reference_total if args.totals else reference_fields
    references, excluded = cases(args.dataset, args.split, reader, args.document_kind)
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
        predictions = read_predictions(args.fields_ndjson, references, args.totals, args.dates)
    if args.verify_fields_ndjson:
        verified = read_predictions(args.verify_fields_ndjson, references, args.totals, args.dates)
        predictions = {
            name: {field: value for field, value in fields.items() if verified[name].get(field) == value}
            for name, fields in predictions.items()
        }
    fields = score(references, records, predictions, totals=args.totals, dates=args.dates)
    total = sum(fields.values(), Counter())
    print(json.dumps({
        "split": args.split, "document_kind": args.document_kind, "images": len(references),
        "images_with_reference": sum(bool(fields) for fields in references.values()),
        "ineligible_reference_values": excluded,
        "ocr_errors": sum("error" in row for row in rows),
        "ocr_seconds": elapsed, "total": total, "fields": fields,
    }, ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()
