"""Compare cold requests through the extracted OCR CLI entry points."""

import argparse
import json
import os
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory
from time import perf_counter_ns


def measure(command, rss_path, environment, core):
    start = perf_counter_ns()
    result = subprocess.run(
        ["taskset", "-c", str(core), "/usr/bin/time", "-f", "%M", "-o", str(rss_path), *command],
        env=environment, check=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True,
    )
    elapsed = (perf_counter_ns() - start) / 1_000_000
    return {"total_ms": elapsed, "rss_kib": int(rss_path.read_text()), "text": result.stdout}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("moonbit")
    parser.add_argument("ocrs")
    parser.add_argument("ocrs_detector")
    parser.add_argument("ocrs_recognizer")
    parser.add_argument("manifest", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--core", type=int, required=True)
    parser.add_argument("--repeats", type=int, default=5)
    args = parser.parse_args()
    if not 1 <= args.repeats <= 30:
        parser.error("repeat count must be 1 through 30")
    cases = json.loads(args.manifest.read_text())
    commands = {
        "fast": [args.moonbit, "--preset", "fast"],
        "document": [args.moonbit, "--preset", "document"],
        "ocrs": [
            args.ocrs, "--detect-model", args.ocrs_detector, "--rec-model", args.ocrs_recognizer,
        ],
    }
    env = {key: value for key, value in os.environ.items() if not key.startswith("MOONBIT_OCR_")}
    env.update(RTEN_NUM_THREADS="1", RAYON_NUM_THREADS="1")
    engines = list(commands)
    all_trials = []
    with TemporaryDirectory(prefix="moonglyph-ocr-") as tmp:
        rss = Path(tmp) / "rss.txt"
        for index, page in enumerate(cases):
            image = page["image"]
            by_engine = {engine: [] for engine in engines}
            for repeat in range(args.repeats):
                for offset in range(len(engines)):
                    engine = engines[(index + repeat + offset) % len(engines)]
                    by_engine[engine].append(measure(
                        [*commands[engine], image], rss, env, args.core,
                    ))
            all_trials.append({"image": image, "engines": by_engine})
    with args.output.open("x", encoding="utf-8") as out:
        json.dump(all_trials, out, ensure_ascii=False)
        out.write("\n")


if __name__ == "__main__":
    main()
