"""Prepare annotated text groups or full receipts from the CORD v2 test split."""

import argparse
import io
import json
from pathlib import Path

import pyarrow.parquet as parquet
from PIL import Image, ImageDraw, ImageFilter


def labeled_groups(document, ground_truth):
    for index, group in enumerate(ground_truth["valid_line"]):
        words = [word for word in group["words"] if word["text"].strip()]
        if not words:
            continue
        polygons = [
            [(word["quad"][f"x{i}"], word["quad"][f"y{i}"]) for i in range(1, 5)]
            for word in words
        ]
        x = [vertex[0] for polygon in polygons for vertex in polygon]
        y = [vertex[1] for polygon in polygons for vertex in polygon]
        left = max(0, min(x) - 8)
        top = max(0, min(y) - 8)
        right = min(document.width, max(x) + 9)
        bottom = min(document.height, max(y) + 9)
        if left >= right or top >= bottom:
            raise ValueError(f"Invalid CORD text coordinates for group {index}")
        crop = document.crop((left, top, right, bottom))
        mask = Image.new("L", crop.size)
        draw = ImageDraw.Draw(mask)
        for polygon in polygons:
            draw.polygon([(px - left, py - top) for px, py in polygon], fill=255)
        background = Image.new("RGB", crop.size, "white")
        isolated = Image.composite(crop, background, mask.filter(ImageFilter.MaxFilter(5)))
        yield index, isolated, " ".join(word["text"].strip() for word in words)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("test_parquet", type=Path)
    parser.add_argument("output_dir", type=Path)
    parser.add_argument("--pages", action="store_true", help="write upright and rotated whole-page pairs")
    args = parser.parse_args()
    dataset = parquet.ParquetFile(args.test_parquet)
    args.output_dir.mkdir()
    images = args.output_dir.resolve() / ("pages" if args.pages else "crops")
    images.mkdir()
    cases = []
    turned = []
    for batch in dataset.iter_batches(batch_size=4, columns=["image", "ground_truth"]):
        for item in batch.to_pylist():
            ground_truth = json.loads(item["ground_truth"])
            metadata = ground_truth["meta"]
            if metadata["split"] != "test":
                raise ValueError("Expected the CORD v2 test split")
            receipt = metadata["image_id"]
            with Image.open(io.BytesIO(item["image"]["bytes"])) as encoded:
                document = encoded.convert("RGB")
            if args.pages:
                degrees = (90, 180, 270)[len(cases) % 3]
                upright_path = images / f"{receipt:03d}-0.png"
                turned_path = images / f"{receipt:03d}-{degrees}.png"
                if upright_path.exists():
                    raise ValueError(f"Duplicate CORD receipt {receipt}")
                reference = "\n".join(
                    " ".join(word["text"].strip() for word in group["words"] if word["text"].strip())
                    for group in ground_truth["valid_line"]
                )
                document.save(upright_path)
                document.rotate(-degrees, expand=True).save(turned_path)
                cases.append({"image": str(upright_path), "reference": reference})
                turned.append({"image": str(turned_path), "reference": reference})
                continue
            for index, crop, reference in labeled_groups(document, ground_truth):
                path = images / f"{receipt:03d}-{index:03d}.png"
                if path.exists():
                    raise ValueError(f"Duplicate CORD crop {path.name}")
                crop.save(path)
                cases.append({"image": str(path), "reference": reference, "receipt": receipt})
    manifests = {"upright.json": cases, "mixed.json": turned} if args.pages else {"cases.json": cases}
    for filename, entries in manifests.items():
        (args.output_dir / filename).write_text(json.dumps(entries, ensure_ascii=False) + "\n", encoding="utf-8")
    print(f"{len(cases)} {'whole receipts' if args.pages else 'crops'} from {dataset.metadata.num_rows} receipts")


if __name__ == "__main__":
    main()
