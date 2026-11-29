"""Filter HierText reference and prediction boxes to the image edges."""

import argparse
import json
from pathlib import Path

from PIL import Image


def center(region):
    if "bounds" in region:
        box = region["bounds"]
        return (box["left"] + box["right"]) / 2, (box["top"] + box["bottom"]) / 2
    xs, ys = zip(*region["vertices"])
    return (min(xs) + max(xs)) / 2, (min(ys) + max(ys)) / 2


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("manifest", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("logs", nargs="+", type=Path)
    parser.add_argument("--band", default=80, type=int)
    args = parser.parse_args()
    names = [path.name for path in args.logs]
    if args.band < 1 or len(set(names)) != len(names):
        parser.error("The edge band must be positive and logs must have distinct filenames")
    args.output.mkdir()

    sizes = {}

    def at_edge(region, size):
        x, y = center(region)
        return min(x, size[0] - x, y, size[1] - y) <= args.band

    cases = json.loads(args.manifest.read_text(encoding="utf-8"))
    for case in cases:
        with Image.open(case["image"]) as image:
            size = image.size
            if image.getexif().get(274) in (5, 6, 7, 8):
                size = size[::-1]
        sizes[case["image"]] = size
        case["lines"] = [line for line in case["lines"] if at_edge(line, size)]
    (args.output / "edges.json").write_text(json.dumps(cases, ensure_ascii=False), encoding="utf-8")

    for path in args.logs:
        with path.open(encoding="utf-8") as source, (args.output / path.name).open("w", encoding="utf-8") as dest:
            for line in source:
                row = json.loads(line)
                size = sizes[row["image"]]
                row["regions"] = [region for region in row["regions"] if at_edge(region, size)]
                dest.write(json.dumps(row, ensure_ascii=False) + "\n")


if __name__ == "__main__":
    main()
