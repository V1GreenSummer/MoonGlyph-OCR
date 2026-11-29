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
        for case, row in zip(cases, trials[0]["rows"], strict=True):
            expected = normalize(case["reference"])
            actual = normalize(" ".join(region["text"] for region in row["regions"]))
            groups.setdefault(case["language"], Counter()).update(
                images=1, characters=len(expected), edits=Levenshtein.distance(expected, actual),
                empty=not actual,
            )
        warm = [row["duration_ms"] for trial in trials for row in trial["rows"][1:]]
        reports[engine] = {
            "languages": {
                language: {**values, "cer": values["edits"] / values["characters"]}
                for language, values in groups.items()
            },
            "init_ms": median(trial["startup_ms"] for trial in trials),
            "first_image_ms": median(trial["startup_ms"] + trial["rows"][0]["duration_ms"] for trial in trials),
            "warm_p50_ms": median(warm) if warm else None,
            "warm_p95_ms": percentile(warm, 0.95),
        }
    return reports


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("results", type=Path)
    args = parser.parse_args()
    report = summarize(json.loads(args.results.read_text(encoding="utf-8")))
    print(json.dumps(report, indent=2))


if __name__ == "__main__":
    main()
