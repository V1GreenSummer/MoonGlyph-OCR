# MoonGlyph OCR

面向 MoonBit 应用的本地 OCR 组件。通过 Linux 命令行或浏览器 SDK 识别图片和多页 PDF，获得按阅读顺序排列的文字、行框、词框和置信度。可用于截图取字、票据录入、扫描件搜索和原图高亮。

浏览器版通过带类型的 MoonBit 接口或 JavaScript 调用。模型和 WASM 随应用静态资源部署，识别在用户设备上运行。随包演示可以逐页显示可复制的文字，并在图片和 PDF 上高亮词框。

## Linux 命令行

从 GitHub 下载 Linux x86-64 发行包与 `SHA256SUMS`，核对归档摘要后解压，在包目录运行。使用源码时，按下文的[源码构建](#源码构建)准备可执行文件和模型。 [查看发行包](https://github.com/V1GreenSummer/MoonGlyph-OCR/releases)

```sh
./moonglyph-ocr screenshot.png
./moonglyph-ocr receipt.jpg --words --output result.json
./moonglyph-ocr scan.png --png --output annotated.png
printf '%s\n' '["receipt.jpg","document.pdf"]' > paths.json
./moonglyph-ocr --batch paths.json
```

- `--json` 输出每行的文字、像素坐标和置信度。`--words` 额外返回词框。行框和词框使用左闭右开、上闭下开的像素坐标。
- 批处理按输入顺序输出 JSON Lines，每条记录包含路径以及 `regions`、`pages` 或 `error`。
- 发行包默认使用 `document` 预设，适合多栏文档。扫描表单和票据可用 `--preset form`，按行读取并排字段，并分开间距明显的词组。`--preset fast` 用于简单图像。可用 `--rotate 90` 校正图片方向。 [中文表单实测](benchmarks/RELEASE.md#中文表单阅读顺序)
- `--recover-empty` 在首轮没有得到文字时重试。文档和表单预设也可从左右横置的图片恢复文字和原图词框。扫描件方向混杂时，可用 `--recover-sideways` 重试文字很少的页面。文档和表单的小图可在空结果时放大重试，坐标仍对应输入图。 [小图重试](benchmarks/RELEASE.md#空结果小图的放大重试) · [空结果重试实测](benchmarks/RELEASE.md#空结果重试)
- 支持 PNG、JPEG、无损 WebP、GIF、BMP 和未压缩 TIFF。默认模型使用 PP-OCRv6 Tiny。使用完整 ONNX Runtime 时，可以通过模型下载工具的 `--with-east-asian` 选项获取日文、繁体中文和韩文权重。 [多语种模型](benchmarks/RELEASE.md#真实中日韩文档)

处理已裁好的单行图像时，可用 `--preset line` 抑制重叠的检测框。遇到漏检可加 `--recover-empty`，手写行可选用 PP-OCRv6 Small 识别器。在 192 行英文确认样本上，Small 将字符错误率从默认 Tiny 的 19.69% 降至 13.02%。 [确认集与模型对照](benchmarks/DOCUMENTS.md#192-行英文确认集) · [权重获取](benchmarks/DOCUMENTS.md#可选-small-识别器) · [恢复与实测](benchmarks/DOCUMENTS.md#已裁单行的空结果恢复)

识别整页手稿时可通过 `--detector-model PP-OCRv6_det_small.onnx` 选择 Small 检测器，检测输入上限和 Linux OCR 线程数也可按文档设置。 [50 页真实手稿评测与用法](benchmarks/DOCUMENTS.md#英文整页手稿)

做中文票据录入时，可用 `./moonglyph-ocr --preset form --invoice-fields receipt.jpg` 一次获得 OCR 行和票据字段。图片结果的 `fields` 位于顶层，PDF 的每页各有自己的 `fields`。 [字段格式与实测](benchmarks/DOCUMENTS.md#中文票据字段) · [英文收据日期与总额](benchmarks/BROWSER.md#改进日期与总额候选)

### 识别 PDF

Linux 上安装 Poppler（Debian 或 Ubuntu 上的软件包为 `poppler-utils`），使 `pdfinfo` 和 `pdftoppm` 可用。

```sh
./moonglyph-ocr document.pdf --words --output result.json
cat scanned.pdf | ./moonglyph-ocr --json
```

带文字层的 PDF 和纯扫描件均可逐页识别。JSON 顶层为 `pages`，每页包含从 1 开始的 `page`、渲染尺寸 `width` 和 `height`，以及该页的 `regions`。文字框坐标对应渲染后的页面像素。纯文本以换页符分隔页面。单份 PDF 支持最多 100 页、64 MiB。

用 `--pdf-raster-long-edge 1600` 可调整 PDF 的渲染尺寸，在处理开销与细节之间取舍。 [分辨率实测](benchmarks/DOCUMENTS.md#长边分辨率与处理开销)

从 v0.8.0 起，可用 `--prefer-pdf-text-layer --words` 优先读取 PDF 自带文字和词框。含图片的页面继续走 OCR。 [具体条件与混合 PDF 评测](benchmarks/DOCUMENTS.md#优先读取-pdf-文字层)

### 识别表格

传入裁好的正向表格图片并指定 SLANet Plus 模型，即可得到行数、列数、单元格文字、坐标以及跨行跨列信息。 [模型获取与接入示例](benchmarks/DOCUMENTS.md#表格结构接口) · [官方 SLANet 权重与对照](benchmarks/DOCUMENTS.md#官方-slanet-权重)

从 v0.10.0 起，也可以传入整页图片和已知的表格区域。单元格坐标对应整页，应用可直接在原图上高亮单元格。 [命令行和网页组件示例](benchmarks/DOCUMENTS.md#识别整页中的指定表格)

从 v0.11.0 起，识别 PDF 中的表格时可传入原始 PDF、页码和可选的区域。结果包含该页的渲染尺寸与表格数据，应用可以把单元格坐标贴回页面。 [PDF 表格接入示例](benchmarks/DOCUMENTS.md#识别-pdf-里的指定表格)

从 v0.12.0 起，加上 PP-DocLayout-S 检测器即可自动定位并识别图片或所选 PDF 页中的多张表格。应用可以直接获取每张表格的位置、行列和单元格文字。 [自动定位接入和实测](benchmarks/DOCUMENTS.md#自动定位同页多张表格)

从 v0.13.0 起也可选用专门训练的 PicoDet_layout_1x_table。在 60 页确认样本中，完整找回所有表格且无误报的多表页从 8/20 增到 15/20。 [模型选择与评测](benchmarks/DOCUMENTS.md#两种检测器的真实页面复测)

从 v0.14.0 起，SLANet 用完结构输出额度时，可以沿行间空隙分段推理，再把对齐的单元格拼回整张表。 [密集表格复测](benchmarks/DOCUMENTS.md#密集表格的分段恢复)

从 v0.15.0 起，密集表格可选用 `slanet-plus-long.onnx`。分段拼接未成功时，同一个模型可以将整表输出额度扩到 1,024 个位置再试一次。 [模型用法与 35 张大表实测](benchmarks/DOCUMENTS.md#长序列模型回退)

## 接入网页应用

将浏览器资源托管在应用的静态目录，例如 `/ocr/`，保留资源的目录结构，并以 `application/wasm` 提供 WASM 文件。初始化一次引擎即可连续识别多份输入，组件卸载时调用 `close` 释放模型。 [静态资源压缩配置与实测](benchmarks/BROWSER.md#首次加载与-http-压缩)

要在本地试用，解压 `moonglyph-ocr-web.tar.gz`，在包目录运行 `python3 -m http.server 8000 --bind 127.0.0.1`，然后打开 `http://127.0.0.1:8000/`。选择图片或 PDF 后，页面会显示识别文字和原图词框。处理 PDF 时可以查看逐页进度并取消。 [下载浏览器发行包](https://github.com/V1GreenSummer/MoonGlyph-OCR/releases)

### MoonBit

使用已发布版本时，在应用目录运行 `moon add V1GreenSummer/moonglyph-ocr`。在调用方的 `moon.pkg` 中导入 `V1GreenSummer/moonglyph-ocr/browser`，并使用 JS 后端构建。开发源码时，可把应用和本仓库加入同一个 `moon.work`。 [Mooncakes](https://mooncakes.io/docs/V1GreenSummer/moonglyph-ocr)

```moonbit
async fn read_image(engine : @browser.Engine, image : Bytes) -> Array[@browser.Region] {
  engine.recognize(@browser.ImageSource::from_bytes(image))
}
```

在应用启动或首次识别时调用 `@browser.Engine::open("/ocr/browser.mjs", preset=Document, words=true)`。处理扫描表单或票据时可选 `preset=Form`。传入 PDF 时调用 `engine.recognize_pdf`，并传入 `pdf_module_url` 和 `pdf_worker_url`，即可获得 `Array[@browser.PdfPage]`。 [独立 MoonBit 网页示例](examples/browser-client)

通过 `first_page`、`last_page` 选择页码范围。`on_page` 接收单页结果和页数，`on_page_preview` 还会收到同一页的 PNG 预览。应用可以设置 `collect_pages=false` 并通过回调逐页处理。需要让用户取消时，创建 `@browser.PdfCancellation::new()`，传给 `cancellation`，并在按钮事件中调用 `abort()`。

独立示例通过 MoonBit SDK 读取本地图片和扫描 PDF，支持拖入文件、复制文字和在原图上标出词框。解压浏览器发行包后，在仓库根目录构建示例，打开 `http://127.0.0.1:8000/`。

```sh
mkdir -p .assets
sh tools/build_browser_example.sh /path/to/extracted-moonglyph-web .assets/browser-client
python3 -m http.server 8000 --bind 127.0.0.1 --directory .assets/browser-client
```

要从中文票据中读取编号，再导入 `V1GreenSummer/moonglyph-ocr/invoice`，将识别后的行直接传给字段提取函数。处理 PDF 时传入对应页的 `page.regions`。编号以字符串返回，保留前导零。 [字段和评测](benchmarks/DOCUMENTS.md#中文票据字段)

```moonbit
fn invoice_number(regions : Array[@browser.Region]) -> String? {
  @browser.extract_invoice_identifiers(regions).get(@invoice.InvoiceNumber)
}
```

调用 `@browser.extract_invoice_total(regions)` 可读取中文票据上的数字合计，例如 `Some("1234.50")`。 [金额接口与实测](benchmarks/DOCUMENTS.md#中文票据数字合计)

调用 `@browser.extract_invoice_fields(regions)` 可一次取得已识别的票号、金额和日期。单独读取开票或收费日期时，可用 `@browser.extract_invoice_dates(regions)`。 [日期接口与实测](benchmarks/DOCUMENTS.md#中文票据日期)

### JavaScript

```js
import { createBrowserOcr } from "/ocr/browser.mjs";

const engine = await createBrowserOcr({ preset: "document", words: true });
const regions = await engine.recognize(imageFile);
const pages = await engine.recognizePdf(pdfFile, {
  pdfModuleUrl: "/pdfjs/pdf.mjs",
  pdfWorkerUrl: "/pdfjs/pdf.worker.mjs",
});
await engine.close();
```

带 PDF.js 的网页包保留 Liberation Sans 1.07.4 的四种字形样式。部署时请完整保留 `pdfjs/standard_fonts/`，确保用户可以下载其中的许可证及 `source/` 下的对应源码、补丁和[构建说明](licenses/liberation/README.txt)。打包时会从 Debian 获取并校验源码，也可用 `LIBERATION_SOURCE_DIR` 指定已下载的三个源码包文件所在目录。

`imageFile` 和 `pdfFile` 可以来自文件选择器，也可以传入字节或 URL。启用网页 PDF 功能时，同源部署同一版本的 PDF.js `pdf.mjs` 和 `pdf.worker.mjs`。仓库使用 `pdfjs-dist@6.5.438` 验证。 [PDF.js 文档](https://mozilla.github.io/pdf.js/examples/)

识别在独立 Worker 中运行，保留同目录的 `ocr-worker.mjs` 即可。PDF 可以用 `firstPage` 和 `lastPage` 选页，设置 `onPage` 获取单页结果，并通过 `AbortSignal` 取消。设置 `includePreview: true` 后，`onPage` 的第二个参数是页面预览 PNG。高亮文字时，以单页结果的 `width` 和 `height` 换算词框位置。使用 `onPageError` 或 MoonBit 的 `on_page_error` 可以记录坏页并继续处理后续页。 [逐页错误处理](benchmarks/DOCUMENTS.md#逐页错误处理) · [预览配置与评测](benchmarks/DOCUMENTS.md#pdf-预览开销)

给 `recognizePdf` 设置 `preferTextLayer: true`，或给 MoonBit 的 `recognize_pdf` 设置 `prefer_text_layer=true`，可优先从纯文字页提取文字与行框。扫描页和含图片的页面会运行 OCR。 [使用条件与混合 PDF 实测](benchmarks/DOCUMENTS.md#优先读取-pdf-文字层)

## 源码构建

使用 MoonBit `1.0.0-rc3+59b6157b9`。 [MoonBit 工具链](https://www.moonbitlang.com/download)

在仓库根目录运行以下命令，分别检查、构建和测试三个目标平台。

```sh
moon check --target native,wasm-gc,js --deny-warn
moon build --target native,wasm-gc,js --deny-warn
moon test --target native,wasm-gc,js --deny-warn
```

### Linux

准备 ONNX Runtime 1.30.0 CPU 共享库，替换下例中的库路径和输入文件。

```sh
moon update
moon build src/cmd/ocr --release --target native
mkdir -p .assets
moon run --target native tools/fetch_models.mbtx .assets/models
MOONBIT_OCR_DETECTOR_CENTERED=1 _build/native/release/build/cmd/ocr/ocr.exe \
  --model /path/to/libonnxruntime.so.1.30.0 \
  .assets/models/PP-OCRv6_det_tiny.onnx .assets/models/PP-OCRv6_rec_tiny.onnx \
  image.png --preset document --words
```

### 浏览器

```sh
npm install --prefix .assets/web-deps --save-exact onnxruntime-web@1.30.0
moon run --target native tools/build_web.mbtx \
  .assets/web-deps/node_modules/onnxruntime-web/dist .assets/web
moon run --target native tools/fetch_models.mbtx .assets/web/models
```

部署 `.assets/web` 后，通过 JavaScript 的 `detector` 和 `recognizer`，或 MoonBit 的 `detector_url` 和 `recognizer_url`，传入上述两份 `.onnx` 权重的 URL。使用随包提供 `.ort` 权重的浏览器发行包时，可直接使用默认模型路径。 [发行包构建与校验](.github/workflows/release-check.yml) · [本地打包说明](benchmarks/RELEASE.md#复跑)

## 实测结果

使用同一台 Linux x86-64 机器比较了 MoonGlyph OCR 的文档预设和 Ocrs 默认配置。这两套方案均使用各自的模型与推理运行时。

| 指标 | MoonGlyph OCR | Ocrs |
| --- | ---: | ---: |
| 16 页英文文档的整页字符错误率 | 22.35% | 41.13% |
| 5 页文档的 Linux 冷请求合计 | 3.16 秒 | 12.05 秒 |
| 同批文档的 Chromium 冷请求合计 | 11.02 秒 | 25.73 秒 |

冷请求包括模型加载和首次识别，合计值为逐页中位数之和。 [发行评测与复现命令](benchmarks/RELEASE.md) · [浏览器与票据实测](benchmarks/BROWSER.md) · [文档场景评测](benchmarks/DOCUMENTS.md)

在同机 Chromium 的 37 页中英文对照中，MoonGlyph OCR v0.17.0 与 PaddleOCR.js 0.4.2 的热请求 P95 分别为 **4.31 秒和 5.64 秒**。两套浏览器构建实际加载的 OCR 资产分别为 **20.92 MiB 和 55.44 MiB**。 [浏览器对照口径与完整结果](benchmarks/BROWSER.md#与-paddleocrjs-的同机对照)

在同机 Linux 单线程测试中，两边均使用 PP-OCRv6 Tiny 档位。6 张图逐图冷启动中位数之和，MoonGlyph OCR 为 **8.43 秒**，官方 PaddleOCR Python 为 **36.93 秒**。 [Python 对照配置与完整结果](benchmarks/RELEASE.md#与官方-paddleocr-python-的同机对照)

## 许可证

项目源码采用 Apache-2.0。 [许可证](LICENSE) · [第三方运行时与模型许可](licenses/THIRD_PARTY.md)
