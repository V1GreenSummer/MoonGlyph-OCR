"""Render fixed multilingual OCR pages from a Noto Sans CJK font collection."""

import argparse
import json
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont


PAGES = [
    ("en", 0, ["Community reading room", "Open Monday to Friday", "Loan period 14 days", "Keep drinks near the door"]),
    ("zh-CN", 2, ["城市公共阅览室", "开放时间 周一至周五", "图书借阅期限为十四天", "请将饮品放在门口"]),
    ("zh-TW", 3, ["城市公共閱覽室", "開放時間 週一至週五", "圖書借閱期限為十四天", "請將飲品放在門口"]),
    ("ja", 0, ["市立図書館の閲覧室", "開館日は月曜日から金曜日まで", "本の貸出期間は十四日間です", "飲み物は入口に置いてください"]),
    ("ko", 1, ["시립 도서관 열람실", "월요일부터 금요일까지 열립니다", "도서 대출 기간은 십사 일입니다", "음료는 입구에 놓아 주세요"]),
]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("font_collection", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    output = args.output.resolve()
    output.mkdir()
    cases = []
    for language, font_index, lines in PAGES:
        for size, angle in ((39, 0), (22, 0), (39, 6)):
            font = ImageFont.truetype(str(args.font_collection), size, index=font_index)
            page = Image.new("RGB", (1024, 420), "white")
            draw = ImageDraw.Draw(page)
            for index, line in enumerate(lines):
                draw.text((45, 36 + index * 85), line, font=font, fill="black")
            if angle:
                page = page.rotate(angle, Image.Resampling.BICUBIC, expand=True, fillcolor="white")
            path = output / f"{language}-{size}-{angle}.png"
            page.save(path)
            cases.append({"image": str(path), "reference": "\n".join(lines)})
    (output / "cases.json").write_text(json.dumps(cases, ensure_ascii=False) + "\n", encoding="utf-8")


if __name__ == "__main__":
    main()
