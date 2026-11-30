"""Prepare and score full-page Bentham scans against PAGE XML line annotations."""

import argparse
from collections import Counter
import csv
from io import BytesIO
import json
import os
from pathlib import Path, PurePosixPath
import subprocess
from xml.etree import ElementTree
from zipfile import ZipFile

from PIL import Image, ImageDraw
from rapidfuzz.distance import Levenshtein

from release_scores import normalize, read_logs, recognized_text


SIDES = ("left", "top", "right", "bottom")


def write_json(path, value):
    path.write_text(json.dumps(value, ensure_ascii=False), encoding="utf-8")


def scaled_polygon(line, size, original_size):
    coordinates = line.find("{*}Coords").attrib["points"].split()
    return [
        tuple(min(limit - 1, max(0, round(int(coord) * limit / original)))
              for coord, limit, original in zip(pair.split(","), size, original_size, strict=True))
        for pair in coordinates
    ]


def page_lines(page, image, page_path, crop_directory):
    original_size = (int(page.attrib["imageWidth"]), int(page.attrib["imageHeight"]))
    for index, line in enumerate(page.findall(".//{*}TextLine")):
        text = normalize(line.findtext("{*}TextEquiv/{*}Unicode", default=""))
        if not text:
            continue
        polygon = scaled_polygon(line, image.size, original_size)
        xs, ys = zip(*polygon)
        left, top, right, bottom = min(xs), min(ys), max(xs) + 1, max(ys) + 1
        item = {"bounds": dict(zip(SIDES, (left, top, right, bottom), strict=True)), "reference": text}
        if crop_directory:
            crop_path = crop_directory / f"{page_path.stem}-{index:03d}.png"
            crop = image.crop((left, top, right, bottom))
            mask = Image.new("L", crop.size)
            ImageDraw.Draw(mask).polygon([(x - left, y - top) for x, y in polygon], fill=255)
            background = Image.new("RGB", crop.size, "white")
            background.paste(crop, mask=mask)
            background.save(crop_path)
            item["image"] = str(crop_path)
        yield item


def prepare(args):
    output = args.output.resolve()
    output.mkdir()
    crop_directory = output / "lines" if args.crop_lines else None
    if crop_directory:
        crop_directory.mkdir()
    pages = []
    with ZipFile(args.archive) as archive:
        names = sorted(name for name in archive.namelist() if name.startswith("data/TEST/") and name.endswith(".xml"))
        if len(names) != 50:
            raise ValueError("Expected the 50 PAGE XML files from the Bentham ICDAR 2015 test split")
        for name in names:
            folder = PurePosixPath(name).parent
            page = ElementTree.fromstring(archive.read(name)).find("{*}Page")
            file = PurePosixPath(page.attrib["imageFilename"]).name
            path = output / (Path(file).stem + ".png")
            if path.exists():
                raise ValueError(f"Duplicate test page: {file}")
            original_size = (int(page.attrib["imageWidth"]), int(page.attrib["imageHeight"]))
            with Image.open(BytesIO(archive.read(str(folder / file)))) as source:
                if source.size != original_size:
                    raise ValueError(f"Source raster dimensions do not match the XML for {file}")
                image = source.convert("RGB")
            image.thumbnail((args.long_edge, args.long_edge), Image.Resampling.LANCZOS)
            lines = list(page_lines(page, image, path, crop_directory))
            if not lines:
                raise ValueError(f"Page has no transcribed lines: {file}")
            image.save(path)
            pages.append({"image": str(path), "subset": folder.name, "lines": lines})
    write_json(output / "pages.json", pages)
    write_json(output / "page-paths.json", [page["image"] for page in pages])
    if crop_directory:
        write_json(output / "line-paths.json", [line["image"] for page in pages for line in page["lines"]])


def iou(a, b):
    a_area = (a["right"] - a["left"]) * (a["bottom"] - a["top"])
    b_area = (b["right"] - b["left"]) * (b["bottom"] - b["top"])
    width = max(0, min(a["right"], b["right"]) - max(a["left"], b["left"]))
    height = max(0, min(a["bottom"], b["bottom"]) - max(a["top"], b["top"]))
    intersection = width * height
    return intersection / (a_area + b_area - intersection)


def match_lines(lines, regions, threshold):
    candidates = []
    for line in lines:
        ranked = sorted(((iou(line["bounds"], r["bounds"]), index) for index, r in enumerate(regions)),
                        reverse=True)
        candidates.append([index for overlap, index in ranked if overlap >= threshold])
    matches = {}

    def assign(line, seen):
        for region in candidates[line]:
            if region in seen:
                continue
            seen.add(region)
            if region not in matches or assign(matches[region], seen):
                matches[region] = line
                return True
        return False

    for line in range(len(lines)):
        assign(line, set())
    return {line: region for region, line in matches.items()}


def character_counts(texts):
    return Counter(char for text in texts for char in text if char != " ")


def score(args):
    pages = json.loads(args.manifest.read_text(encoding="utf-8"))
    rows = read_logs(str(args.pages), pages)
    line_manifest = [line for page in pages for line in page["lines"]]
    oracle = read_logs(str(args.oracle), line_manifest) if args.oracle else None
    result = {}
    for page in pages:
        lines = page["lines"]
        row = rows[page["image"]]
        if "error" in row:
            raise ValueError(f"Page OCR failed: {page['image']}")
        regions = row["regions"]
        reference = [line["reference"] for line in lines]
        predicted = [normalize(region["text"]) for region in regions]
        matched = match_lines(lines, regions, args.iou)
        ref_counts, pred_counts = character_counts(reference), character_counts(predicted)
        matched_regions = set(matched.values())
        stats = Counter(
            pages=1, lines=len(lines), regions=len(regions), empty_pages=not predicted, matched_lines=len(matched),
            characters=sum(map(len, reference)),
            covered_characters=sum((ref_counts & pred_counts).values()),
            coverage_reference_characters=sum(ref_counts.values()),
            coverage_output_characters=sum(pred_counts.values()),
            localized_edits=sum(Levenshtein.distance(text, predicted[matched[index]] if index in matched else "")
                                for index, text in enumerate(reference))
                            + sum(len(text) for index, text in enumerate(predicted) if index not in matched_regions),
        )
        if oracle is not None:
            oracle_rows = [oracle[line["image"]] for line in lines]
            if any("error" in entry for entry in oracle_rows):
                raise ValueError(f"Cropped line OCR failed on page: {page['image']}")
            oracle_text = [normalize(recognized_text(entry)) for entry in oracle_rows]
            stats.update(
                cropped_line_edits=sum(Levenshtein.distance(ref, pred)
                                       for ref, pred in zip(reference, oracle_text, strict=True)),
                cropped_line_empty=oracle_text.count(""),
                cropped_line_exact=sum(ref == pred for ref, pred in zip(reference, oracle_text, strict=True)),
            )
        for key in ("all", page["subset"]):
            result.setdefault(key, Counter()).update(stats)
    print(json.dumps({"iou": args.iou, "groups": result}, indent=2))


def ocrs_regions(output):
    for paragraph in json.loads(output)["paragraphs"]:
        for line in paragraph["lines"]:
            xs, ys = zip(*line["vertices"])
            yield {"bounds": dict(zip(SIDES, (min(xs), min(ys), max(xs), max(ys)), strict=True)),
                   "text": line["text"]}


def tesseract_regions(output):
    lines = {}
    for word in csv.DictReader(output.splitlines(), delimiter="\t", quoting=csv.QUOTE_NONE):
        if word["level"] != "5" or not word["text"].strip():
            continue
        key = (word["block_num"], word["par_num"], word["line_num"])
        left, top, width, height = (int(word[side]) for side in ("left", "top", "width", "height"))
        lines.setdefault(key, []).append((left, top, left + width, top + height, word["text"]))
    for words in lines.values():
        left, top, right, bottom, text = zip(*words)
        yield {"bounds": dict(zip(SIDES, (min(left), min(top), max(right), max(bottom)), strict=True)),
               "text": " ".join(text)}


def reference(args):
    pages = json.loads(args.manifest.read_text(encoding="utf-8"))
    env = {**os.environ, "RTEN_NUM_THREADS": "1", "RAYON_NUM_THREADS": "1", "OMP_THREAD_LIMIT": "1"}
    if args.detector:
        command = [args.binary, "--detect-model", args.detector, "--rec-model", args.recognizer, "--json"]
        suffix = []
        regions = ocrs_regions
    else:
        command = [args.binary]
        suffix = ["stdout", "--tessdata-dir", args.tessdata, "-l", "eng", "--psm", "3", "-c", "tessedit_create_tsv=1"]
        regions = tesseract_regions
    with args.output.open("x", encoding="utf-8") as out:
        for page in pages:
            path = page["image"]
            result = subprocess.run([*command, path, *suffix], text=True, capture_output=True, check=True, env=env)
            out.write(json.dumps({"image": path, "regions": list(regions(result.stdout))}, ensure_ascii=False) + "\n")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    modes = parser.add_subparsers(required=True)
    prep = modes.add_parser("prepare", help="prepare images and manifests from the official rerelease zip")
    prep.add_argument("archive", type=Path)
    prep.add_argument("output", type=Path)
    prep.add_argument("--long-edge", type=int, default=2400)
    prep.add_argument("--crop-lines", action="store_true", help="also prepare polygon-masked ground-truth line inputs")
    prep.set_defaults(run=prepare)
    measure = modes.add_parser("score", help="score MoonGlyph OCR --batch output")
    measure.add_argument("manifest", type=Path)
    measure.add_argument("pages", type=Path)
    measure.add_argument("--oracle", type=Path, help="OCR batch output for the annotated line crops")
    measure.add_argument("--iou", type=float, default=0.5, help="minimum IoU for one-to-one line matching")
    measure.set_defaults(run=score)
    ocrs = modes.add_parser("ocrs", help="capture full-page Ocrs results for scoring")
    ocrs.add_argument("manifest", type=Path)
    ocrs.add_argument("output", type=Path)
    ocrs.add_argument("binary", type=Path)
    ocrs.add_argument("detector", type=Path)
    ocrs.add_argument("recognizer", type=Path)
    ocrs.set_defaults(run=reference)
    tess = modes.add_parser("tesseract", help="capture full-page Tesseract results for scoring")
    tess.add_argument("manifest", type=Path)
    tess.add_argument("output", type=Path)
    tess.add_argument("binary", type=Path)
    tess.add_argument("tessdata", type=Path)
    tess.set_defaults(run=reference, detector=None)
    args = parser.parse_args()
    if hasattr(args, "iou") and not 0 < args.iou <= 1:
        parser.error("--iou must be greater than 0 and at most 1")
    if hasattr(args, "long_edge") and args.long_edge < 1:
        parser.error("--long-edge must be positive")
    args.run(args)


if __name__ == "__main__":
    main()
