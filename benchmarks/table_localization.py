"""Score automatic table localization against ADIP-DocLayNet-English page boxes."""

import argparse
from concurrent.futures import ThreadPoolExecutor
import json
from pathlib import Path
import statistics
import subprocess
import time


def box_area(box):
    return (box[2] - box[0]) * (box[3] - box[1])


def intersection_over_union(left, right):
    intersection = (
        max(0, min(left[2], right[2]) - max(left[0], right[0]))
        * max(0, min(left[3], right[3]) - max(left[1], right[1]))
    )
    if not intersection:
        return 0
    return intersection / (box_area(left) + box_area(right) - intersection)


def reference_boxes(case):
    boxes = []
    for block in case["blocks"]:
        if block["kind"] != "table":
            continue
        x, y, width, height = (block["bbox"][key] for key in ("x", "y", "w", "h"))
        boxes.append((x, y, x + width, y + height))
    return boxes


def matched_tables(predictions, reference, threshold):
    remaining = reference.copy()
    matches = []
    for prediction in sorted(predictions, key=lambda table: -table["confidence"]):
        bounds = tuple(prediction["bounds"][key] for key in ("left", "top", "right", "bottom"))
        best = max(
            ((intersection_over_union(bounds, box), index) for index, box in enumerate(remaining)),
            key=lambda overlap: overlap[0], default=None,
        )
        if best is not None and best[0] >= threshold:
            remaining.pop(best[1])
            matches.append(prediction)
    return matches


def score_page(case, predictions, elapsed_ms):
    reference = reference_boxes(case)
    matches = matched_tables(predictions, reference, 0.5)
    return {
        "offset": case["offset"],
        "references": len(reference),
        "predictions": len(predictions),
        "matched": len(matches),
        "matched_iou75": len(matched_tables(predictions, reference, 0.75)),
        "structured_matches": sum(prediction.get("table") is not None for prediction in matches),
        "elapsed_ms": round(elapsed_ms, 2),
    }


def evaluate(case, cli, structure, detector):
    start = time.perf_counter()
    result = subprocess.run(
        [cli, case["image"], "--preset", "form", "--table-model", structure,
         "--table-detector", detector],
        capture_output=True, check=True,
    )
    elapsed_ms = (time.perf_counter() - start) * 1000
    return score_page(case, json.loads(result.stdout)["tables"], elapsed_ms)


def summarize(rows):
    negative = [row for row in rows if row["references"] == 0]
    multi = [row for row in rows if row["references"] > 1]
    return {
        "pages": len(rows),
        "references": sum(row["references"] for row in rows),
        "matched": sum(row["matched"] for row in rows),
        "matched_iou75": sum(row["matched_iou75"] for row in rows),
        "false_positives": sum(row["predictions"] - row["matched"] for row in rows),
        "structured_matches": sum(row["structured_matches"] for row in rows),
        "negative_pages": len(negative),
        "negative_pages_with_predictions": sum(row["predictions"] > 0 for row in negative),
        "multi_table_pages": len(multi),
        "multi_table_pages_exact": sum(
            row["matched"] == row["references"] == row["predictions"] for row in multi
        ),
        "median_ms": round(statistics.median(row["elapsed_ms"] for row in rows), 2),
    }


def score_saved_cases(cases, predictions):
    by_offset = {row["offset"]: row for row in predictions}
    if len(by_offset) != len(predictions) or set(by_offset) != {case["offset"] for case in cases}:
        raise ValueError("Saved predictions must match the manifest offsets exactly")
    rows = []
    for case in cases:
        result = by_offset[case["offset"]]
        rows.append(score_page(case, result["tables"], result["elapsed_ms"]))
    return rows


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("cases", type=Path)
    parser.add_argument("runner", type=Path, nargs="*", metavar="CLI_OR_MODEL",
                        help="Linux CLI, structure model and detector model, in that order")
    parser.add_argument("output", type=Path)
    parser.add_argument("--browser-results", type=Path, help="JSON from web_table_localization.mjs")
    parser.add_argument("--jobs", type=int, default=1)
    args = parser.parse_args()
    cases = json.loads(args.cases.read_text(encoding="utf-8"))
    if not cases or args.jobs < 1:
        parser.error("a nonempty case manifest and a positive job count are required")
    if args.browser_results is not None:
        if args.runner:
            parser.error("--browser-results replaces the Linux CLI and model paths")
        predictions = json.loads(args.browser_results.read_text(encoding="utf-8"))
        rows = score_saved_cases(cases, predictions)
        summary = summarize(rows)
        summary["median_browser_ms"] = summary.pop("median_ms")
    else:
        if len(args.runner) != 3:
            parser.error("pass a Linux CLI, structure model and detector model")
        cli, structure, detector = args.runner
        with ThreadPoolExecutor(args.jobs) as pool:
            rows = list(pool.map(
                lambda case: evaluate(case, cli.resolve(), structure, detector), cases,
            ))
        summary = summarize(rows)
        summary["median_cli_ms"] = summary.pop("median_ms")
        summary["jobs"] = args.jobs
    args.output.write_text(json.dumps({"summary": summary, "pages": rows}, indent=2) + "\n")
    print(json.dumps(summary))


if __name__ == "__main__":
    main()
