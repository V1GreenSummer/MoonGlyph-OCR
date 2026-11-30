# PDF、手写体和表格图片评测

使用 MoonGlyph OCR 的 Linux 发行包、文档预设和随包的 PP-OCRv6 Tiny 权重。对照为 Ocrs 的 `548732120c391e9e48560aa73b670815a9064678` 提交及默认模型，以及 Tesseract 5.5.5 配合 `tessdata_fast` 英语权重。三套程序读取相同的 PNG。Tesseract 对已裁好的手写行使用单行模式 `--psm 7`，其余图片使用整页自动分割模式 `--psm 3`。本轮用来核对输入边界和转录质量，速度与内存数据见[发行验收](RELEASE.md)。 [Ocrs](https://github.com/robertknight/ocrs) · [Tesseract 模型](https://github.com/tesseract-ocr/tessdata_fast/tree/4.1.0)

## PDF

生成两份各两页的英文 PDF，一份保留可复制的文字层，一份只保存扫描图像。用 Poppler 的 `pdftotext` 核对两份文件的文字层，再分别用 120 和 240 DPI 渲染成 PNG，每个引擎共识别 8 张图。这组样本使用相同的干净排版，覆盖输入流程和两档分辨率。真实复杂版面的结果见[独立英文文档评测](RELEASE.md#独立英文文档)。

| 输入 | MoonGlyph OCR | Ocrs | Tesseract |
| --- | ---: | ---: | ---: |
| 有文字层，转图后的字符编辑数 / 498 | 0 | 3 | 0 |
| 纯图像，转图后的字符编辑数 / 498 | 0 | 3 | 0 |

当前版本的 Linux CLI 支持直接输入这两类 PDF，并在 JSON 中按页返回 OCR 结果。MoonBit 浏览器组件的 `recognize_pdf` 接收 PDF 原始字节，并复用已加载的 OCR 模型。发行检查覆盖两页扫描件、损坏 PDF、页序、词框以及报错后继续处理 PNG。 [PDF 接入方式](../README.md#识别-pdf)

需要自行控制分辨率或先提取文字层时，调用方可以渲染指定页面，再把每页图片交给 OCR。下面是手动渲染扫描页的示例。

```sh
mkdir -p pages
pdftoppm -r 150 -png input.pdf pages/page
for image in pages/page-*.png; do
  ./moonglyph-ocr "$image" --json
done
```

### 优先读取 PDF 文字层

#### Linux 命令行

从 v0.8.0 起，可添加 `--prefer-pdf-text-layer`，并可同时传入 `--words` 获取词框。在同一份 PDF 中，CLI 用 Poppler 的 `pdfimages` 检查有图像的页面，用 `pdftotext` 读取其余页面的文字与位置。文字层成功读取的行和词使用固定置信度 `1`，坐标换算成与普通 OCR 相同的页面像素尺寸，包含 PDF 页面自带的旋转。含图像、提取失败或没有可用文字的页面会使用 OCR。处理描成矢量轮廓的文字时使用默认 OCR。该选项适用于单文件、标准输入和 `--batch`，同时接受 `--pdf-raster-long-edge`。 [Poppler 的 TSV 坐标格式](https://manpages.debian.org/trixie/poppler-utils/pdftotext.1.en.html)

```sh
./moonglyph-ocr --prefer-pdf-text-layer --words --pdf-raster-long-edge 1600 document.pdf
```

在同一台 Linux 主机固定到一个逻辑核，各运行五次并交替顺序。从启动 CLI 到收到完整 JSON 计时，使用文档预设、1,600 像素长边和词框输出。

| 样本与页数 | 逐页 OCR 中位耗时 | 优先文字层中位耗时 | 结果完全一致的页数 |
| --- | ---: | ---: | ---: |
| 发布回归生成的 3 页混合 PDF | 0.905 秒 | 0.654 秒 | 2 / 3 |
| Shared MIME-info 规范前 6 页 | 6.555 秒 | 0.113 秒 | 0 / 6 |
| 下节的 8 页真实扫描 PDF | 15.319 秒 | 15.071 秒 | 8 / 8 |

混合文档中的纯文字页和规范的六页使用原 PDF 提供的文字及词框。八页扫描件的结果包含逐字段一致的词框和置信度，两种模式的耗时区间有重叠。

`TEXT_PDF` 取 Ubuntu `shared-mime-info` 2.4-4 自带的 `shared-mime-info-spec.pdf`，用 `pdfseparate -f 1 -l 6` 取前六页后按页码用 `pdfunite` 合并。`SCAN_PDF` 用下节的 `scans.pdf`。

```sh
python benchmarks/pdf_scan_scores.py native-latency "$NATIVE" \
  "$OUTPUT/mixed.pdf" "$TEXT_PDF" "$SCAN_PDF" --core 2 --repeats 5
```

#### 浏览器组件

从 v0.8.0 起，可以在 `recognizePdf` 传入 `preferTextLayer: true`，或在 MoonBit 的 `recognize_pdf` 传入 `prefer_text_layer=true`。这是行框模式，打开引擎时使用 `words: false`（MoonBit 为 `words=false`）。适合提取整页文字、建立搜索索引或高亮整行。需要词框、字符过滤或 OCR 方向校正时，沿用默认的逐页 OCR。

组件逐页检查 PDF。简单横排文字页直接读取 PDF.js 提供的文本和字体位置，行框换算到与 OCR 相同的页面像素坐标系。这些行的 `confidence` 固定为 `1`，表示文字来自 PDF 文字层。涉及图片、绘图、不可见文本绘制模式或不支持的文本方向时，整页走 OCR。启用预览时，每一页仍会返回预览图。 [PDF.js 文本项与坐标接口](https://mozilla.github.io/pdf.js/api/draft/module-pdfjsLib.html#~TextItem)

用发行回归生成的三页测试 PDF，在 Linux Chromium 156 交替测了五轮。第一页为纯文字，第二页为图片加文字标题，第三页为纯扫描。两侧都用 1,600 像素的页面尺寸和 640 像素的预览，从请求 PDF 至回调或完成计时，模型已加载。

| 延迟中位数 | 逐页 OCR | 优先文字层 |
| --- | ---: | ---: |
| 第一页 | 567 ms | 144 ms |
| 整份三页 PDF | 1,269 ms | 975 ms |

三页均返回尺寸、坐标和预览。后两页保留 OCR，逐轮转录一致。用 `tools/check_release.sh` 生成的 `mixed.pdf`，在同一个浏览器集成目录对照复跑。

另抽查 Ubuntu 附带的 Shared MIME-info 2.4-4 规范、Fontconfig 2.15.0 用户手册、foo2zjs 驱动手册和 Arphic UMing 字体对比文档各前两页。前三份的六页直接读取文字，字体对比文档的两页带裁剪和绘图，使用 OCR。八页均返回了文字。

同样的配置在下节八页真实扫描件上交替测了三轮。纯 OCR 和优先文字层的整份中位耗时分别为 20.76 秒和 20.79 秒，逐页文字和尺寸一致。用下节生成的 `scans.pdf` 替换命令中的 `mixed.pdf` 即可复跑。

```sh
MOONBIT_OCR_PDF_COMPARE_TEXT_LAYER=1 MOONBIT_OCR_PDF_PREVIEW_LONG_EDGE=640 \
  node benchmarks/web_pdf_latency.mjs "$NODE_MODULES" "$CHROMIUM" \
  "$BROWSER_SITE" "$BROWSER_SITE" "$OUTPUT/mixed.pdf" 5 document 1600
```

### 真实文档图像组成的 PDF

取浏览器对照清单中各语种的前四页。英文来自 ADIP-DocLayNet-English 确认集，中文来自 XFUND 验证集。将八页原始图像组合为同一个 PDF，用 `pdftotext` 确认没有文本层。Linux CLI 和 Chromium 都使用 v0.1.1 发行包的 `document` 预设处理整份 PDF，渲染长边为 2,400 像素。评分对照原始图像标注，包含字符内容和阅读顺序。两端每页均输出文字。 [样本出处](BROWSER.md#与-paddleocrjs-的同机对照)

| 整页字符错误率 | Linux CLI | Chromium |
| --- | ---: | ---: |
| 英文，4 页、15,888 字符，`document` | 8.20% | 8.30% |
| 英文，4 页、15,888 字符，`form` | 40.80% | 40.79% |
| 中文，4 页、3,117 字符，`document` | 55.89% | 55.79% |
| 中文，4 页、3,117 字符，`form` | 31.57% | 31.50% |

同一份 PDF 还用 `form` 预设复跑，两端均读出八页。这组具有横向字段对齐的中文表单适合 `form`，英文文档适合 `document`。整页字符错误率同时反映转录和阅读顺序。

`cases.json` 使用浏览器对照清单。`BROWSER_SITE` 指向浏览器集成示例目录，静态资产位于其 `ocr/` 子目录。

```sh
python benchmarks/pdf_scan_scores.py prepare cases.json .assets/pdf-real
"$NATIVE" --preset document --json .assets/pdf-real/scans.pdf > native.json
node benchmarks/web_pdf_latency.mjs "$NODE_MODULES" "$CHROMIUM" - "$BROWSER_SITE" \
  .assets/pdf-real/scans.pdf 1 > browser.json
python benchmarks/pdf_scan_scores.py score .assets/pdf-real/pages.json native.json browser.json
```

将 CLI 的预设改成 `form`，并在 Node 命令末尾附加 `form`，可复跑表单预设。

### 长边分辨率与处理开销

从 v0.3.0 起可在运行时指定 PDF 渲染长边。Linux CLI 使用 `--pdf-raster-long-edge 1600`，JavaScript 使用 `rasterLongEdge: 1600`，MoonBit 使用 `raster_long_edge=1600`。取值范围为 320 至 2,400 像素，默认 2,400。Poppler 缩放时可能向上取整一像素，高亮坐标以结果中的 `width` 和 `height` 为准。

在同一份八页 PDF 上，用 `document` 预设在 Linux 桌面 Chromium 交替测试两轮。时间包含页渲染、识别和预览生成。内存为浏览器所有进程的峰值 PSS。

| Chromium 指标 | 长边 2,400 | 长边 1,600 |
| --- | ---: | ---: |
| 整份用时中位数 | 31.43 秒 | 26.26 秒 |
| 峰值 PSS 中位数 | 707 MiB | 666 MiB |
| 英文，字符错误率 | 8.30% | 8.64% |
| 中文表单，字符错误率 | 55.79% | 54.38% |

两种设置均返回了八页结果。Linux CLI 也用同一文件复跑，英文错误率分别为 8.20% 和 8.36%，中文表单分别为 55.89% 和 53.38%。可用同一浏览器集成示例同时作为基线和候选目录来复测。手机上也可通过 [设备评测页](mobile_pdf.html) 选择不同渲染尺寸。

```sh
MOONBIT_OCR_WEB_MEASURE_PSS=1 node benchmarks/web_pdf_latency.mjs \
  "$NODE_MODULES" "$CHROMIUM" "$BROWSER_SITE" "$BROWSER_SITE" \
  .assets/pdf-real/scans.pdf 2 document 1600
```

### PDF 预览开销

JavaScript 的 `previewLongEdge` 可单独设置预览图的长边上限，取值为 1 至 2,400 像素，默认跟随 `rasterLongEdge`。网页演示使用 960 像素预览，OCR 仍按原来的 2,400 像素页图识别。回调的页尺寸和文字坐标以 OCR 页图为准。页面渲染结束后释放 PDF.js 页资源，OCR Worker 使用转移过去的像素继续推理。 [PDF.js 页资源接口](https://mozilla.github.io/pdf.js/api/draft/module-pdfjsLib-PDFPageProxy.html)

在同一份八页扫描 PDF 上交替跑两轮 Linux Chromium 156。两边都以 2,400 像素识别，逐页文字和返回的 OCR 页尺寸一致。

| 指标 | v0.4.0 全尺寸预览 | 960 像素预览 |
| --- | ---: | ---: |
| 八页 PNG 总量 | 8.93 MiB | **3.20 MiB** |
| 首页用时中位数 | 4.83 秒 | 5.15 秒 |
| 整份用时中位数 | 26.40 秒 | 27.65 秒 |
| Chromium 峰值 PSS 中位数 | 681 MiB | 680 MiB |

八页 PNG 总量降低 64.2%。两轮桌面测试主要量化预览体积和端到端耗时，峰值 PSS 的轮间差异大于两组中位数的差值。

复跑时令 `BASELINE_SITE` 和 `CANDIDATE_SITE` 分别指向两个浏览器集成示例目录，静态资产位于各自的 `ocr/`。

```sh
MOONBIT_OCR_WEB_MEASURE_PSS=1 MOONBIT_OCR_PDF_PREVIEW_LONG_EDGE=960 \
  node benchmarks/web_pdf_latency.mjs "$NODE_MODULES" "$CHROMIUM" \
  "$BASELINE_SITE" "$CANDIDATE_SITE" .assets/pdf-real/scans.pdf 2 document 2400
```

MoonBit SDK 可在 `recognize_pdf` 中传入 `on_page_preview=(page, image, total) => ...`。`image` 是网页端的 PNG Blob，`preview_long_edge` 默认 960 像素。用 `page.width`、`page.height` 将文字框换算为百分比，就可以在缩小后的预览图上定位文字。 [独立应用实现](../examples/browser-client)

### 逐页处理 PDF

使用 JavaScript 时，给 `recognizePdf` 传入 `collectPages: false` 和 `onPage`。MoonBit 对应 `collect_pages=false` 和 `on_page`。回调收到相同的页码、文字和坐标，结束时返回空数组。JavaScript 会等待异步回调完成再处理下一页，调用方可以逐页写入文件、保存到数据库或更新网页。浏览器演示也以这一模式处理 PDF。

从 URL 或 `Blob` 读入的 PDF 数据可以直接交给 PDF.js 的 Worker。传入 `Uint8Array` 或 `ArrayBuffer` 时保留调用方的原始数据，因此同一份字节仍可以用于下载、预览或再次识别。

```moonbit
async fn read_scan(
  engine : @browser.Engine,
  source : @browser.ImageSource,
  consume : (@browser.PdfPage, Int32) -> Unit raise,
) -> Unit {
  ignore(engine.recognize_pdf(
    source,
    pdf_module_url="/ocr/pdfjs/pdf.mjs",
    pdf_worker_url="/ocr/pdfjs/pdf.worker.mjs",
    collect_pages=false,
    on_page=consume,
  ))
}
```

用 v0.17.0 发行包和流式实现，在 Linux 桌面 Chromium 上用同一份八页扫描 PDF 交替运行两轮。两边都以 2,400 像素识别、960 像素生成预览，并通过回调校验结果。逐页文字与页尺寸一致。

| 指标，两轮中位数 | 收集整份结果 | 仅通过回调交付 |
| --- | ---: | ---: |
| 最终返回的页数 | 8 | 0 |
| 整份用时 | 25.13 秒 | 25.05 秒 |
| 全浏览器峰值 PSS | 619 MiB | 615 MiB |

全浏览器峰值 PSS 包含浏览器进程、PDF.js 与 OCR Worker。两组数值接近，流式模式的直接收益是已处理页面的结果引用可以释放。

```sh
MOONBIT_OCR_WEB_MEASURE_PSS=1 MOONBIT_OCR_PDF_COMPARE_STREAM=1 MOONBIT_OCR_PDF_PREVIEW_LONG_EDGE=960 \
  node benchmarks/web_pdf_latency.mjs "$NODE_MODULES" "$CHROMIUM" \
  "$BASELINE_SITE" "$CANDIDATE_SITE" .assets/pdf-real/scans.pdf 2 document 2400
```

### 逐页错误处理

JavaScript 的 `onPageError(page, error, total)` 与 MoonBit 的 `on_page_error=(page, message, total) => ...` 支持在单页失败后继续处理。页码沿用原始 PDF 页码，`total` 是本次选中的页数。回调结束后再处理下一页。收集模式返回成功页，流式模式用 `onPage` 或 `on_page` 交付成功页。两个随包示例都会显示坏页的页码，并保留已生成的预览和可复制文字。

设置这项回调由调用方选择。PDF 无法打开、页码范围错误、回调异常和取消仍会中止请求。原有调用也可以继续按默认方式在遇到坏页时结束。 [浏览器发行验收](../tools/smoke_release.mjs)

```javascript
const pages = await ocr.recognizePdf(pdfFile, {
  pdfModuleUrl: "/ocr/pdfjs/pdf.mjs",
  pdfWorkerUrl: "/ocr/pdfjs/pdf.worker.mjs",
  onPageError(page, error, total) {
    failedPages.push({ page, total, message: error.message });
  },
});
```

发行测试生成一份三页扫描 PDF，中间页的页树对象损坏。严格模式报告第 2 页出错，逐页恢复模式交付第 1 页和第 3 页的文字与预览。测试也验证错误回调可以取消识别。

## 英文手写体

从 IAM-line 的 `test` split 前 96 行按固定步幅 4 取 24 张手写行，共 1,341 个参考字符。字符错误率是字符增、删、改次数之和除以参考字符总数，保留大小写和标点，统一 Unicode 和空白。该小样本衡量行图转录。整页手稿和中文手写的实测见下文。 [IAM 原始数据](https://fki.tic.heia-fr.ch/databases/iam-handwriting-database) · [IAM-line 固定修订](https://huggingface.co/datasets/Teklia/IAM-line/tree/fbdad97500ce54635c0d1ba306bf535cb40656cf)

| 引擎 | 字符编辑数 | 字符错误率 | 整行完全正确 |
| --- | ---: | ---: | ---: |
| MoonGlyph OCR | 264 | 19.69% | 0 / 24 |
| Ocrs | 733 | 54.66% | 0 / 24 |
| Tesseract | 557 | 41.54% | 0 / 24 |

MoonGlyph OCR 在这组手写样本上读出了部分内容，所有行都需要核对。产品使用时，应把手写识别结果作为待确认文本。

### 可选 Small 识别器

在同一固定版本的 IAM-line `test` 中另取偏移 512 起的连续 48 行。两种配置共用 Tiny 检测器、CPU 版 ONNX Runtime 和 `document` 预设，只切换识别模型。Linux 单线程在同一逻辑核交替跑两轮，整批用时包含初始化、图片读取和识别。Small 在 Chromium 与 Linux 的转录逐行一致。 [Small 模型卡](https://huggingface.co/PaddlePaddle/PP-OCRv6_small_rec_onnx)

| 48 行英文手写对照 | Tiny | Small |
| --- | ---: | ---: |
| 字符错误率，1,803 字符 | 20.97% | 11.54% |
| 整行完全正确 | 0 / 48 | 3 / 48 |
| 整批用时中位数 | 1.64 秒 | 2.71 秒 |
| 识别器文件大小 | 4.35 MiB（ORT） | 20.25 MiB（ONNX） |

从发行页下载 `PP-OCRv6_rec_small.onnx`，或用源码中的模型获取工具下载。Linux CLI 可通过 `--recognizer-model` 传入识别权重，MoonBit 网页应用可在 `Engine::open` 中设置 `recognizer_url`。 [获取发行包与模型](https://github.com/V1GreenSummer/MoonGlyph-OCR/releases)

```sh
./moonglyph-ocr handwriting.png --preset document \
  --recognizer-model PP-OCRv6_rec_small.onnx
```

复跑可将同一套文件传给评测脚本。

```sh
python benchmarks/handwriting_models.py ./ocr-bin ./libonnxruntime.so \
  ./PP-OCRv6_det_tiny.ort ./PP-OCRv6_rec_tiny.ort \
  PP-OCRv6_rec_small.onnx .assets/iam-confirmation
```

### 192 行英文确认集

从同一 IAM-line 测试集第 24 条开始，每隔 120 条取连续 8 条，以 0 为起点，共 24 组、192 行。与前文 48 行无重叠，与最早的 24 行重合 2 行。字符统计保留大小写与标点，词统计在同一规范化文本上按空白切分。编辑次数包含多读出的词，因此词错误率可以超过 100%。Linux 使用 MoonGlyph OCR 0.29.0 的 `line` 预设、Tiny 检测器和同一 ONNX Runtime，三个识别器在 Intel Core Ultra 9 285K 的同一逻辑核上顺序交替运行两轮。整批耗时包含模型初始化、读图和识别。Ocrs 使用前文相同提交及模型。Tesseract 5.5.5 使用 `tessdata_fast` 4.1.0 英文权重和 `--psm 7`。两者逐行启动，只比较识别质量。 [IAM-line 固定修订](https://huggingface.co/datasets/Teklia/IAM-line/tree/fbdad97500ce54635c0d1ba306bf535cb40656cf) · [Ocrs](https://github.com/robertknight/ocrs/tree/548732120c391e9e48560aa73b670815a9064678)

| 识别配置 | 字符错误率，8,248 字符 | 词错误率，1,705 词 | 完全正确行 | 空输出 | 识别权重 | 192 行整批耗时中位数 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| MoonGlyph + PP-OCRv6 Tiny | 19.69% | 62.76% | 1 / 192 | 0 | 4.35 MiB | 13.77 秒 |
| MoonGlyph + PP-OCRv6 Small | **13.02%** | **48.21%** | 7 / 192 | 0 | 20.25 MiB | 37.07 秒 |
| MoonGlyph + 英文 PP-OCRv5 Mobile | 16.85% | 48.56% | 13 / 192 | 2 | 7.51 MiB | 18.50 秒 |
| Ocrs | 55.31% | 103.70% | 0 / 192 | 0 | — | — |
| Tesseract | 51.72% | 92.67% | 0 / 192 | 10 | — | — |

按字符编辑量选型时，Small 在这组样本上比 Tiny 少 550 次修改。Small 和英文 PP-OCRv5 Mobile 分别在 Linux 与 Chromium 上复跑，两个平台的转录均逐行一致。英文 PP-OCRv5 Mobile 的权重比 Small 小，整行完全正确数较多，整批的字符错误数也较多。应用可根据包体限制和人工核对方式选择模型。 [英文模型与哈希](https://github.com/RapidAI/RapidOCR/blob/v3.10.0/python/rapidocr/default_models.yaml)

复跑需 Python 的 Pillow、RapidFuzz 和 PyArrow，以及上述 Linux 发行包。使用源码中的模型下载工具时，可加 `--with-english-recognizer` 下载并校验英文权重。也可直接使用下方链接。

```sh
mkdir -p .assets/iam
curl -fL https://huggingface.co/datasets/Teklia/IAM-line/resolve/fbdad97500ce54635c0d1ba306bf535cb40656cf/data/test.parquet \
  -o .assets/iam/test.parquet
curl -fL https://www.modelscope.cn/models/RapidAI/RapidOCR/resolve/v3.10.0/onnx/PP-OCRv5/rec/en_PP-OCRv5_rec_mobile.onnx \
  -o .assets/iam/en_PP-OCRv5_rec_mobile.onnx
python3 benchmarks/handwriting_models.py ./ocr-bin ./libonnxruntime.so \
  ./PP-OCRv6_det_tiny.ort ./PP-OCRv6_rec_tiny.ort ./PP-OCRv6_rec_small.onnx \
  .assets/iam/confirmation --preset line --test-parquet .assets/iam/test.parquet --iam-confirmation \
  --english-recognizer .assets/iam/en_PP-OCRv5_rec_mobile.onnx \
  --ocrs /path/to/ocrs /path/to/ocrs-det.onnx /path/to/ocrs-rec.onnx \
  --tesseract "$(command -v tesseract)" --tessdata /path/to/tessdata-fast
```

## 英文整页手稿

使用 Bentham ICDAR 2015 重发行版的全部 50 张真实手稿扫描。按长边 2,400 像素统一输入，保留 12 页和 38 页两个原始子集。PAGE XML 提供 1,332 条有文字的行标注，共 47,658 个参考字符。评测使用 Linux 的 `document` 预设。Ocrs 沿用正文的固定提交与模型，Tesseract 5.5.5 使用 `tessdata_fast` 英文权重和 `--psm 3`。 [官方测试集与标注](https://zenodo.org/records/1136294)

返回行框与标注行多边形的外接矩形按 IoU ≥ 0.5 一对一匹配。定位后字符错误率把漏匹配的参考行计为删除、多返回的行计为插入。字符覆盖率独立统计整页中匹配的非空格字符，不依赖阅读顺序。这样可以分别观察找行、转录及输出量。

| 配置 | 匹配行数 | 字符覆盖率 | 定位后字符错误率 |
| --- | ---: | ---: | ---: |
| Tiny 检测 + Tiny 识别（默认） | 915 / 1,332 | 70.58% | 72.79% |
| Tiny 检测 + Small 识别 | 884 / 1,332 | 57.33% | 73.53% |
| Small 检测 + Tiny 识别 | 994 / 1,332 | 76.86% | 73.13% |
| Small 检测 + Small 识别 | 963 / 1,332 | 66.09% | 70.60% |
| Tiny 检测 + 英文 PP-OCRv5 Mobile | 705 / 1,332 | 38.93% | 83.95% |
| Ocrs | 684 / 1,332 | 63.27% | 105.69% |
| Tesseract | 578 / 1,332 | 48.20% | 98.05% |

固定 Small 识别器后，Small 检测器多匹配 79 行。两个子集分别从 206 增到 227 行、从 678 增到 736 行。双 Small 的定位后字符错误率最低。Small 检测器配合 Tiny 识别器得到最高的行匹配数和字符覆盖率。双 Small 在从两个子集各选三页的检查中，Linux 和 Chromium 返回了完全相同的文字和行框。

六页另在 Intel Core Ultra 9 285K 的同一逻辑核上交替测量两轮，固定 Small 识别器。整批耗时中位数为 Tiny 检测器 12.45 秒、Small 检测器 40.03 秒，包含模型初始化、读图和识别。检测权重分别约 1.88 MiB 和 9.47 MiB。归档手稿需要优先找全行时可以选 Small，普通扫描仍可从默认配置开始。 [PP-OCRv6 Small 检测模型](https://huggingface.co/PaddlePaddle/PP-OCRv6_small_det_onnx)

用 PAGE 多边形裁切扫描，再用 `line` 预设处理同一批 1,332 张裁图。Tiny 检测器搭配 Small 识别器的字符错误率为 49.18%，22 行完全正确，301 行为空。裁图实验仍经过引擎的单行检测与识别。整页和裁图两组结果都反映了历史手稿上的人工校对成本。

Linux 可用 `--detector-model` 和 `--recognizer-model` 分别选权重。浏览器 JavaScript 对应 `detector` 和 `recognizer`，MoonBit 网页组件对应 `detector_url` 和 `recognizer_url`。可选 Small 权重随发行页单独提供，也可在源码中用 `tools/fetch_models.mbtx` 的 `--with-small-detector` 和 `--with-small-recognizer` 下载校验。 [发行包与模型](https://github.com/V1GreenSummer/MoonGlyph-OCR/releases/tag/v0.30.0)

```sh
python3 benchmarks/handwriting_pages.py prepare ICDAR-HTR-Competition-2015-data.zip .assets/bentham --crop-lines
./moonglyph-ocr --preset document --detector-model PP-OCRv6_det_small.onnx \
  --recognizer-model PP-OCRv6_rec_small.onnx --batch .assets/bentham/page-paths.json > bentham-pages.ndjson
./moonglyph-ocr --preset line --recognizer-model PP-OCRv6_rec_small.onnx \
  --batch .assets/bentham/line-paths.json > bentham-crops.ndjson
python3 benchmarks/handwriting_pages.py score .assets/bentham/pages.json bentham-pages.ndjson --oracle bentham-crops.ndjson
```

若要复跑对照，把 `score` 的第二个参数换成默认 Tiny 等配置各自的批输出，或者先运行脚本的 `ocrs` 和 `tesseract` 子命令。表中的裁图结果对应默认 Tiny 检测器搭配 Small 识别器。

### 检测输入尺寸与 CPU 线程

固定 PP-OCRv6 Small 检测器和识别器，在同一批 50 页上改变检测器内部的输入长边。源图和坐标尺寸始终是长边 2,400 像素。识别器也从原图采样。

| 检测输入长边 | 匹配行数 | 字符覆盖率 | 定位后字符错误率 |
| --- | ---: | ---: | ---: |
| 1,792（文档预设默认值） | 963 / 1,332 | 66.09% | 70.60% |
| 1,280 | 989 / 1,332 | 68.83% | 66.97% |
| 1,024 | 989 / 1,332 | 70.17% | 66.53% |
| 896 | 993 / 1,332 | 71.81% | 66.35% |

两个原始子集上，896 像素分别从 227 增至 239 条、从 736 增至 754 条。固定抽查六页，使用 896 像素的 MoonBit 浏览器组件与 Linux 输出的文字和行框逐页一致。

另固定 1,792 像素，在同一台 Intel Core Ultra 9 285K 的四个性能核范围内，交替各运行三次六页批处理。计时包含初始化、PNG 解码、识别和 JSON 输出，开启了词框。三种线程数下，文字、行框及词框均逐页一致。

| Linux OCR 线程 | 整批耗时中位数 | 用户态 CPU 时间中位数 | 进程峰值 RSS 中位数 |
| --- | ---: | ---: | ---: |
| 1 | 39.35 秒 | 38.86 秒 | 413.6 MiB |
| 2 | 21.62 秒 | 45.18 秒 | 413.9 MiB |
| 4 | 15.99 秒 | 60.54 秒 | 414.3 MiB |

四线程三次耗时为 15.35、51.73 和 15.99 秒。Linux CLI 的 `--ocr-threads` 设置文字检测、文字识别及可选方向模型的算子内线程数。 [ONNX Runtime 线程说明](https://onnxruntime.ai/docs/performance/tune-performance/threading.html)

```sh
./moonglyph-ocr --preset document --detector-model PP-OCRv6_det_small.onnx \
  --recognizer-model PP-OCRv6_rec_small.onnx --detector-limit 896 --ocr-threads 4 --words manuscript.jpg
```

浏览器 JavaScript 对应 `detectorLimit`。MoonBit 应用可在初始化组件时设置同一尺寸。

```moonbit
let engine = @browser.Engine::open(
  "/ocr/browser.mjs",
  preset=Document,
  detector_url="/ocr/models/PP-OCRv6_det_small.onnx",
  recognizer_url="/ocr/models/PP-OCRv6_rec_small.onnx",
  detector_limit=896,
)
```

复跑全量时用上节的 `page-paths.json` 和 `handwriting_pages.py score`。六页耗时用 `pages.json` 的第 1、6、11、13、25、37 条记录生成批文件，依次改变两个命令行选项。

## 中文手写体

从 CASIA-HWDB2-line 的固定版测试集取八段，每段 16 行。起点为第 512 条记录（从零计数），段间步长 1,280。共 128 张行图、3,253 个参考字符。字符错误率按 Unicode NFC 统一并去除空白，保留标点。MoonGlyph OCR v0.4.0 的两组使用相同的 Tiny 检测器和 `document` 预设，仅切换识别器。Tesseract 5.5.5 使用 `tessdata_fast` 4.1.0 的简体中文权重和单行模式 `--psm 7`。 [CASIA 原始数据说明](https://nlpr.ia.ac.cn/databases/handwriting/home.html) · [行图数据](https://huggingface.co/datasets/Teklia/CASIA-HWDB2-line) · [Tesseract 中文权重](https://github.com/tesseract-ocr/tessdata_fast/blob/4.1.0/chi_sim.traineddata)

| 128 行中文手写 | Tiny | Small | Tesseract |
| --- | ---: | ---: | ---: |
| 字符编辑数 | 536 | 313 | 2,674 |
| 字符错误率 | 16.48% | **9.62%** | 82.20% |
| 整行完全正确 | 22 / 128 | **56 / 128** | 0 / 128 |
| 空输出 | 0 / 128 | 0 / 128 | 25 / 128 |

Linux 两个 MoonGlyph 配置固定在同一逻辑核交替跑两轮。整批用时中位数为 Tiny 5.42 秒、Small 12.25 秒，包含模型初始化、读图与识别。Tesseract 逐图启动进程，因此这里只比较识别质量。

两种 MoonGlyph 配置各有 17 张行图返回多个检测框。对已裁成单行的样本，仅保留最宽的检测框复算后，Tiny 的字符错误率为 11.74%，Small 为 4.70%。这项诊断量化重复框对转录的影响，标准流水线结果见上表。

将每段起点后移 640 条，再取 128 张不同的行图复核，共 3,089 个参考字符。标准流水线的字符错误率为 Tiny 18.97%、Small 10.52%、Tesseract 80.93%，整行完全正确分别为 11、33 和 0 张。仅取最宽框时，Tiny 和 Small 的字符错误率分别为 16.25% 和 7.90%，整行完全正确分别为 10 和 36 张。

复跑使用 Python 的 Pillow、RapidFuzz 和 PyArrow。下载固定修订的 `test.parquet`，再传入公开 Linux 发行包中的二进制和模型。可用 `--tesseract` 与 `--tessdata` 复跑第三列。

```sh
mkdir -p .assets/casia
curl -fL https://huggingface.co/datasets/Teklia/CASIA-HWDB2-line/resolve/2974a15ceab0657047a28d2a71b76bd7544d4663/data/test.parquet \
  -o .assets/casia/test.parquet
python3 benchmarks/handwriting_models.py ./ocr-bin ./libonnxruntime.so \
  ./PP-OCRv6_det_tiny.ort ./PP-OCRv6_rec_tiny.ort ./PP-OCRv6_rec_small.onnx \
  .assets/casia/run --dataset casia --test-parquet .assets/casia/test.parquet \
  --tesseract "$(command -v tesseract)" --tessdata /path/to/tessdata
```

将输出目录改为 `.assets/casia/confirmation` 并追加 `--casia-confirmation`，即可复跑第二组。

### 单行预设

对裁成一行的从左到右图像，Linux CLI 使用 `--preset line`，JavaScript 使用 `preset: "line"`，MoonBit 网页 SDK 使用 `preset=Line`。预设按框的宽度判断重叠区域，保留分开的片段，从左到右返回文字和坐标。

```sh
./moonglyph-ocr cropped-line.png --preset line --recognizer-model ./PP-OCRv6_rec_small.onnx
```

使用相同的两组 CASIA 行图、检测模型、识别模型和字符计分口径。单行预设是引擎实际输出，复跑时给评测脚本追加 `--preset line`。

| 字符错误率 | 文档预设 | 单行预设 |
| --- | ---: | ---: |
| 第一组，Tiny | 16.48% | 11.47% |
| 第一组，Small | 9.62% | **4.46%** |
| 第二组，Tiny | 18.97% | 15.90% |
| 第二组，Small | 10.52% | **7.48%** |

Small 的整行完全正确数从第一组的 56 行提升至 60 行，第二组从 33 行提升至 37 行，每组 128 行。

### 已裁单行的空结果恢复

对已裁好的单行图像，`--preset line --recover-empty` 会在检测重试后仍无输出时，直接用同一识别器读整行。结果必须通过既有的置信度和最短内容检查。浏览器 JavaScript 对应 `preset: "line", recoverEmpty: true`，MoonBit SDK 对应 `preset=Line, recover_empty=true`。开启词框时，回退结果仍使用原图像素坐标。

使用 PP-OCRv6 Small 复测第二组 128 行 CASIA 样本。加上整行回退后，空输出从 1 行降到 0 行，字符编辑数从 231 降到 229，整行完全正确从 37 行增到 38 行。把同样的 128 张图与白底按 22:78 混合后，空输出从 1 行降到 0 行，字符编辑数从 252 降到 250。32 张纯白、带单线、边框或稀疏噪点的控制图均为空。48 张 IAM 对照行的输出一致。Linux 和 Chromium 对照了恢复行、褪色版及控制图，回退文字和词框坐标一致。

复跑真实行图时使用上一节的评测脚本并追加 `--preset line --recover-empty`。对照第二组 CASIA 样本时同时传入 `--casia-confirmation`。

### Medium 识别器对照

Linux 用同一 Tiny 检测器和默认单行预设，更换识别权重。Medium 使用 RapidOCR v3.10.0 提供的带字表 ONNX 文件，大小约 73.1 MiB。可作为自选模型通过 `--recognizer-model` 或浏览器的 `recognizer_url` 加载。浏览器在 Chromium 的 36 张抽样行上验证了加载、推理和词框输出。 [带字表权重](https://www.modelscope.cn/models/RapidAI/RapidOCR/resolve/v3.10.0/onnx/PP-OCRv6/rec/PP-OCRv6_rec_medium.onnx) · [PaddlePaddle 模型卡](https://huggingface.co/PaddlePaddle/PP-OCRv6_medium_rec_onnx)

| 字符错误率 | Small | Medium |
| --- | ---: | ---: |
| CASIA 第一组，128 行 | 4.46% | 2.80% |
| CASIA 第二组，128 行 | 7.48% | 5.60% |
| IAM，48 行 | 11.54% | 27.40% |

复跑可给 `handwriting_models.py` 传入 `--preset line --medium-recognizer PP-OCRv6_rec_medium.onnx`。本次对照使用的 Medium 权重 SHA-256 为 `eef444829dbbe18d7fea59a3f6eb75647518d2b3a9568d27c92e42940204894b`。

## 表格图片

从 PubTabNet 派生评测集的固定归档顺序中各取前 6 张简单和复杂表格。样本共标注 717 个单元格，其中 6 张有合并单元格。按参考 HTML 中的单元格顺序拼接原文。除了字符错误率，也统计忽略顺序后匹配的词数占参考词数的比例。这个比例看的是文字保留程度，字符错误率还会受到行列读取顺序的影响。 [PubTabNet](https://github.com/ibm-aur-nlp/PubTabNet) · [表格样本固定修订](https://huggingface.co/datasets/ChatDOC/OCRFlux-pubtabnet-single/tree/ebff1fc7377caa6002a7ea73987dc2452c72b8eb)

| 引擎 | 字符错误率 | 参考词保留率 | 空输出 |
| --- | ---: | ---: | ---: |
| MoonGlyph OCR | 31.38% | 81.16% | 0 / 12 |
| Ocrs | 55.93% | 41.30% | 0 / 12 |
| Tesseract，整页自动分割 | 81.83% | 4.23% | 4 / 12 |
| Tesseract，稀疏文字模式 `--psm 11` | 60.95% | 9.22% | 3 / 12 |

### 表格结构接口

将一张裁好的正向表格图片交给 OCR 引擎，并提供可选的 SLANet Plus 模型。结果包含 `rows`、`columns` 和 `cells`。每个单元格包含从 0 开始的 `row`、`column`，合并范围 `rowspan`、`colspan`，表头标记 `header`、内容 `text` 和原图像素坐标 `bounds`。没有有效边框的单元格仍占据逻辑位置，`bounds` 为 `null`。 [SLANet Plus 模型卡](https://huggingface.co/PaddlePaddle/SLANet_plus)

发行页提供可在 Linux 和浏览器中共用的 `slanet-plus-portable.onnx`，下载后可直接传给命令行或应用。源码同时提供模型下载与转换命令。安装 Python 的 `onnx` 包后，从项目目录运行以下命令。转换处理模型子图的形状声明。 [获取发行包与模型](https://github.com/V1GreenSummer/MoonGlyph-OCR/releases)

```sh
moon run --target native tools/fetch_models.mbtx .assets/models --with-table
python tools/prepare_table_model.py .assets/models/slanet-plus.onnx .assets/models/slanet-plus-portable.onnx
./moonglyph-ocr table.png --preset form --table-model .assets/models/slanet-plus-portable.onnx
```

网页应用可将转换后的模型放到 `/ocr/models/`，在初始化时传入其 URL。

```js
const engine = await createBrowserOcr({
  preset: "form",
  tableModel: "/ocr/models/slanet-plus-portable.onnx",
});
const { rows, columns, cells } = await engine.recognizeTable(file);
await engine.close();
```

MoonBit 网页应用可用类型接口读取同一份结果。`table_url` 应指向应用托管的转换后模型。

```moonbit
let engine = @browser.Engine::open("/ocr/browser.mjs", preset=Form, table_model_url=table_url)
let table = engine.recognize_table(@browser.ImageSource::from_bytes(image_bytes))
engine.close()
```

Linux CLI 和 Chromium 的 MoonBit 类型接口使用同一组 12 张图片复测。两端输出的行列位置、跨度和表头标记逐表一致，文字计分也一致。结构完全匹配要求行列数、每个单元格的位置和跨度均一致。单元格文字按相同逻辑位置和跨度匹配，并统一 Unicode 和空白。

| 指标 | 简单表格 | 复杂表格 |
| --- | ---: | ---: |
| 整张结构完全一致 | 6 / 6 | 2 / 6 |
| 逻辑位置与跨度匹配 | 276 / 276 | 415 / 441 |
| 非空参考单元格文字完全正确 | 189 / 241 | 165 / 363 |

```sh
python benchmarks/table_structure.py tables.jsonl tables-prefix.tar.gz "$NATIVE" \
  .assets/models/slanet-plus-portable.onnx .assets/table-structure-results
```

### 识别整页中的指定表格

v0.10.0 的 CLI 和网页组件可以接收一张正向整页图片，以及调用方指定的表格矩形。坐标从解码后图片的左上角起算，右边和底边为开区间。输出中的 `cells[].bounds` 对应整页像素，可直接用于图片预览叠加、单元格点击定位和批注。

```sh
./moonglyph-ocr page.png --preset form --table-model slanet-plus-portable.onnx \
  --table-region 147,93,787,453
```

```js
const table = await engine.recognizeTable(file, {
  region: { left: 147, top: 93, right: 787, bottom: 453 },
});
```

```moonbit
let region : @browser.Bounds = { left: 147, top: 93, right: 787, bottom: 453 }
let table = engine.recognize_table(@browser.ImageSource::from_bytes(image_bytes), region~)
```

用下文的 40 张 PubTabNet 确认图复测。将每张原始表格裁图放到一张带页眉的新图中，裁图左上角位于整页的第 147 列和第 93 行，以零为起点。Linux CLI 和 Chromium 中的 MoonBit 类型接口分别比较裁图、整页两条调用路径。两端均有 40 / 40 张结果在换算坐标后完全相同，覆盖 2,496 个单元格的文字、行列、跨度、表头与坐标。

### 识别 PDF 里的指定表格

给定 PDF、从 1 开始的页码和可选的表格区域，组件会渲染该页，并返回 `page`、`width`、`height` 和 `table`。区域及单元格边框都使用渲染后的页面像素。选择区域时，使用与 OCR 请求相同的渲染长边，默认 2,400 像素。省略区域时，所选页整体作为表格输入。

```sh
./moonglyph-ocr report.pdf --preset form --table-model slanet-plus-portable.onnx \
  --table-page 2 --pdf-raster-long-edge 930 --table-region 147,93,787,453
```

```js
const result = await engine.recognizePdfTable(file, {
  pdfModuleUrl: "/ocr/pdfjs/pdf.mjs",
  pdfWorkerUrl: "/ocr/pdfjs/pdf.worker.mjs",
  page: 2,
  rasterLongEdge: 930,
  region: { left: 147, top: 93, right: 787, bottom: 453 },
});
```

```moonbit
let region : @browser.Bounds = { left: 147, top: 93, right: 787, bottom: 453 }
let result = engine.recognize_pdf_table(
  @browser.ImageSource::from_bytes(pdf_bytes),
  pdf_module_url="/ocr/pdfjs/pdf.mjs",
  pdf_worker_url="/ocr/pdfjs/pdf.worker.mjs",
  page=2,
  raster_long_edge=930,
  region~,
)
```

将上节的 40 张 PubTabNet 表格页面无损嵌入同一份 PDF，逐页按指定区域识别。Linux CLI 与 Poppler 单独导出页面后再识别的结果逐页一致，覆盖 2,501 个单元格。Chromium 中的 MoonBit 组件与原始页面 PNG 的结果逐页一致，覆盖 2,496 个单元格。两组对照分别检验各自入口的文字、结构和坐标。

浏览器在读取像素时截取已选区域，再将像素传给 OCR Worker。同页其他区域的像素留在渲染端。页面按原尺寸渲染，组件返回的尺寸和单元格坐标沿用整页坐标系。

用已发布的 0.28.0 作基线，在 Linux 桌面 Chromium 156 的 Pixel 7 模拟配置下交替测量三轮。测试页渲染为 2,400 × 1,800 像素，选中 640 × 360 像素的六单元格表格。计时在模型加载后开始，包含 PDF 加载、渲染及识别。PSS 为浏览器所有进程的峰值，采样间隔 100 ms。

| 指标 | 0.28.0 | 区域像素读取 |
| --- | ---: | ---: |
| 每页传给 OCR Worker 的 RGBA | 17,280,000 B | 921,600 B |
| 请求耗时中位数 | 522 ms | 486 ms |
| 峰值 PSS 中位数 | 653 MiB | 613 MiB |

六个单元格的识别结果及坐标完全一致。上文 40 页 PDF 在两版浏览器组件中也逐页得到完全相同的结果，共 2,496 个单元格。复测时，把每次调用的 `page`、`rasterLongEdge`、`region` 写入 JSON 数组，分别传入两版 Web 发行包目录。脚本会核对完整结果，并输出每轮耗时与传给 Worker 的字节数。在 Linux 上可用 `MOONBIT_OCR_WEB_MEASURE_PSS=1` 采集 PSS，使用 Playwright 设备配置时可设 `MOONBIT_OCR_TEST_DEVICE='Pixel 7'`。

```sh
node benchmarks/web_pdf_table_region.mjs /path/to/node_modules /path/to/chromium \
  /path/to/baseline-web /path/to/candidate-web slanet-plus-portable.onnx input.pdf regions.json 3
```

### 自动定位同页多张表格

PP-DocLayout-S 先定位表格，再由 SLANet Plus 恢复行列、合并关系和单元格。检测模型为可选资源，发行页提供约 4.7 MiB 的 `pp-doclayout-s.onnx`。也可使用 `tools/fetch_models.mbtx` 加 `--with-table-detector` 下载并核对哈希。 [上游模型](https://huggingface.co/PaddlePaddle/PP-DocLayout-S) · [ONNX 导出](https://huggingface.co/stefanj0/PP-DocLayout-S-ONNX/tree/7e851b9e5ad66613d7318a3213ab3336ebe0a514)

```sh
./moonglyph-ocr report.pdf --preset form --table-page 2 \
  --table-detector pp-doclayout-s.onnx --table-model slanet-plus-portable.onnx
```

图片输入可以省略 `--table-page`。CLI 将结果放在 `tables` 数组中。每项提供检测框 `bounds`、`confidence` 和表格结果 `table`。结构解码出错时，该项保留位置和 `error`，页面内其余表格仍可返回。坐标沿用解码后的图片或渲染后的 PDF 页面像素。

```js
const engine = await createBrowserOcr({
  preset: "form",
  tableModel: "/ocr/models/slanet-plus-portable.onnx",
  tableDetectorModel: "/ocr/models/pp-doclayout-s.onnx",
});
const tables = await engine.recognizeTables(imageFile);
```

JavaScript 的 `recognizePdfTables` 沿用 PDF 模块 URL、页码和渲染长边参数。MoonBit 在 `Engine::open` 增加 `table_detector_url`，图片调用 `recognize_tables`，PDF 调用 `recognize_pdf_tables`。

用 ADIP-DocLayNet-English 测试集的 28 页分别运行 Linux CLI 与 Chromium 中的 MoonBit 组件，两端的计数相同。按置信度排列检测框，与同页未匹配的标注框按交并比 ≥ 0.5 一对一匹配。`得到结构` 记录成功返回结构的匹配框。发行回归还覆盖同页双表、纯文字负例和 PDF 第二页的自动定位。 [数据集](https://huggingface.co/datasets/ADIP-QCRI/ADIP-DocLayNet-English)

| 样本组 | 页数 | 找回的标注表格 | 多出的检测框 | 得到结构 |
| --- | ---: | ---: | ---: | ---: |
| 第一组 | 16 | 5 / 7 | 1 | 5 |
| 确认组 | 12 | 5 / 5 | 1 | 5 |

第一组的测试集行号为 `17, 331, 488, 802, 1273, 1430, 1901, 2843, 3000, 3157, 3628, 3785, 3942, 4256, 4570, 4884`。确认组为 `862, 1201, 1766, 1992, 2105, 2218, 2670, 2896, 3574, 3687, 4591, 4704`。标注格式沿用 [independent_pages.py](independent_pages.py) 的 `cases.json`。

```sh
python benchmarks/table_localization.py cases.json ./moonglyph-ocr \
  slanet-plus-portable.onnx pp-doclayout-s.onnx table-localization.json
```

### 两种检测器的真实页面复测

v0.13.0 可选用约 7.2 MiB 的专用 `picodet_layout_1x_table.onnx`。CLI 用同一个 `--table-detector` 参数传模型，JavaScript 用 `tableDetectorModel`，MoonBit 用 `table_detector_url`。也可用 `tools/fetch_models.mbtx` 的 `--with-picodet-table` 获取并校验。两种检测器配合同一个 SLANet Plus 和 Form 预设。 [上游模型](https://huggingface.co/PaddlePaddle/PicoDet_layout_1x_table/tree/a85fc8c201fff0db451cde0d6664976fcc05f8ac) · [导出权重](https://github.com/GreatV/oar-ocr/releases/tag/v0.3.0)

从完整的 ADIP-DocLayNet-English 测试分区抽取 120 页。开发组和确认组各 60 页，各含 20 页无表、20 页单表、20 页多表。每个源文档最多抽取一页，排除了上一轮用过的来源。公开基线用 v0.12.0，两组分别含 72 和 66 个标注表格。计数使用同页一对一匹配。多表页完全正确要求所有标注都命中且没有额外检测框。`有结构结果` 只计成功解码的匹配框，单元格准确率使用本章其他标注专用实验。

| 样本与模型 | IoU ≥ 0.50 找回 | IoU ≥ 0.75 找回 | 额外检测框 | 有结构结果 | 无表页误报 | 多表页完全正确 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| 开发组，PP-DocLayout-S，Linux / Chromium | 26 / 72 | 25 / 72 | 11 | 26 | 2 / 20 | 4 / 20 |
| 开发组，PicoDet 1x Table，Linux | 34 / 72 | 31 / 72 | 11 | 34 | 0 / 20 | 4 / 20 |
| 确认组，PP-DocLayout-S，Linux / Chromium | 41 / 66 | 40 / 66 | 7 | 41 | 0 / 20 | 8 / 20 |
| 确认组，PicoDet 1x Table，Linux / Chromium | 51 / 66 | 47 / 66 | 2 | 50 | 0 / 20 | 15 / 20 |
| 补充组，PP-DocLayout-S，Linux | 29 / 46 | 25 / 46 | 8 | 29 | 1 / 12 | 7 / 12 |
| 补充组，PicoDet 1x Table，Linux | 35 / 46 | 33 / 46 | 9 | 35 | 0 / 12 | 6 / 12 |

补充组另取 36 页，各有 12 页无表、单表和多表，排除上述 120 页的来源文档。PicoDet 1x Table 使用开发组选择的 0.31 置信度阈值。与 0.30 相比，开发组命中数相同，额外检测框少 1 个，发行测试中的纯文字窄图也通过。

在 Intel Core Ultra 9 285K 上，确认组 Linux CLI 的单页耗时中位数为 173 ms 和 380 ms，包含进程启动和模型加载。Chromium 中复用已初始化的会话，单页中位数为 144 ms 和 677 ms，包含读取本地托管图片与识别。两列时间分别按 PP-DocLayout-S、PicoDet 1x Table 的顺序报告。

将固定版本目录中的三份 `test-*.parquet` 下载到 `PARQUET`，安装 `pyarrow==21.0.0` 后生成清单。脚本会核对分片哈希。 [固定版本数据集](https://huggingface.co/datasets/ADIP-QCRI/ADIP-DocLayNet-English/tree/874f08bfe8e173b2a7b6c167177176ad34f87858/data)

```sh
python benchmarks/table_localization_dataset.py "$PARQUET" .assets/table-pages
python benchmarks/table_localization.py .assets/table-pages/confirmation/cases.json \
  "$CLI" "$STRUCTURE_ONNX" "$DETECTOR_ONNX" .assets/table-localization-linux.json
node benchmarks/web_table_localization.mjs "$NODE_MODULES" "$CHROMIUM" "$WEB_BUNDLE" \
  .assets/table-pages/confirmation/cases.json "$STRUCTURE_ONNX" "$DETECTOR_ONNX" .assets/table-web-raw.json
python benchmarks/table_localization.py .assets/table-pages/confirmation/cases.json \
  .assets/table-localization-web.json --browser-results .assets/table-web-raw.json
```

复测补充组时，将清单输出到另一个目录，加入 `--per-kind 6`，并用两次 `--exclude` 分别传入开发组与确认组清单。用同一评分脚本合并计算两个新清单的页面计数。

### 密集表格的分段恢复

v0.14.0 在 SLANet 输出用完 501 个位置且仍无结束标记时，最多尝试表格中段的三个横向空隙。两段都要正常结束，列数要相同，切分边界附近的列中心还要对齐。拼接后统一回填 OCR 文字，并将单元格边框换算到原始页面像素。

上节 ADIP-DocLayNet-English 确认组的第 1762 行是一个 31 行、17 列的数值表。两套 SLANet 权重在 v0.13.0 上都用完了输出额度。候选版的 Linux 和 Chromium 从整页定位后都返回了 527 个单元格，人工核对了行列数和末行。在 45 行、10 列的合成表格上，Linux 与 Chromium 均返回 450 个单元格，末行十个值全部正确。

另取 13 张估算结构序列长度接近或超过 500 的 PubTabNet 派生测试图。以 HTML 标注为参照，对比 v0.13.0 和 v0.14.0，使用同一套 SLANet Plus 模型、Form 预设。 [数据集固定版本](https://huggingface.co/datasets/ChatDOC/OCRFlux-pubtabnet-single/tree/ebff1fc7377caa6002a7ea73987dc2452c72b8eb)

| 指标 | v0.13.0 Linux | v0.14.0 Linux | v0.14.0 Chromium |
| --- | ---: | ---: | ---: |
| 返回结构 | 0 / 13 | 7 / 13 | 7 / 13 |
| 行列与合并关系整表完全匹配 | 0 / 13 | 2 / 13 | 2 / 13 |
| 与标注位置、跨度匹配的单元格 | 0 / 5,922 | 3,142 / 5,922 | 3,142 / 5,922 |
| 非空参考单元格文字完全正确 | 0 / 4,343 | 1,887 / 4,343 | 1,889 / 4,343 |

另用 40 张常规 PubTabNet 表格在 Linux 上执行两版，结构和文字 JSON 逐字节一致。

```sh
python benchmarks/table_structure.py tables.jsonl tables.tar.gz "$NATIVE" \
  slanet-plus-portable.onnx .assets/dense-table-score \
  --indices 103 1519 1650 1801 2808 3251 3681 4429 4686 6293 6957 7617 8286
```

### 长序列模型回退

选择 v0.15.0 的 `slanet-plus-long.onnx` 后，同一份权重可接受两个序列预算。识别先按 501 个位置运行，遇到截断时尝试行间分段。若分段也无法拼接，再用 1,024 个位置对整张表推理一次。浏览器和 Linux 都在一次加载的同一个模型会话中传入预算。

```sh
./moonglyph-ocr report.png --preset form --table-model slanet-plus-long.onnx
python tools/prepare_table_model.py slanet-plus.onnx slanet-plus-long.onnx --long-sequence
```

JavaScript 在 `createBrowserOcr` 的 `tableModel` 选项传入该模型 URL。MoonBit 使用 `Engine::open` 的 `table_model_url`。可选模型来自同一份固定的 RapidTable SLANet Plus 权重。转换把三个缓冲区尺寸和循环停止条件接到序列预算输入，并将对应的尺寸注解设为动态值。 [获取模型](https://github.com/V1GreenSummer/MoonGlyph-OCR/releases/tag/v0.15.0)

同一批 13 张密集表再测，并追加 22 张未参与开发的表格。22 张是固定公版标注中其余符合门槛的样本，门槛为单元格数、两倍行数和三倍跨度属性数之和至少 495。Linux 和 Chromium 的结构计数一致。 [标注与图片固定版本](https://huggingface.co/datasets/ChatDOC/OCRFlux-pubtabnet-single/tree/ebff1fc7377caa6002a7ea73987dc2452c72b8eb)

| 样本与指标 | v0.14.0 Linux | v0.15.0 长序列 Linux | v0.15.0 长序列 Chromium |
| --- | ---: | ---: | ---: |
| 开发组返回结构 | 7 / 13 | 12 / 13 | 12 / 13 |
| 开发组整表结构完全匹配 | 2 / 13 | 3 / 13 | 3 / 13 |
| 开发组位置、跨度匹配单元格 | 3,142 / 5,922 | 5,115 / 5,922 | 5,115 / 5,922 |
| 留出组返回结构 | 17 / 22 | 22 / 22 | 22 / 22 |
| 留出组整表结构完全匹配 | 10 / 22 | 10 / 22 | 10 / 22 |
| 留出组位置、跨度匹配单元格 | 8,311 / 11,527 | 10,844 / 11,527 | 10,844 / 11,527 |
| 留出组非空单元格文字完全正确 | 3,814 / 9,363 | 4,277 / 9,363 | 4,277 / 9,363 |

Linux 上，旧版已成功的 24 张密集表，以及额外 40 张常规表的 JSON 都与升级后的结果逐字节一致。开发组的第 103 条样本在 1,024 个位置内仍无结束标记。

```sh
python benchmarks/table_structure.py tables.jsonl tables.tar.gz "$NATIVE" \
  slanet-plus-long.onnx .assets/long-table-confirm \
  --indices 597 1001 1843 2468 2685 3017 3194 3856 4299 4307 4810 4894 5235 5727 5821 5891 6117 6450 7032 8340 8649 8930
```

### 宽表结构回退

使用 `slanet-plus-long.onnx` 时，如果 1,024 个位置仍无法生成完整结构，宽度至少为高度两倍的表格会额外尝试一次。结构输入沿纵向按 1.8 倍重采样，并沿用同一模型会话。结果至少包含 256 个单元格才会接受。边界框按原图高度换算，文字仍从原图识别。

PubTabNet 固定评测中的第 103 条（零基索引）是 35 张密集表里原先唯一未返回结构的样本。Linux 和 Chromium 都恢复出 26 行和 536 个单元格，其中 532 个的位置与跨度正确，8 个合并单元格完全匹配。原表有 22 列，结果因表头的四处合并偏差呈现为 23 列。两端的文字与网格一致，有一个边界坐标相差 1 像素。将原图无损嵌入单页扫描 PDF，Chromium 在 676 像素长边下也恢复了同一张表。Linux 的 Poppler 渲染和浏览器不同，所测五档长边在升级前后均返回表格。

另测九张合成宽表，七张原先成功的表格维持原结果，两张原先超限的表格中，一张恢复了 754 / 870 个正确位置，另一张的回退图只预测到 97 个格子，因此保留序列超限错误。另对 35 张密集表、20 张独立宽表和 40 张常规表做了 Linux 对照。除新增恢复的第 103 条外，其余 94 次对照的退出状态和 JSON 输出都一致。

```sh
python benchmarks/table_structure.py tables.jsonl tables.tar.gz "$NATIVE" \
  slanet-plus-long.onnx .assets/wide-table-confirm --indices 103
```

### 密集表格的小字识别

识别得到 300 个以上单元格、平均每行不超过 14 个像素且图像长边不超过 960 像素时，先用双三次插值把文字识别的输入放大两到三倍，长边最多 1,920 像素。行列、合并关系和单元格位置仍由原始图像推理，检测到的文字框会映射回原图坐标。

对上一节同一批 22 张留出表格使用同一份长序列模型和 `form` 预设，只比较小字放大前后。Linux 和 Chromium 的结构、文字计数一致。Chromium 在同一台桌面 Linux 上运行，使用单线程 WASM 和本地 HTTP。每个构建先预热一张，再逐张计时一次。P95 采用最近秩。

| 指标 | 0.15.0 | 小字放大 |
| --- | ---: | ---: |
| 整表结构完全匹配 | 10 / 22 | 10 / 22 |
| 非空单元格文字完全正确 | 4,277 / 9,363 | 4,888 / 9,363 |
| 空白单元格误填文字 | 271 / 2,164 | 319 / 2,164 |
| Chromium 热请求 P50 / P95 | 2.71 / 4.43 s | 3.41 / 5.52 s |

用 `table_structure.py` 和上一节的 22 个索引完成 Linux 评分。Chromium 可复用其中导出的 PNG，以原始零基索引作为 `offset`，将文件路径写入清单的 `image` 字段。给评测脚本的检测器参数传 `-` 会直接对裁好的表格调用结构 API。

```sh
node benchmarks/web_table_localization.mjs "$NODE_MODULES" "$CHROMIUM" \
  "$BROWSER_BUNDLE" cases.json slanet-plus-long.onnx - web-table-text.json
```

### 单元格边缘的文字

在原先的重叠规则上增加一条容错。词框至少有四分之一与单元格重叠，且词的中心距单元格的横向和纵向边界都在限定范围内时，也可归入该格。单轴容差取词框高度的四分之一和 4 像素中的较小值。两种构建使用同一个 SLANet Plus 模型和 OCR 预设。

从同一固定归档中跳过每类前 26 张，再各取 20 张作确认。Linux CLI 在两组各 20 张上都返回了结构结果。两种规则的整张结构完全正确数分别都是简单表格 20/20、复杂表格 11/20。新规则的 Linux CLI 与 Chromium MoonBit 组件输出逐张一致。

| 确认集指标 | v0.2.0 | 新规则 |
| --- | ---: | ---: |
| 简单表格，文字完全正确 | 470 / 759 | 477 / 759 |
| 复杂表格，文字完全正确 | 959 / 1,515 | 1,015 / 1,515 |
| 简单表格，参考空白格被填字 | 1 / 102 | 1 / 102 |
| 复杂表格，参考空白格被填字 | 7 / 147 | 10 / 147 |

复跑时将相同数据归档传给两版 CLI，分别使用不同的输出目录。归档需包含用于选样的图像。

```sh
python benchmarks/table_structure.py tables.jsonl tables.tar.gz "$NATIVE" \
  slanet-plus-portable.onnx .assets/table-confirmation --skip-per-kind 26 --per-kind 20
```

### 官方 SLANet 权重

从 v0.6.0 起可加载 PaddlePaddle 发布的 SLANet 和 SLANet Plus ONNX 权重。转换工具校验固定修订，写入表格词表和坐标约定。SLANet 单元格坐标按原图宽高分别缩放，SLANet Plus 按填充后的方形输入还原。Linux CLI 和网页 SDK 共用同一套解码规则。 [PaddleX 坐标还原](https://github.com/PaddlePaddle/PaddleX/blob/release/3.7/paddlex/inference/models/table_structure_recognition/processors.py#L236) · [官方 SLANet](https://huggingface.co/PaddlePaddle/SLANet_onnx) · [官方 SLANet Plus](https://huggingface.co/PaddlePaddle/SLANet_plus_onnx)

在上一节的同一组 40 张确认图上，两种模型共用 PP-OCRv6 Tiny 识别文字。官方 SLANet Plus 与 v0.5.0 随发行包提供的 Plus 模型逐表输出一致。

| 指标 | 官方 SLANet | 官方 SLANet Plus |
| --- | ---: | ---: |
| 简单表格整张结构正确 | 20 / 20 | 20 / 20 |
| 复杂表格整张结构正确 | 10 / 20 | 11 / 20 |
| 复杂表格合并单元格位置与跨度正确 | 62 / 95 | 62 / 95 |
| 复杂表格非空单元格文字完全正确 | 1,000 / 1,515 | 1,015 / 1,515 |

```sh
curl -fL https://huggingface.co/PaddlePaddle/SLANet_onnx/resolve/94c4873d01ee3409d47801c8eef299aee9831b71/inference.onnx -o slanet.onnx
python tools/prepare_table_model.py slanet.onnx slanet-portable.onnx
python benchmarks/table_structure.py tables.jsonl tables.tar.gz "$NATIVE" \
  slanet-portable.onnx .assets/slanet-confirmation --skip-per-kind 26 --per-kind 20
```

`NATIVE` 指向 v0.6.0 或更新的 CLI。若要复跑官方 Plus，下载其固定修订 `7dbe640e127602bf506815e822c09758de73c482` 的 `inference.onnx`，再用同一转换工具处理。

### 跨行范围修正

解码器会先从结构标记确定表格行数。跨行范围超出表尾时，从模型在该位置给出的候选中选择仍在表内且得分最高的跨度。候选得分须达到 0.10 和原选项得分的八分之一中的较高值。候选不足时返回结构错误。

同组 40 张确认图中，SLANet 修复了唯一一张结构解码失败的表，跨行范围从模型首选的四行改用模型候选的三行，与参考标注一致。整张结构正确数从 9/20 增至 10/20，复杂表格文字完全正确数从 972 增至 1,000。SLANet 其余 39 张和 Plus 全部 40 张的输出逐张一致。另外取随后 20 张简单表格和 20 张复杂表格复核 SLANet，将复跑命令的 `--skip-per-kind` 改成 46，修正前后的输出逐张一致。

## 复跑

准备 Poppler（`pdftoppm`、`pdftotext`）、Ghostscript（`ps2pdf`）、Pillow 和 RapidFuzz，以及三个可执行文件和对应权重。脚本自动生成 PDF、下载固定的 IAM 行图并保存每张图的识别结果和图像摘要。表格标注来自固定修订，脚本读取归档开头并选满两类各 6 张，因此可以只下载归档的前 4 MiB。

```sh
python -m pip install 'Pillow==12.3.0' 'rapidfuzz==3.14.3'
output=.assets/document-eval
mkdir -p "$output"
dataset=https://huggingface.co/datasets/ChatDOC/OCRFlux-pubtabnet-single/resolve/ebff1fc7377caa6002a7ea73987dc2452c72b8eb
curl -fL "$dataset/data.jsonl" -o "$output/tables.jsonl"
curl -fL --range 0-4194303 "$dataset/images.tar.gz" -o "$output/tables-prefix.tar.gz"

python benchmarks/document_inputs.py "$output" \
  --ocr /path/to/moonglyph-ocr --ocrs /path/to/ocrs \
  --ocrs-det /path/to/ocrs-det.onnx --ocrs-rec /path/to/ocrs-rec.onnx \
  --tesseract /path/to/tesseract --tessdata /path/to/tessdata_fast \
  --tables-annotations "$output/tables.jsonl" --tables-images "$output/tables-prefix.tar.gz"
```

逐样本输出和汇总见评测目录中的 `results.json`。独立发行回归使用生成的多页纯图像 PDF 验证端到端识别。
## 中文票据字段

从 v0.9.0 起，CLI 的 `--invoice-fields` 在一次识别中输出编号、金额和日期。图片返回 `{ "regions": [...], "fields": {...} }`，批处理中还有 `image` 标识输入。PDF 的字段放在各自的 `pages[].fields`，适用于扫描 PDF 和 `--prefer-pdf-text-layer`。所有字段值为字符串，例如 `"00123456"` 和 `"123.45"`，无可提取字段时返回空对象。

```sh
./moonglyph-ocr --preset form --invoice-fields receipt.jpg
./moonglyph-ocr --invoice-fields --prefer-pdf-text-layer invoices.pdf
./moonglyph-ocr --preset form --invoice-fields --batch paths.json
```

MoonBit SDK 可使用 `@browser.extract_invoice_fields` 或 `@invoice.extract_fields` 得到同样的字段名和字符串值。需要类型化键时可分别调用以下各接口。

用 v0.9.0 候选 CLI 重新处理 SIBR 的 240 张医疗票据，239 张成功页的字段与独立 MoonBit JS 应用逐页一致，另一张超过图像像素上限并返回批次错误记录。CLI 直接输出的编号、合计和日期分别完整匹配 33 / 52、28 / 68 和 6 / 12，与同版 SDK 在这批票据上的评分一致。

```sh
mkdir -p .assets/sibr-cli
./moonglyph-ocr --preset form --invoice-fields --batch .assets/sibr-tiny/paths.json \
  > .assets/sibr-cli/ocr.ndjson || test "$?" -eq 1
python3 benchmarks/sibr_fields.py .assets/sibr .assets/sibr-cli --dates \
  --fields-ndjson .assets/sibr-cli/ocr.ndjson
```

MoonBit 应用可以将 `Engine::recognize` 的结果或单页 PDF 的 `page.regions` 交给 `@browser.extract_invoice_identifiers`。返回 `Map[@invoice.Field, String]`，例如用 `fields.get(@invoice.InvoiceNumber)` 读取发票号码。已有行文本和坐标时，也可在 Native、JS 或 Wasm GC 中直接调用 `@invoice.extract`。 [应用接入](../README.md#moonbit)

提取示例使用 Python 3 标准库。它接收 MoonGlyph OCR 的行 JSON，可通过管道处理单张图片或扫描 PDF，也可以在已有程序中导入 `examples/chinese_invoice_fields.py`，调用 `extract(regions)`。

```sh
./moonglyph-ocr invoice.jpg --preset form --json | python3 examples/chinese_invoice_fields.py -
./moonglyph-ocr invoices.pdf --preset form --json | python3 examples/chinese_invoice_fields.py -
```

图片输出如 `{"发票代码": "0123456789", "发票号码": "00123456"}`。PDF 按页返回 `page` 和 `fields`。所有编号以字符串输出，保留前导零。规则支持发票代码、发票号码、票据代码、票据号码、电子票据代码、电子票据号码、印刷序号、电子客票号码和车票号。候选编号需要与标签同行或紧邻标签右侧，车票号也可通过车次、车站和座位信息辅助判断。没有候选或候选冲突时，输出省略该字段。

使用 v0.3.0 Linux CLI 和 `form` 预设，在 SCID 作者公开展示的 6 张脱敏扫描件中，人工核对了 9 个清晰可读的编号。下表按字段名称和完整字符串同时匹配计分，包含前导零。样本仅涵盖作者的展示图片。 [SCID 数据集与展示图片](https://davar-lab.github.io/dataset/scid.html)

| 识别模型 | 完全匹配 | 缺失 | 已标注字段的错误值 | 未纳入评分的输出 |
| --- | ---: | ---: | ---: | ---: |
| 默认 PP-OCRv6 Tiny | 6 / 9 | 3 | 0 | 0 |
| 可选 PP-OCRv6 Small | 8 / 9 | 1 | 0 | 1 |

Small 补回了客运发票代码和通行费票据代码。客运发票号码在两套 OCR 的原始输出中都已读到，但标签缺失，示例保留空缺，便于后续人工核对。

```sh
mkdir -p .assets/scid
for image in air general taxi pass toll train; do
  curl -fL "https://davar-lab.github.io/img/invoice_contest/$image.jpg" \
    -o ".assets/scid/$image.jpg"
done
python3 benchmarks/scid_fields.py ./moonglyph-ocr .assets/scid
python3 benchmarks/scid_fields.py ./moonglyph-ocr .assets/scid \
  --recognizer-model ./PP-OCRv6_rec_small.onnx
python3 -m unittest discover -s examples -p test_chinese_invoice_fields.py
```

### SIBR 医疗票据确认集

从 SIBR 官方测试集取全部 240 张 `med-` 图片，使用 v0.3.0 Linux CLI 和 `form` 预设识别。依据作者标注的问答链接，选取有唯一纯数字答案的发票代码、发票号码、票据代码、票据号码、电子票据代码和电子票据号码，共 39 张图内的 52 个字段。另有 28 个字段因遮挡、非纯数字、答案冲突或缺少链接而排除。没有参考值的额外输出单独计数。 [SIBR 数据集](https://www.modelscope.cn/datasets/damo/SIBR) · [SIBR 论文](https://openaccess.thecvf.com/content/CVPR2023/papers/Yang_Modeling_Entities_As_Semantic_Points_for_Visual_Information_Extraction_in_CVPR_2023_paper.pdf)

加入电子票据标签、常见缩写和同一行后续标签识别后，在相同 OCR 输出上对比旧规则（`706ae15`）和新规则。

| 识别模型与规则 | 完全匹配 | 漏提 | 错误值 | 未纳入评分的额外输出 |
| --- | ---: | ---: | ---: | ---: |
| Tiny，旧规则 | 25 / 52 | 26 | 1 | 6 |
| Tiny，新规则 | **33 / 52** | 17 | 2 | 5 |
| Small，旧规则 | 26 / 52 | 24 | 2 | 5 |
| Small，新规则 | **36 / 52** | 14 | 2 | 6 |

仅检查原始 OCR 正文时，Tiny 能找到 46 个参考值，Small 能找到 47 个。新规则在这部分仍分别漏提 13 个和 11 个。两个模型均有 1 张图片达到 CLI 的图像像素上限。

独立的 MoonBit JS 应用通过 `@browser.extract_invoice_identifiers` 处理两套模型的全部 480 份结果，所得逐字段评分与 Python 示例一致。评测脚本可用 `--fields-ndjson FILE` 读取应用导出的 `{"image":"…","fields":{…}}` 逐行记录。字段名使用 `Field::label` 返回的名称。

下载固定版本的 SIBR 文件后，可以复跑。评测汇总仅输出计数，图像和 OCR 正文保存在本地输出目录。

```sh
mkdir -p .assets/sibr
base=https://www.modelscope.cn/datasets/damo/SIBR/resolve/5997bdedad131afb4bc70cc34eb03d228f51fb5f
for file in images.zip label.zip train.txt test.txt; do
  curl -fL "$base/$file" -o ".assets/sibr/$file"
done
python3 benchmarks/sibr_fields.py .assets/sibr .assets/sibr-tiny --ocr ./moonglyph-ocr
python3 benchmarks/sibr_fields.py .assets/sibr .assets/sibr-small --ocr ./moonglyph-ocr \
  --recognizer-model ./PP-OCRv6_rec_small.onnx
```

### 中文票据数字合计

自 v0.7.0 起，MoonBit 网页应用可将图片识别结果或单页的 `page.regions` 交给 `@browser.extract_invoice_total`。已有 OCR 行坐标的应用也可直接调用 `@invoice.extract_total`。结果是保留两位小数的字符串，例如 `Some("1234.50")`，方便写入表单或存储到定点金额字段。优先读取带“小写”的合计标签，支持紧邻标签右侧的金额。同一优先级的候选值冲突时返回 `None`，应用可据此保留人工核对入口。

用同一批 240 张医疗票据和相同的 `form` OCR 输出，按数据集的标签链接独立核对合计金额。68 张有唯一可评分的数字合计，20 张带合计标签但未能确定唯一数字参考值。逐条对比时将货币符号、千位分隔和小数位统一为两位小数。 [SIBR 数据集与标注](https://www.modelscope.cn/datasets/damo/SIBR)

| 识别模型 | 完全匹配 | 漏提 | 错误值 | 未纳入评分的额外输出 |
| --- | ---: | ---: | ---: | ---: |
| PP-OCRv6 Tiny | 29 / 68 | 35 | 4 | 4 |
| PP-OCRv6 Small | 33 / 68 | 32 | 3 | 5 |
| 两模型金额一致才填入 | 28 / 68 | 39 | 1 | 4 |

v0.21.0 增加了对三种排版的合计补提。货币符号可能出现在明确的合计标签前，合计金额可能和医保余额等字段出现在同一 OCR 行，明确合计标签后的金额也可能位于同一行更靠右的位置。原规则没有候选时才尝试补提。固定 Tiny 的 OCR 输出，对 SIBR 官方训练集里有唯一金额标注的 128 张医疗票据回放，完全匹配从 55 增加到 58，漏提从 68 降到 65，错误值均为 5。在官方测试集上，v0.21.0 的 Tiny 和 Small 分别匹配 28 和 32 个金额，与 v0.20.0 一致。

v0.22.0 对相邻框里的整数和两位小数进行拼接，并补提紧贴合计标签、略微错位的金额框。以 v0.21.0 的打包 CLI 重新生成训练集 360 页的 Tiny OCR 输出并固定回放，128 个有参考值的金额由 59 个完全匹配增至 60 个，错误值均为 5 个，未纳入评分的额外输出均为 10 个。上表的官方测试集上，两套模型各多匹配同一页的一个金额。各自原有金额、日期和票据编号逐条一致。

在 Tiny 的 OCR 正文里，53 个参考金额已作为可识别的小数出现，其中 23 个仍漏提。Small 对应为 60 个和 26 个。该统计只判断页面中是否出现同值小数，可能来自明细行。金额没有出现在正文里、出现在正文里但仍漏提，两类样本可分别用于核对字符识别与字段匹配。

录入应用可以先使用单模型给出候选金额，在误填成本较高的流程中，对同一页分别使用 Tiny 和 Small 提取金额，只用两次完全一致的两位小数字符串自动填入。上述确认集中，该方式将错误值降到 1 个，同时需要两次识别，漏提增加到 39 个。可以把其余页面交给人工核对。

完成上节的 OCR 后，用独立 MoonBit JS 应用生成字段预测，再运行评分。

```sh
for model in tiny small; do
  result="$PWD/.assets/sibr-$model"
  (cd benchmarks/sibr-sdk && moon run --target js app "$result/ocr.ndjson") \
    > "$result/sdk-fields.ndjson"
  python3 benchmarks/sibr_fields.py .assets/sibr "$result" --totals \
    --fields-ndjson "$result/sdk-fields.ndjson"
done
python3 benchmarks/sibr_fields.py .assets/sibr .assets/sibr-tiny --totals \
  --fields-ndjson .assets/sibr-tiny/sdk-fields.ndjson \
  --verify-fields-ndjson .assets/sibr-small/sdk-fields.ndjson
```

### 酒店票据数字合计

有些票据将金额统一右对齐，合计标签离金额比普通票据更远。v0.23.0 在常规匹配没有候选时，允许从“合计金额”右侧较远处取唯一的两位小数候选，但要求下面同一金额列还有相同的打印金额。匹配时按小数值比较，例如 `1,200.50` 与 `1200.50` 等价。

使用 SIBR 中全部酒店票据，固定 Linux CLI 的 OCR 输出并分别回放 v0.22.0 和 v0.23.0 的字段规则。仅对标注链接提供唯一数字合计的页面计分。

| 样本与模型 | 有参考值 | 完全匹配，旧版 → 新版 | 错误值，旧版 → 新版 | 未纳入评分的额外输出 |
| --- | ---: | ---: | ---: | ---: |
| 训练集，60 页，Tiny | 6 | 2 → 4 | 1 → 1 | 0 |
| 测试集，40 页，Tiny | 5 | 0 → 2 | 0 → 0 | 0 |
| 测试集，40 页，Small | 5 | 0 → 2 | 1 → 1 | 0 |

复跑 Small 时，在生成 OCR 的命令中追加 `--recognizer-model ./PP-OCRv6_rec_small.onnx`，并使用单独的输出目录。

使用同样的方法回放 360 页医疗训练集（Tiny）和 240 页医疗测试集（Tiny 和 Small 各一次），金额、日期和票据编号逐条一致。

```sh
for split in train test; do
  result="$PWD/.assets/sibr-hotel-$split"
  python3 benchmarks/sibr_fields.py .assets/sibr "$result" --document-kind hotel \
    --split "$split" --ocr ./moonglyph-ocr
  (cd benchmarks/sibr-sdk && moon run --target js app "$result/ocr.ndjson") \
    > "$result/sdk-fields.ndjson"
  python3 benchmarks/sibr_fields.py .assets/sibr "$result" --document-kind hotel \
    --split "$split" --totals --fields-ndjson "$result/sdk-fields.ndjson"
done
```

### 中文票据日期

`@browser.extract_invoice_dates(page.regions)` 可直接处理单页 PDF 的结果。已有 OCR 行坐标时，也可调用 `@invoice.extract_dates`。返回值按 `@invoice.IssueDate` 和 `@invoice.ChargeDate` 区分开票与收费。完整日期返回 `YYYY-MM-DD`，票面只到月份时返回 `YYYY-MM`。接口校验闰年和日历范围，使用明确的字段标签，冲突时省略该字段。

在 SIBR 官方测试集的 240 张医疗票据中，从作者的字段链接得到 12 个可评分日期，其中开票月份 4 个、完整收费日期 8 个。另有 5 个字段因日期不完整、答案冲突或缺少链接排除。两套模型使用相同的字段解析规则。 [SIBR 数据集与标注](https://www.modelscope.cn/datasets/damo/SIBR)

| 识别模型 | 开票月份匹配 | 收费日期匹配 | 漏提 | 错误值 | 未纳入评分的额外输出 |
| --- | ---: | ---: | ---: | ---: | ---: |
| PP-OCRv6 Tiny | 1 / 4 | 5 / 8 | 6 | 0 | 1 |
| PP-OCRv6 Small | 1 / 4 | 5 / 8 | 6 | 0 | 1 |

把同一 OCR 行中的有效票号与后面的日期标签分开后，22 个开发集日期从 14 个匹配增加到 15 个。上表的确认集结果保持一致。确认集规模适合检查明确的标签与日期格式，逐字段结果可用上节 SDK 应用生成的输出复跑。

```sh
python3 benchmarks/sibr_fields.py .assets/sibr .assets/sibr-tiny --dates \
  --fields-ndjson .assets/sibr-tiny/sdk-fields.ndjson
python3 benchmarks/sibr_fields.py .assets/sibr .assets/sibr-small --dates \
  --fields-ndjson .assets/sibr-small/sdk-fields.ndjson
```
