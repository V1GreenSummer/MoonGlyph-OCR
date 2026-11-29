"""Prepare source-disjoint document pages for the table localization benchmark."""

import argparse
from bisect import bisect_left
from collections import Counter, defaultdict
import hashlib
import json
from pathlib import Path

import pyarrow.parquet as pq

from independent_pages import save_page


TEST_SHARDS = {
    "test-00000-of-00003.parquet": "449ce9be34a2124e4c27c7b212c27ceb95b16aa71cef3e8e57cd38068f7d279a",
    "test-00001-of-00003.parquet": "8adea8b215e108b5ad3b31be6bbd275f9565c77757355a0fe8da181584214d9f",
    "test-00002-of-00003.parquet": "a8870a85c3985056864b4c37dc529ae8b8e9a7a7b0d7bbacc9127a1b4d943174",
}
PREVIOUS_EVALUATION_OFFSETS = {
    17, 331, 488, 802, 1273, 1430, 1901, 2843, 3000, 3157, 3628, 3785, 3942,
    4256, 4570, 4884, 862, 1201, 1766, 1992, 2105, 2218, 2670, 2896, 3574, 3687,
    4591, 4704,
}


def open_test_shards(directory):
    shards = []
    for name, checksum in TEST_SHARDS.items():
        path = directory / name
        with path.open("rb") as source:
            if hashlib.file_digest(source, "sha256").hexdigest() != checksum:
                raise ValueError(f"Unexpected checksum for {path}")
        shards.append(pq.ParquetFile(path))
    return shards


def table_blocks(elements, width, height):
    for element in elements:
        if element["kind"] == "table":
            x1, y1, x2, y2 = element["bbox_2d"]
            if x1 < x2 and y1 < y2:
                yield {"kind": "table", "bbox": {
                    "x": x1 * width / 1000, "y": y1 * height / 1000,
                    "w": (x2 - x1) * width / 1000, "h": (y2 - y1) * height / 1000,
                }}
        yield from table_blocks(element.get("children", ()), width, height)


def read_candidates(shards):
    offset = 0
    columns = ["original_filename", "doc_category", "collection", "width", "height", "layout"]
    for shard in shards:
        for batch in shard.iter_batches(columns=columns, batch_size=100):
            for row in batch.to_pylist():
                width, height = row["width"], row["height"]
                boxes = table_blocks(json.loads(row["layout"])["elements"], width, height)
                yield {
                    "offset": offset,
                    "source": row["original_filename"],
                    "category": row["doc_category"],
                    "collection": row["collection"],
                    "width": width,
                    "height": height,
                    "blocks": list(boxes),
                }
                offset += 1
    if offset != 4991:
        raise ValueError(f"Expected 4,991 test rows, got {offset}")


def select_pages(candidates, excluded, per_kind):
    # Cover the rarer multi-table pages before reserving each document for a
    # single stratum and split. Reserve specialist documents first, and rank
    # their pages by a fixed digest independently of the models.
    kinds_by_source = defaultdict(set)
    for case in candidates:
        kinds_by_source[case["source"]].add(min(2, len(case["blocks"])))
    candidates = sorted(candidates, key=lambda case: (
        len(kinds_by_source[case["source"]]),
        hashlib.sha256(str(case["offset"]).encode()).digest(),
    ))
    used = set(excluded)
    splits = {"development": [], "confirmation": []}
    for kind in (2, 1, 0):
        for cases in splits.values():
            count = 0
            for case in candidates:
                source = case["source"]
                if source in used or min(2, len(case["blocks"])) != kind:
                    continue
                used.add(source)
                cases.append(case)
                count += 1
                if count == per_kind:
                    break
            else:
                raise ValueError(f"Only {count} distinct documents available for stratum {kind}")
    return splits


def selected_images(shards, offsets):
    start = 0
    index = 0
    for shard in shards:
        for number in range(shard.metadata.num_row_groups):
            end = start + shard.metadata.row_group(number).num_rows
            next_index = bisect_left(offsets, end, index)
            if next_index > index:
                column = shard.read_row_group(number, columns=["image"])["image"]
                for offset in offsets[index:next_index]:
                    yield offset, column[offset - start].as_py()["bytes"]
            start = end
            index = next_index


def write_splits(output, splits, shards):
    wanted = {case["offset"]: (name, case) for name, cases in splits.items() for case in cases}
    saved = {name: [] for name in splits}
    for name in saved:
        (output / name).mkdir(parents=True, exist_ok=True)
    for offset, image in selected_images(shards, sorted(wanted)):
        name, case = wanted[offset]
        saved[name].append(save_page(output / name, f"page-{offset:04}.jpg", image, **case))
    all_cases = [case for cases in saved.values() for case in cases]
    if len({case["sha256"] for case in all_cases}) != len(wanted):
        raise ValueError("Missing or duplicate image in evaluation")
    for name, cases in saved.items():
        (output / name / "cases.json").write_text(
            json.dumps(cases, ensure_ascii=False, indent=2) + "\n", encoding="utf-8",
        )
        print(name, dict(Counter(min(2, len(case["blocks"])) for case in cases)))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("parquet", type=Path, help="directory with the three pinned test shards")
    parser.add_argument("output", type=Path)
    parser.add_argument("--exclude", type=Path, action="append", default=[])
    parser.add_argument("--per-kind", type=int, default=20)
    args = parser.parse_args()
    if args.per_kind < 1:
        parser.error("--per-kind must be positive")
    excluded = {
        case["source"] for manifest in args.exclude
        for case in json.loads(manifest.read_text(encoding="utf-8"))
    }
    shards = open_test_shards(args.parquet)
    candidates = list(read_candidates(shards))
    excluded.update(
        case["source"] for case in candidates if case["offset"] in PREVIOUS_EVALUATION_OFFSETS
    )
    splits = select_pages(candidates, excluded, args.per_kind)
    write_splits(args.output, splits, shards)


if __name__ == "__main__":
    main()
