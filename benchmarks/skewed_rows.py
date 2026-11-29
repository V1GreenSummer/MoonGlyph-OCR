"""Generate fixed receipt rows at several spacings and page skews."""

import argparse
import json
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("font", type=Path, help="path to DejaVuSans.ttf")
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    output = args.output.resolve()
    output.mkdir()

    font = ImageFont.truetype(str(args.font), 38)
    labels = ["Tomato soup", "Garden salad", "Fresh pasta", "Lemon cake"]
    amounts = ["12.50", "8.20", "14.50", "7.40"]
    reference = "\n".join(value for row in zip(labels, amounts) for value in row)
    cases = []
    for gap in (140, 240, 335):
        image = Image.new("RGB", (760, 410), "white")
        draw = ImageDraw.Draw(image)
        amount_x = 60 + int(max(draw.textlength(label, font=font) for label in labels)) + gap
        for index, (label, amount) in enumerate(zip(labels, amounts)):
            y = 35 + index * 82
            draw.text((30, y), label, fill="black", font=font)
            draw.text((amount_x, y), amount, fill="black", font=font)
        for angle in (-10, -7, 0, 7, 10):
            path = output / f"rows-{gap}-{angle}.png"
            image.rotate(angle, expand=True, fillcolor="white", resample=Image.Resampling.BICUBIC).save(path)
            cases.append({"image": str(path), "reference": reference})
    cases.sort(key=lambda case: case["image"])
    (output / "cases.json").write_text(json.dumps(cases, ensure_ascii=False) + "\n", encoding="utf-8")


if __name__ == "__main__":
    main()
