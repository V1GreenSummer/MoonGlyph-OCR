"""Build a scan-only PDF from a page manifest and score direct PDF output."""

import argparse
from collections import Counter, defaultdict
from contextlib import ExitStack
import json
import os
from pathlib import Path
from statistics import median
from tempfile import TemporaryDirectory

from PIL import Image, ImageOps
from rapidfuzz.distance import Levenshtein

from native_cold import measure
from release_scores import normalize


def prepare(args):
    cases = json.loads(args.manifest.read_text(encoding="utf-8"))
    pages = []
    for language in ("en", "zh"):
        matches = [case for case in cases if case["language"] == language]
        if len(matches) < args.pages_per_language:
            raise ValueError(f"Not enough {language} pages in the manifest")
        pages.extend(matches[:args.pages_per_language])
    args.output.mkdir()
    with ExitStack() as images:
        rasters = []
        for page in pages:
            with Image.open(page["image"]) as source:
                rasters.append(images.enter_context(ImageOps.exif_transpose(source).convert("RGB")))
        rasters[0].save(args.output / "scans.pdf", save_all=True, append_images=rasters[1:])
    (args.output / "pages.json").write_text(json.dumps(pages, ensure_ascii=False), encoding="utf-8")


def score(cases, texts):
    totals = defaultdict(Counter)
    results = defaultdict(list)
    for case, text in zip(cases, texts, strict=True):
        expected, actual = normalize(case["reference"]), normalize(text)
        if not expected:
            raise ValueError(f"Missing reference for {case['image']}")
        edits = Levenshtein.distance(expected, actual)
        language = case["language"]
        totals[language].update(pages=1, chars=len(expected), edits=edits, empty=not actual)
        results[language].append(edits / len(expected))
    return {language: {**group, "cer": group["edits"] / group["chars"],
                       "median_page_cer": median(results[language]), "max_page_cer": max(results[language])}
            for language, group in totals.items()}


def summary(args):
    cases = json.loads(args.manifest.read_text(encoding="utf-8"))
    native = json.loads(args.native.read_text(encoding="utf-8"))["pages"]
    if [page["page"] for page in native] != list(range(1, len(cases) + 1)):
        raise ValueError("Native PDF output pages differ from the manifest")
    browser = json.loads(args.browser.read_text(encoding="utf-8"))["candidate"]
    native_text = [" ".join(line["text"] for line in page["regions"]) for page in native]
    first_browser_pass = browser[0]["page_text"]
    if any(run["page_text"] != first_browser_pass for run in browser[1:]):
        raise ValueError("Browser results differ across trials")
    print(json.dumps({"native": score(cases, native_text), "browser": score(cases, first_browser_pass)}, indent=2))


def native_latency(args):
    def frames(pages):
        return [(page["page"], page["width"], page["height"]) for page in pages]

    common = [str(args.native.resolve()), "--preset", "document", "--words", "--json",
              "--pdf-raster-long-edge", str(args.long_edge)]
    modes = {"ocr": [], "prefer_text_layer": ["--prefer-pdf-text-layer"]}
    env = {key: value for key, value in os.environ.items() if not key.startswith("MOONBIT_OCR_")}
    all_cases = []
    with TemporaryDirectory(prefix="moonglyph-pdf-") as directory:
        rss = Path(directory) / "rss.txt"
        for path in args.pdfs:
            runs = {mode: [] for mode in modes}
            outputs = {}
            for index in range(args.repeats):
                order = modes if index % 2 == 0 else reversed(modes)
                for mode in order:
                    record = measure([*common, *modes[mode], str(path.resolve())], rss, env, args.core)
                    pages = json.loads(record.pop("text"))["pages"]
                    if outputs.setdefault(mode, pages) != pages:
                        raise ValueError(f"{mode} returned different OCR pages between trials")
                    runs[mode].append(record)
            ocr, hybrid = outputs["ocr"], outputs["prefer_text_layer"]
            if frames(ocr) != frames(hybrid):
                raise ValueError("The two PDF modes returned different page numbers or sizes")
            all_cases.append({
                "pdf": str(path), "pages": len(ocr),
                "identical_pages": sum(a == b for a, b in zip(ocr, hybrid, strict=True)),
                "median_ms": {mode: median(trial["total_ms"] for trial in runs[mode]) for mode in runs},
                "trials": runs,
            })
    print(json.dumps(all_cases, indent=2))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    build = commands.add_parser("prepare")
    build.add_argument("manifest", type=Path)
    build.add_argument("output", type=Path)
    build.add_argument("--pages-per-language", type=int, default=4)
    report = commands.add_parser("score")
    report.add_argument("manifest", type=Path)
    report.add_argument("native", type=Path)
    report.add_argument("browser", type=Path)
    latency = commands.add_parser("native-latency")
    latency.add_argument("native", type=Path)
    latency.add_argument("pdfs", type=Path, nargs="+")
    latency.add_argument("--core", required=True, type=int)
    latency.add_argument("--repeats", type=int, default=5)
    latency.add_argument("--long-edge", type=int, default=1600)
    args = parser.parse_args()
    if args.command == "prepare":
        if not 1 <= args.pages_per_language <= 50:
            build.error("pages per language must be between 1 and 50")
        prepare(args)
    elif args.command == "score":
        summary(args)
    else:
        if not 1 <= args.repeats <= 30 or not 320 <= args.long_edge <= 2400:
            latency.error("expected 1–30 repeats and a long edge of 320–2400 pixels")
        native_latency(args)


if __name__ == "__main__":
    main()
