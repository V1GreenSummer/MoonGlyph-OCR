import argparse
import json
from pathlib import Path

from PIL import Image, ImageOps


def main():
    parser = argparse.ArgumentParser(description="Prepare paired upright and sideways OCR inputs")
    parser.add_argument("manifest", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--limit", type=int, default=32)
    args = parser.parse_args()
    if args.limit < 1:
        parser.error("--limit must be positive")

    cases = json.loads(args.manifest.read_text(encoding="utf-8"))[: args.limit]
    output = args.output.resolve()
    output.mkdir(parents=True, exist_ok=True)
    upright = []
    turned = []
    for index, case in enumerate(cases):
        with Image.open(case["image"]) as image:
            decoded = ImageOps.exif_transpose(image).convert("RGB")
        normal = output / f"{index:04d}-upright.png"
        sideways = output / f"{index:04d}-clockwise.png"
        decoded.save(normal)
        decoded.transpose(Image.Transpose.ROTATE_270).save(sideways)
        upright.append({"image": str(normal), "reference": case["reference"]})
        turned.append({"image": str(sideways), "reference": case["reference"]})

    for name, entries in (("upright", upright), ("turned", turned)):
        (output / f"{name}.json").write_text(
            json.dumps(entries, ensure_ascii=False), encoding="utf-8"
        )


if __name__ == "__main__":
    main()
