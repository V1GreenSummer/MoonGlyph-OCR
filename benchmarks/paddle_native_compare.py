"""Compare Linux OCR latency with official PaddleOCR on the same CPU."""

import argparse
import json
import os
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory
from time import perf_counter_ns

from native_cold import measure


def measure_resident(command, manifest, images, core, env):
    command = ["taskset", "-c", str(core), "stdbuf", "-oL", *command]
    previous = perf_counter_ns()
    timings = []
    with subprocess.Popen(command, env=env, stdout=subprocess.PIPE, text=True) as process:
        for line in process.stdout:
            now = perf_counter_ns()
            record = json.loads(line)
            if len(timings) >= len(images) or record.get("image") != images[len(timings)]:
                raise ValueError(f"results do not match {manifest}")
            if "error" in record:
                raise ValueError(f"OCR failed for {record['image']}: {record['error']}")
            timings.append((now - previous) / 1_000_000)
            previous = now
        if process.wait() != 0 or len(timings) != len(images):
            raise ValueError(f"incomplete results for {manifest}")
    return timings[1:]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("moonbit", type=Path)
    parser.add_argument("manifest", type=Path, help="JSON array of image paths")
    parser.add_argument("--detector-dir", type=Path, required=True)
    parser.add_argument("--recognizer-dir", type=Path, required=True)
    parser.add_argument("--no-mkldnn", action="store_true")
    parser.add_argument("--core", type=int, required=True)
    parser.add_argument("--repeats", type=int, default=3)
    parser.add_argument("--resident", action="store_true", help="reuse one engine and exclude its first image")
    args = parser.parse_args()
    if not 1 <= args.repeats <= 30:
        parser.error("repeat count must be 1 through 30")
    images = json.loads(args.manifest.read_text(encoding="utf-8"))
    if not isinstance(images, list) or not images or not all(isinstance(image, str) and image for image in images):
        parser.error("expected a nonempty array of image paths")

    commands = {
        "moon": [str(args.moonbit.resolve()), "--preset", "document", "--json"],
        "paddle": [
            sys.executable, str(Path(__file__).with_name("paddle_native.py")),
            "--detector-dir", str(args.detector_dir), "--recognizer-dir", str(args.recognizer_dir),
        ],
    }
    if args.no_mkldnn:
        commands["paddle"].append("--no-mkldnn")
    env = {key: value for key, value in os.environ.items() if not key.startswith("MOONBIT_OCR_")}
    env.update(PADDLE_PDX_DISABLE_MODEL_SOURCE_CHECK="True", OMP_NUM_THREADS="1",
               MKL_NUM_THREADS="1", OPENBLAS_NUM_THREADS="1")
    with TemporaryDirectory(prefix="moonglyph-paddle-cold-") as temporary:
        root = Path(temporary)
        manifest = root / "single.json"
        if args.resident:
            batch = [images[0], *images]
            manifest.write_text(json.dumps(batch), encoding="utf-8")
            commands["moon"][-1:] = ["--batch"]
            results = {name: [] for name in commands}
            for repeat in range(args.repeats):
                order = tuple(commands) if repeat % 2 == 0 else tuple(reversed(commands))
                for name in order:
                    command = [*commands[name], str(manifest)]
                    results[name].append(measure_resident(command, manifest, batch, args.core, env))
            for index, image in enumerate(images):
                print(json.dumps({
                    "image": image,
                    "engines": {name: [{"total_ms": trial[index]} for trial in runs]
                                for name, runs in results.items()},
                }, ensure_ascii=False))
            return
        for index, image in enumerate(images):
            manifest.write_text(json.dumps([image]), encoding="utf-8")
            arguments = {"moon": image, "paddle": str(manifest)}
            results = {name: [] for name in commands}
            for repeat in range(args.repeats):
                order = tuple(commands) if (index + repeat) % 2 == 0 else tuple(reversed(commands))
                for name in order:
                    command = [*commands[name], arguments[name]]
                    trial = measure(command, root / "rss.txt", env, args.core)
                    del trial["text"]
                    results[name].append(trial)
            print(json.dumps({"image": image, "engines": results}, ensure_ascii=False), flush=True)


if __name__ == "__main__":
    main()
