"""Run a language-matched Tesseract baseline on a page manifest."""

import argparse
import json
import os
from pathlib import Path
import subprocess


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("executable")
    parser.add_argument("language", choices=("chi_sim", "jpn", "kor"))
    parser.add_argument("manifest", type=Path)
    args = parser.parse_args()
    env = dict(os.environ, OMP_THREAD_LIMIT="1")
    for page in json.loads(args.manifest.read_text()):
        result = subprocess.run(
            [args.executable, page["image"], "stdout", "-l", f"{args.language}+eng", "--psm", "3"],
            check=True, stdout=subprocess.PIPE, env=env, encoding="utf-8",
        )
        print(json.dumps({"image": page["image"], "text": result.stdout}, ensure_ascii=False))


if __name__ == "__main__":
    main()
