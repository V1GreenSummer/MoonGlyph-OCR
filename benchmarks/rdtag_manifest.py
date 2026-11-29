"""Build a resident benchmark manifest from RDTAG document pages."""

import argparse
import json
from pathlib import Path

from PIL import Image, ImageOps


def page_case(image_path):
    with Image.open(image_path) as image:
        width, height = ImageOps.exif_transpose(image).size
    records = json.loads(image_path.with_suffix(".json").read_text(encoding="utf-8"))
    records.sort(key=lambda record: record["order"])
    if len({record["order"] for record in records}) != len(records):
        raise ValueError(f"Duplicate reading order index in {image_path}")
    words = []
    for record in records:
        text = record["text"].strip()
        if not text:
            continue
        box = record["bounding_box"]
        x, y, w, h = (box[key] for key in ("x", "y", "w", "h"))
        left, right = sorted((x, x + w))
        top, bottom = sorted((y, y + h))
        if not (0 <= left < right <= width and 0 <= top < bottom <= height):
            raise ValueError(f"Invalid word rectangle {box} in {image_path}")
        words.append({
            "text": text,
            "vertices": [[left, top], [right, top], [right, bottom], [left, bottom]],
        })
    return {
        "image": str(image_path.resolve()),
        "reference": image_path.with_suffix(".txt").read_text(encoding="utf-8").strip(),
        "lines": words,
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("images", nargs="+", type=Path)
    args = parser.parse_args()
    print(json.dumps([page_case(path) for path in sorted(args.images)], ensure_ascii=False))


if __name__ == "__main__":
    main()
