# Ocrs 初次对照

安装包默认配置、独立留出和真实冷请求的最新结果见 [发行验收](RELEASE.md)。下文保留从原型到各次优化的历史数据。

使用 Intel Core Ultra 9 285K、Linux x86-64。Ocrs 使用提交 `548732120c391e9e48560aa73b670815a9064678` 的 release 构建，MoonBit 编译器为 `v0.10.20+65efd5b93`。两侧均使用单个计算线程。计时包含新进程启动、模型加载、图像解码、推理及文本输出。每侧预跑一次，然后交替运行 10 次。RSS 取 GNU time 记录的最大峰值。

| 输入 | 实现 | p50 | p95 | 峰值 RSS | 字符编辑次数 |
| --- | --- | --- | --- | --- | --- |
| 三栏 PNG 截图 | MoonGlyph OCR | 1830 ms | 1929 ms | 145804 KiB | 4 / 643 |
| 三栏 PNG 截图 | Ocrs | 996 ms | 1003 ms | 174728 KiB | 7 / 643 |
| 倾斜 JPEG 书封 | MoonGlyph OCR | 780 ms | 797 ms | 211472 KiB | 66 / 138 |
| 倾斜 JPEG 书封 | Ocrs | 578 ms | 586 ms | 175556 KiB | 29 / 138 |

字符距离使用人工转录，连续空白折叠为一个空格，保留大小写和标点。两张图片来自该 Ocrs 提交的 `ocrs-cli/test-data/why-rust.png` 和 `ocrs/examples/rust-book.jpg`。结果覆盖 CLI 冷启动。

## MoonBit 1.0 RC1 复测

使用 `v1.0.0-rc1+3c0520448` 重新构建，在同一台机器上按相同条件重跑两组。

| 输入 | 实现 | p50 | p95 | 峰值 RSS | 字符编辑次数 |
| --- | --- | --- | --- | --- | --- |
| 三栏 PNG 截图 | MoonGlyph OCR | 1883 ms | 1903 ms | 144688 KiB | 4 / 643 |
| 三栏 PNG 截图 | Ocrs | 1033 ms | 1078 ms | 174724 KiB | 7 / 643 |
| 倾斜 JPEG 书封 | MoonGlyph OCR | 841 ms | 899 ms | 227596 KiB | 66 / 138 |
| 倾斜 JPEG 书封 | Ocrs | 594 ms | 612 ms | 175556 KiB | 29 / 138 |

## PP-OCRv6 Tiny 识别与倾斜裁切

在同一台机器以 MoonBit 1.0 RC1 重新构建，保留 PP-OCRv4 Mobile 检测器，改用 PP-OCRv6 Tiny 识别器。识别输入宽度上限为 480，按检测到的文字倾斜度采样。仍为每侧单线程、每图 10 次冷启动。

| 输入 | 实现 | p50 | p95 | 峰值 RSS | 字符编辑次数 |
| --- | --- | --- | --- | --- | --- |
| 三栏 PNG 截图 | MoonGlyph OCR | 343 ms | 361 ms | 135996 KiB | 1 / 643 |
| 三栏 PNG 截图 | Ocrs | 1048 ms | 1146 ms | 174768 KiB | 7 / 643 |
| 倾斜 JPEG 书封 | MoonGlyph OCR | 425 ms | 467 ms | 219748 KiB | 5 / 138 |
| 倾斜 JPEG 书封 | Ocrs | 596 ms | 656 ms | 175556 KiB | 29 / 138 |

## 复现

```sh
moon build --release --target native
_build/native/release/build/cmd/compare/compare.exe \
  _build/native/release/build/cmd/ocr/ocr.exe \
  /path/to/libonnxruntime.so.1.30.0 /path/to/pp-det.onnx /path/to/pp-rec.onnx \
  /path/to/ocrs /path/to/ocrs-det.onnx /path/to/ocrs-rec.onnx \
  /path/to/rust-book.jpg benchmarks/rust-book.txt 10
```

对照工具要求 GNU time 和预先下载的模型，输出每张图片的统计 JSON。PP-OCR 模型版本与摘要见项目 README。Ocrs 使用其默认的 [检测模型](https://ocrs-models.s3-accelerate.amazonaws.com/text-detection.onnx) 和 [识别模型](https://ocrs-models.s3-accelerate.amazonaws.com/text-recognition.onnx)。

Ocrs 检测和识别模型的 SHA-256 分别为 `a917b23dbd9524b465df7e922641b3ff2981623df4ded5a0234004ef2fee7cfe` 和 `86c145c2edb96c8caed5b1ebb8f44d706408922211451c309c625157dd6061c5`。

## HierText 批量对照

清单接受 JSON 数组，每项含 `image` 路径和 `reference` 转录文本。对照工具输出逐图统计、全语料编辑次数、参考字符数、最高峰值 RSS 和各图 p50 的总和。语料 CER 为总编辑次数除以总参考字符数。

另输出忽略词序的词袋错误率所需计数。相同词按出现次数配对，大小写和标点仍参与匹配。词袋错误率用于区分转录差异和输出顺序差异，分母为参考文本的词数。

使用 HierText 官方测试集生成清单。参考转录按标注文件中的段落和行列表拼接，跳过不可读行。官方说明段落内的行列表可能偏离实际阅读顺序。本报告的 HierText 行对顺序分数衡量输出与标注列表的一致性，整页 CER 也受该列表顺序影响。 [HierText 数据说明](https://github.com/google-research-datasets/hiertext/blob/main/README.md)

```sh
gzip -dc test.jsonl.gz > test.json
moon run --target native benchmarks/hiertext_manifest.mbtx test.json /path/to/test > cases.json
_build/native/release/build/cmd/compare/compare.exe \
  _build/native/release/build/cmd/ocr/ocr.exe \
  /path/to/libonnxruntime.so.1.30.0 /path/to/pp-det.onnx /path/to/pp-rec.onnx \
  /path/to/ocrs /path/to/ocrs-det.onnx /path/to/ocrs-rec.onnx \
  --manifest cases.json 3
```

本次子集取 `ocr/test.tgz` 前 10,000,000 字节。截断尾部是预期的，清单生成器只保留完整 JPEG 和有可读标注的图像。归档前缀的 SHA-256 为 `ddfb8ac62e197ce016de7d98c5bdeed4a5e1d82dad8aed1c81b61c295e9a759b`，官方测试标注压缩包为 `8a8f6cb6dd706b457b822634e9f19b7f51cc9813729d57401a3bb6ea45abd438`。

| 32 图，每侧每图 3 次 | MoonGlyph OCR，v4 Mobile 检测 + v6 Tiny 识别 | Ocrs |
| --- | ---: | ---: |
| 逐图冷启动 p50 之和 | 13.623 s | 35.671 s |
| 最高峰值 RSS | 232820 KiB | 206608 KiB |
| 字符编辑数 / 参考字符数 | 13619 / 18587 | 14234 / 18587 |

MoonGlyph OCR 在 32 张图上的冷启动 p50 均较低。按官方标注顺序拼接的 CER 分别为 73.3% 和 76.6%。这项比较同时计入转录和顺序差异。

### PP-OCRv6 Tiny 检测与识别

使用同一清单和单线程设置，运行对照时设置 `MOONBIT_OCR_DETECTOR_CENTERED=1 MOONBIT_OCR_DETECTOR_LIMIT=768`。

| 32 图，每侧每图 3 次 | MoonGlyph OCR | Ocrs |
| --- | ---: | ---: |
| 逐图冷启动 p50 之和 | 8.124 s | 34.746 s |
| 最高峰值 RSS | 150056 KiB | 202988 KiB |
| 字符编辑数 / 参考字符数 | 14129 / 18587 | 14234 / 18587 |
| 词袋编辑数 / 参考词数 | 2071 / 3141 | 2325 / 3141 |

MoonGlyph OCR 的逐图 p50、p95 和峰值 RSS 在 32 张图上均较低。聚合冷启动时间为 Ocrs 的 23.4%，最高峰值 RSS 低 26.1%。CER 为 76.0% 和 76.6%，词袋错误率为 65.9% 和 74.0%。该评测只覆盖归档前缀子集，准确率与阅读顺序仍有改进空间。

同配置的两张样图各运行 5 次。三栏截图 p50 为 239 ms 和 1033 ms，字符编辑数为 1 和 7。倾斜书封 p50 为 264 ms 和 615 ms，字符编辑数为 11 和 29。截图峰值 RSS 为 93652 KiB 和 174404 KiB，书封为 154192 KiB 和 175524 KiB。

## 常驻引擎对照

两个驱动各加载一次模型，预跑首图一次，每张图读取压缩字节后再开始计时。计时包含解码、检测、识别和拼接纯文本。GNU time 单独记录整批进程峰值 RSS。驱动按原始清单顺序输出 NDJSON，汇总器校验图像顺序和每图试验次数。

以下结果来自 32 图子集。三个配置分别运行，均绑在逻辑核 1，每图三次。MoonGlyph OCR 使用 PP-OCRv6 Tiny 和 768 的检测长边上限。

| 指标 | MoonGlyph OCR 整图 | MoonGlyph OCR 640 像素分块 | Ocrs |
| --- | ---: | ---: | ---: |
| 逐图 p50 之和 | 5.281 s | 14.708 s | 33.429 s |
| 整批峰值 RSS | 255100 KiB | 261812 KiB | 260932 KiB |
| 字符编辑数 / 参考字符数 | 14129 / 18587 | 13754 / 18587 | 14234 / 18587 |
| 词袋编辑数 / 参考词数 | 2071 / 3141 | 1967 / 3141 | 2325 / 3141 |

整图模式的 p50 和 p95 在 32 张图上均低于 Ocrs。分块模式的 p50 在 31 张图上低于 Ocrs。使用 `MOONBIT_OCR_TILE_SIZE=640` 可复现分块结果。整批峰值包含模型加载与进程内缓存，与单图冷启动峰值直接对照时需考虑运行周期。

完整 HierText 测试归档包含 1,634 张图。归档 `ocr/test.tgz` 的 SHA-256 为 `3ad9bbaad4e03df33898700febac701fe7aa6bcc88fc14634dfb6e9b007a97df`。完整常驻对照沿用整图配置，每图一次，两边分别绑定逻辑核 3。

| 1,634 图常驻对照 | MoonGlyph OCR 整图 | MoonGlyph OCR 640 分块 | Ocrs |
| --- | ---: | ---: | ---: |
| 逐图耗时之和 | 285.761 s | 861.543 s | 1710.104 s |
| 整批峰值 RSS | 468184 KiB | 613148 KiB | 644580 KiB |
| 字符编辑数 / 940355 字符 | 666128（70.84%） | 633078（67.32%） | 649339（69.05%） |
| 词袋编辑数 / 158369 词 | 101889（64.34%） | 93833（59.25%） | 100122（63.22%） |

整图模式在 1,634 张图上均较快。分块模式在 1,463 张图上较快，合计耗时约为 Ocrs 的一半，峰值 RSS 低 4.9%。分块使用 `MOONBIT_OCR_TILE_SIZE=640`。三列各图均运行一次，数据用于全量覆盖和总耗时比较。

同样绑定逻辑核 3，启用 `MOONBIT_OCR_TILE_LAYOUT=anchored` 的分块复测累计耗时 877.306 秒，峰值 RSS 为 615076 KiB。字符错误率为 67.45%（634303 / 940355），词袋错误率为 59.25%（93833 / 158369）。普通分块的字符错误率低 0.13 个百分点，因此保留整图辅助排序为可选配置。

### CPU 内存池对照

紧凑构建对 MoonCakes 的 `moon-ort 0.1.1` 调用 `DisableCpuMemArena`。用 `tools/build_compact.mbtx` 在新目录构建后，可用其中的 `cmd/warm/warm.exe` 复跑。下表两种模式均使用 PP-OCRv6 Tiny 整图配置，每图一次。

| 范围 | 常规峰值 RSS | 关闭 CPU 内存池峰值 RSS | 转录差异 |
| --- | ---: | ---: | ---: |
| 完整清单前 128 图 | 245472 KiB | 202316 KiB | 0 / 128 |
| 全部 1,634 图 | 468184 KiB | 404316 KiB | 0 / 1634 |

128 图实验两边均绑定逻辑核 1，逐图耗时之和分别为 21.896 秒和 21.607 秒。全量实验常规配置绑定逻辑核 3，紧凑配置绑定逻辑核 1，报告峰值内存及逐图转录一致性。

在紧凑构建上为单个进程同时设置 `MIMALLOC_PURGE_DELAY=0 MALLOC_TRIM_THRESHOLD_=65536 MALLOC_MMAP_THRESHOLD_=65536`，全量峰值 RSS 进一步降至 348680 KiB。与同样绑定逻辑核 1 的紧凑构建相比，1,634 张图的转录完全一致，逐图耗时之和由 301.990 秒增至 401.451 秒。此配置保留为可选实验参数。

### Linux x86-64 分发体积

计入 release 可执行文件、两份 ONNX 权重及 MoonGlyph OCR 所需的 ONNX Runtime 1.30.0 CPU 共享库。两侧均省略系统共享库。压缩大小由同一台机器使用 `gzip -n -6 -c` 对各输入文件计算。

| 体积 | MoonGlyph OCR | Ocrs |
| --- | ---: | ---: |
| 原始 | 34.61 MiB | 22.70 MiB |
| gzip | 16.41 MiB | 14.57 MiB |

使用 ONNX Runtime 1.30.0 的转换工具和 ONNX 1.23.2 得到了一组 FP16 候选权重。调用 `python -m onnxruntime.transformers.optimizer --float16 --opt_level 0` 时分别指定检测模型和识别模型的输入及输出文件。候选的 Linux 原始体积为 31.34 MiB，gzip 为 13.71 MiB。

在同一逻辑核上对 1,634 张图运行 640 像素分块，每张图一次。FP16 相比 FP32 只多 8 次字符编辑，少 15 次词袋编辑，逐图推理耗时之和多 61.476 秒，峰值 RSS 高 34416 KiB。保留 FP32 作为常用配置。

| 1,634 图常驻对照 | MoonGlyph OCR FP16 | MoonGlyph OCR FP32 | Ocrs |
| --- | ---: | ---: | ---: |
| 逐图耗时之和 | 923.019 s | 861.543 s | 1710.104 s |
| 峰值 RSS | 647564 KiB | 613148 KiB | 644580 KiB |
| 字符编辑数 / 标注字符数 | 633086 / 940355 | 633078 / 940355 | 649339 / 940355 |
| 词袋编辑数 / 标注词数 | 93818 / 158369 | 93833 / 158369 | 100122 / 158369 |

### Linux 精简推理库

用 ONNX Runtime 1.30.0 转换两份 FP32 ONNX 权重，生成固定优化的 ORT 模型和算子配置。用 ONNX Runtime 1.32.0 按该配置构建 CPU 共享库。这个构建只需 C/C++ 系统共享库，支持此处生成的 ORT 权重。精简库编译时未启用遥测。

| Linux x86-64 分发体积 | MoonGlyph OCR 精简 FP32 | MoonGlyph OCR 常规 FP32 | Ocrs |
| --- | ---: | ---: | ---: |
| 原始 | 10.66 MiB | 34.61 MiB | 22.70 MiB |
| gzip | 7.42 MiB | 16.41 MiB | 14.57 MiB |

精简体积计入紧凑 CLI、`libonnxruntime.so.1.32.0` 和两份 ORT 权重。四个文件使用与上表相同的 gzip 参数。编译环境为 GCC 13.3、CMake 4.4.5 和 Ninja 1.13.2。源码归档 `microsoft-onnxruntime-v1.32.0_GH0.tar.gz` 的 SHA-256 为 `8bb6dde72d89509b8c014a440bf113505d86af99e8f143da3de1a3feb8132561`。 [ONNX Runtime 裁剪构建文档](https://onnxruntime.ai/docs/build/custom.html) · [FreeBSD 源码校验表](https://raw.githubusercontent.com/freebsd/freebsd-ports/main/misc/onnxruntime/distinfo)

```sh
mkdir -p .assets/ort-input
cp .assets/models/PP-OCRv6_det_tiny.onnx .assets/models/PP-OCRv6_rec_tiny.onnx .assets/ort-input/
python -m onnxruntime.tools.convert_onnx_models_to_ort \
  --output_dir .assets/ort-ppocr-fp32 --optimization_style Fixed \
  --enable_type_reduction --target_platform amd64 .assets/ort-input

bash /path/to/onnxruntime-1.32.0/build.sh \
  --build_dir "$PWD/.assets/ort-reduced-build" --config Release --cmake_generator Ninja \
  --build_shared_lib --minimal_build --disable_ml_ops --disable_exceptions --disable_rtti \
  --include_ops_by_config "$PWD/.assets/ort-ppocr-fp32/required_operators_and_types.config" \
  --enable_reduced_operator_type_support --skip_tests --skip_submodule_sync \
  --compile_no_warning_as_error --parallel 8

moon run --target native tools/build_compact.mbtx .assets/compact
```

运行紧凑 CLI 时，`--model` 后依次传入 `.assets/ort-reduced-build/Release/libonnxruntime.so.1.32.0` 和 `.assets/ort-ppocr-fp32` 中两份 `.ort` 权重。PNG 冒烟测试和 32 图的 640 像素辅助分块测试中，识别文本、区域位置和置信度均与常规分发完全一致。

用相同的构建产物和许可证目录生成 Linux 归档。脚本固定归档顺序、时间戳和所有者，并输出 SHA-256。

```sh
sh tools/package_native.sh \
  .assets/compact/_build/native/release/build/V1GreenSummer/moonglyph-ocr/cmd/ocr/ocr.exe \
  .assets/ort-reduced-build/Release/libonnxruntime.so.1.32.0 \
  .assets/ort-ppocr-fp32/PP-OCRv6_det_tiny.ort \
  .assets/ort-ppocr-fp32/PP-OCRv6_rec_tiny.ort \
  /path/to/licenses .assets/moonglyph-ocr-linux-x86_64.tar.gz
```

1,634 图的完整耗时对照绑定逻辑核 3，每图一次，启用 640 像素辅助分块。精简版与常规辅助分块版的 1,634 份转录完全一致。

| 1,634 图常驻对照 | MoonGlyph OCR 精简 FP32 | MoonGlyph OCR 常规辅助分块 | Ocrs |
| --- | ---: | ---: | ---: |
| 逐图耗时之和 | 839.440 s | 877.306 s | 1710.104 s |
| 峰值 RSS | 540028 KiB | 615076 KiB | 644580 KiB |
| 字符错误率 | 67.45% | 67.45% | 69.05% |
| 词袋错误率 | 59.25% | 59.25% | 63.22% |

浏览器张量优化复用了原生可直接填充的缓冲区代码。使用同一核、模型、配置和 1,634 图复测后，原生精简版逐图转录完全一致，累计耗时为 798.228 秒，峰值 RSS 为 564,112 KiB。

加入可选字符集约束后，使用默认解码复跑这 1,634 张图。转录再次逐图一致，累计耗时为 874.713 秒，峰值 RSS 为 532,588 KiB。两轮使用同一逻辑核，逐图各计时一次。

### 双线性采样优化

检测和识别输入复用各列的采样坐标。水平区域按行复用纵向坐标，半透明像素的 alpha 在三个颜色通道间复用。V8 上对同一张 1,440 × 1,170 的 RGBA 图片构建检测输入，预热后交替各运行 25 次，中位用时由 57.07 ms 降至 23.34 ms。用旧版与新版 JavaScript 生成器逐字节对照了透明像素、不同缩放尺寸、文本倾斜以及方向模型输入。

独立 128 图清单前 12 张的原生 CLI 按图交替运行。在相同的精简 FP32 模型和 640 分块配置下，`detector input` 的累计值由 914 ms 降至 417 ms。这个计时点也覆盖前一分块检测的后处理。

为控制两次整批运行的系统负载波动，128 图原生复测按清单顺序每 8 张分一组，在同一逻辑核 3 上交替版本运行顺序。每次启动一个常驻引擎并预跑首图，随后每图计时一次。两版累计用时为 80.291 和 74.822 秒，优化后在 112 张图上更快。文本、区域顺序、坐标和置信度逐图一致。单独的整批常驻对照中，优化版和 Ocrs 分别用时 73.045 与 135.961 秒，在 70,567 个参考字符上分别有 48,004 和 50,010 次编辑。

同一清单的前 32 张在单线程 Chromium 上交替运行三个实现。两版 MoonGlyph OCR 共用精简 FP32 运行时、权重、Web 适配器和 640 分块配置，区别只有生成的 MoonBit 模块。每个实现预热一次，每图各计时一次，输入共用同一份画布像素。

| Chromium 32 图 | 优化前 | 优化后 | Ocrs |
| --- | ---: | ---: | ---: |
| 累计用时 | 50.170 s | 41.597 s | 68.998 s |
| 字符编辑数 / 15,111 | 9,369 | 9,369 | 10,325 |

两版 MoonGlyph OCR 的区域顺序、文本、坐标和置信度逐图一致。

全量 1,634 图用新原生构建复跑，设置整图辅助分块和识别后分节。逐图文本、区域顺序、坐标和置信度均与原先的全量分节日志一致。四分片复跑用于核对输出。

加入标准输入和 PNG 标注支持后的 CLI，在相同口径下为 11.08 MiB，gzip 为 7.59 MiB。使用新 CLI 和相同的精简库，在逻辑核 3 进行两图冷启动复测。两侧各预跑一次，然后每图交替运行 10 次。PNG 的参考文本为 Ocrs 仓库随图提供的 `why-rust.expected.txt`，JPEG 使用本项目的人工转录。

| 输入 | 实现 | p50 | p95 | 峰值 RSS | 字符编辑数 |
| --- | --- | ---: | ---: | ---: | ---: |
| 三栏 PNG 截图 | MoonGlyph OCR | 201 ms | 204 ms | 65684 KiB | 6 / 641 |
| 三栏 PNG 截图 | Ocrs | 1018 ms | 1028 ms | 175020 KiB | 0 / 641 |
| 倾斜 JPEG 书封 | MoonGlyph OCR | 210 ms | 215 ms | 141548 KiB | 11 / 138 |
| 倾斜 JPEG 书封 | Ocrs | 578 ms | 585 ms | 175920 KiB | 29 / 138 |

在与冷启动对照相同版本的 Ocrs 工作目录中编译 [基线驱动](ocrs_warm.rs)。

```sh
mkdir -p /path/to/ocrs/ocrs-cli/examples
cp benchmarks/ocrs_warm.rs /path/to/ocrs/ocrs-cli/examples/ocrs_warm.rs
cargo build --manifest-path /path/to/ocrs/Cargo.toml --locked --release \
  -p ocrs-cli --example ocrs_warm
moon build --release --target native
```

在支持 `taskset` 的 Linux 上，给两个驱动分配同一个可用逻辑核，分开运行。

```sh
/usr/bin/time -f '%M' -o moon.rss \
  env MOONBIT_OCR_DETECTOR_CENTERED=1 MOONBIT_OCR_DETECTOR_LIMIT=768 taskset -c 1 \
  _build/native/release/build/cmd/warm/warm.exe \
  /path/to/libonnxruntime.so.1.30.0 /path/to/pp-det.onnx /path/to/pp-rec.onnx cases.json 3 \
  > moon.ndjson
/usr/bin/time -f '%M' -o ocrs.rss \
  env RTEN_NUM_THREADS=1 RAYON_NUM_THREADS=1 taskset -c 1 \
  /path/to/ocrs/target/release/examples/ocrs_warm \
  /path/to/ocrs-det.onnx /path/to/ocrs-rec.onnx cases.json 3 > ocrs.ndjson
_build/native/release/build/cmd/compare/compare.exe --resident \
  cases.json moon.ndjson moon.rss ocrs.ndjson ocrs.rss
```

### 分块窗口的边缘余量

边缘分块的核心区可以使用窗口外侧的余量。相邻窗口保留重叠区，每个像素仍只归一个核心区。在 1,600 × 1,200 的六行合成图上，包含整图在内的检测次数从 13 降到 10，两个版本均识别出边缘和接缝附近的全部六行。对 1,634 张 HierText 图按 640 像素分块计算，额外检测窗口从 15,283 个减至 10,083 个，分块检测输入张量的总像素量降低 13.0%。

128 图原生测试按每 8 图一组、每组交替运行版本。32 图 Chromium 测试使用完全相同的画布输入，轮换三个实现的执行顺序。两版 MoonGlyph OCR 均使用 640 分块、整图辅助排序和识别后分节。

| 对照 | 优化前累计耗时 | 优化后累计耗时 | Ocrs 累计耗时 | 字符编辑数（优化前 / 优化后 / Ocrs） |
| --- | ---: | ---: | ---: | ---: |
| 原生 128 图 | 62.840 s | 61.876 s | 135.961 s | 47,935 / 47,753 / 50,010 |
| Chromium 32 图 | 39.530 s | 36.409 s | 67.688 s | 9,757 / 9,760 / 10,325 |

原生表的 Ocrs 数据取自同核、同清单的独立常驻运行。浏览器可在原有 `web_compare.mjs` 命令设置 `MOONBIT_OCR_WEB_TILE_SIZE=640 MOONBIT_OCR_WEB_ANCHOR_LAYOUT=1 MOONBIT_OCR_WEB_SECTION_LAYOUT=1`，并通过 `MOONBIT_OCR_WEB_PREVIOUS_BUNDLE` 指定包含旧 `vision.mjs`、`ocr.mjs` 和 `onnx-metadata.mjs` 的目录。该版本和当前版本共用模型和运行时，旧版本日志为 `previous.ndjson`。

全量定位使用 1,634 张图的原生四分片输出，按原清单合并。边缘区域定义为外接矩形中心距任一图像边界至多 80 像素，共有 12,654 条参考行。复用同一个一对一匹配程序统计边缘和全图。

| 原生全量质量 | 优化前 | 优化后 | Ocrs |
| --- | ---: | ---: | ---: |
| 字符错误率 | 67.08% | 67.09% | 69.05% |
| 全图行召回率 | 36.05% | 36.33% | 34.93% |
| 边缘行召回率 | 33.21% | 33.44% | 33.81% |
| 边缘行精确率 | 43.61% | 43.76% | 36.67% |
| 各自匹配行对的顺序一致率 | 64.16% | 63.74% | 65.16% |

全图多匹配 212 行，边缘多匹配 29 行。全量转录多 139 次字符编辑，字符总数为 940,355。新版与 Ocrs 在同一组 132,935 个共同匹配行对上的顺序一致率分别为 70.09% 和 65.48%。

```sh
python benchmarks/hiertext_edges.py layout-cases.json edge-results \
  previous.ndjson moon.ndjson ocrs.ndjson
_build/native/release/build/cmd/compare/compare.exe --layout-resident \
  edge-results/edges.json edge-results/moon.ndjson edge-results/ocrs.ndjson
```

## 文字行位置与顺序

`hiertext_manifest.mbtx` 生成的清单包含可读行的原始多边形。对照程序把两侧输出的文本区域和标注转换成轴对齐外接矩形，以 IoU ≥ 0.5 做最大数量的一对一匹配。精确率为匹配数除以预测区域数，召回率为匹配数除以标注行数。阅读顺序按匹配行对的相对次序计算，未匹配行由召回率反映。

| 32 图，共 1,224 条标注行 | MoonGlyph OCR 整图 | MoonGlyph OCR 640 像素分块 | Ocrs |
| --- | ---: | ---: | ---: |
| 匹配数 / 预测区域数 | 363 / 816 | 484 / 1086 | 451 / 1251 |
| 精确率 | 44.5% | 44.6% | 36.1% |
| 召回率 | 29.7% | 39.5% | 36.8% |
| 匹配行对的顺序一致率 | 77.2% | 63.9% | 69.0% |

各配置的顺序一致率来自各自匹配成功的行对。更多检出的行会改变参加计算的行对集合。

在相同的 32 图上，640 像素分块启用 `MOONBIT_OCR_TILE_LAYOUT=anchored` 后，输出区域数和一对一匹配数仍分别为 1086 和 484。顺序正确的匹配行对从 4158 / 6505（63.9%）增至 4693 / 6505（72.1%）。Ocrs 为 3072 / 4449（69.0%）。

对两侧都匹配到的标注行，`shared_order` 用同一组行对计算顺序一致率。32 图共有 1503 组这样的行对。普通分块正确 1006 组（66.9%），整图辅助分块正确 1013 组（67.4%），Ocrs 正确 1062 组（70.7%）。

将剩余 1,602 张图按路径排序，用 Python `random.Random(20261129).sample(pool, 128)` 选取独立样本。128 图共有 5,715 条标注行。整图辅助分块的精确率为 49.5%，召回率为 36.6%。Ocrs 的精确率为 36.2%，召回率为 33.0%。在共同匹配的 10,333 个行对上，普通分块、整图辅助分块和 Ocrs 分别正确 7,165、7,177 和 6,611 个，顺序一致率分别为 69.3%、69.5% 和 64.0%。

```sh
env MOONBIT_OCR_DETECTOR_CENTERED=1 MOONBIT_OCR_DETECTOR_LIMIT=768 \
  MOONBIT_OCR_TILE_SIZE=640 MOONBIT_OCR_TILE_LAYOUT=anchored \
  _build/native/release/build/cmd/compare/compare.exe --layout \
  _build/native/release/build/cmd/ocr/ocr.exe \
  /path/to/libonnxruntime.so.1.30.0 /path/to/pp-det.onnx /path/to/pp-rec.onnx \
  /path/to/ocrs /path/to/ocrs-det.onnx /path/to/ocrs-rec.onnx layout-cases.json
```

全量布局测量可复用两个常驻驱动。运行时设置 `OCR_BENCH_LAYOUT=1`，并把含有标注多边形的同一份 `layout-cases.json` 传给两侧。两侧均在首轮识别计时结束后生成区域数据。已有常驻转录日志仍可用于 `--resident`。

```sh
_build/native/release/build/cmd/compare/compare.exe --layout-resident \
  layout-cases.json moon.ndjson ocrs.ndjson
```

对完整 1,634 图运行常驻布局对照。两侧各自用四个单线程进程分片，按原清单顺序合并，转录均与各自的单进程全量日志完全一致。分片运行只取定位和顺序数据，耗时以单进程对照为准。

| 1,634 图，共 73,737 条标注行 | MoonGlyph OCR 辅助分块 | Ocrs |
| --- | ---: | ---: |
| 匹配数 / 预测区域数 | 26,580 / 56,693 | 25,758 / 66,377 |
| 行精确率 | 46.88% | 38.81% |
| 行召回率 | 36.05% | 34.93% |
| 各自匹配行对的顺序一致率 | 63.49% | 65.16% |
| 共同匹配行对的顺序一致率 | 69.61% | 65.56% |

共同匹配集含 132,534 个行对，MoonGlyph OCR 正确 92,258 个，Ocrs 正确 86,887 个。

### 识别后分节

在固定的 1,634 图区域日志上重排输出，区域、区域内文本和置信度均保持一致。先用可读区域间的横向空白分节，再在每节内分栏和分行。启用数字行判断后，如果同节内多行标签与右侧数字对齐，就按行读取。以下是离线重排的质量结果。

| 1,634 图 | 整图辅助分块 | 仅几何分节 | 分节与数字行 | Ocrs |
| --- | ---: | ---: | ---: | ---: |
| 字符编辑数 / 940,355 | 634,303（67.45%） | 631,480（67.15%） | 630,788（67.08%） | 649,339（69.05%） |
| 各自匹配行对的顺序一致率 | 63.49% | 64.10% | 64.16% | 65.16% |
| 共同匹配行对的顺序一致率 | 69.61% | 69.91% | 70.09% | 65.56% |

```sh
_build/native/release/build/cmd/compare/compare.exe \
  --reorder-layout moon.ndjson --values > sections.ndjson
_build/native/release/build/cmd/compare/compare.exe \
  --layout-resident layout-cases.json sections.ndjson ocrs.ndjson
```

离线重排日志的耗时字段为零。将 `--values` 改为 `--sections` 可复现仅几何分节。真实推理设置 `MOONBIT_OCR_TILE_LAYOUT=anchored MOONBIT_OCR_SECTION_LAYOUT=1` 可启用分节与数字行判断。早期归档的区域日志记录的是识别采样框，两种分节实现的全量真实推理均与各自的离线重排一致。包含四组菜名和价格的合成菜单在原生 CLI、Chromium、Firefox 和 WebKit 上均按预期输出八行。双节、每节两栏的合成文档在原生 CLI 和 Chromium 上通过了逐行文本和顺序检查。

### 文字框定位

检测器从同一个连通区域生成文字框和识别采样框。对外输出的文字框使用较小的外扩量。这轮定位对照中的识别和阅读顺序仍使用原来的采样框。JSON、标注 PNG 和浏览器输出均使用新的文字框，有旋转校正时将其映射回校正前图像坐标。

在固定的 128 图原生复测中，两版逐图转录、区域顺序和置信度一致。5,715 条参考行中，匹配数从 2,106 提升到 2,716，Ocrs 匹配 1,888 条。同核交替运行的累计耗时为 64.924 和 64.197 秒。单线程 Chromium 对照使用同一清单前 32 图，逐图转录一致，优化前后分别用时 38.497 和 38.153 秒，Ocrs 用时 83.865 秒。配对测试用于检查额外计算的开销。

同样对 1,634 张原图复跑 640 分块、整图辅助排序和识别后分节。每张图的转录、区域次序和识别分数与前一版本一致。按原有 IoU ≥ 0.5 的一对一规则，用新旧框匹配相同标注。边缘定义沿用距图像边界 80 像素的口径。

| 1,634 图 | 优化前 | 优化后 | Ocrs |
| --- | ---: | ---: | ---: |
| 全图行召回率 | 36.33% | 49.51% | 34.93% |
| 全图行精确率 | 47.16% | 64.25% | 38.81% |
| 边缘行召回率 | 33.44% | 49.40% | 33.81% |
| 边缘行精确率 | 43.76% | 64.44% | 36.67% |
| 各自匹配行对的顺序一致率 | 63.74% | 63.92% | 65.16% |

MoonGlyph OCR 的预测仍为 56,815 个区域，其中有 53,058 个框收紧。全图匹配数从 26,792 增至 36,504，边缘从 4,231 增至 6,251。新增匹配来自框与标注重合度提高。新版与 Ocrs 在共同匹配的 216,168 个全图行对上的顺序一致率分别为 70.44% 和 65.95%。

### 按文字框分节与金额行排序

识别后分节改用对外输出的文字框，减少采样留白对栏间空白的遮挡。普通文本按现有分栏规则排序。识别到至少三组对齐的标签与数字，且双方至少各有一半参与匹配时，则按行读取。金额行的匹配允许宽松的纵向重合，适应行内的印刷偏移。用原本的 56,815 个文字框重排，1,104 张图的阅读序列发生变化，区域集合、文本和置信度保持一致。

| HierText 全量 1,634 图 | 原采样框排序 | 新文字框排序 | Ocrs |
| --- | ---: | ---: | ---: |
| 字符编辑数 / 940,355 | 630,927（67.09%） | 627,521（66.73%） | 649,339（69.05%） |
| 各自匹配行对的顺序一致率 | 63.92% | 65.01% | 65.16% |
| 共同匹配行对的顺序一致率 | 70.44% | 71.16% | 65.95% |

固定的 128 图子集上，字符编辑数从 47,753 降至 47,284，Ocrs 为 50,010。MoonGlyph OCR 共同匹配行对的顺序一致率从 69.98% 升至 70.88%，各自匹配行对的顺序一致率从 60.76% 降至 60.54%。

在同一套 100 张正向 CORD v2 完整票据上，原采样框排序有 3,588 次字符编辑。只换文字框有 4,579 次，加入允许错位的金额行判断后降至 3,348 次（24.58%）。Ocrs 为 10,874 次（79.83%）。三份 MoonGlyph OCR 输出的词袋编辑数均为 673，差异出在阅读顺序。使用 `MOONBIT_OCR_SECTION_LAYOUT=1` 可复现模式，固定输入的重新排序可用 `compare --reorder-layout moon.ndjson --values` 复核。

同轮 Chromium 在 32 张图上交替执行三套程序。原版、新版和 Ocrs 分别累计用时 36.916、37.042 和 78.858 秒，字符编辑数分别为 9,760、9,242 和 10,325。Chromium、Firefox 和 WebKit 也通过了含错位金额、多栏和旋转菜单的实际模型测试。

精简 FP32 构建的 1,634 图四分片真实推理与重排结果逐图一致。按原始标注中的段落拆分双方共同匹配的行对，段落间有 189,065 对，MoonGlyph OCR 与 Ocrs 分别正确排序 73.93% 和 67.89%。同段落有 27,103 对，分别正确 51.87% 和 52.38%。

同一组段落内行对中，标注中后出现的框位于前一个框下方、且两者纵向重合不足较短框高度一半的共有 13,861 对。两侧在该组的顺序一致率为 96.80% 和 95.61%。有 12,663 对满足同样的重合条件且后一个框在上，原始顺序一致率仍以全部 27,103 对计算。

### 倾斜行排序

分节模式从已识别的长文字中估计共同的基线斜率。至少三条文字的斜率相近且达到样本的三分之二时，按校正后的纵坐标判断分节、分栏和金额的行归属。输入图像、识别模型输入及输出区域坐标沿用原流程。

用三种标签与金额间距、五种角度生成 15 张合成票据。角度包括正向和正负 7°、10°。旧版完整复现 3 张正向图的行序，新版完整复现全部 15 张。原生常驻对照中，旧版、新版和 Ocrs 分别累计用时 1.481、1.444 和 6.580 秒，字符编辑数分别为 256、0 和 537。Chromium、Firefox 和 WebKit 的新版也通过了全部 15 张的逐行检查。

100 张正向 CORD v2 完整票据的字符编辑数由 3,348 降至 3,200，Ocrs 为 10,874，参考字符共 13,622 个。同轮 Chromium 在 32 张 HierText 图上对比两版和 Ocrs，累计用时分别为 37.416、37.330 和 70.001 秒，字符编辑数为 9,242、9,243 和 10,325。

```sh
python benchmarks/skewed_rows.py /path/to/DejaVuSans.ttf .assets/skewed-rows
```

使用生成的 `cases.json` 运行两个常驻驱动，MoonGlyph OCR 设置 `MOONBIT_OCR_DETECTOR_CENTERED=1 MOONBIT_OCR_DETECTOR_LIMIT=768 MOONBIT_OCR_SECTION_LAYOUT=1`。

在全量 1,634 图真实推理中，122 张的阅读序列改变，所有区域的文字、坐标和置信度经逐图核对一致。字符编辑数从 627,521 降到 627,336（66.71%），Ocrs 为 649,339（69.05%）。各自匹配行对上，MoonGlyph OCR 从 65.01% 提升到 65.05%，Ocrs 为 65.16%。共同匹配的 216,168 个行对中，MoonGlyph OCR 正确 153,822 对，较上一版少 2 对，Ocrs 为 142,553 对。其中 27,103 个段落内行对的顺序一致率分别为 51.89% 和 52.38%。采样框的基线由真实推理提供，普通区域日志的离线重排只复核未使用基线的排序。

### 词框定位

在固定的 128 张 HierText 图上，两侧在同一逻辑核依次运行，各预热首图一次，每图计时一次。计时包含解码、推理、组装词框和行转录。MoonGlyph OCR 使用精简 FP32、640 分块、整图辅助排序和识别后分节。词框与标注词使用轴对齐外接矩形，在 IoU ≥ 0.5 时做一对一几何匹配。

| 128 图，11,859 个可读标注词 | MoonGlyph OCR | Ocrs |
| --- | ---: | ---: |
| 累计用时 | 64.556 s | 132.445 s |
| 峰值 RSS | 200,512 KiB | 211,976 KiB |
| 输出词框数 | 8,153 | 11,364 |
| 匹配词框数 | 5,315 | 7,160 |
| 词框精确率 | 65.19% | 63.01% |
| 词框召回率 | 44.82% | 60.38% |

两侧共同匹配的 174,866 个词对中，阅读顺序一致率分别为 77.06% 和 72.08%。启用词框后，MoonGlyph OCR 的逐图行转录、行框、置信度和顺序与前一构建的行模式一致。Chromium、Firefox 和 WebKit 的贪心解码、束搜索和旋转词框均通过与原生版的文本及坐标对照。

编译两个常驻驱动并设置 `OCR_BENCH_WORDS=1 OCR_BENCH_LAYOUT=1`，将同一清单分别传给两侧。以下命令把行日志中的词框交给现有匹配程序。

```sh
python benchmarks/word_layout.py test.json heldout128.json moon.ndjson ocrs.ndjson word-layout
_build/native/release/build/cmd/compare/compare.exe --layout-resident \
  word-layout/cases.json word-layout/moon.ndjson word-layout/ocrs.ndjson
```

#### 按笔画收紧词框

在旧版的 128 图输出中，按 NFKC 与大小写折叠比较词文本。每个标注词与同图同文本的词框比较最大 IoU，有 811 个标注词的最大 IoU 位于 0.25 至 0.5。这是定位误差的诊断，计分沿用上表的一对一几何匹配。

新版从词框内逐行取亮度差，估计文字的纵向笔画范围。只有词框高度相对字宽偏大、且笔画对比度显示约三分之一的高度是上下余量时，才部分裁去这些余量。真实推理逐词核对文本、置信度和水平坐标，变化局限于词框的上、下边界。行输出及词序保持一致。

| 词框指标 | 原版 MoonGlyph OCR | 新版 MoonGlyph OCR | Ocrs |
| --- | ---: | ---: | ---: |
| HierText 128 图匹配数 / 11,859 | 5,315 | 5,655 | 7,160 |
| HierText 精确率 | 65.19% | 69.36% | 63.01% |
| HierText 召回率 | 44.82% | 47.69% | 60.38% |
| CORD v2 100 张票据匹配数 / 2,356 | 1,995 | 1,995 | 2,006 |

对所有候选词普遍裁剪的试验使票据匹配数降到 1,704。加上高度和余量判断后，100 张票据的匹配总数恢复到原版水平。词框收紧在 HierText 上影响 2,043 个输出，在 CORD v2 上影响 377 个。这一轮 HierText 常驻测试累计用时 51.115 秒，独立的同核 Ocrs 对照为 118.499 秒。Chromium、Firefox 和 WebKit 的词框、束搜索、旋转映射均与原生结果吻合。

CORD v2 词框评估使用 `benchmarks/cord_crops.py --pages` 生成的 `upright.json`，并在上述 `word_layout.py` 命令中用测试集 Parquet 替换 `test.json`，同时加入 `--cord-v2`。该路径使用 PyArrow 读取票据标注。

#### 长行识别宽度

将识别输入宽度上限从 480 增至 768，词框坐标回投使用同一上限。HierText 评估沿用上节的清单、分块和几何匹配规则。将两种宽度交替运行，每组 8 图，每组内使用同一个逻辑核。显式设置 `MOONBIT_OCR_RECOGNIZER_LIMIT=480` 时，128 图的文本、行与词的矩形和置信度均与此前构建一致。

| 指标 | 480 | 768 | Ocrs |
| --- | ---: | ---: | ---: |
| HierText 128 图字符编辑数 / 70,567 | 47,207 | 46,599 | 50,010 |
| HierText 字符错误率 | 66.90% | 66.04% | 70.87% |
| HierText 词框匹配数 / 11,859 | 5,655 | 6,041 | 7,160 |
| HierText 词框精确率 | 69.36% | 70.56% | 63.01% |
| HierText 词框召回率 | 47.69% | 50.94% | 60.38% |
| HierText 原生累计耗时 | 63.639 s | 63.898 s | 118.499 s |
| CORD v2 100 图字符编辑数 / 13,622 | 3,200 | 3,164 | 10,874 |
| CORD v2 词框匹配数 / 2,356 | 1,995 | 1,997 | 2,006 |

原生耗时中的 Ocrs 使用同核独立运行数据。CORD v2 使用整图检测和识别后分节。在 CORD v2 额外开启辅助分块后，768 匹配 2,025 个词框，Ocrs 匹配 2,006 个，字符编辑数为 3,332 和 10,874。

Chromium 使用 HierText 同一清单的前 32 图，输入共用画布像素，轮换执行顺序。480、768 和 Ocrs 的累计耗时分别为 35.741、36.157 和 65.552 秒，字符错误率分别为 61.17%、60.40% 和 68.33%。Chromium、Firefox 和 WebKit 均核对了 768、显式 480 和旋转模式下的行与词文本及矩形坐标。

补做原生单核配对测试时，从 128 图清单每隔四张取一张，按每组 8 张交替执行。两侧均启用词框，Ocrs 显式设置 `RTEN_NUM_THREADS=1 RAYON_NUM_THREADS=1`。MoonGlyph OCR 和 Ocrs 的累计耗时分别为 13.832 和 30.560 秒，四组最高峰值 RSS 分别为 179,268 和 197,088 KiB。两侧分别匹配 1,619 和 1,761 个词框。

在 1,634 图的 HierText 全量标注上，使用同一分块与版面配置复跑 768，按原有规则逐图评分。新运行按四个单线程进程分片，表中只报告质量指标。

| HierText 全量指标 | 480 | 768 | Ocrs |
| --- | ---: | ---: | ---: |
| 字符编辑数 / 940,355 | 627,336 | 614,017 | 649,339 |
| 字符错误率 | 66.71% | 65.30% | 69.05% |
| 行框匹配数 / 73,737 | 36,504 | 36,946 | 25,758 |
| 各自匹配行对阅读顺序正确率 | 65.05% | 65.28% | 65.16% |

在 768 和 Ocrs 共同匹配的 224,578 个行对上，阅读顺序正确率分别为 71.56% 和 66.31%。

在同一 128 图上，1024、1280、1600 和 2048 分别匹配了 6,128、6,157、6,161 和 6,161 个词框。对应字符编辑数为 46,134、46,091、46,086 和 46,087。这里采用 768 作为完成全量和跨浏览器对照的默认值，较高的宽度可通过参数选择。宽度从 1280 增至 2048 后，这一组只多匹配 4 个词框。

#### 检测模型对照

使用同一 Tiny 识别器和 768 宽度试验 PP-OCRv6 的不同检测权重。Small 和 Medium 使用权重配置指定的 BGR 均值与标准差，其他分块、版面和词框计分规则沿用上节。Small 的整图与局部检测配置另和 Small 仅扫整图、Tiny 处理局部的配置比较。

| HierText 128 图指标 | Tiny | Small 整图与局部 | Small 整图加 Tiny 局部 | Ocrs |
| --- | ---: | ---: | ---: | ---: |
| 词框匹配数 / 11,859 | 6,041 | 6,439 | 6,255 | 7,160 |
| 字符编辑数 / 70,567 | 46,599 | 46,915 | 47,141 | 50,010 |

在按清单每隔四张取一张的 32 图上，Tiny、Small、Medium 和 Ocrs 分别匹配 1,619、1,675、1,769 和 1,761 个词框。对应字符编辑数为 11,498、11,872、11,806 和 12,663。Medium 约需 62 MB 检测权重，单线程试验的累计识别耗时为 201.006 秒。各模型的试验按分片运行，直接比较延迟需单核配对复测。 [Small 权重与配置](https://huggingface.co/PaddlePaddle/PP-OCRv6_small_det_onnx/tree/28fe5895c24fd108c19eb3e8479f4ab385fbfc62) · [Medium 权重与配置](https://huggingface.co/PaddlePaddle/PP-OCRv6_medium_det_onnx/tree/6132380)

在默认 768 的 128 图输出中，4,478 个标注词没有单个行框能覆盖其面积的 75%。把检测组件的平均分门槛从 0.50 降到 0.42，匹配数由 6,041 降到 6,032。把识别置信度门槛从 0.45 降到 0.35，匹配数增至 6,136，精确率由 70.56% 降至 68.25%，词袋编辑数由 6,751 升至 6,815。允许分块的较长行框替换唯一重叠的短框后，匹配数为 6,117，字符编辑数从 46,599 升至 46,619。发行配置沿用原有门槛与去重规则。

#### 倾斜行采样

调整斜行的包围框长宽比与斜率门槛，允许在检测图的斜率绝对值不超过 0.68 时对较倾斜的长行采样。该步骤在识别前逐行执行，JSON 中的行框和词框依然对应原图。三段单行英文分别旋转 0°、正负 20°、25°、30°、34° 后，27 张图中完全识别正确的数量从 3 提升到 21，正确样例覆盖 0° 至正负 30°。正负 30° 的词文本及坐标在 Native、Chromium、Firefox 和 WebKit 上一致。

在同一 128 张 HierText 图上，保持检测上限 768、640 分块和识别宽度 768，字符编辑数从 46,599 降至 46,020，词框匹配数从 6,041 增至 6,139。CORD v2 保持整图检测，100 张图的字符编辑数及词框匹配数仍为 3,164 和 1,997。

保持同样的 640 分块与版面配置，在全量 1,634 图上，字符编辑数从 614,017 降至 611,009，行框匹配数从 36,946 增至 37,499。Ocrs 的对应结果为 649,339 和 25,758。

#### 高分辨率整图检测

固定斜行采样、Tiny 模型、识别宽度 1280、整图检测和识别后分节，比较检测输入上限。命令行设置 `MOONBIT_OCR_DETECTOR_CENTERED=1`、`MOONBIT_OCR_DETECTOR_LIMIT=1792`、`MOONBIT_OCR_RECOGNIZER_LIMIT=1280`、`MOONBIT_OCR_SECTION_LAYOUT=1`，保持 `MOONBIT_OCR_TILE_SIZE` 未设置。浏览器基准使用 `MOONBIT_OCR_WEB_DETECTOR_LIMIT`、`MOONBIT_OCR_WEB_RECOGNIZER_LIMIT` 和 `MOONBIT_OCR_WEB_SECTION_LAYOUT=1`。

| HierText 128 图 | 1280 | 1536 | 1792 | Ocrs |
| --- | ---: | ---: | ---: | ---: |
| 字符编辑数 / 70,567 | 45,040 | 44,996 | 44,906 | 50,010 |
| 词框匹配数 / 11,859 | 6,787 | 7,019 | 7,169 | 7,160 |
| 输出词框数 | 8,895 | 9,129 | 9,294 | 11,364 |

128 图输入长边均不超过 1,600 像素，1792 和 2048 的输出逐图一致。1792 单线程原生复测按 8 图一组与 Ocrs 交替执行，累计识别耗时分别为 94.408 和 244.752 秒，各组中最高的峰值 RSS 分别为 416,032 和 209,268 KiB。同一清单前 32 图的 Chromium 对照为 54.280 和 134.570 秒，字符编辑数为 8,950 和 10,325。独立进程内存测量的峰值 PSS 分别为 586,231 和 420,984 KiB。原生测量均启用词框，Chromium 对照输出行文本。

#### 词框与词文本同时计分

`compare --layout-resident CASES.json MOON.ndjson OCRS.ndjson --exact-text` 在现有几何结果之外增加 `exact_text`。它为文本完全相同且 IoU ≥ 0.5 的词寻找一对一匹配，并在双方都正确识别并定位的同一组词对上计算顺序。只去掉词文本首尾空白，保留大小写、标点和内部空白。使用上文 `word_layout.py` 生成输入。

将词框的 CTC 时间帧映射整体向左校准半帧。识别转录、输出行框和词置信度在 128 图上逐一核对一致。以下几何匹配数和文本同时匹配数均使用相同的行输出重新评分。

| 数据 | 指标 | 校准前 | 校准后 | Ocrs |
| --- | --- | ---: | ---: | ---: |
| HierText 128 图，1792 整图 | 几何匹配 | 7,169 | 7,304 | 7,160 |
| HierText 128 图，1792 整图 | 文本与几何均匹配 | 5,412 | 5,513 | 4,552 |
| HierText 另外 234 图，1792 整图 | 几何匹配 | 12,931 | 13,204 | 13,386 |
| HierText 另外 234 图，1792 整图 | 文本与几何均匹配 | 10,347 | 10,553 | 8,823 |
| CORD v2 100 图，768 整图 | 几何匹配 | 1,997 | 2,006 | 2,006 |
| CORD v2 100 图，768 整图 | 文本与几何均匹配 | 1,734 | 1,742 | 1,374 |

234 图从全量运行的前 256 个样本中剔除与 128 图清单重复的样本。CORD v2 使用整图 1792 时，校准前后几何匹配从 1,990 降到 1,980。表中的 768 整图更适合这批票据。

高分辨率配置的全量评估为 1,634 张原图。每个常驻驱动按四个单线程进程分片，表中只使用质量指标。全量行框和转录来自同一批识别，校准仅改变词框坐标。

| HierText 全量指标 | MoonGlyph OCR 1792 整图 | Ocrs |
| --- | ---: | ---: |
| 字符错误率 | 63.94% | 69.05% |
| 行框匹配数 / 73,737 | 41,424 | 25,758 |
| 各自匹配行对阅读顺序正确率 | 64.44% | 65.16% |
| 词框匹配数 / 158,417 | 99,387 | 97,763 |
| 词框精确率 | 77.62% | 65.09% |
| 词框召回率 | 62.74% | 61.71% |
| 文本与几何均匹配的词数 | 79,833 | 65,863 |

在共同匹配的 260,534 个行对中，MoonGlyph OCR 和 Ocrs 分别正确排序 183,989 和 171,849 对。128 图原生配对测试按不同图片的单次用时排序，p95 分别为 1.384 和 5.958 秒，MoonGlyph OCR 在 117 图上用时较短。

用最终 Native 构建复测每隔四张抽取的 32 图，按 8 图一组在同一逻辑核上交替执行。校准后 MoonGlyph OCR 与 Ocrs 分别累计用时 17.903 和 37.388 秒，峰值 RSS 为 402,188 和 199,232 KiB。两侧均启用词框，结果与各自的全量日志逐图一致。

原生 32 图的内存试验中，设置 `MIMALLOC_PURGE_DELAY=0 MALLOC_TRIM_THRESHOLD_=65536 MALLOC_MMAP_THRESHOLD_=65536` 后，1792 整图的峰值 RSS 从 404,264 KiB 降到 311,764 KiB，累计用时从 16.169 秒增至 21.475 秒，输出逐图一致。

#### 低内存条带检测

逐条检测，再拼接检测概率图并提取连通区域。原生设置 `MOONBIT_OCR_STRIP_HEIGHT=320 MOONBIT_OCR_DETECTOR_LIMIT=1792 MOONBIT_OCR_RECOGNIZER_LIMIT=1280 MOONBIT_OCR_SECTION_LAYOUT=1`，Tiny 检测器继续使用 `MOONBIT_OCR_DETECTOR_CENTERED=1`。浏览器基准配置对应的 `MOONBIT_OCR_WEB_STRIP_HEIGHT`、`MOONBIT_OCR_WEB_DETECTOR_LIMIT`、`MOONBIT_OCR_WEB_RECOGNIZER_LIMIT` 和 `MOONBIT_OCR_WEB_SECTION_LAYOUT`。

在早期原型中，对各条带分别提取连通区域。128 图上，512 和 640 像素高的条带分别匹配 6,966 和 7,002 个词框，峰值 RSS 为 278,264 和 319,556 KiB。改为拼接概率图后，448 像素条带在 128 图上匹配 7,280 个词框，其中 5,526 个的词文本也正确，峰值 RSS 为 250,728 KiB。另一组 234 图上，448 条带匹配 13,297 个词框，其中 10,689 个的词文本也正确，三个分片最高峰值 RSS 为 246,472 KiB。同组 Ocrs 的两项匹配数分别为 13,386 和 8,823。

在 128 图上，320 和 384 像素条带分别匹配 7,358 和 7,378 个词框，其中词文本也正确的分别为 5,576 和 5,586 个。两次独立运行的峰值 RSS 分别为 194,084 和 208,180 KiB。

在另一组 234 图上，320 条带匹配 13,316 个词框，其中 10,702 个的词文本也正确，三个分片最高峰值 RSS 为 209,120 KiB。在每隔四张抽取的 32 图上，三组均启用词框，固定同一逻辑核并按每组 8 图轮换执行。

| 32 图原生配对指标 | 1792 整图 | 320 条带原型 | Ocrs |
| --- | ---: | ---: | ---: |
| 累计耗时 | 16.696 s | 15.596 s | 36.899 s |
| 峰值 RSS | 403,580 KiB | 168,656 KiB | 183,724 KiB |
| 字符编辑数 / 18,402 | 11,250 | 11,374 | 12,663 |
| 词框匹配数 / 3,069 | 1,934 | 1,952 | 1,761 |
| 文本与几何均匹配的词数 | 1,384 | 1,416 | 1,061 |

用正式条带构建复测 128 图，按 8 图一组在同一逻辑核交替运行。MoonGlyph OCR 和 Ocrs 累计用时分别为 53.521 和 126.738 秒，峰值 RSS 为 189,300 和 198,196 KiB。按图排序的单次用时 p95 为 682 和 2,096 毫秒。两侧匹配词框分别为 7,358 和 7,160 个。

原生正式构建在全量 1,634 图上逐图复现 320 条带原型的文本、置信度、行框与词框。

| HierText 全量指标 | 320 条带 | Ocrs |
| --- | ---: | ---: |
| 字符编辑数 / 940,355 | 604,254 | 649,339 |
| 行框匹配数 / 73,737 | 41,880 | 25,758 |
| 词框匹配数 / 158,417 | 100,458 | 97,763 |
| 文本与几何均匹配的词数 | 80,582 | 65,863 |

在共同匹配的 260,681 个行对上，两侧分别有 183,405 和 171,930 对与标注列表顺序一致。以各自匹配到的行对计分时，两侧的一致率分别为 64.17% 和 65.16%。Chromium、Firefox 和 WebKit 在横向大图、长页和旋转页上的行及词文本、坐标与原生版本一致。

加入下节所述窄栏缝修正后，HierText 全量有 87 页调整了输出顺序。字符编辑数由 604,254 降至 603,037，共同行对的标注顺序一致数由 183,405 增至 183,602。逐图核对了行与词文本、坐标和置信度。

含窄栏缝修正的 Chromium 版在 32 图同轮对照中累计用时 28.236 和 62.330 秒，字符编辑数为 9,074 和 10,325。另用独立 Chromium 进程按 100 毫秒间隔采样，峰值 PSS 为 390,003 和 435,044 KiB，起始 PSS 分别为 137,410 和 138,608 KiB。

CORD v2 的 100 张完整票据上，320 条带匹配 2,009 个词框，其中 1,748 个的词文本也正确，字符编辑数为 3,287。Ocrs 的对应结果为 2,006、1,374 和 10,874。

#### RDTAG 文档阅读顺序

在 RDTAG 公开训练压缩包的十个分卷中，各选三页。每卷将同时具有 JPG、JSON 和 TXT 的文件名按字典序排序，从零开始取 `floor(N/6)`、`floor(3N/6)` 和 `floor(5N/6)` 三个位置。用 JSON 的人工阅读序号排列参考词，对九个负宽或负高的矩形交换端点。字符编辑数使用数据集的整页 TXT 转录。双方均启用词框，固定同一逻辑核单线程常驻运行，各图计时一次。 [RDTAG 数据与标注说明](https://ilocr.iiit.ac.in/icdar_2024_rdtag/dataset.html)

| RDTAG 30 图指标 | MoonGlyph OCR 320 条带 | Ocrs |
| --- | ---: | ---: |
| 累计耗时 | 23.101 s | 41.990 s |
| 峰值 RSS | 272,024 KiB | 308,728 KiB |
| 字符错误率 | 47.35% | 63.54% |
| 词框匹配数 / 9,505 | 3,636 | 2,485 |
| 文本与几何均正确的词数 | 2,316 | 1,270 |
| 共同定位的 104,953 个词对的顺序正确率 | 90.19% | 87.16% |
| 共同定位且均识别正确的 31,672 个词对的顺序正确率 | 89.14% | 86.86% |
| 各自定位的词对的顺序正确率 | 87.09% | 88.67% |
| 各自定位且识别正确的词对的顺序正确率 | 82.79% | 90.97% |

首批 30 页里，两个杂志页面的狭窄栏缝造成了多数顺序错误。新增分栏判断要求栏缝两侧都有足够多的长行且在纵向重叠，也允许少量行越过栏缝。重新识别后，MoonGlyph OCR 分别有 103,784 / 104,953 和 31,269 / 31,672 个共同词对顺序正确，即 98.89% 和 98.73%。各自匹配词对的两项正确率为 99.28% 和 99.47%。词框与词文本匹配数保持一致，字符编辑数从 22,767 降至 18,746。100 张 CORD v2 完整票据的词框和顺序分数一致。正向、旋转和长页之外，Chromium、Firefox 和 WebKit 也逐词复现了窄栏缝杂志样页的原生输出。

用相同压缩包再取 30 张互不重复的页面验证修正。每卷使用从零开始的 `floor(N/4)`、`floor(2N/5)` 和 `floor(3N/4)` 三个位置，按文件名核对与首批无重叠。共同定位且均识别正确的 12,683 个词对上，修正前、修正后及 Ocrs 分别正确排序 12,631、12,649 和 12,379 对。按各自定位且识别正确的词对计算，对应正确率为 88.42%、99.75% 和 97.66%。修正后的 MoonGlyph OCR 匹配 2,726 个词框，其中 1,847 个的词文本正确，Ocrs 为 2,063 和 1,077。MoonGlyph OCR 320 条带累计用时 22.191 秒，峰值 RSS 为 269,092 KiB，Ocrs 为 28.574 秒和 258,180 KiB。

在第二批照片上，用最终发布构建把条带高度降至 256，每组 5 图交替跑两侧。MoonGlyph OCR 和 Ocrs 累计用时分别为 22.624 和 29.052 秒，逐图用时 p95 为 889 和 1,719 毫秒，峰值 RSS 为 244,908 和 243,660 KiB。字符编辑数分别为 17,221 和 26,977，词框匹配数为 2,862 和 2,063。共同定位且均识别正确的 14,829 个词对上，两侧分别正确排序 14,787 和 14,469 对。

保持 256 条带和同一组 30 图，仅给 MoonGlyph OCR 设置 `MIMALLOC_PURGE_DELAY=0`，再次按组交替执行，两侧的文本、置信度、行框和词框均与上一轮逐图一致。这轮累计用时为 26.298 和 28.686 秒，逐图用时 p95 为 1,067 和 1,706 毫秒，峰值 RSS 为 217,580 和 242,812 KiB。

条带概率图现按行保留能参与连通区域的范围。相同 30 图、256 条带、按组交替运行的前后对照中，峰值 RSS 从 248,124 降至 241,600 KiB，累计用时从 22.519 变为 22.321 秒。30 张大图和 HierText 全量 1,634 图的输出均已逐图核对。

按行压紧概率图后，使用常规分配器设置与 Ocrs 按 5 图一组在同一逻辑核交替执行。

| RDTAG 第二批 30 图 | MoonGlyph OCR 256 条带 | Ocrs |
| --- | ---: | ---: |
| 累计用时 | 24.282 s | 30.761 s |
| p95 | 1,023 ms | 1,816 ms |
| 峰值 RSS | 239,532 KiB | 243,392 KiB |

Chromium 32 图对照中，按行压紧概率图的新旧 MoonGlyph OCR 和 Ocrs 分别用时 34.159、33.975 和 72.198 秒，两份 MoonGlyph OCR 转录逐图一致。独立进程复测的新版 MoonGlyph OCR 峰值 PSS 为 383,535 KiB，Ocrs 为 434,572 KiB。

```sh
python benchmarks/rdtag_manifest.py /path/to/selected-pages/*.jpg > cases.json
# 按本节配置运行两个常驻驱动，均设置 OCR_BENCH_WORDS=1 OCR_BENCH_LAYOUT=1。
python benchmarks/word_layout.py --manifest-words cases.json moon.ndjson ocrs.ndjson word-layout
_build/native/release/build/cmd/compare/compare.exe --layout-resident \
  word-layout/cases.json word-layout/moon.ndjson word-layout/ocrs.ndjson --exact-text
```

#### 栏标题与最终冷启动

当横向标题与下一段多栏正文的起点对齐，且每个标题下有足够多的正文行时，把标题与正文一起分栏。HierText 全量 1,634 图只有 2 页调整顺序，识别文本内容、置信度、行框和词框逐图相同。累计字符编辑数为 603,041，Ocrs 为 649,339。CORD v2 100 图和 RDTAG 第二批 30 图的输出逐图一致。

最终构建使用常规分配器设置，在 RDTAG 第二批 30 图按 5 图一组与 Ocrs 同核交替运行。MoonGlyph OCR 和 Ocrs 累计耗时分别为 22.752 和 29.409 秒，逐图用时 p95 为 914 和 1,733 毫秒，峰值 RSS 为 241,608 和 243,796 KiB。

最终 Chromium 构建在同一 32 图上与 Ocrs 交替运行，累计用时为 28.264 和 64.520 秒，字符编辑数为 9,074 和 10,325。独立进程的起始 PSS 为 137,925 和 137,758 KiB，峰值 PSS 为 378,378 和 433,878 KiB。两种运行的识别输出逐图一致。

两张冷启动样图仍各预跑一次再交替运行十次。三栏截图按上游期望文本计分时，栏标题修正将 MoonGlyph OCR 的字符编辑数从 53 降至 6，Ocrs 为 0。逐字核对图片发现，上游期望文本多出一个方括号，并缺少两个可见的破折号。下表截图采用逐字核对后的参考，书封沿用原来的人工转录。

| 样图 | MoonGlyph OCR p50 | Ocrs p50 | MoonGlyph OCR 峰值 RSS | Ocrs 峰值 RSS | 双方字符编辑数 |
| --- | ---: | ---: | ---: | ---: | ---: |
| 三栏 PNG 截图 | 451 ms | 1,129 ms | 155,084 KiB | 175,000 KiB | 0 和 6 / 643 |
| 倾斜 JPEG 书封 | 588 ms | 625 ms | 139,588 KiB | 175,928 KiB | 7 和 29 / 138 |

复跑截图时，删除 `why-rust.expected.txt` 中仅含方括号的独立行，并在 `thread-safety` 与 `enabling` 之间、`tooling` 与 `an integrated` 之间各补一个破折号 `—`。保留原来的空白规整规则。

发行包计入推理库与默认模型，均使用相同 gzip 参数。MoonGlyph OCR 和 Ocrs 的 Linux x86-64 归档分别为 7.67 和 14.58 MiB，浏览器归档分别为 6.49 和 11.43 MiB。

#### 中日韩文印刷样页

固定 Noto Sans CJK 字体生成英文、简体中文、繁体中文、日文和韩文各三页，每种语言覆盖 39 像素文字、22 像素文字和旋转 6° 的 39 像素文字。两边使用相同的图片。MoonGlyph OCR 使用 Tiny 检测器，分别测试默认识别模型和可选 PP-OCRv5 Mobile 识别模型。扩展识别权重通过 `tools/fetch_models.mbtx --with-east-asian` 下载并校验。 [RapidOCR 权重清单](https://github.com/RapidAI/RapidOCR/blob/main/python/rapidocr/default_models.yaml) · [PaddleOCR 多语种模型](https://www.paddleocr.ai/latest/en/version3.x/algorithm/PP-OCRv5/PP-OCRv5_multi_languages.html)

| 每种语言的字符编辑数 | 参考字符数 | Tiny 默认模型 | 可选模型 | Ocrs |
| --- | ---: | ---: | ---: | ---: |
| 英文 | 270 | 0 | 0 | 0 |
| 简体中文 | 114 | 3 | 1 | 110 |
| 繁体中文 | 114 | 21 | 1 | 119 |
| 日文 | 159 | 69 | 0 | 166 |
| 韩文 | 180 | 173 | 0 | 161 |

英文、简繁中文和日文的可选结果使用 `ch_PP-OCRv5_rec_mobile.onnx`，韩文使用 `korean_PP-OCRv5_rec_mobile.onnx`。表中数据来自印刷样页。完整运行时下，简体中文、繁体中文、日文和韩文各一张样页在 Chromium、Firefox 和 WebKit 的文本及词框坐标均与原生一致。

```sh
python benchmarks/multilingual_pages.py /path/to/NotoSansCJK-Regular.ttc multilingual
```

### 整页方向校正

取独立 128 图清单的前 32 张。用 Pillow 应用 EXIF 方向并导出 RGB PNG，然后生成同一批像素顺时针旋转 90 度的 PNG。MoonGlyph OCR 以精简 FP32 整图模式识别，两侧依次绑定逻辑核 3，每图计时一次。Ocrs 分别识别侧放图和预先摆正的图。两份清单共用同一批参考转录。

| 32 张 PNG | MoonGlyph OCR 输入正向 | MoonGlyph OCR 校正侧放图 | Ocrs 输入侧放图 | Ocrs 输入正向 |
| --- | ---: | ---: | ---: | ---: |
| 逐图用时之和 | 6.397 s | 6.900 s | 21.375 s | 35.059 s |
| 峰值 RSS | 145,432 KiB | 139,384 KiB | 1,538,976 KiB | 1,553,280 KiB |
| 字符编辑数 / 15,111 | 9,747（64.50%） | 9,747（64.50%） | 13,371（88.49%） | 10,325（68.33%） |

MoonGlyph OCR 两组输出的 32 份转录逐图一致。耗时包含 PNG 解码，侧放和正向 PNG 的压缩字节不同。复跑时将 `upright.json` 和 `turned.json` 分别传给两个常驻驱动。MoonGlyph OCR 读取 `turned.json` 时设置 `OCR_BENCH_ROTATION=270`，两轮均设置 `MOONBIT_OCR_DETECTOR_CENTERED=1 MOONBIT_OCR_DETECTOR_LIMIT=768`。

合成菜单另验证了 `90`、`180`、`270` 三个角度。Chromium、Firefox 和 WebKit 的 PNG 与 `ImageData` 入口均返回与原生相同的文本和输入图坐标。原生的标准输入、批处理和标注 PNG 也通过了校验。

```sh
python benchmarks/rotate_cases.py heldout128.json .assets/rotation-hiertext
```

### 自动方向校正

使用 CORD v2 测试集全部 100 张完整票据，按清单顺序循环顺时针旋转 90、180、270 度。每张侧放票据与正向版本共用同一份参考转录，按标注中的组和词顺序拼接。两侧处理相同的 PNG，依次绑定逻辑核 3，每图计时一次。MoonGlyph OCR 使用 PP-OCRv6 Tiny、完整 ONNX Runtime 1.30.0 和 768 检测长边上限。自动校正只提供方向模型，角度由引擎判断。 [方向模型权重](https://huggingface.co/PaddlePaddle/PP-LCNet_x1_0_doc_ori_onnx/blob/b4a8e80671e651d8a7a231cb781b4bc9a938c263/inference.onnx)

| 100 张票据 | MoonGlyph OCR 自动校正 | MoonGlyph OCR 固定方向 | Ocrs |
| --- | ---: | ---: | ---: |
| 旋转输入累计耗时 | 18.419 s | 12.438 s | 68.591 s |
| 旋转输入峰值 RSS | 350,768 KiB | 327,060 KiB | 1,986,612 KiB |
| 旋转输入 CER | 45.68% | 92.97% | 90.59% |
| 正向输入累计耗时 | 16.824 s | 13.675 s | 58.542 s |
| 正向输入 CER | 45.18% | 43.69% | 79.83% |

旋转组的 100 份转录中有 97 份与同引擎正向固定配置逐图一致，正向组启用自动校正后有 98 份一致。独立的 128 张原始 HierText 图片启用自动校正后，字符错误率从 70.36% 升至 70.72%，累计耗时从 18.251 秒增至 21.049 秒。自动方向校正为可选配置。

```sh
python benchmarks/cord_crops.py cord-v2-test.parquet .assets/cord-pages --pages
```

将 `mixed.json` 和 `upright.json` 分别传给两个常驻驱动。MoonGlyph OCR 的自动校正运行设置 `OCR_BENCH_ORIENTATION_MODEL` 为方向模型路径，所有运行设置 `MOONBIT_OCR_DETECTOR_CENTERED=1 MOONBIT_OCR_DETECTOR_LIMIT=768`。Linux 命令行、Chromium、Firefox 和 WebKit 对同一张票据的四种方向返回相同的文本与矩形坐标，浏览器通过 PNG 和 `ImageData` 入口验证。菜单额外覆盖了整页复查。

## CORD v2 票据标注区域

使用 CORD v2 测试集的 100 张票据和全部 1,309 个非空 `valid_line` 标注组。每个测试输入包含一个标注组，按词四边形保留图像像素，未标注部分填白。两侧均使用完整的检测与识别流程，参考文本按标注中的词顺序拼接。这个对照衡量已标注区域内的识别质量。 [CORD 项目与数据许可](https://github.com/clovaai/cord) · [测试集快照](https://huggingface.co/datasets/naver-clova-ix/cord-v2/blob/7f0115a/data/test-00000-of-00001-9c204eb3f4e11791.parquet)

快照的 SHA-256 为 `51c65f1788faff392abe2a0b55b023eb23e9be551c509138eaa3a832514224e7`。用 Pillow 12.3.0 和 PyArrow 26.0.1 生成识别输入。

```sh
python benchmarks/cord_crops.py /path/to/cord-v2-test.parquet .assets/cord-v2-crops
```

将输出的 `cases.json` 传给两侧的常驻驱动。MoonGlyph OCR 用精简 FP32 配置、居中归一化和 768 检测长边上限，使用整图模式。每个裁图运行一次，两侧各自绑定逻辑核 2。

| 1,309 个 CORD v2 标注区域 | MoonGlyph OCR | Ocrs |
| --- | ---: | ---: |
| 逐图用时之和 | 6.061 s | 327.151 s |
| 峰值 RSS | 60,460 KiB | 166,832 KiB |
| 字符编辑数 / 12,413 字符 | 2,122（17.09%） | 4,305（34.68%） |
| 词袋编辑数 / 2,398 词 | 1,062（44.29%） | 1,705（71.10%） |
| 空转录 | 125 | 170 |

耗时由驱动逐图向下取整至毫秒，结果对应单个文本组裁图。

从上述输入中选取参考文本完全匹配 `[0-9]+(?:[.,][0-9]+)*` 的 529 个数字字段，来自 99 张票据。两侧都使用同一字符集 `0123456789.,`，且均未输出字符集以外的字符。

| 529 个数字字段，字符编辑数 / 2,067 | MoonGlyph OCR | Ocrs |
| --- | ---: | ---: |
| 无约束 | 344（16.64%） | 772（37.35%） |
| 字符集约束 | 325（15.72%） | 693（33.53%） |

设置 `OCR_BENCH_ALLOWED_CHARS=0123456789.,` 可让两侧常驻驱动启用字符集约束。

## CTC 前缀束搜索

MoonGlyph OCR 每帧保留至多 8 个非空白候选和 8 条文本前缀，分别累加末尾为空白与非空白的对齐路径概率。Ocrs 的束宽为 100，与其 CLI `--beam` 一致。 [CTC 原始论文](https://doi.org/10.1145/1143844.1143891)

在逻辑核 2 上复跑 32 张 HierText 图，每侧每图一次，均使用整图检测。

| 实现及解码方式 | 逐图用时之和 | 峰值 RSS | 字符编辑数 / 18,587 |
| --- | ---: | ---: | ---: |
| MoonGlyph OCR 贪心 | 5.228 s | 159,332 KiB | 14,129 |
| MoonGlyph OCR 束搜索 | 6.560 s | 134,548 KiB | 14,101 |
| Ocrs 贪心 | 33.665 s | 266,988 KiB | 14,234 |
| Ocrs 束搜索 | 84.345 s | 261,380 KiB | 14,284 |

同一 MoonGlyph OCR 构建在 1,309 个 CORD 裁图上的字符编辑数从 2,122 降至 2,115，累计耗时从 6.134 秒增至 8.271 秒。贪心解码仍为默认。两侧的常驻驱动均可用 `OCR_BENCH_CTC_BEAM=1` 复现束搜索模式。

独立 128 图整图复测中，MoonGlyph OCR 的束搜索将字符编辑数从 49,650 降至 49,605，词袋编辑数从 7,803 降至 7,773。累计耗时从 20.154 秒增至 25.528 秒。同轮 Ocrs 贪心解码的字符编辑数为 50,010，累计耗时为 134.597 秒。

同一批 128 图使用 Ocrs 的束宽 100 配置时，字符编辑数为 50,008，累计用时 295.234 秒。此轮 MoonGlyph OCR 束搜索的峰值 RSS 为 200,524 KiB，Ocrs 为 193,436 KiB。

## Chromium 推理验证

使用 ONNX Runtime Web 1.31.1 和 Playwright Core 1.65.1，在单线程 WASM 模式下加载 PP-OCRv6 Tiny。PNG 截图的 21 个区域和 JPEG 书封的 13 个区域，其输出文本和矩形坐标均与 Native 一致。测试同时验证同一引擎上的请求排队、坏输入后的恢复、关闭行为及 640 像素分块。

```sh
moon build src/web --target js --release --deny-warn
npm install --prefix .assets/web-test --save-exact onnxruntime-web@1.31.1 playwright-core@1.65.1
node benchmarks/web_smoke.mjs .assets/web-test /path/to/chromium \
  /path/to/v6-det.onnx /path/to/v6-rec.onnx /path/to/why-rust.png /path/to/rust-book.jpg \
  native-png.json native-jpeg.json
```

两份参考 JSON 由 Native CLI 使用相同的 v6 权重、居中归一化和 768 检测长边上限生成。最后可附加 `tools/build_web.mbtx` 生成的目录，验证实际托管的文件。本次普通部署目录和 `--optimize-size` 部署目录均通过 Chromium 验证。优化后的目录也通过 Firefox 159.0 验证，运行时设置 `MOONBIT_OCR_TEST_BROWSER=firefox` 并传入匹配的 Firefox 可执行文件。

## Chromium 常驻对照

Ocrs 使用与 Native 基准相同的提交、ONNX 权重，按上游配置构建 SIMD WebAssembly。两侧均在 Chromium 156.0.8078.4 内使用单线程并绑定逻辑核 1。每张图先由 Canvas 得到 RGBA，再对两侧既有实例交替计时，每侧每图 3 次。计时包含预处理、推理和纯文本提取。浏览器峰值 RSS 字段为空。

| 32 图 | MoonGlyph OCR | Ocrs |
| --- | ---: | ---: |
| 逐图 p50 之和 | 17.729 s | 73.235 s |
| 字符编辑数 / 18587 字符 | 14129（76.02%） | 14275（76.80%） |
| 词袋编辑数 / 3141 词 | 2071（65.93%） | 2339（74.47%） |

MoonGlyph OCR 的逐图 p50 和 p95 在 32 张图上均较低。

```sh
RUSTFLAGS="-C target-feature=+simd128" cargo build --manifest-path /path/to/ocrs/Cargo.toml \
  --locked --release -p ocrs --target wasm32-unknown-unknown
wasm-bindgen /path/to/ocrs/target/wasm32-unknown-unknown/release/ocrs.wasm \
  --target web --reference-types --weak-refs --out-dir /path/to/ocrs-web
moon-wasm-opt --all-features -O2 /path/to/ocrs-web/ocrs_bg.wasm \
  -o /path/to/ocrs-web/ocrs_bg.optimized.wasm
mv /path/to/ocrs-web/ocrs_bg.optimized.wasm /path/to/ocrs-web/ocrs_bg.wasm
taskset -c 1 node benchmarks/web_compare.mjs .assets/web-test /path/to/chromium \
  /path/to/ocrs-web /path/to/v6-det.onnx /path/to/v6-rec.onnx \
  /path/to/ocrs-det.onnx /path/to/ocrs-rec.onnx cases.json 3 .assets/browser-32
_build/native/release/build/cmd/compare/compare.exe --resident cases.json \
  .assets/browser-32/moon.ndjson - .assets/browser-32/ocrs.ndjson -
```

下表计入实测配置加载的 JavaScript、WASM 文件及两份 ONNX 权重。gzip 使用 `gzip -n -6 -c`。

| 浏览器分发体积 | MoonGlyph OCR | MoonGlyph OCR 尺寸优化 | Ocrs |
| --- | ---: | ---: | ---: |
| 原始 | 20.96 MiB | 19.44 MiB | 13.43 MiB |
| gzip | 9.22 MiB | 9.16 MiB | 11.43 MiB |

尺寸优化将运行时 WASM 从 14,848,852 字节降到 13,246,348 字节。上面的耗时表使用常规构建。

### 浏览器精简 FP32

使用 ONNX Runtime 1.32.0 源码和 Emscripten 4.0.23 构建只包含 PP-OCRv6 Tiny 所需算子的 SIMD WASM。同一源码版本的 JavaScript 接口只打包 WASM 后端。模型转换沿用 Linux 精简构建所用的两份 FP32 权重，转换时省略 `--target_platform amd64`，使模型可在 WASM 后端加载。浏览器直接从 ORT 识别权重读取字表。 [ONNX Runtime Web 构建文档](https://onnxruntime.ai/docs/build/web)

| 浏览器分发体积 | MoonGlyph OCR 精简 FP32 | Ocrs |
| --- | ---: | ---: |
| 原始 | 9.44 MiB | 13.43 MiB |
| gzip | 6.43 MiB | 11.43 MiB |

体积包括 JavaScript、WASM 和两份 ORT 权重，WASM 为 2,545,433 字节。Chromium 156、Firefox 159 和 Linux 上的 WebKit 27.2 均通过 PNG、JPEG 和辅助分块冒烟测试，文本和矩形坐标与原生参考输出一致。WebKit 环境在项目内补齐了 Ubuntu 的 `libavif16`、`libgav1-1` 和 `libyuv0`，使用 `MOONBIT_OCR_TEST_BROWSER=webkit` 启动匹配的 Playwright WebKit。

用同一 Chromium、同一逻辑核和同一 32 图清单，各侧每图交替运行 3 次。精简版和常规版的 32 份 MoonGlyph OCR 转录分别逐图一致。

| 32 图 Chromium 常驻对照 | MoonGlyph OCR 精简 FP32 | Ocrs |
| --- | ---: | ---: |
| 逐图 p50 之和 | 17.515 s | 75.419 s |
| 字符错误率 | 76.02% | 76.80% |
| 词袋错误率 | 65.93% | 74.47% |

用独立 128 图清单复测整图模式。两侧每图交替运行一次，MoonGlyph OCR 在全部 128 张图上的用时较短。

| 128 图 Chromium 常驻对照 | MoonGlyph OCR 精简 FP32 | Ocrs |
| --- | ---: | ---: |
| 逐图用时之和 | 66.305 s | 266.594 s |
| 字符编辑数 / 70,567 字符 | 49,649（70.36%） | 49,598（70.28%） |
| 词袋编辑数 / 11,840 词 | 7,804（65.91%） | 7,975（67.36%） |

在同一 128 图上启用 640 像素分块，重新交替计时。两次运行中 Ocrs 的转录逐图一致，表中耗时使用本次对照的数据。

| 128 图 Chromium 常驻对照 | MoonGlyph OCR 640 分块 | Ocrs |
| --- | ---: | ---: |
| 逐图用时之和 | 214.606 s | 305.972 s |
| 字符编辑数 / 70,567 字符 | 47,680（67.57%） | 49,598（70.28%） |
| 词袋编辑数 / 11,840 词 | 7,211（60.90%） | 7,975（67.36%） |

分块模式在 86 张图上用时较短。运行 `web_compare.mjs` 时设置 `MOONBIT_OCR_WEB_TILE_SIZE=640` 可复测该配置。

减少张量复制后，在同一清单、逻辑核和浏览器上复测分块模式。MoonGlyph OCR 累计耗时 186.761 秒，Ocrs 为 268.609 秒，MoonGlyph OCR 在 92 张图上用时较短。两侧转录均与各自上一轮分块测试逐图一致。

### Chromium 内存

设置 `MOONBIT_OCR_WEB_MEASURE_PSS=1` 可单独测量内存。测试依次启动独立的 Chromium 实例，每个实例只加载一个引擎。模型加载前记录空白页基线，随后每隔约 100 ms 读取 Chromium CDP 列出的进程的 `/proc/<pid>/smaps_rollup`，对同一时刻的比例内存（PSS）求和。峰值包含模型加载和整个推理批次。内存测试单独运行，耗时表使用原来的交替计时。

| 32 图整图模式 | MoonGlyph OCR 峰值 PSS | 同轮 Ocrs 峰值 PSS |
| --- | ---: | ---: |
| 原先复制输入和输出张量 | 550,325 KiB | 431,081 KiB |
| 直接读取输出张量，减少输入中间复制 | 472,552 KiB | 438,666 KiB |
| 预处理直接填充 Float32Array | 357,593 KiB | 446,916 KiB |

每个配置每图运行一次，所有浏览器进程分别绑定逻辑核 1。三个配置的 32 份 MoonGlyph OCR 转录逐图一致。直接填充配置比最初的 MoonGlyph OCR 构建低 35.0%，比同轮 Ocrs 低 20.0%。运行结果的 `memory.json` 保留各侧的空白页基线、采样数和采样间隔。

用同样的方法测量独立 128 图，开启 640 像素分块。MoonGlyph OCR 的峰值 PSS 为 418,679 KiB，Ocrs 为 446,478 KiB，空白页基线分别为 137,315 和 138,568 KiB。两侧各有 128 份转录，与各自的独立速度测量逐图一致。

```sh
python -m onnxruntime.tools.convert_onnx_models_to_ort \
  --output_dir .assets/ort-ppocr-web --optimization_style Fixed \
  --enable_type_reduction .assets/ort-input

ort=/path/to/onnxruntime-1.32.0
bash "$ort/build.sh" --build_dir "$PWD/.assets/ort-web-reduced-build" \
  --config Release --cmake_generator Ninja --target onnxruntime_webassembly \
  --build_wasm --enable_wasm_simd --enable_wasm_threads \
  --minimal_build --disable_ml_ops --disable_rtti \
  --include_ops_by_config "$PWD/.assets/ort-ppocr-web/required_operators_and_types.config" \
  --enable_reduced_operator_type_support --skip_tests --skip_submodule_sync \
  --compile_no_warning_as_error --parallel 8

npm ci --prefix "$ort/js" --ignore-scripts
npm ci --prefix "$ort/js/common"
npm ci --prefix "$ort/js/web" --ignore-scripts
mkdir -p .assets/ort-web-reduced-dist
cp .assets/ort-web-reduced-build/Release/ort-wasm-simd-threaded.{mjs,wasm} \
  .assets/ort-web-reduced-dist/
"$ort/js/node_modules/.bin/esbuild" "$ort/js/web/lib/index.ts" \
  --bundle --minify --platform=browser --format=esm \
  --define:BUILD_DEFS.DISABLE_WEBGL=true --define:BUILD_DEFS.DISABLE_JSEP=true \
  --define:BUILD_DEFS.DISABLE_WASM=false --define:BUILD_DEFS.DISABLE_WASM_PROXY=false \
  --define:BUILD_DEFS.ENABLE_JSPI=false --define:BUILD_DEFS.ENABLE_BUNDLE_WASM_JS=false \
  --define:BUILD_DEFS.DISABLE_WEBGPU=true --define:BUILD_DEFS.DISABLE_WEBNN=true \
  --define:BUILD_DEFS.IS_ESM=true --define:BUILD_DEFS.ESM_IMPORT_META_URL=import.meta.url \
  '--define:BUILD_DEFS.BUNDLE_FILENAME="ort.wasm.min.mjs"' \
  --define:process=undefined --define:globalThis.process=undefined \
  --external:node:fs/promises --external:node:fs --external:node:os \
  --external:module --external:worker_threads \
  --outfile=.assets/ort-web-reduced-dist/ort.wasm.min.mjs
moon run --target native tools/build_web.mbtx \
  .assets/ort-web-reduced-dist .assets/web-release-reduced-fp32
```

构建前按 ONNX Runtime Web 文档准备源码目录中的 Emscripten SDK。给 `web_compare.mjs` 追加最终部署目录即可测量精简配置，并将原来的两份 MoonGlyph OCR 权重参数换成 Web 转换后的 `.ort` 文件。

```sh
MOONBIT_OCR_DETECTOR_CENTERED=1 MOONBIT_OCR_DETECTOR_LIMIT=768 \
_build/native/release/build/cmd/compare/compare.exe --layout \
  _build/native/release/build/cmd/ocr/ocr.exe \
  /path/to/libonnxruntime.so.1.30.0 /path/to/pp-det.onnx /path/to/pp-rec.onnx \
  /path/to/ocrs /path/to/ocrs-det.onnx /path/to/ocrs-rec.onnx cases.json
```
