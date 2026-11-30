# 浏览器与票据实测

评测面向两个实际任务。网页应用能否以可接受的等待时间处理扫描件，以及识别结果能否用于定位并核对票据金额。以下测试在 Linux x86-64 桌面上运行。

## 扫描 PDF 与页面响应

同一个 Chromium、同一份两页扫描 PDF 交替跑三轮。计时从已打开 OCR 引擎调用 PDF 入口开始，包含 PDF.js、逐页渲染、识别和生成用于高亮的预览。两版使用同一模型、WASM 运行时和文档预设。用浏览器 Long Tasks API 收集主线程任务，低于 50 毫秒的任务不在该 API 的统计范围内。

| 指标，三轮中位数 | OCR 在页面线程 | OCR 在独立 Worker |
| --- | ---: | ---: |
| 第一页完成 | 734 ms | 653 ms |
| 整份两页 PDF | 1,240 ms | 1,112 ms |
| 单次运行的最长主线程任务 | 602 ms | 未观察到 ≥50 ms 的任务 |

两版逐页文字一致。发行回归还检查桌面浏览器上的页码范围、取消后复用、PDF 页图词框以及坏文件报错。可以用同一脚本复测任意本地 PDF。可选的 Linux Chromium PSS 统计约每 100 毫秒采样一次所有 Chromium 进程。 [计时脚本](web_pdf_latency.mjs) · [浏览器回归](../tools/smoke_release.mjs)

另将真实英文文档和中文表单各四页封装为八页扫描 PDF，交替各测两次，逐页文字仍一致。首次页结果从 5.20 秒变为 4.40 秒，整份从 29.50 秒变为 24.25 秒。最长主线程任务从 5.65 秒降至未观察到 ≥50 ms 的任务；Chromium 峰值 PSS 从 640 MiB 增至 710 MiB。该统计包含浏览器基础进程、PDF.js 和 OCR Worker。

发行包的两页 PDF 工作流还通过了 Chromium 的 Pixel 7 视口和 WebKit 的 iPhone 13 视口测试。测试检查页面无横向溢出、词框可见、识别中取消以及取消后重新提交。这里的设备配置由 Playwright 在 Linux 桌面上模拟。独立 MoonBit SDK 示例也通过了这两个视口的复制文字、逐页高亮和取消后复用测试。

```sh
node benchmarks/web_pdf_latency.mjs /path/to/node_modules /path/to/chromium \
  /path/to/previous-browser-example /path/to/current-browser-example sample.pdf 3
```

### 大图方向重试的内存

v0.27.0 的方向试读直接从原图采样。检测和试读仍使用旋转坐标，浏览器组件省去了两份仅供试读的全尺寸像素副本。正式识别按选择的方向处理页面，行框和词框继续使用原图像素坐标。

在桌面 Chromium 156.0.8078.4 的 Pixel 7 模拟视口下，用相同的 PP-OCRv6 Tiny 模型对比 v0.26.0 和 v0.27.0。使用一张 3120 × 3900 像素的横置 PNG，每版各交替跑三轮，每轮使用新浏览器。模型加载完成后记录基线，再每约 100 毫秒采集 Chromium 各进程的 PSS。识别计时包含本地读取、解码和推理。

| 三轮中位数 | v0.26.0 | v0.27.0 |
| --- | ---: | ---: |
| 全浏览器峰值 PSS | 723.6 MiB | 615.4 MiB |
| 从模型加载后的基线到峰值 | 272.9 MiB | 166.1 MiB |
| 识别耗时 | 4.75 s | 4.60 s |

六轮的文字、行框、词框和置信度完全一致。复跑时，将 `tools/check_release.sh` 生成的 `recovery-sideways-large.png` 用 Lanczos 缩放到 3120 × 3900 像素。脚本输出每轮内存和耗时，并校验两版的完整识别结果。

```sh
MOONBIT_OCR_TEST_DEVICE='Pixel 7' node benchmarks/web_image_memory.mjs \
  /path/to/node_modules /path/to/chromium /path/to/v0.26/web /path/to/v0.27/web large.png 3
```

v0.28.0 把原图采样扩展到了正式旋转识别。分条与分块的检测范围、行识别输入及词框笔画定位都使用当前方向的坐标，返回时统一映回原图。自动方向恢复、手动旋转和已裁单行的重试使用同样的采样路径。

用相同的 3120 × 3900 PNG、同一桌面 Chromium 和相同 Pixel 7 模拟视口，再交替跑三轮。

| 三轮中位数 | v0.27.0 | v0.28.0 |
| --- | ---: | ---: |
| 全浏览器峰值 PSS | 623.7 MiB | 557.5 MiB |
| 从模型加载后的基线到峰值 | 172.1 MiB | 108.5 MiB |
| 识别耗时 | 4.63 s | 4.25 s |

逐轮比较完整文字、行框、词框和置信度，输出一致。复跑使用同一个脚本并传入本次比较的两个版本。

### 渐进式 JPEG 的解码内存

v0.35.0 在浏览器 Worker 中用按需加载的 WebAssembly 模块解码渐进式 JPEG，沿用 v0.34.0 的扫描恢复与 EXIF 方向逻辑。浏览器首次遇到渐进式 JPEG 时加载该模块，gzip 后约 98 KiB。

在同一台 Intel Core Ultra 9 285K 的 Linux 桌面主机上，绑定两个逻辑核，用 Chromium 156、PP-OCRv6 Tiny 和 `form` 预设处理 XFUND 的 `zh_val_42.jpg`。该文件大小约 1.8 MiB，图像为 2480 × 3508 像素，内部有一段扫描提前结束。每版各交替测三轮，OCR 模型已加载，计时包含本地加载图片、首次按需加载解码模块和识别。PSS 是浏览器进程组约每 100 毫秒的抽样峰值。

| 三轮中位数 | v0.34.0 | v0.35.0 |
| --- | ---: | ---: |
| 浏览器进程组峰值 PSS | 1,018 MiB | 602 MiB |
| 单张识别耗时 | 5.79 s | 5.15 s |

这张图的文字、行框、词框和置信度逐次一致。完整的 50 页 XFUND 中文集里有 46 张渐进式 JPEG，Chromium 的输出逐字节一致。桌面 WebKit 使用 iPhone 13 模拟视口复查了真实受损图、合成受损图和一张完整图。90 个灰度、RGB、CMYK 和 EXIF 方向组合的解码输出与原有 JavaScript 路径逐像素相同。 [XFUND 扫描恢复评测](RELEASE.md#渐进式-jpeg-扫描恢复)

```sh
MOONBIT_OCR_WEB_MOONGLYPH_PRESET=form taskset -c 10,11 node benchmarks/web_image_memory.mjs \
  /path/to/node_modules /path/to/chromium /path/to/v0.34.0-web /path/to/v0.35.0-web \
  /path/to/zh_val_42.jpg 3
```

### 物理设备复测

带 PDF.js 的 v0.37.0 浏览器包自带 `mobile_pdf.html`。使用较早的版本时，把 [测试页](mobile_pdf.html) 放在解压后的浏览器包根目录，与 `browser.mjs` 同级。在与手机同一可信局域网的电脑上运行 `python3 -m http.server 8000 --bind <电脑的局域网地址> --directory <解压目录>`，然后在手机打开 `http://<电脑的局域网地址>:8000/mobile_pdf.html`。PDF 由手机本地读取。「Download JSON」导出本次运行的记录，包括设备、视口、构建、缓存工况、页数、预览大小和时间。

同一设备和浏览器用同一份扫描 PDF 测三轮，每轮保持页面在前台，记录首轮的模型初始化用时，同时用三轮中位数汇总首页和整份 PDF 用时。比较两个构建时交替执行并记录构建标识，通过「Cache state」标记实际的缓存工况。仅在新浏览器配置首次打开时选择「First run in a fresh browser profile」，同一页面的后续运行选「Repeat in the same tab」。`long_tasks: null` 表示浏览器未提供该指标；`max_animation_frame_gap_ms` 可以在 Safari 上记录，用于查看识别期间动画帧的最大间隔。每轮都会重新创建 OCR 引擎。评测页用逐页回调记录耗时和 PNG 预览大小。

发行验收在 320 像素宽的视口下检查文件选择和 PDF 预览，并从公开包中的评测页下载 JSON 记录。

评测页可分别设置 OCR 页图和预览图的长边。固定 OCR 长边并调整预览长边，即可只比较预览尺寸带来的开销。复测 v0.4.0 时，预览使用 OCR 页图的尺寸。

### 首次加载与 HTTP 压缩

浏览器部署可对静态 OCR 资产开启 HTTP 压缩，包括 `.mjs`、`.wasm` 和 `.ort` 文件。保留 `.wasm` 的 `application/wasm` 类型，模型可用 `application/octet-stream`。

下面的 NGINX 设置可放入现有 OCR 静态资源的 `location`。 [NGINX gzip 文档](https://nginx.org/en/docs/http/ngx_http_gzip_module.html)

```nginx
gzip on;
gzip_comp_level 6;
gzip_min_length 1024;
gzip_vary on;
gzip_types application/javascript text/javascript application/wasm application/octet-stream;
```

使用 v0.6.0 发布包和同一张图片，在 Linux 桌面 Chromium 的 Pixel 7 视口、WebKit 的 iPhone 13 视口各交替运行三轮。每轮创建新浏览器实例。服务器提前压缩文件，并在所有静态响应之间共享 20 Mbps 带宽预算。计时前读入输入图，首次识别包括加载、初始化和图像处理。统计传输的响应正文，排除 HTTP 头和输入图。

| 指标 | 无压缩 | HTTP gzip |
| --- | ---: | ---: |
| 传输的 OCR 静态资源 | 20.88 MiB | 9.21 MiB |
| Chromium 引擎初始化中位数 | 9.01 秒 | 4.14 秒 |
| Chromium 首次识别中位数 | 9.15 秒 | 4.31 秒 |
| WebKit 引擎初始化中位数 | 8.95 秒 | 4.07 秒 |
| WebKit 首次识别中位数 | 9.05 秒 | 4.17 秒 |

静态资源传输量减少 55.9%。两种配置在各自浏览器上的识别文字、置信度和坐标逐次一致。

```sh
MOONBIT_OCR_TEST_DEVICE='Pixel 7' node benchmarks/web_transfer.mjs \
  /path/to/node_modules /path/to/chromium /path/to/extracted-moonglyph-web sample.png 20 3
```

复跑 WebKit 时，设置 `MOONBIT_OCR_TEST_BROWSER=webkit` 和 `MOONBIT_OCR_TEST_DEVICE='iPhone 13'`，并传入匹配的 WebKit 可执行文件。

## 与 PaddleOCR.js 的同机对照

使用同一版桌面 Chromium 和同一台 Intel Core Ultra 9 285K。两边都用单线程 WASM，在专用 Worker 中推理，经本地 HTTP 加载模型，不访问公网。样本为 ADIP-DocLayNet-English 的 12 页确认集和 XFUND 的 25 页中文表单。每个引擎跑两个新浏览器实例，轮换执行顺序。两边都使用 PP-OCRv6 Tiny 系列。MoonGlyph OCR 使用 v0.17.0 公开发行包的 ORT 转换权重、ONNX Runtime Web 1.30.0 和文档预设。PaddleOCR.js 0.4.2 使用其官方 ONNX 归档和 ONNX Runtime Web 1.31.1，保留 SDK 默认检测参数。结果比较的是两套可部署配置。

| 指标 | MoonGlyph OCR | PaddleOCR.js |
| --- | ---: | ---: |
| 英文整页字符错误率，12 页 | 15.43% | 34.40% |
| 英文单页字符错误率 P50 / P95 | 7.56% / 85.04% | 5.83% / 120.84% |
| 中文表单整页字符错误率，25 页 | 62.26% | 48.62% |
| 中文表单单页字符错误率 P50 / P95 | 66.75% / 92.52% | 41.91% / 91.33% |
| 启动和加载模型，两轮中位数 | 304 ms | 1,531 ms |
| 从启动到识别第一张图片，两轮中位数 | 4.40 s | 6.33 s |
| 热请求 P50 / P95，72 次 | 2.81 / 4.31 s | 3.60 / 5.64 s |

字符错误率沿用发行评测的 Unicode 和空白归一化，中文表单同时受转录质量和字段输出顺序影响。单页 P95 取最近秩，英文每组 12 页时对应最差一页。插入字符较多时，错误率可以超过 100%。两边在 37 张图上都有非空结果。首次识别包含第一张图片在本地的加载，热请求统计排除了每轮的第一张图片。完整浏览器归档约 11.84 MiB，包含 PDF.js、字体与解码资源。 [PaddleOCR.js Worker 文档](https://www.paddleocr.ai/latest/en/version3.x/inference_deployment/cross_platform/browser.html#worker-mode) · [样本与计分口径](RELEASE.md)

按本地服务器实际提供的不同 OCR 资产统计，MoonGlyph OCR 加载 20.92 MiB，PaddleOCR.js 加载 55.44 MiB。该口径不含输入图片、PDF.js 或 HTTP 压缩，适用于此处两份具体部署构建。

同一轮对照约每 100 毫秒从 `/proc` 采集所有 Chromium 进程的 PSS。下表包含浏览器进程、渲染器、OCR Worker、运行时、模型和逐页收集的输出。每轮使用新的 Chromium，分别记录引擎启动前的基线及识别期间的峰值。每个引擎的两轮逐页识别文字一致。部分轮次与其他浏览器评测同时运行。

| Chromium 内存，两轮中位数 | MoonGlyph OCR | PaddleOCR.js |
| --- | ---: | ---: |
| 全浏览器峰值 PSS | 1,373 MiB | 1,773 MiB |
| 基线到峰值的增量 | 1,265 MiB | 1,665 MiB |

用标注框单独比较其中 834 个中文答案字段。将中心落在标注框内的识别行归入字段，对每个字段取这些行的外接矩形，再计算与标注的交并比。两边都以识别行边框为共同计分单位。此项计分使用已知字段位置。

| XFUND 答案字段，834 个 | MoonGlyph OCR | PaddleOCR.js |
| --- | ---: | ---: |
| 字段字符错误率 | 11.86% | 10.76% |
| 文字完全正确 | 610 | 627 |
| 位置交并比 ≥ 0.5 | 758 | 744 |
| 文字完全正确且位置交并比 ≥ 0.5 | 599 | 601 |

MoonGlyph OCR 的 `form` 预设将对齐字段按行输出。固化行序后，在 XFUND 中文验证集其余 25 页上对比原有 `document` 预设。原构建两种预设均有一张渐进 JPEG 解码报错，该页按全页错误计入后，`document` 和 `form` 的整页字符错误率分别为 **47.47%** 和 **39.37%**。Poppler 独立检查时报告该文件的 JPEG 数据段提前结束。v0.1.1 在浏览器上尝试通过系统解码器恢复这类尺寸合规的输入。同一组 25 页在 Chromium 上全部完成，`document` 和 `form` 的整页字符错误率分别为 **45.69%** 和 **37.26%**，共计 19,614 个参考字符。用 `independent_pages.py zh ... --xfund-phase 0` 可生成该确认集。

用 v0.17.0 的 `form` 预设与 PaddleOCR.js 0.4.2 在该确认集逐页对照。两边都识别了 25 页。字段分数用标注位置归集识别行。

| XFUND 偶数索引确认集 | MoonGlyph OCR `form` | PaddleOCR.js |
| --- | ---: | ---: |
| 整页字符错误率 | 37.26% | 39.49% |
| 字段文字完全正确（共 898 个） | 491 | 505 |
| 字段位置交并比 ≥ 0.5 | 723 | 703 |
| 字段文字完全正确且位置交并比 ≥ 0.5 | 486 | 479 |

复跑时在 Node 命令前设置 `MOONBIT_OCR_WEB_MOONGLYPH_PRESET=form`，并给清单的每条中文记录添加 `"language": "zh"`。

```sh
sh benchmarks/stage_paddle_browser.sh .assets/paddle-browser
node benchmarks/paddle_browser.mjs /path/to/node_modules /path/to/chromium \
  /path/to/extracted-moonglyph-web .assets/paddle-browser/site cases.json \
  .assets/paddle-browser/results.json 2
python benchmarks/paddle_browser_scores.py .assets/paddle-browser/results.json --fields cases.json
```

在前述 Node 命令前设置 `MOONBIT_OCR_WEB_MEASURE_PSS=1` 可启用 Linux Chromium 内存采样。结果包含各轮的基线、峰值、采样间隔和样本数。

`cases.json` 由发行评测的英文确认集和 XFUND 中文清单合并。每条记录需有 `image`、`reference` 和 `language`，按英文 12 页、中文 25 页排列。`--fields` 还使用 XFUND 清单中的 `labels`。固定权重见 [MoonGlyph OCR 权重清单](../licenses/models.txt) 和 [Paddle 官方归档地址](stage_paddle_browser.sh)。

### 拆开粘在同一行的表单字段

`form` 预设用已识别词框之间的间隙拆开粘连字段。在较宽的行框内，间隙至少为整行高度且不小于 12 像素时才拆分，前提是这些词能完整还原原行文字。每组词有自己的边界框，调用方可以直接按框定位字段。命令行和网页组件使用同一套规则，应用可以照常选择是否额外输出词框。

用 XFUND 奇数索引的 25 页确定规则，再在偶数索引的 25 页确认。两组使用同一检测器和 Tiny 识别器，沿用前述字段计分方法。

| Chromium 字段指标 | v0.18.0 | 拆分后 |
| --- | ---: | ---: |
| 开发组，文字完全正确 | 610 / 834 | 621 / 834 |
| 确认组，文字完全正确 | 491 / 898 | 519 / 898 |
| 确认组，位置交并比 ≥ 0.5 | 723 / 898 | 757 / 898 |
| 确认组，文字完全正确且位置交并比 ≥ 0.5 | 486 / 898 | 511 / 898 |

确认组整页字符错误率均为 37.26%。作为同一确认组的外部对照，PaddleOCR.js 0.4.2 完全读对 505 个字段，文字与位置同时正确 479 个。Linux 确认组的完全匹配从 460 个增至 488 个，文字与位置同时匹配从 455 个增至 480 个。两版 Linux 都在同一张渐进 JPEG 上解码失败，评分包含了该页。

复跑时在固定的 XFUND 清单上分别使用两个构建，传入 `MOONBIT_OCR_WEB_MOONGLYPH_PRESET=form`，再用 `paddle_browser_scores.py --fields` 汇总两个构建的 MoonGlyph 结果。

### v0.35.0 的中文表单复测

在同一台 Linux 桌面主机（Intel Core Ultra 9 285K）上，用 Chromium 156 复跑 XFUND 偶数索引的 25 页确认集。绑定两个逻辑核，两边均以单线程 WASM 和 Worker 识别。MoonGlyph OCR 使用 v0.35.0 完整发行包和 `form` 预设，PaddleOCR.js 使用 0.4.2 的默认检测参数。沿用各自的 PP-OCRv6 Tiny 权重格式和运行时。两个引擎各跑两个独立浏览器实例，按 MoonGlyph、Paddle、Paddle、MoonGlyph 的顺序执行。两边各自两轮的识别结果一致，25 页均返回文字。

| 指标 | MoonGlyph OCR 0.35.0 | PaddleOCR.js 0.4.2 |
| --- | ---: | ---: |
| 整页字符错误率 | 36.49% | 39.49% |
| 答案字段字符错误率 | 16.10% | 20.93% |
| 答案字段文字完全正确（共 898 个） | 520 | 505 |
| 文字和位置均正确的答案字段（IoU ≥ 0.5） | 511 | 479 |
| 启动和加载模型 | 355 ms | 1,611 ms |
| 启动到第一张识别完成 | 4.57 s | 7.53 s |
| 热请求 P50 / P95 | 3.24 / 4.43 s | 4.93 / 6.70 s |
| 浏览器进程组峰值 PSS | 1,184 MiB | 1,978 MiB |
| 本地加载的 OCR 资源 | 21.21 MiB | 55.44 MiB |

启动、首次识别和 PSS 取两轮中位数。热请求共 48 次，包含本地图片读取、解码和推理。资源量按两轮中各构建加载的不同资产统计，排除图片、PDF.js 和 HTTP 压缩。字段评分按前文的方式使用已知标注框，适用于比较字段转录与定位。这组数据覆盖两套固定部署配置的中文表单表现。

复跑时用 `independent_pages.py zh ... --xfund-phase 0` 准备图片，在清单中为每条记录补上 `"language": "zh"`。沿用前文的权重与浏览器构建，在 `node benchmarks/paddle_browser.mjs` 命令前加 `MOONBIT_OCR_WEB_MOONGLYPH_PRESET=form MOONBIT_OCR_WEB_MEASURE_PSS=1 taskset -c 10,11`，将重复次数设为 2，并用 `paddle_browser_scores.py --fields cases.json` 计分。 [XFUND 标注与数据](https://github.com/doc-analysis/XFUND/releases/tag/v1.0)

## 票据金额

在 CORD v2 官方 test split 的 100 张整张票据上运行 Linux CLI。取总额、小计、税额、现金、找零和信用卡金额，每个参考字段以标注的末尾数字词为准。测试从整页 OCR 结果选择中心落在参考区域内的词框，按横坐标拼接。数字、标点和符号都参与完全匹配。该结果衡量已知位置的字段转录与定位。 [CORD 数据集](https://github.com/clovaai/cord)

| 字段 | 完全匹配 | 找到词框 | 有词框与标注 IoU ≥0.5 |
| --- | ---: | ---: | ---: |
| 总额 | 66 / 92 | 91 / 92 | 79 / 92 |
| 小计 | 55 / 66 | 64 / 66 | 64 / 66 |
| 税额 | 34 / 42 | 42 / 42 | 41 / 42 |
| 现金 | 56 / 65 | 65 / 65 | 62 / 65 |
| 找零 | 33 / 53 | 50 / 53 | 50 / 53 |
| 信用卡金额 | 14 / 16 | 15 / 16 | 15 / 16 |

复跑时先用 `cord_crops.py --pages` 从 CORD v2 parquet 导出整页像素，再执行以下命令。

```sh
python benchmarks/cord_crops.py /path/to/test.parquet .assets/cord-pages --pages
python benchmarks/receipt_fields.py /path/to/test.parquet .assets/cord-pages/pages \
  /path/to/moonglyph-ocr .assets/receipt-field-results
```

### 从整张收据提取日期和总额

补测 SROIE 固定 Parquet 版本的 361 张英文收据。示例从 Linux CLI 的 `form` 行框和转录中得到日期和总额候选，评分阶段才读取字段标注。早期规则按数字日期和金额关键字提取，51 个日期和 18 个总额标注超出当时可解析的格式。 [原始挑战](https://rrc.cvc.uab.es/?ch=13) · [固定数据修订](https://huggingface.co/datasets/jsdnrs/ICDAR2019-SROIE/tree/497618b2734f23edf1f47213fc0cad93a5027968)

| 完全匹配 | 原尺寸 | 超限图像先缩放 |
| --- | ---: | ---: |
| 日期 | 237 / 310 | 255 / 310 |
| 总额 | 158 / 343 | 187 / 343 |
| 成功处理整张收据 | 306 / 361 | 361 / 361 |

原图有 55 张超过图片像素上限。第二次只将这些图片的长边缩至 2,400 像素，再跑同一提取规则。缩放后，43 个计分日期和 30 个计分总额未提取到值。

```sh
baseline=$(mktemp)
git show d7340b1:benchmarks/sroie_fields.py > "$baseline"
python "$baseline" test-00000-of-00001.parquet "$NATIVE" .assets/sroie-original
python "$baseline" test-00000-of-00001.parquet "$NATIVE" .assets/sroie-fit --fit-large
```

### 改进日期与总额候选

新增英文月份日期，例如 `16 MAR 2018`。总额候选会结合应付标签、同一行或紧邻下一行的金额位置，以及付款金额的佐证。两版规则使用完全相同的 OCR 行框。日期按新规则可解析的参考标注作为共同分母，金额按十进制数比较。

| 完全匹配 | 旧规则 | 新规则 |
| --- | ---: | ---: |
| 原 361 张，日期 | 255 / 360 | 291 / 360 |
| 原 361 张，总额 | 187 / 343 | 230 / 343 |
| 另外 100 张，日期 | 67 / 98 | 78 / 98 |
| 另外 100 张，总额 | 45 / 87 | 58 / 87 |

确认集取同一修订的训练分割，按归档顺序去掉自身重复和与前 361 张字节相同的图片，再取前 100 张。全部 100 张均完成 OCR。两组均以同一口径比较字段候选。原 361 张中的数字日期子集为 255/310 和 254/310。确认集有 13 个日期和 9 个总额未提取到值。

识别单张收据时可直接把 JSON 交给提取器。此模式依赖 Python 标准库，输出日期和十进制金额字符串，缺失字段为 `null`。

```sh
./moonglyph-ocr receipt.png --preset form --json | python benchmarks/sroie_fields.py extract -
```

复跑确认集时传入固定修订的训练和测试 Parquet 文件。

```sh
python benchmarks/sroie_fields.py train-00000-of-00001.parquet "$NATIVE" .assets/sroie-confirmation \
  --fit-large --exclude-images-in test-00000-of-00001.parquet --limit 100
```
