"""Evaluate OCR on rendered PDFs, English handwriting, and scientific table images."""

import argparse
from collections import Counter
from concurrent.futures import ThreadPoolExecutor
from hashlib import sha256
from html.parser import HTMLParser
from io import BytesIO
import json
import os
from pathlib import Path
import subprocess
import tarfile
from urllib.parse import urlencode, urlsplit
from urllib.request import urlopen

from PIL import Image
from rapidfuzz.distance import Levenshtein
from release_scores import normalize


DATA_SERVER = "https://datasets-server.huggingface.co/rows"
IAM = "Teklia/IAM-line"
PDF_PAGES = (
    ("Quarterly inventory review", "The community workshop counted 148 items on June 12.",
     "Three boxes need new labels before the next delivery."),
    ("Field report number 27", "The north entrance opens at 9:30 on weekdays.",
     "Call the front desk if the door remains closed."),
)


class TableReference(HTMLParser):
    def __init__(self):
        super().__init__()
        self.cells = []
        self.cell = None
        self.merged = False

    def handle_starttag(self, tag, attrs):
        if tag in ("th", "td"):
            self.cell = []
            self.merged |= any(key in ("colspan", "rowspan") and value not in ("1", None)
                               for key, value in attrs)
        if tag == "br" and self.cell is not None:
            self.cell.append(" ")

    def handle_endtag(self, tag):
        if tag in ("th", "td") and self.cell is not None:
            self.cells.append(normalize("".join(self.cell)))
            self.cell = None

    def handle_data(self, data):
        if self.cell is not None:
            self.cell.append(data)


def download(url):
    with urlopen(url, timeout=25) as response:
        return response.read()


def fetch_manifest(dataset, split, length, expected_revision, *, offset=0):
    query = urlencode(dict(dataset=dataset, config="default", split=split, offset=offset, length=length))
    manifest = json.loads(download(f"{DATA_SERVER}?{query}"))
    rows = manifest["rows"]
    if len(rows) != length:
        raise ValueError(f"{dataset} returned {len(rows)} rows, expected {length}")
    for row in rows:
        asset = row["row"]["image"]["src"]
        if f"/--/{expected_revision}/--/" not in urlsplit(asset).path:
            raise ValueError(f"unexpected dataset revision in {dataset}")
    return rows


def save_image(data, path):
    with Image.open(BytesIO(data)) as image:
        image.convert("RGB").save(path)


def handwriting_case(directory, sample):
    index, row = sample["row_idx"], sample["row"]
    path = directory / f"handwriting-{index:04}.png"
    if not path.is_file():
        save_image(download(row["image"]["src"]), path)
    return {"id": path.stem, "image": str(path), "kind": "handwriting", "reference": row["text"]}


def table_cases(directory, annotations, images, *, per_kind=6, skip_per_kind=0, indices=None):
    with annotations.open(encoding="utf-8") as source:
        rows = {row["image_name"]: (index, row) for index, row in enumerate(map(json.loads, source))}
    selected = []
    counts = Counter()
    wanted = 2 * per_kind if indices is None else len(indices)
    remaining = None if indices is None else set(indices)
    with tarfile.open(images, "r|gz") as archive:
        for member in archive:
            name = Path(member.name).name
            if not member.isfile() or name not in rows:
                continue
            index, row = rows[name]
            kind = row["type"]
            if remaining is None:
                if kind not in ("simple", "complex") or counts[kind] == skip_per_kind + per_kind:
                    continue
                counts[kind] += 1
                if counts[kind] <= skip_per_kind:
                    continue
            else:
                if index not in remaining:
                    continue
                remaining.remove(index)
            table = TableReference()
            table.feed(row["gt_table"])
            if not any(table.cells):
                raise ValueError(f"missing reference text in table {index}")
            case_id = f"table-{index:04}"
            path = directory / f"{case_id}.png"
            with archive.extractfile(member) as source:
                save_image(source.read(), path)
            selected.append({
                "id": case_id, "image": str(path), "kind": "table",
                "reference": " ".join(table.cells), "cells": len(table.cells),
                "merged": table.merged, "source_name": name, "table_type": kind,
            })
            if len(selected) == wanted:
                return selected
    if remaining is not None:
        raise ValueError(f"table image archive is missing annotation indices: {sorted(remaining)}")
    raise ValueError(f"incomplete table sample: {dict(counts)}")


def run(*command, **kwargs):
    return subprocess.run(command, check=True, capture_output=True, text=True, **kwargs).stdout


def make_pdfs(directory):
    vector = directory / "selectable.pdf"
    scanned = directory / "image-only.pdf"
    postscript = directory / "selectable.ps"
    content = ["%!PS-Adobe-3.0", "<< /PageSize [432 360] >> setpagedevice"]
    for page in PDF_PAGES:
        for line, y, size in zip(page, (302, 249, 220), (21, 13, 13)):
            content.extend([f"/Helvetica findfont {size} scalefont setfont", f"32 {y} moveto ({line}) show"])
        content.append("showpage")
    postscript.write_text("\n".join(content) + "\n")
    run("ps2pdf", postscript, vector)
    prefix = directory / "scan-source"
    run("pdftoppm", "-png", "-r", "150", vector, prefix)
    with Image.open(f"{prefix}-1.png") as first, Image.open(f"{prefix}-2.png") as second:
        first.save(scanned, save_all=True, append_images=[second], resolution=150)
    if normalize(run("pdftotext", vector, "-")) != normalize(" ".join(sum(PDF_PAGES, ()))):
        raise ValueError("selectable PDF fixture has unexpected text")
    if normalize(run("pdftotext", scanned, "-")):
        raise ValueError("scanned PDF fixture unexpectedly has a text layer")
    return vector, scanned


def pdf_cases(directory, pdfs):
    for pdf in pdfs:
        for dpi in (120, 240):
            prefix = directory / f"{pdf.stem}-{dpi}"
            run("pdftoppm", "-png", "-r", str(dpi), pdf, prefix)
            for page, reference in enumerate(PDF_PAGES, start=1):
                path = Path(f"{prefix}-{page}.png")
                yield {"id": path.stem, "image": str(path), "reference": " ".join(reference),
                       "kind": f"{pdf.stem}-{dpi}dpi"}


def direct_pdf_check(ocr, files):
    results = {}
    for path in files:
        attempt = subprocess.run([ocr, path, "--json"], capture_output=True, text=True)
        results[path.stem] = {
            "exit": attempt.returncode, "stdout": attempt.stdout.strip(), "stderr": attempt.stderr.strip(),
        }
    return results


def evaluate(args, cases):
    env = dict(os.environ, RAYON_NUM_THREADS="1", RTEN_NUM_THREADS="1", OMP_THREAD_LIMIT="1")
    paths = args.output / "paths.json"
    paths.write_text(json.dumps([case["image"] for case in cases]))
    lines = run(args.ocr, "--preset", "document", "--words", "--batch", paths, env=env).splitlines()
    images = {row["image"]: row for row in map(json.loads, lines)}
    if set(images) != {case["image"] for case in cases} or len(lines) != len(cases):
        raise ValueError("MoonGlyph results do not match input cases")
    scores = {}
    for case in cases:
        path = case["image"]
        regions = images[path]["regions"]
        case["moonglyph_fields"] = sorted({field for region in regions for field in region})
        if case["kind"] == "table":
            case["moonglyph_has_table_output"] = bool(images[path].get("tables"))
        predictions = {
            "moonglyph": " ".join(region["text"] for region in regions),
            "ocrs": run(args.ocrs, "--detect-model", args.ocrs_det, "--rec-model", args.ocrs_rec, path, env=env),
            "tesseract": run(args.tesseract, "--tessdata-dir", args.tessdata, path, "stdout",
                             "-l", "eng", "--psm", "7" if case["kind"] == "handwriting" else "3", env=env),
        }
        if case["kind"] == "table":
            predictions["tesseract_sparse"] = run(
                args.tesseract, "--tessdata-dir", args.tessdata, path, "stdout", "-l", "eng", "--psm", "11", env=env,
            )
        reference = normalize(case["reference"])
        if not reference:
            raise ValueError(f"empty reference for {case['id']}")
        case["sha256"] = sha256(Path(path).read_bytes()).hexdigest()
        case["predictions"] = {}
        for engine, text in predictions.items():
            prediction = normalize(text)
            edits = Levenshtein.distance(reference, prediction)
            overlap = sum((Counter(reference.split()) & Counter(prediction.split())).values())
            summary = scores.setdefault(case["kind"], {}).setdefault(engine, Counter())
            summary.update(images=1, characters=len(reference), edits=edits, empty=not prediction,
                           exact=edits == 0, reference_words=len(reference.split()), matching_words=overlap)
            case["predictions"][engine] = {"text": prediction, "edits": edits, "matching_words": overlap}
    return scores


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    parser.add_argument("--ocr", required=True, type=Path)
    parser.add_argument("--ocrs", required=True, type=Path)
    parser.add_argument("--ocrs-det", required=True, type=Path)
    parser.add_argument("--ocrs-rec", required=True, type=Path)
    parser.add_argument("--tesseract", required=True, type=Path)
    parser.add_argument("--tessdata", required=True, type=Path)
    parser.add_argument("--tables-annotations", required=True, type=Path)
    parser.add_argument("--tables-images", required=True, type=Path)
    args = parser.parse_args()
    args.output = args.output.resolve()
    args.output.mkdir(parents=True, exist_ok=True)
    pdfs = make_pdfs(args.output)
    cases = list(pdf_cases(args.output, pdfs))
    iam = fetch_manifest(IAM, "test", 96, "fbdad97500ce54635c0d1ba306bf535cb40656cf")
    with ThreadPoolExecutor(max_workers=6) as pool:
        cases.extend(pool.map(lambda sample: handwriting_case(args.output, sample), iam[::4]))
    cases.extend(table_cases(args.output, args.tables_annotations, args.tables_images))
    results = {"direct_pdf": direct_pdf_check(args.ocr, pdfs), "scores": evaluate(args, cases), "cases": cases}
    (args.output / "results.json").write_text(json.dumps(results, ensure_ascii=False, indent=2) + "\n")
    print(json.dumps({key: results[key] for key in ("direct_pdf", "scores")}, indent=2))


if __name__ == "__main__":
    main()
