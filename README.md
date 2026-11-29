# MoonGlyph OCR

独立开发的离线图片 OCR，提供 Linux x86-64 命令行、原生 MoonBit 神经识别接口和桌面浏览器 SDK。主要验证印刷体截图、表单、票据和文档照片。图像预处理、版面排序和 CTC 解码可在 Native、Wasm GC 和 JavaScript 上运行。神经推理在 Native 使用 ONNX Runtime，在浏览器使用 ONNX Runtime Web 的 WASM 后端。PDF、手写体、表格结构提取和移动端性能尚无验收指标。

项目使用 MoonBit 1.0 RC1（`v1.0.0-rc1+3c0520448`）构建和测试。安装方式见 [MoonBit 官方下载](https://www.moonbitlang.com/download)。

如果在项目内安装了独立工具链，可在项目根目录为当前 shell 选择该版本。

```sh
export MOON_HOME="$PWD/.assets/toolchains/1.0.0-rc1"
export PATH="$MOON_HOME/bin:$PATH"
moon version --all
```

## 从发行包运行

- Linux x86-64 解压后运行 `./moonglyph-ocr image.png --words`。每个包的 `README.txt` 列出实际 ELF 要求。当前精简包要求 glibc 2.38 和提供 `GLIBCXX_3.4.31` 的 libstdc++，完整运行时包要求 glibc 2.34 和 `GLIBCXX_3.4.22`。后者已在 Debian 12 容器中验证。
- 浏览器包解压后，在目录内执行 `python3 -m http.server 8000 --bind 127.0.0.1`。打开 `http://127.0.0.1:8000/`，选择本地图片并识别。模型和代码随包提供。可用同目录的 `SHA256SUMS` 校验运行文件。

CLI 安装包和浏览器演示页默认使用 `document` 预设。通过 CLI `--preset fast` 或浏览器下拉框可切换到 `fast`。

| 预设 | 检测长边上限 | 识别宽度上限 | 条带 | 分节 |
| --- | ---: | ---: | ---: | --- |
| `document` | 1792 | 1280 | 320 | 开启 |
| `fast` | 768 | 768 | 无 | 关闭 |

## 从源码使用命令行

```sh
moon build --release --target native
mkdir -p .assets
moon run --target native tools/fetch_models.mbtx .assets/models
MOONBIT_OCR_DETECTOR_CENTERED=1 \
_build/native/release/build/cmd/ocr/ocr.exe \
  --model /path/to/libonnxruntime.so.1.30.0 \
  .assets/models/PP-OCRv6_det_tiny.onnx .assets/models/PP-OCRv6_rec_tiny.onnx \
  image.png --preset document --json
```

上述命令显式选用文档预设和 PP-OCRv6 Tiny。PP-OCRv4 Mobile 检测器也受支持，使用时省略 `MOONBIT_OCR_DETECTOR_CENTERED`。已验证 ONNX Runtime 1.30.0 CPU 共享库及 RapidOCR v3.10.0 权重。 [模型清单](https://github.com/RapidAI/RapidOCR/blob/main/python/rapidocr/default_models.yaml)

| 权重 | SHA-256 |
| --- | --- |
| [PP-OCRv6_det_tiny.onnx](https://www.modelscope.cn/models/RapidAI/RapidOCR/resolve/v3.10.0/onnx/PP-OCRv6/det/PP-OCRv6_det_tiny.onnx) | `f42c0fbd294d95eac1a550e131b277dac97462c8025fa4b6c3cec1b7894bd3d5` |
| [ch_PP-OCRv4_det_mobile.onnx](https://www.modelscope.cn/models/RapidAI/RapidOCR/resolve/v3.10.0/onnx/PP-OCRv4/det/ch_PP-OCRv4_det_mobile.onnx) | `d2a7720d45a54257208b1e13e36a8479894cb74155a5efe29462512d42f49da9` |
| [PP-OCRv6_rec_tiny.onnx](https://www.modelscope.cn/models/RapidAI/RapidOCR/resolve/v3.10.0/onnx/PP-OCRv6/rec/PP-OCRv6_rec_tiny.onnx) | `e16e242de5937ad92609223f19bc2aff3727ee40b095f996907c24749bad251b` |

`--json` 返回文本区域、原图像素坐标和识别分数，边界采用左闭右开、上闭下开。JSON 和标注 PNG 使用紧贴文字的区域框，识别器的采样范围还包含周围像素。库调用方可重复使用 `neural.Engine` 处理多张图片，也可以提供独立字典覆盖模型元数据。PNG、JPEG、无损 WebP、GIF、BMP 和未压缩 TIFF 已通过 Native 真实模型端到端验证。

神经识别 CLI 省略图片路径或使用 `-` 时，从标准输入读取图片。使用 `--png` 输出带文字区域边框的 PNG。单图的文本、JSON 和 PNG 均可通过 `--output FILE` 写入文件。用 `--alphabet-file FILE` 可指定 UTF-8 字表，每行对应一个模型标签。

```sh
cat image.png | ./moonglyph-ocr --json > regions.json
./moonglyph-ocr image.png --png --output annotated.png
./moonglyph-ocr image.png --words
./moonglyph-ocr amount.png --allowed-chars '0123456789.,'
./moonglyph-ocr sideways.png --rotate 270 --json
```

这里的 `moonglyph-ocr` 是 Linux 发行包中的入口。使用源码构建的 `ocr.exe` 时，在这些参数前传入 `--model RUNTIME DETECTOR RECOGNIZER`。编码图片最大为 64 MiB，解码后最长边为 32,768 像素，总量为 1,600 万像素。

Linux 精简包可用 `tools/package_native.sh` 从已构建的命令行、ONNX Runtime 和两份 ORT 权重复现。归档自带启动脚本，解压后可直接调用。 [构建与打包命令](benchmarks/README.md#linux-精简推理库)

`--words` 让 JSON 的每行区域额外包含 `words` 数组。每项包含 `text`、估算的原图矩形 `bounds` 和 `confidence`。同时传入 `--png` 可画出词框。该选项也支持标准输入、`--batch`、旋转校正、字符集限制和束搜索。原生库使用 `Engine::open(words=true)`，浏览器使用 `createOcr({ ...options, words: true })`。词框将已选的 CTC 标签与时间帧对齐，按 Unicode 空白拆分。高度偏大且笔画对比度显示有明显留白时，算法会收紧词框的上下边界。无空白的中日韩文字行会作为单个文字片段输出。

`--rotate` 按顺时针方向校正整页，角度可选 `0`、`90`、`180` 或 `270`，默认 `0`。校正在 EXIF 方向处理之后执行，输出按校正后的阅读顺序排列。JSON 坐标和标注 PNG 对应执行 `--rotate` 之前的图像。库调用方可在 `Engine::open` 中传入 `PageRotation`，浏览器可在 `createOcr` 中传入 `rotation` 角度。

对方向未知的票据或扫描件，可用 `--orientation-model FILE` 启用自动校正。库和浏览器的对应选项为 `orientation_path` 和 `orientationModel`，选择会应用于该引擎处理的每一页。自动校正与非零手动角度互斥。分类器先比较中央裁图的四个方向，再在结果不明确时复查缩放后的整页。两个步骤都无法确定方向时保留原图方向。

```sh
moon run --target native tools/fetch_models.mbtx .assets/models --with-orientation
./moonglyph-ocr input.png --orientation-model .assets/models/PP-LCNet_x1_0_doc_ori.onnx --json
```

上述 CLI 示例使用带完整 ONNX Runtime 的发行包。自动校正需要额外载入约 6.5 MiB 的 PP-LCNet 方向权重。原生已验证 ONNX Runtime 1.30.0，浏览器已验证 ONNX Runtime Web 1.31.1 的完整 WASM 发行版。浏览器用法是在 `createOcr` 的选项中增加 `orientationModel: "./models/PP-LCNet_x1_0_doc_ori.onnx"`。 [方向模型及许可](https://huggingface.co/PaddlePaddle/PP-LCNet_x1_0_doc_ori_onnx/blob/b4a8e80671e651d8a7a231cb781b4bc9a938c263/inference.onnx)

`--allowed-chars` 在 CTC 解码时限制候选字符，适用于金额、编号等有固定字符集的字段。它区分大小写并支持 Unicode。需要输出空格时，在字符集中加入字面空格。库和浏览器的对应选项为 `Engine::open` 的 `allowed_chars` 和 `createOcr` 的 `allowedChars`。

可用 `--beam` 启用 CTC 前缀束搜索，该选项可和 `--allowed-chars` 一起使用。原生库和浏览器分别通过 `beam_search=true` 和 `beamSearch: true` 启用。默认解码逐帧选择概率最大的类别。

下载工具在写入最终文件前校验 SHA-256，重跑时复核已有文件。对于长批次，可用 `moon run --target native tools/build_compact.mbtx .assets/compact` 生成紧凑构建。工具在指定的新目录内关闭 ONNX Runtime 的 CPU 内存池，并且仅在运行库 API 不匹配时探测其版本。紧凑构建与常规构建使用同一套 CLI 参数。

### 中日韩文识别模型

默认模型侧重简体中文和英文。日文和繁体中文可选 `ch_PP-OCRv5_rec_mobile.onnx`，韩文可选 `korean_PP-OCRv5_rec_mobile.onnx`。两款可选识别权重与默认的 Tiny 检测器搭配使用，模型文件内含字表。 [PaddleOCR 多语种模型说明](https://www.paddleocr.ai/latest/en/version3.x/algorithm/PP-OCRv5/PP-OCRv5_multi_languages.html)

```sh
moon run --target native tools/fetch_models.mbtx .assets/models --with-east-asian
MOONBIT_OCR_DETECTOR_CENTERED=1 _build/native/release/build/cmd/ocr/ocr.exe \
  --model /path/to/libonnxruntime.so.1.30.0 \
  .assets/models/PP-OCRv6_det_tiny.onnx \
  .assets/models/korean_PP-OCRv5_rec_mobile.onnx image.png --words
```

这两款权重用完整 ONNX Runtime 验证。浏览器可用完整的 ONNX Runtime Web 构建，将所选权重传给 `createOcr` 的 `recognizer`。

### 批量输入与推理参数

把单图路径换为 `--batch paths.json` 可复用同一份模型处理多张图片。`paths.json` 为图片路径的 JSON 数组。CLI 按输入顺序逐行输出 JSON，每行包含 `image` 以及 `regions` 或 `error`。单图失败后仍处理后续图片，最终返回非零退出码。

CLI 可设置 `MOONBIT_OCR_PROFILE=1`，在标准错误输出各阶段耗时。`MOONBIT_OCR_DETECTOR_LIMIT`、`MOONBIT_OCR_RECOGNIZER_LIMIT`、`MOONBIT_OCR_STRIP_HEIGHT` 和 `MOONBIT_OCR_SECTION_LAYOUT` 可覆盖预设字段，后两项可设为 `0` 关闭。无预设时，源码 CLI 的检测上限为 960，居中模型为 768。PP-OCRv6 检测模型使用 `MOONBIT_OCR_DETECTOR_CENTERED=1` 切换到均值与标准差均为 0.5 的归一化。

`MOONBIT_OCR_RECOGNIZER_LIMIT` 控制单行送入识别模型的宽度上限，默认 768，允许 32 至 2048 的整数。长行可利用更宽的输入保留细节。使用 480 可恢复此前的输入上限。原生库的对应选项为 `Engine::open` 的 `recognizer_limit`，浏览器为 `createOcr` 的 `recognizerLimit`。

处理整页密集小字时，可以提高整图检测分辨率，并同时加宽长行的识别输入。

```sh
MOONBIT_OCR_DETECTOR_LIMIT=1792 MOONBIT_OCR_RECOGNIZER_LIMIT=1280 \
  MOONBIT_OCR_SECTION_LAYOUT=1 ./moonglyph-ocr image.png --words
```

浏览器可传入 `{ detectorLimit: 1792, recognizerLimit: 1280, sectionLayout: true, words: true }`。上述配置默认整图检测。整图上限提高后，大图推理所需的内存和时间会随实际输入尺寸增加。 [高分辨率对照](benchmarks/README.md#高分辨率整图检测)

高分辨率模式可用横向条带控制峰值内存。检测器逐条处理覆盖整页宽度的窗口，再按原图坐标拼接概率图并一次提取文字区域。

```sh
MOONBIT_OCR_DETECTOR_LIMIT=1792 MOONBIT_OCR_RECOGNIZER_LIMIT=1280 \
  MOONBIT_OCR_STRIP_HEIGHT=320 MOONBIT_OCR_SECTION_LAYOUT=1 \
  ./moonglyph-ocr image.png --words
```

原生库通过 `Engine::open(strip_height=320, ...)` 启用，浏览器通过 `createOcr({ stripHeight: 320, ... })` 启用。条带高度允许 256 至检测长边上限。条带和辅助分块二选一，页面高度不超过条带高度时执行一次整图检测。 [条带检测对照](benchmarks/README.md#低内存条带检测)

对于大图上的密集小字，可设置 `MOONBIT_OCR_TILE_SIZE=640`，在整图检测后增加重叠分块检测。分块会利用图像边缘处的窗口余量，减少额外的检测次数。分块模式能提高行召回率，也会增加推理时间。调用库时可传入 `Engine::recognize` 的 `tile_size` 参数，浏览器可使用 `tileSize`。

分块检测时可设置 `MOONBIT_OCR_TILE_LAYOUT=anchored`，优先利用整图检测的区域确定分栏和段落间隔，再放入分块检测补充的文字。对应的库选项为 `Engine::open` 的 `anchor_layout=true`，浏览器选项为 `createOcr` 的 `anchorLayout: true`。

有横向空白分隔的版面可启用 `MOONBIT_OCR_SECTION_LAYOUT=1`。它在识别并过滤低置信度区域后，使用输出的文字框寻找分节和分栏的空白。检测到多条长文字的基线倾斜一致时，会校正排序用的纵坐标。菜单或票据中有多行标签与右侧数字对齐时，该节按行读取，可容纳印刷位置略有错位的数字。库和浏览器的对应选项为 `section_layout=true` 和 `sectionLayout: true`。它也可与整图辅助分块一起启用。

## 运行

```sh
moon run src/cmd/ocr --target native -- examples/2026.pbm
moon run src/cmd/ocr --target native -- examples/2026.pbm --json
moon test --target native --deny-warn
moon test --target wasm-gc --deny-warn
moon test --target js --deny-warn
```

样例输出 `2026`。输入为纯文本 PBM（`P1`），可包含注释。识别器要求字符及横排行有空白分隔，并依照从上到下、从左到右的顺序返回结果。JSON 包含每个字符的像素边界和模板匹配的差异格数。右边界和下边界为开区间。匹配并列或差异超过两格时输出 `�`。库调用方可使用 `Template::new` 提供自己的 3×5 字形。

## 接入网页应用

MoonBit 网页可以把 OCR 作为普通依赖，用于票据录入、截图取字、文档搜索或在原图上高亮文字。把浏览器发行包解压到应用的静态资源目录，例如 `public/ocr/`，保留原有目录结构。网页从同一个站点加载模型和 WASM，用户选中的图片在浏览器内识别，无需部署 OCR 服务。静态服务器应以 `application/wasm` 提供 WASM 文件。

### MoonBit 项目

浏览器接口位于 `V1GreenSummer/moonglyph-ocr/browser`，使用 JS 后端。把应用和本仓库放在同一个 Moon workspace 中，在父目录的 `moon.work` 里配置成员目录，例如 `members = ["./my-app", "./MoonGlyph-OCR"]`。在应用的 `moon.mod` 的 `import` 块中加入 `"V1GreenSummer/moonglyph-ocr@0.1.0"`，在调用方的 `moon.pkg` 的 `import` 块中加入 `"V1GreenSummer/moonglyph-ocr/browser"`。

```moonbit
async fn open_ocr() -> @browser.Engine {
  @browser.Engine::open("/ocr/browser.mjs", preset=Document, words=true)
}

async fn read_image(
  engine : @browser.Engine,
  image : Bytes,
) -> Array[@browser.Region] {
  engine.recognize(@browser.ImageSource::from_bytes(image))
}
```

打开页面或首次识别时初始化一次，后续识别复用同一个引擎，也可以用 `ImageSource::from_url` 读取图片。结果按阅读顺序返回，每行包含文字、原图像素坐标和置信度。启用 `words` 后还会返回词框。页面或组件卸载时调用 `engine.close()` 释放模型。

仓库提供独立的 [MoonBit 网页示例](examples/browser-client)。示例支持从文件选择器读取图片并显示识别结果。以下命令使用已解压的浏览器发行包构建并启动示例。

```sh
sh tools/build_browser_example.sh /path/to/extracted-web-bundle .assets/browser-example-site
python3 -m http.server 8000 --bind 127.0.0.1 --directory .assets/browser-example-site
```

### JavaScript 项目

```js
import { createBrowserOcr } from "/ocr/browser.mjs";

const engine = await createBrowserOcr({ preset: "document", words: true });
const regions = await engine.recognize(file); // File from the app's file picker
await engine.close();
```

还可传入图片 URL、`Uint8Array`、`ArrayBuffer` 或 `Blob`。已有 Canvas `ImageData` 时可用 `recognizeImageData`。同一个引擎会依次处理已提交的请求，关闭时会等这些请求结束。省略预设时使用 `fast`。浏览器发行包默认使用随包提供的 PP-OCRv6 Tiny 权重。

### 从源码构建浏览器资源

```sh
mkdir -p .assets
npm install --prefix .assets/web-deps --save-exact onnxruntime-web@1.30.0
moon run --target native tools/build_web.mbtx \
  .assets/web-deps/node_modules/onnxruntime-web/dist .assets/web-release
moon run --target native tools/fetch_models.mbtx .assets/web-release/models
```

构建工具生成七个可直接托管的运行时文件，其中 `vision.mjs` 由 MoonBit 编译。可在构建命令末尾加 `--optimize-size`，使用工具链的 WASM 优化器生成较小的运行时。通过下载工具准备的权重使用 ONNX 格式，接入时显式填入模型 URL。

```js
import { createBrowserOcr } from "./browser.mjs";

const engine = await createBrowserOcr({
  preset: "document",
  detector: "./models/PP-OCRv6_det_tiny.onnx",
  recognizer: "./models/PP-OCRv6_rec_tiny.onnx",
});
const regions = await engine.recognize("./sample.png");
await engine.close();
```

MoonBit 的 `Engine::open` 可用 `detector_url` 和 `recognizer_url` 指定同样的模型。自带推理运行时的 JavaScript 项目可以从 `ocr.mjs` 导入底层 `createOcr`，显式提供 `core` 和 `runtime`。完整运行时包与精简包的体积、运行条件与检查步骤见 [发行验收](benchmarks/RELEASE.md)。

## 与 Ocrs 的对照

项目以 Ocrs 为对照。基准覆盖冷启动、HierText 全量原生测试、CORD v2 票据、RDTAG 文档阅读顺序，以及 Chromium 上的性能和内存。 [Ocrs](https://github.com/robertknight/ocrs) · [基准与复现命令](benchmarks/README.md)

| 维度 | 比较方法 |
| --- | --- |
| 识别准确率 | 两边读取同一组像素，用人工转录计算 CER。`V1GreenSummer/moonglyph-ocr/metrics` 提供按 Unicode 码点计算的字符编辑距离。语料 CER 使用总编辑数除以参考文本总字符数。 |
| 版面 | 对带标注的多行和多栏样本比较框的 IoU 与阅读顺序。 |
| 性能 | 固定设备、线程数和输入尺寸，记录首次识别及重复识别的 p50、p95 延迟与峰值 RSS。 |
| 分发 | 比较 CLI 与 Web 构建产物，同时计入运行所需的模型体积。 |

独立留出的 16 份英文文档页面上，文档预设与 Ocrs 的整页字符错误率分别为 22.35% 和 41.13%。HierText 的 1,634 张图用于全量回归，其中包含开发时用过的页面。浏览器冷请求、中日韩真实文档与 Tesseract 的对照、按页质量分布和失败样本数见 [发行验收](benchmarks/RELEASE.md)。[历史基准](benchmarks/README.md)保留了各配置的取舍。

源码采用 Apache-2.0。发行包随附模型和运行时代码的来源与许可。 [许可证](LICENSE) · [第三方清单](licenses/THIRD_PARTY.md)

## 项目技能

`skills/` 是上游固定提交的完整副本，来源由上游项目管理。项目根许可证用于 MoonGlyph OCR 自有源码。 [上游技能](https://github.com/moonbitlang/skills/tree/cc5435cb236fb92b144ccd46773adfe5502a42c6/skills)
