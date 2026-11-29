"""Compare Tiny and Small recognizers on a fixed set of IAM line images."""

import argparse
from concurrent.futures import ThreadPoolExecutor
import json
import os
from pathlib import Path
from statistics import median
import subprocess
from time import perf_counter

from rapidfuzz.distance import Levenshtein

from document_inputs import IAM, fetch_manifest, handwriting_case
from release_scores import normalize, recognized_text


REVISION = "fbdad97500ce54635c0d1ba306bf535cb40656cf"


def evaluate(cases, output):
    rows = list(map(json.loads, output.splitlines()))
    if [row["image"] for row in rows] != [case["image"] for case in cases]:
        raise ValueError("OCR results do not match the input manifest")
    reference = [normalize(case["reference"]) for case in cases]
    prediction = [normalize(recognized_text(row)) for row in rows]
    return {
        "characters": sum(map(len, reference)),
        "edits": sum(Levenshtein.distance(a, b) for a, b in zip(reference, prediction, strict=True)),
        "exact_lines": sum(a == b for a, b in zip(reference, prediction, strict=True)),
        "empty_lines": prediction.count(""),
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("ocr_binary", type=Path)
    parser.add_argument("runtime", type=Path)
    parser.add_argument("detector", type=Path)
    parser.add_argument("tiny_recognizer", type=Path)
    parser.add_argument("small_recognizer", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    directory = args.output.resolve()
    directory.mkdir()
    samples = fetch_manifest(IAM, "test", 48, REVISION, offset=512)
    with ThreadPoolExecutor(max_workers=6) as pool:
        cases = list(pool.map(lambda sample: handwriting_case(directory, sample), samples))
    manifest = directory / "paths.json"
    manifest.write_text(json.dumps([case["image"] for case in cases]), encoding="utf-8")

    models = {"tiny": args.tiny_recognizer, "small": args.small_recognizer}
    environment = {**os.environ, "MOONBIT_OCR_DETECTOR_CENTERED": "1"}
    elapsed = {name: [] for name in models}
    quality = {}
    for trial, order in enumerate((tuple(models), tuple(reversed(models)))):
        for name in order:
            command = [args.ocr_binary.resolve(), "--model", args.runtime, args.detector, models[name],
                       "--preset", "document", "--batch", manifest]
            start = perf_counter()
            result = subprocess.run(command, check=True, env=environment, text=True, capture_output=True)
            elapsed[name].append(perf_counter() - start)
            (directory / f"{name}-{trial}.ndjson").write_text(result.stdout, encoding="utf-8")
            scores = evaluate(cases, result.stdout)
            if name in quality and scores != quality[name]:
                raise ValueError(f"{name} produced different quality results on repeat")
            quality[name] = scores
    for name, scores in quality.items():
        scores.update(recognizer_bytes=models[name].stat().st_size, batch_median_seconds=median(elapsed[name]))
    print(json.dumps({"lines": len(cases), "models": quality}, indent=2))


if __name__ == "__main__":
    main()
