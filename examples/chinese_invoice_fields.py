"""Extract Chinese invoice identifiers from MoonGlyph OCR line JSON."""

import argparse
from collections import defaultdict
import json
import re
import sys
import unicodedata


FIELDS = {
    "电子票据代码": r"[0-9]{8,9}",
    "电子票据号码": r"[0-9]{10}",
    "发票代码": r"[0-9]{10}|[0-9]{12}",
    "发票号码": r"[0-9]{8,10}|[0-9]{12}|[0-9]{20}",
    "票据代码": r"[0-9]{5,12}",
    "票据号码": r"[0-9]{6,20}",
    "印刷序号": r"[0-9]{8,12}",
    "电子客票号码": r"[0-9]{13}",
    "车票号": r"[0-9]{3}[A-Z][0-9]{6}",
}
LABEL_ALIASES = {"发票号": "发票号码", "票据号": "票据号码", "车票号码": "车票号"}
LABELS = re.compile("|".join(sorted((*FIELDS, *LABEL_ALIASES), key=len, reverse=True)))
OTHER_FIELD = re.compile(r"原(?:电子)?(?:发票|票据|车票)|历史|关联|校对|医保|身份证|订单|电话|纳税人")
TRAILING_FIELD = re.compile(r"(?:收款日期|收费日期|开票日期|打印日期|收费时间|开票时间|校验码|收款人)[:：]")
RAIL_NUMBER = re.compile(r"[GDKTZCYSL][0-9]{1,4}")
STATION = re.compile(r"[一-鿿]{1,12}站")
SEAT = re.compile(r"[0-9]{1,2}车[0-9]{1,3}[A-F]?号?")


def compact(text):
    return "".join(unicodedata.normalize("NFKC", text).upper().split())


def identifier(text, pattern, separators=""):
    value = text.strip(":：#")
    if separators:
        value = value.translate(str.maketrans("", "", separators))
    return value if re.fullmatch(pattern, value) else None


def right_neighbor(regions, index, pattern, separators):
    box = regions[index][1]
    if box is None:
        return None
    height = box["bottom"] - box["top"]
    if height <= 0:
        return None
    center = (box["top"] + box["bottom"]) / 2
    candidates = []
    for other_index, (text, other) in enumerate(regions):
        if other_index == index or other is None:
            continue
        other_height = other["bottom"] - other["top"]
        gap = other["left"] - box["right"]
        offset = abs((other["top"] + other["bottom"]) / 2 - center)
        if (other_height > 0 and -height / 2 <= gap <= 8 * height
                and other["right"] > box["right"] and offset <= 0.7 * min(height, other_height)):
            candidates.append((gap, identifier(text, pattern, separators)))
    candidates.sort(key=lambda candidate: candidate[0])
    if candidates:
        nearest_gap, nearest_value = candidates[0]
        nearby = {value for gap, value in candidates if gap <= nearest_gap + height / 2}
        if len(nearby) == 1:
            return nearest_value
    return None


def rail_serial(regions):
    lines = {text for text, _ in regions}
    if not (
        any(RAIL_NUMBER.fullmatch(line) for line in lines)
        and sum(bool(STATION.fullmatch(line)) for line in lines) >= 2
        and any(SEAT.fullmatch(line) for line in lines)
    ):
        return None
    serials = {line for line in lines if re.fullmatch(FIELDS["车票号"], line)}
    return next(iter(serials)) if len(serials) == 1 else None


def extract(regions):
    """Return field labels and string identifiers for a single image or page."""
    lines = [(compact(region["text"]), region.get("bounds")) for region in regions]
    candidates = defaultdict(set)
    seen_labels = set()
    for index, (text, _) in enumerate(lines):
        labels = list(LABELS.finditer(text))
        for offset, label in enumerate(labels):
            previous_end = labels[offset - 1].end() if offset else 0
            if OTHER_FIELD.search(text[previous_end:label.end()]):
                continue
            field = LABEL_ALIASES.get(label.group(), label.group())
            seen_labels.add(field)
            next_start = labels[offset + 1].start() if offset + 1 < len(labels) else len(text)
            tail = TRAILING_FIELD.search(text, label.end(), next_start)
            value_end = tail.start() if tail else next_start
            suffix = text[label.end():value_end].strip(":：#")
            separators = "-‐‑–" if field == "电子客票号码" else ""
            value = identifier(suffix, FIELDS[field], separators)
            if not value and not suffix and not tail and len(labels) == 1:
                value = right_neighbor(lines, index, FIELDS[field], separators)
            if value:
                candidates[field].add(value)

    if "车票号" not in seen_labels:
        serial = rail_serial(lines)
        if serial:
            candidates["车票号"].add(serial)
    return {field: next(iter(values)) for field, values in candidates.items() if len(values) == 1}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("ocr_json", type=argparse.FileType("r", encoding="utf-8"),
                        help="a MoonGlyph OCR JSON file, or - for stdin")
    args = parser.parse_args()
    data = json.load(args.ocr_json)
    if isinstance(data, dict) and "pages" in data:
        result = [{"page": page["page"], "fields": extract(page["regions"])} for page in data["pages"]]
    else:
        result = extract(data["regions"] if isinstance(data, dict) else data)
    print(json.dumps(result, ensure_ascii=False))


if __name__ == "__main__":
    main()
