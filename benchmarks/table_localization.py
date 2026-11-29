"""Score automatic table localization against ADIP-DocLayNet-English page boxes."""

import argparse
from concurrent.futures import ThreadPoolExecutor
import json
from pathlib import Path
import statistics
import subprocess
import time


def intersection_over_union(left, right):
    intersection = (
        max(0, min(left[2], right[2]) - max(left[0], right[0]))
        * max(0, min(left[3], right[3]) - max(left[1], right[1]))
    )
    if not intersection:
        return 0
    area = lambda box: (box[2] - box[0]) * (box[3] - box[1])
    return intersection / (area(left) + area(right) - intersection)


def reference_boxes(case):
    boxes = []
    for block in case["blocks"]:
        if block["kind"] != "table":
            continue
        x, y, width, height = (block["bbox"][key] for key in ("x", "y", "w", "h"))
        boxes.append((x, y, x + width, y + height))
    return boxes


def evaluate(case, cli, structure, detector):
    start = time.perf_counter()
    result = subprocess.run(
        [cli, case["image"], "--preset", "form", "--table-model", structure,
         "--table-detector", detector],
        capture_output=True, check=True,
    )
    elapsed = time.perf_counter() - start
    predictions = json.loads(result.stdout)["tables"]
    reference = reference_boxes(case)
    remaining = reference.copy()
    recovered = structures = 0
    for prediction in sorted(predictions, key=lambda table: -table["confidence"]):
        bounds = tuple(prediction["bounds"][key] for key in ("left", "top", "right", "bottom"))
        best = max(range(len(remaining)),
                   key=lambda index: intersection_over_union(bounds, remaining[index]), default=None)
        if best is not None and intersection_over_union(bounds, remaining[best]) >= 0.5:
            remaining.pop(best)
            recovered += 1
            structures += prediction.get("table") is not None
    return {
        "offset": case["offset"],
        "references": len(reference),
        "predictions": len(predictions),
        "matched": recovered,
        "structured_matches": structures,
        "elapsed_ms": round(elapsed * 1000, 2),
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("cases", type=Path)
    parser.add_argument("cli", type=Path)
    parser.add_argument("structure", type=Path)
    parser.add_argument("detector", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--jobs", type=int, default=1)
    args = parser.parse_args()
    cases = json.loads(args.cases.read_text(encoding="utf-8"))
    with ThreadPoolExecutor(args.jobs) as pool:
        rows = list(pool.map(
            lambda case: evaluate(case, args.cli.resolve(), args.structure, args.detector), cases,
        ))
    summary = {
        "pages": len(rows),
        "references": sum(row["references"] for row in rows),
        "matched": sum(row["matched"] for row in rows),
        "false_positives": sum(row["predictions"] - row["matched"] for row in rows),
        "structured_matches": sum(row["structured_matches"] for row in rows),
        "median_cli_ms": round(statistics.median(row["elapsed_ms"] for row in rows), 2),
        "jobs": args.jobs,
    }
    args.output.write_text(json.dumps({"summary": summary, "pages": rows}, indent=2) + "\n")
    print(json.dumps(summary))


if __name__ == "__main__":
    main()
