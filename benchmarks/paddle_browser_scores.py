"""Summarize per-language OCR quality and cold/warm browser latency."""

import argparse
from collections import Counter
import json
from math import ceil
from pathlib import Path
from statistics import median

from rapidfuzz.distance import Levenshtein
from release_scores import normalize


def percentile(values, ratio):
    values = sorted(values)
    return values[ceil(len(values) * ratio) - 1] if values else None


def summarize(result):
    reports = {}
    for engine in ("moonglyph", "paddle"):
        trials = result[engine]
        cases = result["cases"]
        if not trials or any(len(trial["rows"]) != len(cases) for trial in trials):
            raise ValueError(f"Malformed browser log for {engine}")
        groups = {}
        page_cer = {}
        for case, row in zip(cases, trials[0]["rows"], strict=True):
            expected = normalize(case["reference"])
            if not expected:
                raise ValueError(f"Missing reference for {case['image']}")
            actual = normalize(" ".join(region["text"] for region in row["regions"]))
            edits = Levenshtein.distance(expected, actual)
            groups.setdefault(case["language"], Counter()).update(
                images=1, characters=len(expected), edits=edits,
                empty=not actual,
            )
            page_cer.setdefault(case["language"], []).append(edits / len(expected))
        warm = [row["duration_ms"] for trial in trials for row in trial["rows"][1:]]
        memory = [trial["memory"] for trial in trials if "memory" in trial]
        reports[engine] = {
            "languages": {
                language: {
                    **values,
                    "cer": values["edits"] / values["characters"],
                    "page_cer_p50": median(page_cer[language]),
                    "page_cer_p95": percentile(page_cer[language], 0.95),
                }
                for language, values in groups.items()
            },
            "init_ms": median(trial["startup_ms"] for trial in trials),
            "first_image_ms": median(trial["startup_ms"] + trial["rows"][0]["duration_ms"] for trial in trials),
            "warm_p50_ms": median(warm) if warm else None,
            "warm_p95_ms": percentile(warm, 0.95),
        }
        if memory:
            reports[engine]["memory"] = memory
    return reports


def intersection_over_union(expected, boxes):
    if not boxes:
        return 0.0
    left, top, right, bottom = expected
    a = min(box["left"] for box in boxes)
    b = min(box["top"] for box in boxes)
    c = max(box["right"] for box in boxes)
    d = max(box["bottom"] for box in boxes)
    intersection = max(0, min(right, c) - max(left, a)) * max(0, min(bottom, d) - max(top, b))
    union = (right - left) * (bottom - top) + (c - a) * (d - b) - intersection
    return intersection / union if union > 0 else 0.0


def score_answer_fields(result, manifest):
    if [case["image"] for case in manifest] != [case["image"] for case in result["cases"]]:
        raise ValueError("Field annotation manifest does not match the OCR log")
    report = {}
    for engine in ("moonglyph", "paddle"):
        counts = Counter()
        for case, record in zip(manifest, result[engine][0]["rows"], strict=True):
            if case["language"] != "zh":
                continue
            for label in case["labels"]:
                if label["label"] != "answer":
                    continue
                expected = normalize(label["text"])
                if not expected:
                    continue
                left, top, right, bottom = label["box"]
                matches = []
                for region in record["regions"]:
                    bounds = region["bounds"]
                    x = (bounds["left"] + bounds["right"]) / 2
                    y = (bounds["top"] + bounds["bottom"]) / 2
                    if left <= x <= right and top <= y <= bottom:
                        matches.append((y, x, region["text"], bounds))
                matches.sort(key=lambda match: match[:3])
                actual = normalize(" ".join(text for _, _, text, _ in matches))
                iou = intersection_over_union(label["box"], [box for _, _, _, box in matches])
                counts.update(fields=1, located=bool(actual), exact=expected == actual,
                              field_box_iou_50=iou >= 0.5,
                              exact_and_field_box_iou_50=expected == actual and iou >= 0.5,
                              characters=len(expected), edits=Levenshtein.distance(expected, actual))
        report[engine] = counts
    return report


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("results", type=Path)
    parser.add_argument("--fields", type=Path, help="original manifest with XFUND field annotations")
    args = parser.parse_args()
    result = json.loads(args.results.read_text(encoding="utf-8"))
    report = summarize(result)
    if args.fields:
        report["fields"] = score_answer_fields(result, json.loads(args.fields.read_text(encoding="utf-8")))
    print(json.dumps(report, indent=2))


if __name__ == "__main__":
    main()
