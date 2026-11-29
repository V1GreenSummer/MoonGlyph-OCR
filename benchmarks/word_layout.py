"""Prepare annotated word geometry for the resident layout comparator."""

import argparse
import json
from pathlib import Path


def regions(record, moonbit):
    if moonbit:
        return [word for line in record["regions"] for word in line["words"]]
    return record["word_regions"]


def hiertext_words(path, images):
    annotations = json.loads(path.read_text(encoding="utf-8"))["annotations"]
    return {
        image["image_id"]: [
            {"vertices": word["vertices"], "text": word["text"]}
            for paragraph in image["paragraphs"]
            for line in paragraph["lines"]
            if line["legible"]
            for word in line["words"]
            if word["legible"] and word["text"].strip()
        ]
        for image in annotations
        if image["image_id"] in images
    }


def cord_words(path):
    import pyarrow.parquet as parquet

    result = {}
    for batch in parquet.ParquetFile(path).iter_batches(columns=["ground_truth"]):
        for sample in batch.to_pylist():
            truth = json.loads(sample["ground_truth"])
            if truth["meta"]["split"] != "test":
                raise ValueError("Expected the CORD v2 test split")
            # Match the upright PNGs produced by cord_crops.py --pages.
            result[f"{truth['meta']['image_id']:03d}-0"] = [
                {
                    "vertices": [[word["quad"][f"x{i}"], word["quad"][f"y{i}"]] for i in range(1, 5)],
                    "text": word["text"],
                }
                for line in truth["valid_line"]
                for word in line["words"]
                if word["text"].strip()
            ]
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("annotations", nargs="?", type=Path)
    parser.add_argument("cases", type=Path)
    parser.add_argument("moonbit", type=Path)
    parser.add_argument("ocrs", type=Path)
    parser.add_argument("output", type=Path)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--cord-v2", action="store_true", help="read test Parquet for upright receipt pages")
    mode.add_argument("--manifest-words", action="store_true", help="use ordered word boxes already in the case manifest")
    args = parser.parse_args()
    cases = json.loads(args.cases.read_text(encoding="utf-8"))
    if not args.manifest_words:
        if args.annotations is None:
            parser.error("annotations are required unless --manifest-words is set")
        images = {Path(case["image"]).stem for case in cases}
        words_by_image = cord_words(args.annotations) if args.cord_v2 else hiertext_words(args.annotations, images)
        for case in cases:
            case["lines"] = words_by_image[Path(case["image"]).stem]
    logs = []
    for name, path in (("moon", args.moonbit), ("ocrs", args.ocrs)):
        with path.open(encoding="utf-8") as stream:
            rows = [json.loads(line) for line in stream if line.strip()]
        if [row["image"] for row in rows] != [case["image"] for case in cases]:
            raise ValueError(f"{name} results differ from the supplied case order")
        for row in rows:
            row["regions"] = regions(row, moonbit=name == "moon")
            row.pop("word_regions", None)
        logs.append((name, rows))
    args.output.mkdir()
    (args.output / "cases.json").write_text(json.dumps(cases, ensure_ascii=False), encoding="utf-8")
    for name, rows in logs:
        with (args.output / f"{name}.ndjson").open("w", encoding="utf-8") as stream:
            for row in rows:
                stream.write(json.dumps(row, ensure_ascii=False) + "\n")


if __name__ == "__main__":
    main()
