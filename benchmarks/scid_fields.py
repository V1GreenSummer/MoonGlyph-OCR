"""Score invoice identifiers on the six public SCID showcase images."""

import argparse
from collections import Counter
import json
from pathlib import Path
import subprocess
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "examples"))
from chinese_invoice_fields import extract


# Independent readings of the legible identifiers in the authors' showcases.
# https://davar-lab.github.io/dataset/scid.html
REFERENCE = {
    "air": {"印刷序号": "51613308751"},
    "general": {"发票代码": "143001635517", "发票号码": "05237346"},
    "pass": {"发票代码": "150421710208", "发票号码": "01304019"},
    "taxi": {"发票代码": "115001934041", "发票号码": "77120424"},
    "toll": {"票据代码": "12101"},
    "train": {"车票号": "001H034094"},
}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("ocr", type=Path, help="path to the native MoonGlyph OCR binary")
    parser.add_argument("images", type=Path, help="directory containing the six showcase JPEGs")
    parser.add_argument("--recognizer-model", type=Path)
    args = parser.parse_args()
    command = [str(args.ocr.resolve()), "--preset", "form", "--json"]
    if args.recognizer_model:
        command.extend(["--recognizer-model", str(args.recognizer_model.resolve())])
    totals = Counter()
    for name, expected in REFERENCE.items():
        path = args.images / f"{name}.jpg"
        regions = json.loads(subprocess.check_output([*command, str(path.resolve())]))
        observed = extract(regions)
        exact = sum(observed.get(field) == value for field, value in expected.items())
        incorrect = sum(field in expected and expected[field] != value for field, value in observed.items())
        report = {
            "exact": exact,
            "expected": len(expected),
            "missing": len(expected) - exact - incorrect,
            "incorrect": incorrect,
            "unscored_predictions": len(observed.keys() - expected.keys()),
        }
        totals.update(report)
        print(json.dumps({"image": path.name, **report}))
    print(json.dumps(dict(totals)))


if __name__ == "__main__":
    main()
