"""Evaluate row, column and merged-cell structure on the document table samples."""

import argparse
from collections import Counter
import json
from pathlib import Path
import subprocess

from document_inputs import TableReference, table_cases
from release_scores import normalize


class TableGrid(TableReference):
    def __init__(self, html):
        super().__init__()
        self.row = -1
        self.column = 0
        self.occupied = {}
        self.positions = []
        self.feed(html)
        if len(self.positions) != len(self.cells):
            raise ValueError("reference table has unclosed cells")

    def handle_starttag(self, tag, attrs):
        super().handle_starttag(tag, attrs)
        if tag == "tr":
            self.row += 1
            self.column = 0
        if tag in ("td", "th"):
            attrs = dict(attrs)
            rowspan = int(attrs.get("rowspan", 1))
            colspan = int(attrs.get("colspan", 1))
            while any(self.occupied.get(col, 0) > self.row
                      for col in range(self.column, self.column + colspan)):
                self.column += 1
            self.positions.append((self.row, self.column, rowspan, colspan))
            for col in range(self.column, self.column + colspan):
                self.occupied[col] = self.row + rowspan
            self.column += colspan


def score(reference, prediction):
    observed = [tuple(cell[key] for key in ("row", "column", "rowspan", "colspan"))
                for cell in prediction["cells"]]
    texts = {position: normalize(cell["text"])
             for position, cell in zip(observed, prediction["cells"], strict=True)}
    nonempty = [(pos, text) for pos, text in zip(reference.positions, reference.cells, strict=True) if text]
    return Counter(
        tables=1,
        grid_exact=(observed == reference.positions and prediction["rows"] == reference.row + 1
                    and prediction["columns"] == len(reference.occupied)),
        reference_cells=len(reference.positions),
        cells_grid_matched=len(set(observed).intersection(reference.positions)),
        nonempty_reference_cells=len(nonempty),
        text_exact=sum(texts.get(position) == text for position, text in nonempty),
    )


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("annotations", type=Path)
    parser.add_argument("images_archive", type=Path)
    parser.add_argument("ocr", type=Path)
    parser.add_argument("model", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    args.output.mkdir()
    cases = table_cases(args.output, args.annotations, args.images_archive)
    with args.annotations.open(encoding="utf-8") as source:
        references = {row["image_name"]: row["gt_table"] for row in map(json.loads, source)}
    counts = {"simple": Counter(), "complex": Counter()}
    for case in cases:
        path = args.output / case["id"]
        with path.with_suffix(".json").open("w", encoding="utf-8") as stdout, \
                path.with_suffix(".stderr").open("w", encoding="utf-8") as stderr:
            subprocess.run([args.ocr, case["image"], "--preset", "form", "--table-model", args.model],
                           stdout=stdout, stderr=stderr, check=True)
        prediction = json.loads(path.with_suffix(".json").read_text(encoding="utf-8"))
        reference = TableGrid(references[case["source_name"]])
        counts[case["table_type"]].update(score(reference, prediction))
    print(json.dumps(counts, indent=2))


if __name__ == "__main__":
    main()
