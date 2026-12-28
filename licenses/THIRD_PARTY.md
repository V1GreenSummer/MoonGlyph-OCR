# Third-party software and models

| Component | License and upstream |
| --- | --- |
| MoonBit core and runtime | Apache-2.0. See `moonbit-core-NOTICE.txt` and the compiler distribution. [MoonBit core](https://github.com/moonbitlang/core) |
| mizchi/image 0.5.0 | Apache-2.0. [Source and license](https://github.com/mizchi/image-mbt) |
| mizchi/zlib 0.4.12 | Apache-2.0. [Source and license](https://github.com/mizchi/zlib.mbt) |
| moonbitlang/x 0.5.7, native only | Apache-2.0. [Source and license](https://github.com/moonbitlang/x) |
| moon-ort 0.1.1, native only | MIT. The compact build patches CPU memory pool configuration and runtime initialization. See `moon-ort-MIT.txt` and `moon-ort-third-party.md`. [Source](https://github.com/HuLunTunTao/moon-ort) |
| PDF.js, optional in the web bundle | Apache-2.0 for the PDF.js code. See `pdfjs/LICENSE` and notices accompanying the bundled resources. [Source](https://github.com/mozilla/pdf.js) |
| Liberation Sans 1.07.4, PDF.js web bundle only | GPL-2.0 with the font exceptions in `pdfjs/standard_fonts/LICENSE_LIBERATION`. Corresponding Debian 1:1.07.4-11 sources, patches and build instructions are in `pdfjs/standard_fonts/source/`. Redistribute these files with the fonts. |
| ONNX Runtime and ONNX Runtime Web | MIT. See `onnxruntime-MIT.txt` and `onnxruntime-third-party.txt`. [Source](https://github.com/microsoft/onnxruntime) |
| PP-OCRv6 Tiny text detection and recognition models | Apache-2.0. Copyright Baidu and/or the applicable PaddleOCR rights holders. See `rapidocr-models.md` and `models.txt`. [PaddleOCR detection](https://huggingface.co/PaddlePaddle/PP-OCRv6_tiny_det_onnx) · [PaddleOCR recognition](https://huggingface.co/PaddlePaddle/PP-OCRv6_tiny_rec_onnx) |
| Optional PP-OCRv6 Small detection and recognition models (release downloads) | Apache-2.0. Copyright Baidu and/or the applicable PaddleOCR rights holders. See `rapidocr-models.md`. [PaddleOCR Small detection](https://huggingface.co/PaddlePaddle/PP-OCRv6_small_det_onnx) · [PaddleOCR Small recognition](https://huggingface.co/PaddlePaddle/PP-OCRv6_small_rec_onnx) |

The optional SLANet Plus table model uses Apache-2.0. Its upstream model and ONNX conversion are listed in `models.txt`.
The optional PP-DocLayout-S and PicoDet_layout_1x_table detectors also use Apache-2.0. Their upstream models and pinned ONNX exports are listed in `models.txt`.

`Apache-2.0.txt` contains the license text used by the Apache-licensed components.
