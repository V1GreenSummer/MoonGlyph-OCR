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
PARQUET_SHA256 = {
    "iam": "589e05a7db328287d380f33ebc566ebba43baf9f879eb7e102b2706a4212f61b",
    "casia": "5ebead0104bc49952468ac98a65f6852c7a27b13fbb2c0603e79ded73610d02a",
}


def normalize_chinese(text):
    return "".join(unicode_normalize("NFC", text).split())


def evaluate(cases, rows, normalize_text, *, count_words=False):
    if [row["image"] for row in rows] != [case["image"] for case in cases]:
        raise ValueError("OCR results do not match the input manifest")
    reference = [normalize_text(case["reference"]) for case in cases]
    prediction = [normalize_text(recognized_text(row)) for row in rows]
    scores = {
        "characters": sum(map(len, reference)),
        "edits": sum(Levenshtein.distance(a, b) for a, b in zip(reference, prediction, strict=True)),
        "exact_lines": sum(a == b for a, b in zip(reference, prediction, strict=True)),
        "empty_lines": prediction.count(""),
    }
    if count_words:
        ref_words = [text.split() for text in reference]
        pred_words = [text.split() for text in prediction]
        scores["words"] = sum(map(len, ref_words))
        scores["word_edits"] = sum(
            Levenshtein.distance(a, b) for a, b in zip(ref_words, pred_words, strict=True)
        )
    return scores


def widest_regions(rows):
    for row in rows:
        region = max(
            row.get("regions", []),
            key=lambda region: (region["bounds"]["right"] - region["bounds"]["left"], region["confidence"]),
            default=None,
        )
        yield {**row, "regions": [region] if region else []}


def reference_lines(cases, command, suffix=(), *, env=None):
    for case in cases:
        text = subprocess.run(
            [*command, case["image"], *suffix], env=env, check=True, text=True, capture_output=True,
        ).stdout
        yield {"image": case["image"], "text": text}


def parquet_cases(parquet_path, directory, offsets, length, dataset):
    import pyarrow.parquet as parquet

    digest = sha256()
    with parquet_path.open("rb") as source:
        for chunk in iter(lambda: source.read(1024 * 1024), b""):
            digest.update(chunk)
    if digest.hexdigest() != PARQUET_SHA256[dataset]:
        raise ValueError(f"{dataset} test parquet does not match the pinned revision")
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
    raise ValueError(f"{dataset} test parquet ended before all selected lines")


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
    parser.add_argument("--english-recognizer", type=Path, help="optional English PP-OCRv5 ONNX model")
    parser.add_argument("--test-parquet", type=Path, help="test.parquet at the pinned dataset revision")
    parser.add_argument("--iam-confirmation", action="store_true",
                        help="use disjoint blocks across the IAM test split")
    parser.add_argument("--casia-confirmation", action="store_true",
                        help="use a disjoint set of Chinese rows within the same test split")
    parser.add_argument("--ocrs", type=Path, nargs=3, metavar=("BINARY", "DETECTOR", "RECOGNIZER"),
                        help="score Ocrs with its detection and recognition models")
    parser.add_argument("--tesseract", type=Path)
    parser.add_argument("--tessdata", type=Path)
    args = parser.parse_args()
    if args.tessdata and not args.tesseract:
        parser.error("--tessdata requires --tesseract")
    if args.dataset == "casia" and args.test_parquet is None:
        parser.error("--test-parquet is required for --dataset casia")
    if args.casia_confirmation and args.dataset != "casia":
        parser.error("--casia-confirmation applies to --dataset casia")
    if (args.iam_confirmation or args.english_recognizer) and args.dataset != "iam":
        parser.error("--iam-confirmation and --english-recognizer apply to --dataset iam")
    if args.iam_confirmation and args.test_parquet is None:
        parser.error("--iam-confirmation requires --test-parquet")
    directory = args.output.resolve()
    directory.mkdir()
    dataset, revision, offsets, length, language = DATASETS[args.dataset]
    if args.casia_confirmation:
        offsets = tuple(offset + 640 for offset in offsets)
    if args.iam_confirmation:
        offsets = tuple(range(24, 2785, 120))
        length = 8
    count_words = args.dataset == "iam"
    normalize_text = normalize if count_words else normalize_chinese
    if args.test_parquet:
        cases = parquet_cases(args.test_parquet, directory, offsets, length, args.dataset)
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
    if args.english_recognizer:
        models["english"] = args.english_recognizer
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
            failures = sum("error" in row for row in rows)
            if failures:
                raise ValueError(f"{name} failed on {failures} of {len(cases)} input lines")
            scores = evaluate(cases, rows, normalize_text, count_words=count_words)
            if name in quality and scores != quality[name]:
                raise ValueError(f"{name} produced different quality results on repeat")
            quality[name] = scores
            if args.dataset == "casia" and args.preset == "document" and trial == 0:
                widest[name] = evaluate(cases, list(widest_regions(rows)), normalize_text)
    for name, scores in quality.items():
        scores.update(recognizer_bytes=models[name].stat().st_size, batch_median_seconds=median(elapsed[name]))
    references = {}
    if args.tesseract:
        command = [args.tesseract.resolve(), "-l", language, "--psm", "7"]
        if args.tessdata:
            command.extend(["--tessdata-dir", args.tessdata.resolve()])
        references["tesseract"] = reference_lines(cases, command, ("stdout",))
    if args.ocrs:
        binary, detector, recognizer = [path.resolve() for path in args.ocrs]
        ocrs_env = {**os.environ, "RAYON_NUM_THREADS": "1", "RTEN_NUM_THREADS": "1"}
        references["ocrs"] = reference_lines(
            cases, [binary, "--detect-model", detector, "--rec-model", recognizer], env=ocrs_env,
        )
    for name, predictions in references.items():
        rows = list(predictions)
        (directory / f"{name}.ndjson").write_text(
            "".join(json.dumps(row, ensure_ascii=False) + "\n" for row in rows), encoding="utf-8",
        )
        quality[name] = evaluate(cases, rows, normalize_text, count_words=count_words)
    report = {"dataset": dataset, "revision": revision, "offsets": offsets,
              "preset": args.preset, "recover_empty": args.recover_empty,
              "lines": len(cases), "lines_per_offset": length, "models": quality}
    if widest:
        report["widest_region_only"] = widest
    print(json.dumps(report, indent=2))


if __name__ == "__main__":
    main()
