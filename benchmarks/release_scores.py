"""Score page coverage, transcription and block reading order from OCR logs."""

import argparse
from collections import Counter, defaultdict
from itertools import combinations
import json
from pathlib import Path
from statistics import median
import unicodedata

from rapidfuzz.distance import Levenshtein


def normalize(text):
    return " ".join(unicodedata.normalize("NFC", text).split())


def recognized_text(row):
    if "error" in row:
        return ""
    if "text" in row:
        return row["text"]
    return "\n".join(region["text"] for region in row["regions"])


def word_centers(row):
    if "word_regions" in row:
        for word in row["word_regions"]:
            xs, ys = zip(*word["vertices"])
            yield (min(xs) + max(xs)) / 2, (min(ys) + max(ys)) / 2
    else:
        for region in row.get("regions", []):
            for word in region.get("words", []):
                bounds = word["bounds"]
                yield (bounds["left"] + bounds["right"]) / 2, (bounds["top"] + bounds["bottom"]) / 2


def block_order(page, row):
    positions = [[] for _ in page["blocks"]]
    boxes = [block["bbox"] for block in page["blocks"]]
    for index, (x, y) in enumerate(word_centers(row)):
        matches = []
        for block_index, box in enumerate(boxes):
            if box["x"] <= x < box["x"] + box["w"] and box["y"] <= y < box["y"] + box["h"]:
                matches.append((box["w"] * box["h"], block_index))
        if matches:
            positions[min(matches)[1]].append(index)
    matched = {index: median(group) for index, group in enumerate(positions) if group}
    return matched, len(boxes)


def read_logs(paths, manifest):
    all_rows = {}
    for path in paths.split(","):
        with Path(path).open(encoding="utf-8") as source:
            for line in source:
                row = json.loads(line)
                image = row["image"]
                if image in all_rows:
                    raise ValueError(f"duplicate result for {image}")
                all_rows[image] = row
    if set(all_rows) != {page["image"] for page in manifest}:
        raise ValueError("OCR log images differ from the manifest")
    return all_rows


def score(manifest, logs):
    summaries = {}
    all_orders = []
    for name, rows in logs.items():
        totals = Counter()
        per_page = []
        ordered = {}
        for page in manifest:
            row = rows[page["image"]]
            reference = normalize(page["reference"])
            prediction = normalize(recognized_text(row))
            if not reference:
                raise ValueError(f"missing reference transcription for {page['image']}")
            edits = Levenshtein.distance(reference, prediction)
            ref_chars = Counter(c for c in reference if c != " ")
            pred_chars = Counter(c for c in prediction if c != " ")
            common = sum((ref_chars & pred_chars).values())
            totals.update(
                characters=len(reference), edits=edits, bag_reference=sum(ref_chars.values()),
                bag_prediction=sum(pred_chars.values()), bag_match=common,
                empty_output=not prediction, errors="error" in row,
            )
            item = {"image": page["image"], "edits": edits, "characters": len(reference)}
            per_page.append(item)
            if "blocks" in page:
                matched, number = block_order(page, row)
                ordered[page["image"]] = matched
                pairs = list(combinations(matched.values(), 2))
                totals.update(
                    reference_blocks=number, matched_blocks=len(matched), block_pairs=len(pairs),
                    ordered_pairs=sum(a < b for a, b in pairs),
                    no_matched_blocks=not matched, no_rankable_blocks=len(matched) < 2,
                )
        cer = [row["edits"] / row["characters"] for row in per_page]
        summaries[name] = {
            "totals": dict(totals), "median_page_cer": median(cer),
            "page_cer_at_most_10_percent": sum(value <= 0.1 for value in cer),
            "cases": per_page,
        }
        all_orders.append(ordered)
    shared = Counter()
    if len(all_orders) > 1 and all(all_orders):
        for page in manifest:
            if "blocks" not in page:
                continue
            orders = [engine[page["image"]] for engine in all_orders]
            common = sorted(set.intersection(*(set(order) for order in orders)))
            shared["blocks"] += len(common)
            shared["pages_with_pairs"] += len(common) >= 2
            for left, right in combinations(common, 2):
                shared["pairs"] += 1
                for name, order in zip(logs, orders):
                    shared[name] += order[left] < order[right]
    return {"pages": len(manifest), "engines": summaries, "shared_block_order": dict(shared)}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("manifest", type=Path)
    parser.add_argument("logs", nargs="+", help="NAME=LOG.ndjson or NAME=PART1.ndjson,PART2.ndjson")
    parser.add_argument("--group-by", help="score each distinct value of this manifest field")
    args = parser.parse_args()
    manifest = json.loads(args.manifest.read_text(encoding="utf-8"))
    logs = {}
    for arg in args.logs:
        name, paths = arg.split("=", 1)
        if not name or name in logs:
            parser.error("each log needs a unique engine name")
        logs[name] = read_logs(paths, manifest)
    if args.group_by:
        groups = defaultdict(list)
        for page in manifest:
            groups[page[args.group_by]].append(page)
        report = {name: score(pages, logs) for name, pages in groups.items()}
    else:
        report = score(manifest, logs)
    print(json.dumps(report, ensure_ascii=False))


if __name__ == "__main__":
    main()
