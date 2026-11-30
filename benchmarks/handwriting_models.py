"""Compare recognizers on fixed English or Chinese handwriting line images."""

import argparse
from concurrent.futures import ThreadPoolExecutor
from hashlib import sha256
import json
import os
from pathlib import Path
from statistics import median
import subprocess
from time import perf_counter
from unicodedata import normalize as unicode_normalize

from rapidfuzz.distance import Levenshtein

from document_inputs import IAM, fetch_manifest, handwriting_case, save_image
from release_scores import normalize, recognized_text


DATASETS = {
    "iam": (IAM, "fbdad97500ce54635c0d1ba306bf535cb40656cf", (512,), 48, "eng"),
    "casia": (
        "Teklia/CASIA-HWDB2-line", "2974a15ceab0657047a28d2a71b76bd7544d4663",
        tuple(range(512, 9473, 1280)), 16, "chi_sim",
    ),
}
CASIA_PARQUET_SHA256 = "5ebead0104bc49952468ac98a65f6852c7a27b13fbb2c0603e79ded73610d02a"


def normalize_chinese(text):
    return "".join(unicode_normalize("NFC", text).split())


def evaluate(cases, rows, normalize_text):
    if [row["image"] for row in rows] != [case["image"] for case in cases]:
        raise ValueError("OCR results do not match the input manifest")
    reference = [normalize_text(case["reference"]) for case in cases]
    prediction = [normalize_text(recognized_text(row)) for row in rows]
    return {
        "characters": sum(map(len, reference)),
        "edits": sum(Levenshtein.distance(a, b) for a, b in zip(reference, prediction, strict=True)),
        "exact_lines": sum(a == b for a, b in zip(reference, prediction, strict=True)),
        "empty_lines": prediction.count(""),
    }


def widest_regions(rows):
    for row in rows:
        region = max(
            row.get("regions", []),
            key=lambda region: (region["bounds"]["right"] - region["bounds"]["left"], region["confidence"]),
            default=None,
        )
        yield {**row, "regions": [region] if region else []}


def tesseract_lines(cases, binary, language, tessdata):
    command = [binary.resolve(), "-l", language, "--psm", "7"]
    if tessdata:
        command.extend(["--tessdata-dir", tessdata.resolve()])
    rows = []
    for case in cases:
        text = subprocess.run(
            [*command, case["image"], "stdout"], check=True, text=True, capture_output=True,
        ).stdout
        rows.append({"image": case["image"], "text": text})
    return rows


def casia_cases(parquet_path, directory, offsets, length):
    import pyarrow.parquet as parquet

    digest = sha256()
    with parquet_path.open("rb") as source:
        for chunk in iter(lambda: source.read(1024 * 1024), b""):
            digest.update(chunk)
    if digest.hexdigest() != CASIA_PARQUET_SHA256:
        raise ValueError("CASIA test parquet does not match the pinned revision")
    indices = [row for offset in offsets for row in range(offset, offset + length)]
    cases = []
    start = 0
    for batch in parquet.ParquetFile(parquet_path).iter_batches(batch_size=128, columns=["image", "text"]):
        end = start + batch.num_rows
        for index in indices[len(cases):]:
            if index >= end:
                break
            row = index - start
            image = directory / f"handwriting-{index:05}.png"
            save_image(batch.column(0)[row].as_py()["bytes"], image)
            cases.append({"image": str(image), "reference": batch.column(1)[row].as_py()})
        if len(cases) == len(indices):
            return cases
        start = end
    raise ValueError("CASIA test parquet ended before all selected lines")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("ocr_binary", type=Path)
    parser.add_argument("runtime", type=Path)
    parser.add_argument("detector", type=Path)
    parser.add_argument("tiny_recognizer", type=Path)
    parser.add_argument("small_recognizer", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--dataset", choices=DATASETS, default="iam")
    parser.add_argument("--preset", choices=("document", "line"), default="document")
    parser.add_argument("--recover-empty", action="store_true")
    parser.add_argument("--medium-recognizer", type=Path, help="optional ONNX model with embedded alphabet")
    parser.add_argument("--test-parquet", type=Path, help="fixed CASIA test.parquet")
    parser.add_argument("--casia-confirmation", action="store_true",
                        help="use a disjoint set of Chinese rows within the same test split")
    parser.add_argument("--tesseract", type=Path)
    parser.add_argument("--tessdata", type=Path)
    args = parser.parse_args()
    if args.tessdata and not args.tesseract:
        parser.error("--tessdata requires --tesseract")
    if args.dataset == "casia" and args.test_parquet is None:
        parser.error("--test-parquet is required for --dataset casia")
    if args.dataset == "iam" and (args.test_parquet or args.casia_confirmation):
        parser.error("--test-parquet and --casia-confirmation apply to --dataset casia")
    directory = args.output.resolve()
    directory.mkdir()
    dataset, revision, offsets, length, language = DATASETS[args.dataset]
    if args.casia_confirmation:
        offsets = tuple(offset + 640 for offset in offsets)
    normalize_text = normalize_chinese if args.dataset == "casia" else normalize
    if args.test_parquet:
        cases = casia_cases(args.test_parquet, directory, offsets, length)
    else:
        samples = fetch_manifest(dataset, "test", length, revision, offset=offsets[0])
        with ThreadPoolExecutor(max_workers=6) as pool:
            cases = list(pool.map(lambda sample: handwriting_case(directory, sample), samples))
    (directory / "cases.json").write_text(json.dumps(cases, ensure_ascii=False), encoding="utf-8")
    manifest = directory / "paths.json"
    manifest.write_text(json.dumps([case["image"] for case in cases]), encoding="utf-8")

    models = {"tiny": args.tiny_recognizer, "small": args.small_recognizer}
    if args.medium_recognizer:
        models["medium"] = args.medium_recognizer
    environment = {**os.environ, "MOONBIT_OCR_DETECTOR_CENTERED": "1"}
    elapsed = {name: [] for name in models}
    quality = {}
    widest = {}
    for trial, order in enumerate((tuple(models), tuple(reversed(models)))):
        for name in order:
            command = [args.ocr_binary.resolve(), "--model", args.runtime, args.detector, models[name],
                       "--preset", args.preset, "--batch", manifest]
            if args.recover_empty:
                command.append("--recover-empty")
            start = perf_counter()
            result = subprocess.run(command, check=True, env=environment, text=True, capture_output=True)
            elapsed[name].append(perf_counter() - start)
            (directory / f"{name}-{trial}.ndjson").write_text(result.stdout, encoding="utf-8")
            rows = list(map(json.loads, result.stdout.splitlines()))
            scores = evaluate(cases, rows, normalize_text)
            if name in quality and scores != quality[name]:
                raise ValueError(f"{name} produced different quality results on repeat")
            quality[name] = scores
            if args.dataset == "casia" and args.preset == "document" and trial == 0:
                widest[name] = evaluate(cases, list(widest_regions(rows)), normalize_text)
    for name, scores in quality.items():
        scores.update(recognizer_bytes=models[name].stat().st_size, batch_median_seconds=median(elapsed[name]))
    if args.tesseract:
        rows = tesseract_lines(cases, args.tesseract, language, args.tessdata)
        (directory / "tesseract.ndjson").write_text(
            "".join(json.dumps(row, ensure_ascii=False) + "\n" for row in rows), encoding="utf-8",
        )
        quality["tesseract"] = evaluate(cases, rows, normalize_text)
    report = {"dataset": dataset, "revision": revision, "offsets": offsets,
              "preset": args.preset, "recover_empty": args.recover_empty,
              "lines": len(cases), "models": quality}
    if widest:
        report["widest_region_only"] = widest
    print(json.dumps(report, indent=2))


if __name__ == "__main__":
    main()
