"""Build a scan-only PDF from a page manifest and score direct PDF output."""

import argparse
from collections import Counter, defaultdict
from contextlib import ExitStack
import json
from pathlib import Path
from statistics import median

from PIL import Image, ImageOps
from rapidfuzz.distance import Levenshtein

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
    args = parser.parse_args()
    if args.command == "prepare":
        if not 1 <= args.pages_per_language <= 50:
            build.error("pages per language must be between 1 and 50")
        prepare(args)
    else:
        summary(args)


if __name__ == "__main__":
    main()
