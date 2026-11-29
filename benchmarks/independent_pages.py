"""Prepare a fixed independent evaluation from real document pages."""

import argparse
from concurrent.futures import ThreadPoolExecutor
import hashlib
from io import BytesIO
import json
from pathlib import Path
from urllib.parse import urlencode
from urllib.request import urlopen
import zipfile


ENGLISH_DATASET = "ADIP-QCRI/ADIP-DocLayNet-English"
ENGLISH_REVISION = "874f08bfe8e173b2a7b6c167177176ad34f87858"
ENGLISH_OFFSETS = range(17, 4991, 157)
ENGLISH_CONFIRMATION_OFFSETS = range(71, 4991, 113)
KOREAN_REVISION = "c8ea5be9e4f32b99680009fda9576bc9781f3071"
KOREAN_BASE = f"https://huggingface.co/datasets/schift-io/koocr-bench-v2/resolve/{KOREAN_REVISION}"
XFUND = {
    "zh.val.json": "b11140881255916a16670ea5006295d0185b8376287aa4aa76ae4e1107f61e3d",
    "zh.val.zip": "a30e6e5c274ea8236c9b00c46ab96d59829a5bcd08baee966fa433028b644456",
    "ja.val.json": "fd92f2482abbd3987ea56a944768e457da70ae909dee1e4121698ed76f5bd01f",
    "ja.val.zip": "ede7df922809e2675965a513002c4cc24132e5c5df6770331e1496a46f4954cd",
}


def get(url):
    with urlopen(url, timeout=90) as response:
        return response.read()


def save_page(output, name, data, **fields):
    path = (output / name).resolve()
    path.write_bytes(data)
    return {"image": str(path), "sha256": hashlib.sha256(data).hexdigest(), **fields}


def english_page(output, offset):
    query = urlencode(dict(dataset=ENGLISH_DATASET, config="default", split="test", offset=offset, length=1))
    page = json.loads(get("https://datasets-server.huggingface.co/rows?" + query))["rows"][0]["row"]
    image = page["image"]["src"]
    if f"/{ENGLISH_REVISION}/" not in image:
        raise ValueError("English dataset changed revision")
    if page["ocr_format"] != "json":
        return None
    layout = json.loads(page["layout"])
    elements = {element["id"]: element for element in json.loads(page["ocr"])}
    blocks = [
        elements[element] for element in layout["reading_order_elements"]
        if element in elements and elements[element].get("text", "").strip()
    ]
    if not blocks:
        return None
    return save_page(
        output, f"en-{offset:04}.jpg", get(image), offset=offset,
        source=page["original_filename"], category=page["doc_category"],
        reference="\n".join(block["text"] for block in blocks), blocks=blocks,
        width=page["width"], height=page["height"],
    )


def xfund_pages(output, archive_dir, language, phase=1, tilt=0):
    if tilt:
        from PIL import Image

    source = archive_dir / f"{language}.val.json"
    archive = archive_dir / f"{language}.val.zip"
    for path in (source, archive):
        with path.open("rb") as file:
            if hashlib.file_digest(file, "sha256").hexdigest() != XFUND[path.name]:
                raise ValueError(f"Unexpected XFUND checksum for {path}")
    pages = json.loads(source.read_text(encoding="utf-8"))["documents"]
    with zipfile.ZipFile(archive) as images:
        for offset in range(phase, len(pages), 2):
            page = pages[offset]
            labels = [item for item in page["document"] if item["text"].strip()]
            name = page["img"]["fname"]
            data = images.read(name)
            if tilt:
                with Image.open(BytesIO(data)) as original, BytesIO() as stream:
                    original.convert("RGB").rotate(
                        tilt, resample=Image.Resampling.BICUBIC, expand=True, fillcolor="white",
                    ).save(stream, format="PNG")
                    data = stream.getvalue()
                name = Path(name).stem + ".png"
            yield save_page(
                output, name, data, source=page["uid"],
                reference="\n".join(item["text"] for item in labels),
                **({"tilt_degrees": tilt} if tilt else {"labels": labels}),
            )


def korean_pages(output):
    rows = [
        json.loads(line) for line in get(KOREAN_BASE + "/manifest.jsonl").splitlines()
    ]
    seen = set()
    selected = []
    for row in sorted(rows, key=lambda row: row["id"]):
        if row["slice"] not in ("kdi_headings", "gwanbo_table") or row["split"] != "public":
            continue
        if row["source"] not in seen:
            selected.append(row)
            seen.add(row["source"])
    def page(row):
        return save_page(
            output, Path(row["image"]).name, get(f"{KOREAN_BASE}/{row['image']}"),
            source=row["source"], category=row["slice"],
            reference=get(f"{KOREAN_BASE}/{row['truth']['text']}").decode("utf-8"),
        )
    with ThreadPoolExecutor(max_workers=4) as pool:
        yield from pool.map(page, selected[::4])


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("dataset", choices=("en", "zh", "ja", "ko"))
    parser.add_argument("output", type=Path)
    parser.add_argument("--xfund", type=Path, help="directory with official XFUND v1.0 validation JSON and ZIP")
    parser.add_argument("--xfund-phase", type=int, choices=(0, 1), default=1,
                        help="select even or odd XFUND validation rows")
    parser.add_argument("--xfund-tilt", type=int, choices=range(-10, 11), default=0,
                        help="rotate XFUND inputs for a reading-order check, preserving the transcript")
    parser.add_argument("--exclude-english", type=Path, help="first English manifest for source-disjoint confirmation")
    args = parser.parse_args()
    if args.dataset in ("zh", "ja") and args.xfund is None:
        parser.error("--xfund is required for Chinese and Japanese")
    if args.xfund_tilt and args.dataset not in ("zh", "ja"):
        parser.error("--xfund-tilt requires Chinese or Japanese XFUND")
    args.output.mkdir(parents=True, exist_ok=True)
    if args.dataset == "en":
        offsets = ENGLISH_CONFIRMATION_OFFSETS if args.exclude_english else ENGLISH_OFFSETS
        excluded = set()
        if args.exclude_english:
            excluded = {page["source"] for page in json.loads(args.exclude_english.read_text())}
        with ThreadPoolExecutor(max_workers=4) as pool:
            pages = list(pool.map(lambda offset: english_page(args.output, offset), offsets))
        distinct = {}
        for page in pages:
            if page is not None and page["source"] not in excluded:
                distinct.setdefault(page["source"], page)
        pages = list(distinct.values())
    elif args.dataset == "ko":
        pages = list(korean_pages(args.output))
    else:
        pages = list(xfund_pages(args.output, args.xfund, args.dataset, args.xfund_phase, args.xfund_tilt))
    if len({page["sha256"] for page in pages}) != len(pages):
        raise ValueError("duplicate image in evaluation")
    (args.output / "cases.json").write_text(
        json.dumps(pages, ensure_ascii=False, indent=2) + "\n", encoding="utf-8",
    )
    (args.output / "paths.json").write_text(json.dumps([page["image"] for page in pages]) + "\n")
    print(f"{args.dataset}: {len(pages)} pages")


if __name__ == "__main__":
    main()
