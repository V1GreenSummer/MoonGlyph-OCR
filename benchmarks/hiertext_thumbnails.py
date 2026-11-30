"""Prepare repeatable low-resolution checks from the HierText test manifest."""

import argparse
import json
from pathlib import Path

from PIL import Image, ImageOps


def write_cases(directory, name, cases):
    (directory / f"{name}-cases.json").write_text(
        json.dumps(cases, ensure_ascii=False), encoding="utf-8",
    )
    (directory / f"{name}-paths.json").write_text(
        json.dumps([case["image"] for case in cases]), encoding="utf-8",
    )


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("manifest", type=Path)
    parser.add_argument("historical", type=Path, help="JSON array of paths to the historical empty pages")
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    manifest = json.loads(args.manifest.read_text(encoding="utf-8"))
    exclusions = {Path(path).stem for path in json.loads(args.historical.read_text(encoding="utf-8"))}
    output = args.output.resolve()
    output.mkdir()
    thumbnails = output / "thumb"
    thumbnails.mkdir()
    natural = []
    thumb = []
    for index, case in enumerate(manifest):
        path = Path(case["image"])
        if path.stem in exclusions or not case["reference"].split():
            continue
        with Image.open(path) as source:
            if max(source.size) <= 896:
                natural.append(case)
            if index % 23 == 11:
                image = ImageOps.exif_transpose(source).convert("RGB")
                image.thumbnail((320, 320), Image.Resampling.LANCZOS)
                raster = thumbnails / (path.stem + ".png")
                image.save(raster)
                thumb.append({**case, "image": str(raster)})
    write_cases(output, "natural", natural)
    write_cases(output, "thumb", thumb)


if __name__ == "__main__":
    main()
