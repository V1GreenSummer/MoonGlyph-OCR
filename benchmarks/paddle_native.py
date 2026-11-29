"""Run official PaddleOCR on the same image manifest as MoonGlyph OCR."""

import argparse
import json
from pathlib import Path
import sys
from time import perf_counter


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("manifest", type=Path)
    parser.add_argument("--detector-dir", type=Path, required=True)
    parser.add_argument("--recognizer-dir", type=Path, required=True)
    parser.add_argument("--threads", type=int, default=1)
    parser.add_argument("--no-mkldnn", action="store_true", help="disable oneDNN for unsupported CPU operators")
    parser.add_argument("--warmup", type=int, default=0)
    parser.add_argument("--repeats", type=int, default=1)
    args = parser.parse_args()
    if args.threads < 1 or args.warmup < 0 or args.repeats < 1:
        parser.error("threads and repeats must be positive and warmup must be nonnegative")
    manifest = json.loads(args.manifest.read_text(encoding="utf-8"))
    if not isinstance(manifest, list) or not manifest:
        parser.error("expected a nonempty JSON array of image paths or page records")
    images = [entry if isinstance(entry, str) else entry["image"] for entry in manifest]
    if args.warmup > len(images):
        parser.error("warmup count exceeds the number of images")

    started = perf_counter()
    from paddleocr import PaddleOCR

    engine = PaddleOCR(
        text_detection_model_name="PP-OCRv6_tiny_det",
        text_recognition_model_name="PP-OCRv6_tiny_rec",
        text_detection_model_dir=str(args.detector_dir.resolve()),
        text_recognition_model_dir=str(args.recognizer_dir.resolve()),
        use_doc_orientation_classify=False,
        use_doc_unwarping=False,
        use_textline_orientation=False,
        device="cpu",
        cpu_threads=args.threads,
        enable_mkldnn=not args.no_mkldnn,
    )
    print(json.dumps({"initialize_ms": (perf_counter() - started) * 1000}), file=sys.stderr)

    for image in images[:args.warmup]:
        engine.predict(image)
    for image in images:
        timings = []
        for _ in range(args.repeats):
            started = perf_counter()
            result, = engine.predict(image)
            timings.append((perf_counter() - started) * 1000)
        regions = []
        for text, vertices, confidence in zip(
            result["rec_texts"], result["rec_polys"], result["rec_scores"], strict=True
        ):
            xs, ys = zip(*vertices)
            regions.append({
                "text": text,
                "confidence": float(confidence),
                "bounds": {
                    "left": int(min(xs)), "right": int(max(xs)),
                    "top": int(min(ys)), "bottom": int(max(ys)),
                },
            })
        print(json.dumps({"image": image, "elapsed_ms": timings, "regions": regions}, ensure_ascii=False),
              flush=True)


if __name__ == "__main__":
    main()
