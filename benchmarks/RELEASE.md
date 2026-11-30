# 发行验收

以下对照使用 MoonBit 1.0.0-rc1、Intel Core Ultra 9 285K 和 Linux x86-64。原生和浏览器的发布入口默认使用文档预设。快速预设作为速度与质量的独立配置列出。Ocrs 使用提交 `548732120c391e9e48560aa73b670815a9064678` 和原项目默认模型。当前结果比较完整产品栈，双方的推理后端和模型不同。 [历史基准与 Ocrs 权重摘要](README.md)

## 独立英文文档

从 ADIP-DocLayNet-English 的固定 test 修订版按预先固定的等距偏移抽取候选页，保留有 JSON 文本块的样本，并按原始 PDF 文件名只取第一张。实际计分为 16 份不同源文档、五类页面，包括手册、法规、财务报告、专利和论文。冻结两个预设后才读取这套数据的 OCR 标注，实际样本属于数字文档栅格化页面，未覆盖拍摄畸变。 [数据集](https://huggingface.co/datasets/ADIP-QCRI/ADIP-DocLayNet-English)

| 16 页指标 | 快速预设 | 文档预设 | Ocrs |
| --- | ---: | ---: | ---: |
| 整页字符错误率 | 35.33% | 22.35% | 41.13% |
| 每页字符错误率中位数 | 24.46% | 12.57% | 36.27% |
| 字符错误率 ≤10% 的页数 | 4 | 8 | 2 |
| 无文本输出的页数 | 0 | 0 | 0 |
| 位置覆盖的标注文本块 / 271 | 257 | 260 | 261 |
| 各自覆盖范围内无可计顺序对的页数 | 1 | 1 | 1 |
| 共同覆盖的块对中顺序正确 / 2,547 | 2,461 | 2,472 | 2,170 |

文本块覆盖以预测词框中心落入标注块计数，重叠时优先面积较小的块。以各块内预测词序号的中位数确定其输出顺序。双方均含足够信息的块对指标本次取三种配置共同覆盖的 252 块，来自 15 页。按位置覆盖的块可能含有识别错误，整页字符错误率另行衡量文字和顺序的合计差异。

选定文档预设作为发行默认后，用一组不同偏移重新抽样，排除首批的源 PDF，再跑最终归档的默认入口。确认集为 12 个独立源 PDF，三种配置依次得到 **19.40%、15.43%、44.62%** 的整页字符错误率，每页中位数依次为 **15.44%、7.56%、40.68%**。共同覆盖的 1,039 个块对中顺序正确数为 1,019、1,039、780。12 页都有可计块对。

## 真正的冷请求

每个类别取上述独立样本的第一张，共五张，在同一逻辑核轮换顺序执行。原生每图 5 次，计时从启动 CLI 到收完输出，含模型加载、读图、解码和推理。Chromium 每图 3 次，每次新启无缓存浏览器上下文，从加载脚本开始，到拿到首次文本。计时含模型及图片的本地 HTTP 获取和图片解码。浏览器进程启动、空页面导航和公网带宽均在计时窗口之外。

| 指标 | 快速预设 | 文档预设 | Ocrs |
| --- | ---: | ---: | ---: |
| 原生逐图 p50 之和 | 2.155 s | 3.163 s | 12.053 s |
| 原生跨请求 RSS 范围 | 126,532–137,948 KiB | 90,008–118,540 KiB | 169,460–351,896 KiB |
| Chromium 运行时和模型加载中位数 | 221 ms | 223 ms | 195 ms |
| Chromium 逐图 p50 之和 | 7.951 s | 11.023 s | 25.731 s |

本表只反映一个设备和五张图片。前一轮同口径的文档预设与 Ocrs 在原生为 3.030 和 11.583 秒，在 Chromium 为 10.546 和 25.426 秒。旧 RDTAG 暖批次的最小 RSS 差距约 0.9%，同批不同轮次的结果有交叉，保留为单机观测。 [RDTAG 暖运行历史](README.md#rdtag-文档阅读顺序)

## 与官方 PaddleOCR Python 的同机对照

同一台 Linux 主机固定到 CPU 2，两边使用单个推理线程。MoonGlyph 使用 v0.6.0 发行包的文档预设和 PP-OCRv6 Tiny。PaddleOCR 使用 Python 3.13.13、PaddleOCR 3.7.0、PaddleX 3.7.2、PaddlePaddle 3.3.1 和官方原生 Tiny 检测及识别权重，关闭额外的文档方向分类、去扭曲和行方向模型。PaddlePaddle 在这套 Tiny 权重上启用 oneDNN 时遇到不支持的算子，实际对照用 `--no-mkldnn`。两套程序使用同档模型和各自的前后处理，耗时和准确率衡量各自完整的软件配置。 [PaddleOCR 通用 OCR 文档](https://www.paddleocr.ai/latest/en/version3.x/pipeline_usage/OCR.html)

| 指标 | MoonGlyph OCR | PaddleOCR Python |
| --- | ---: | ---: |
| 英文 12 页整页字符错误率 | 15.43% | 34.41% |
| 英文每页字符错误率中位数 | 7.56% | 5.83% |
| 中文 25 页整页字符错误率 | 47.47% | 39.48% |
| 中文每页字符错误率中位数 | 40.78% | 36.93% |
| 37 页无文本或失败 | 1 | 0 |
| 37 页批次进程最大 RSS | 296,832 KiB | 2,557,484 KiB |
| 6 张图逐图冷请求中位数之和 | 8.432 s | 36.925 s |
| 6 张图逐图驻留请求中位数之和 | 8.270 s | 32.558 s |

英文沿用上节的 12 份确认文档，中文使用 XFUND 偶数索引的 25 张验证表单。中文有一张渐进式 JPEG，PaddleOCR 的底层解码器提示数据段提前结束并返回识别结果，MoonGlyph 返回解码错误。这一页留在主表评分中。只看均能解码的 24 张中文表单，完整字符错误率分别为 45.32% 和 38.88%。整页指标同时反映识别和拼接顺序。

保持 MoonGlyph 的 Tiny 检测器和文档预设，改用发行页提供的 Small 识别器后，英文整页字符错误率从 15.43% 降到 14.85%，中文从 47.47% 降到 47.20%。37 页批次用时从 49.26 秒增至 100.47 秒，最大 RSS 从 296,832 KiB 增至 318,632 KiB。使用同一批图时，单独切换识别器对中文整页结果的收益较小。这项用时对照包含两套 MoonGlyph 配置相同的一页解码错误。 [Small 识别器下载](https://github.com/V1GreenSummer/MoonGlyph-OCR/releases/tag/v0.6.0)

冷请求从进程启动计到收到结果，权重已下载。固定取合并清单中索引 0、4、8、12、20、30 的图，每图对每一方测三次，交替运行，先取每张图的中位数再求和。驻留测试使用相同的 6 张图，每轮各启动一个进程，先处理一次首图预热，再计量相邻 JSON 结果的到达间隔。两项均为单机测量。

按文末命令准备英文确认集和 XFUND 权重，对中文验证集加 `--xfund-phase 0` 输出到 `.assets/release-zh-even`。下面合并两份清单并校验 PaddleOCR 的模型归档。

```sh
python3 -m venv .assets/paddle-native-venv
python=.assets/paddle-native-venv/bin/python
"$python" -m pip install 'paddleocr==3.7.0' 'paddlex==3.7.2' 'paddlepaddle==3.3.1' 'rapidfuzz==3.14.5'
out=.assets/paddle-native-eval
mkdir -p "$out"
"$python" - "$out" <<'PY'
import json
from pathlib import Path
import sys

out = Path(sys.argv[1])
cases = []
for language, directory in (("en", "release-en-confirm"), ("zh", "release-zh-even")):
    pages = json.loads((Path(".assets") / directory / "cases.json").read_text())
    cases.extend({**page, "language": language} for page in pages)
paths = [page["image"] for page in cases]
for file, records in (("cases", cases), ("paths", paths),
                      ("cold-paths", [paths[i] for i in (0, 4, 8, 12, 20, 30)])):
    (out / f"{file}.json").write_text(json.dumps(records))
PY
models="$PWD/.assets/paddle-native-models"
mkdir -p "$models"
base=https://paddle-model-ecology.bj.bcebos.com/paddlex/official_inference_model/paddle3.0.0
for kind in det rec; do
  name="PP-OCRv6_tiny_${kind}_infer.tar"
  curl -fL "$base/$name" -o "$models/$name"
done
(cd "$models" && sha256sum -c <<'EOF'
33a23c5e18d83208f9eeeccd00ed789af891786ac9255c83aeb2495b3db9ce63  PP-OCRv6_tiny_det_infer.tar
54403af57bc53981d3dce091c6c80dfc5ae30d58495541777126a54bac450604  PP-OCRv6_tiny_rec_infer.tar
EOF
) || exit 1
for kind in det rec; do tar -xf "$models/PP-OCRv6_tiny_${kind}_infer.tar" -C "$models"; done
export PADDLE_PDX_DISABLE_MODEL_SOURCE_CHECK=True OMP_NUM_THREADS=1 MKL_NUM_THREADS=1 OPENBLAS_NUM_THREADS=1
NATIVE=./moonglyph-ocr-linux-x86_64/moonglyph-ocr
/usr/bin/time -f '%M %e' -o "$out/paddle-process.txt" taskset -c 2 "$python" \
  benchmarks/paddle_native.py "$out/cases.json" --warmup 1 --no-mkldnn \
  --detector-dir "$models/PP-OCRv6_tiny_det_infer" \
  --recognizer-dir "$models/PP-OCRv6_tiny_rec_infer" > "$out/paddle.ndjson"
/usr/bin/time -f '%M %e' -o "$out/moon-process.txt" taskset -c 2 \
  "$NATIVE" --preset document --batch "$out/paths.json" > "$out/moon.ndjson" || test "$?" -eq 1
"$python" benchmarks/release_scores.py "$out/cases.json" --group-by language \
  "moon=$out/moon.ndjson" "paddle=$out/paddle.ndjson"
"$python" benchmarks/paddle_native_compare.py "$NATIVE" "$out/cold-paths.json" \
  --core 2 --no-mkldnn --detector-dir "$models/PP-OCRv6_tiny_det_infer" \
  --recognizer-dir "$models/PP-OCRv6_tiny_rec_infer" > "$out/cold.ndjson"
"$python" benchmarks/paddle_native_compare.py "$NATIVE" "$out/cold-paths.json" \
  --resident --core 2 --no-mkldnn --detector-dir "$models/PP-OCRv6_tiny_det_infer" \
  --recognizer-dir "$models/PP-OCRv6_tiny_rec_infer" > "$out/resident.ndjson"
```

复测 Small 时，为上面的 MoonGlyph 批处理添加 `--recognizer-model ./PP-OCRv6_rec_small.onnx`，将日志作为第三种配置传给评分器。

### 中文表单阅读顺序

对版式明确为表单的图片或扫描 PDF，可以在 CLI 使用 `--preset form`，在 MoonBit SDK 使用 `preset=Form`，在 JavaScript SDK 使用 `preset: "form"`。预设按视觉行输出并排字段。用 v0.6.0 的 Tiny 配置在 XFUND 奇数索引的 25 页作开发对照，再用独立的 25 张偶数页确认。

| 中文整页字符错误率 | MoonGlyph 文档预设 | MoonGlyph 表单预设 | PaddleOCR Python |
| --- | ---: | ---: | ---: |
| 奇数索引开发集 | 62.26% | 44.68% | — |
| 偶数索引确认集 | 47.47% | 39.37% | 39.48% |

在两个分片中，MoonGlyph 的两种预设都有相同的字符覆盖率。确认集的页错误率中位数从 40.78% 降至 35.85%，PaddleOCR 为 36.93%。上节的单页 JPEG 解码错误也计入表单成绩。复跑时对相同路径清单分别传入 `--preset document` 和 `--preset form`。

表单预设可利用文字框的共同倾斜角，先把文字行对齐再按行排序。返回的文字框仍以原图像素为坐标。把奇数页旋转 +3°、偶数页旋转 −3° 后，用相同的模型比较调整前后的排序。50 张旋转图上的识别文字、文字框和置信度逐页一致。两组未旋转原图的评测得分也保持一致。

| 中文整页字符错误率 | v0.6.0 表单预设 | 加入倾斜校正后 |
| --- | ---: | ---: |
| +3°，25 张奇数页 | 57.84% | 47.49% |
| −3°，25 张偶数页 | 55.51% | 47.59% |

复跑时给 `benchmarks/independent_pages.py` 传入 `--xfund-phase 1 --xfund-tilt 3` 或 `--xfund-phase 0 --xfund-tilt -3`，需要安装 Pillow。分别用旧版与新版发行包执行 `--preset form --batch paths.json`，再用 `benchmarks/release_scores.py` 计算字符错误率。斜拍实验使用人工旋转图像，场景和角度明确。

### 渐进式 JPEG 扫描恢复

v0.34.0 遇到渐进式 JPEG 的某段图像数据提前结束时，可用此前完整的扫描解码并继续 OCR。恢复沿用原图尺寸和 EXIF 方向。两版使用相同的 PP-OCRv6 Tiny 模型和 `form` 预设，复跑 XFUND 中文验证集的 25 张奇数页与 25 张偶数页，不重编码原图。

| 指标 | v0.33.0 | v0.34.0 |
| --- | ---: | ---: |
| Linux 解码失败，50 页 | 1 | 0 |
| Linux 整页字符错误率，50 页 | 41.67% | 40.03% |
| Linux 整页字符错误率，25 页偶数确认集 | 39.37% | 36.49% |
| Linux 确认集答案字段文字完全正确 | 488 / 898 | 520 / 898 |
| Linux 确认集答案字段文字正确且位置交并比 ≥ 0.5 | 480 / 898 | 511 / 898 |

文件 `zh_val_42.jpg` 的第五段扫描提前结束，libjpeg-turbo 严格模式也报告相同问题。Linux 由解码报错变为识别出 114 个文字区域，34 个答案字段中 32 个读对，31 个文字和位置均符合标注。其余 49 页的 Linux 输出逐字节相同。Chromium 旧版用浏览器解码该页，字符错误率为 46.36%，使用完整扫描恢复后为 26.62%。修复后的 Linux、Chromium 和 WebKit 在该页的文字、行框和词框一致。发行验收合成一张最后一段扫描提前结束的 JPEG，检查解码尺寸、识别结果和词框。 [XFUND 原图](https://github.com/doc-analysis/XFUND/releases/tag/v1.0) · [发行验收](../tools/check_release.sh)

## HierText 全量回归

在发行归档中的 CLI 用两种预设跑完全部 1,634 张图。Ocrs 为相同清单和固定模型的存档输出。全量包含工程调优用过的页，按标注数组拼接参考文本。HierText 文档明确指出行列表可能偏离实际阅读顺序。下表按 NFC 和空白归一化，单字符规范化与旧报告有细微差别。 [HierText 标注说明](https://github.com/google-research-datasets/hiertext#annotations)

| 指标 | 快速预设 | 文档预设 | Ocrs |
| --- | ---: | ---: | ---: |
| 字符错误率 | 69.22% | 64.13% | 69.05% |
| 每页字符错误率中位数 | 72.91% | 68.51% | 72.48% |
| 字符错误率 ≤10% 的页数 | 11 | 14 | 1 |
| 无文本输出的页数 | 38 | 7 | 0 |
| 文本和位置均正确的词 / 158,417 | 59,477 | 80,582 | 65,863 |
| 文本和位置均正确的词召回率 | 37.54% | 50.87% | 41.58% |

用 v0.1.1 复跑文档模式的七张空结果页，默认配置再次返回空结果。启用 `--orientation-model PP-LCNet_x1_0_doc_ori.onnx` 后，三张图输出了文字。三张的整页字符错误率分别为 74.56%、78.45% 和 58.79%，其余四张依然为空。单独设置 `MOONBIT_OCR_STRIP_HEIGHT=0` 使用整图检测，可在五张图上得到文字，其中最低字符错误率为 33.33%。这些数据用于定位失败原因，前表保留默认配置的全量成绩。可用同一批次清单筛出 `regions` 为空的图片，再用上述参数复跑。 [方向模型的获取方法](../tools/fetch_models.mbtx)

### 0.35.0 全量复测

在相同的 1,634 张 HierText 测试图上复跑 v0.35.0 的 Linux 发行包，均使用随包的 PP-OCRv6 Tiny。比较 `--preset document --words` 和额外加上 `--recover-sideways` 的配置。Ocrs 沿用上表的文字和词框存档。词框计分要求词文字完全相同，且边界框交并比至少为 0.5，一对一匹配。

| 指标 | 0.35.0 文档预设 | 0.35.0 开启恢复 | Ocrs 存档 |
| --- | ---: | ---: | ---: |
| 无文本输出的图片 | 7 | 1 | 0 |
| 有标注词、且无任何正确定位词的图片 | 59 | 36 | 82 |
| 文字和位置均正确的词（共 158,417 个） | 80,582 | 81,504 | 65,863 |
| 文字和位置均正确的词召回率 | 50.87% | 51.45% | 41.58% |
| 整页字符错误率 | 64.13% | 63.81% | 69.05% |
| 单页字符错误率中位数 | 68.51% | 68.34% | 72.48% |

两种 MoonGlyph OCR 配置均完成全部图片，没有解码或推理报错。开启恢复后有 25 张图的结果变化，按该集标注顺序计算，25 张的字符编辑数均下降，共减少 3,019 次编辑。剩余空结果图 `08604d1f619f30d3.jpg` 的标注只有一个低对比度短词。Ocrs 在该图输出六个片段，文字和位置均匹配的词为 0。

以相同顺序准备以下清单。`ocrs.ndjson` 由带 `OCR_BENCH_WORDS=1 OCR_BENCH_LAYOUT=1` 的 Ocrs 运行器输出，包含 `word_regions`。布局评测工具的 `exact_text.moonbit.unmatched_pages` 和 `exact_text.ocrs.unmatched_pages` 按有参考词的图片计数。

```sh
moon run benchmarks/hiertext_manifest.mbtx test.json /path/to/hiertext/test > cases.json
jq 'map(.image)' cases.json > paths.json
"$NATIVE" --preset document --words --batch paths.json > default.ndjson
"$NATIVE" --preset document --words --recover-sideways --batch paths.json > recover.ndjson
python3 benchmarks/release_scores.py cases.json default=default.ndjson recover=recover.ndjson ocrs=ocrs.ndjson
for mode in default recover; do
  python3 benchmarks/word_layout.py test.json cases.json "$mode.ndjson" ocrs.ndjson "$mode-words"
  moon run --target native src/cmd/compare -- --layout-resident \
    "$mode-words/cases.json" "$mode-words/moon.ndjson" "$mode-words/ocrs.ndjson" --exact-text
done
```

### Tiny 与 Small 检测器对照

在 v0.35.0 的 Linux 发行包上，只替换检测器，识别器均使用同一份 PP-OCRv6 Tiny。两边均开启 `--recover-sideways --words`。HierText 和 ADIP-DocLayNet-English 用 `document` 预设，XFUND 用 `form`。英文与中文表单是与街景不同的两组确认样本。

| 指标 | Tiny 检测器 | Small 检测器 |
| --- | ---: | ---: |
| HierText，1,634 张，文字和位置均正确的词 | 81,504 | 84,085 |
| HierText，正确定位词召回率 | 51.45% | 53.08% |
| HierText，无任何正确定位词的图片 | 36 | 31 |
| HierText，无文本输出的图片 | 1 | 3 |
| HierText，整页字符错误率 | 63.81% | 64.01% |
| 英文文档，12 页，整页字符错误率 | 15.43% | 15.46% |
| 中文表单，25 页，整页字符错误率 | 36.49% | 36.65% |
| 中文表单，文字和位置均正确的答案字段（共 898 个） | 511 | 507 |

在 Tiny 未能正确定位任何词的 36 张图上，Small 让其中 14 张至少读对并定位了一个词。两套检测器各自都有擅长的图片。对 24 张无文字控制图，Tiny 有 6 张输出文字，Small 有 7 张。Small 的定位收益应结合整页转录与误报一起判断。 [原始无文字控制图说明](#横置页面重试)

英文和中文各按本组固定的一个逻辑核交替运行三轮，计入进程与模型初始化，每种配置三轮输出一致。主机为 Intel Core Ultra 9 285K，其他评测与部分轮次同时运行。下表为各组三轮中位数。

| 批处理指标 | Tiny 检测器 | Small 检测器 |
| --- | ---: | ---: |
| 英文 12 页，耗时 | 29.28 s | 36.47 s |
| 英文 12 页，进程峰值 RSS | 116 MiB | 151 MiB |
| 中文 25 页，耗时 | 57.31 s | 102.61 s |
| 中文 25 页，进程峰值 RSS | 312 MiB | 345 MiB |

Tiny 是默认配置，适合要控制内存和响应时间的批处理与网页应用。对更重视街景词框召回或整页手稿的任务，可按需选择 Small。将权重放在网页应用的同源静态目录后，JavaScript 用 `detector: "/models/PP-OCRv6_det_small.onnx"`，MoonBit 用 `detector_url="/models/PP-OCRv6_det_small.onnx"`。用 Small 在 Linux 和 Chromium 复测 8 张图，其中 7 张的文字、行框和词框完全一致。另 1 张表单的 65 个文字区域中有 1 个区域的文字和坐标有差异。 [整页手稿实测](DOCUMENTS.md#英文整页手稿) · [Small 权重](https://github.com/V1GreenSummer/MoonGlyph-OCR/releases/tag/v0.35.0)

```sh
"$NATIVE" --preset document --recover-sideways --words \
  --detector-model ./PP-OCRv6_det_small.onnx --batch paths.json > small.ndjson
python3 benchmarks/release_scores.py cases.json tiny=recover.ndjson small=small.ndjson
```

沿用上一节的词框评测命令，将 `recover.ndjson` 换成 `small.ndjson` 可复跑街景定位结果。中文表单使用同样的批处理命令，将预设换为 `form`。

### 空结果重试

v0.3.0 提供可选的 `--recover-empty`。快速预设首轮为空时，用分条检测补扫小字。文档预设实际执行分条且首轮为空时，补一次整图检测。重试只保留置信度至少为 0.70 且至少含两个文字字符的结果。网页应用可设置 JavaScript 的 `recoverEmpty: true` 或 MoonBit `Engine::open` 的 `recover_empty=true`。

用同一 HierText 清单中两种预设返回空结果的图片，分别在 Linux CLI 和 Chromium 复跑。空转录的字符错误率为 100%。这组记录衡量失败样本上恢复了多少文字。

| 指标，两端计分一致 | `fast` 的空结果样本 | `document` 的空结果样本 |
| --- | ---: | ---: |
| 重试后返回文字的图片 | 24 / 38 | 2 / 7 |
| 重试后字符错误率 | 83.67% | 99.17% |
| 两端转录逐图一致 | 37 / 38 | 7 / 7 |

另外对 20 张已有文字输出的 HierText 图片和 24 张无文字合成图，用开关前后两种方式复跑 Linux CLI。两批的逐图输出一致，合成图中已有的四张误报也保持一致。复跑时，从两种预设各自的基线日志筛出 `regions` 为空的图片路径。

```sh
"$NATIVE" --preset fast --recover-empty --words --batch fast-empty.json > recovery-fast.ndjson
"$NATIVE" --preset document --recover-empty --words --batch document-empty.json > recovery-document.ndjson
```

### 横置页面重试

自 v0.24.0 起，`document` 和 `form` 在 `--recover-empty` 的原方向重试仍为空时，分别尝试向左和向右转 90°。两次使用同一套检测和识别权重，高置信度字符明显更多的一侧才成为结果。行框和词框都映回输入图。可用既有的 `recoverEmpty: true` 或 `recover_empty=true` 调用。手动旋转、方向模型和分块检测继续走各自的识别路径。

用 PP-OCRv6 Tiny 对比 v0.23.0 和 v0.24.0，均启用空结果重试。24 张横置验证图来自 HierText 布局确认集和 XFUND 中文确认集，各取前 12 张，排除前述 7 张历史空结果图片，缩放到长边至多 1800 像素并交替左右旋转。8 张合成图使用 4 种字号和 2 种页宽，单独检查文字和坐标。

| 输入与指标 | v0.23.0 | v0.24.0 |
| --- | ---: | ---: |
| HierText 历史空结果，有文字的页数 | 2 / 7 | 5 / 7 |
| 同组整批字符错误率 | 99.17% | 70.08% |
| 同组字符覆盖率，忽略顺序 | 1.23% | 73.19% |
| 横置验证图，有文字的页数 | 23 / 24 | 24 / 24 |
| 同组整批字符错误率 | 97.82% | 94.58% |
| 合成横置图，6 行均正确的页数 | 0 / 8 | 8 / 8 |

20 张已有识别结果的正向控制图和 24 张无文字控制图逐张输出一致，包含无文字控制中旧版已有的 6 张误报。在历史失败、横置、正向和无文字样本中抽取 19 张用 Chromium Worker 复测，返回的文字、行框和词框与 Linux 一致。横置验证集中，多数图片首轮已有短文本，所以本轮主要改善空结果。 Linux 上将进程绑定到同一个逻辑核，交替跑三轮含初始化的 7 图批处理，空结果组耗时中位数从 4.18 秒增至 7.99 秒。复跑历史样本时可沿用上一节的 `document-empty.json`。发行校验脚本生成一张 6 行的横置合成图，并检查 Linux 和浏览器识别与坐标回映。

### 空结果小图的放大重试

从 v0.32.0 起，文档和表单启用空结果重试时，如果已有的检测和方向重试仍为空，小图会放大两倍再做一次整图检测。只有放大后的长边能放入当前检测尺寸上限时才执行。结果沿用空结果重试的置信度门槛，行框和词框换算回输入图。在网页应用中沿用 `recover_empty=true` 或 `recoverEmpty: true`。

用同样的 PP-OCRv6 Tiny 权重和 `--recover-sideways` 对比两个构建。除历史七张外，原始小图取 HierText 测试集中长边不超过 896 像素、有文字标注的 242 张。另从原清单索引 11 起每隔 23 张取图，保留文字标注并将长边缩到最多 320 像素，得到 71 张缩略图。两个分组均排除历史七张。 [HierText 测试集](https://github.com/google-research-datasets/hiertext#dataset-description)

| 输入与指标 | v0.31.0 | 放大重试 |
| --- | ---: | ---: |
| 历史七张，有文字输出 | 5 / 7 | 6 / 7 |
| 历史七张，字符编辑数 | 1,176 | 1,159 |
| 71 张缩略图，空结果 | 17 | 9 |
| 71 张缩略图，字符编辑数 | 35,393 | 35,291 |
| 71 张缩略图，文字和位置均正确的词（共 6,305 个） | 224 | 233 |
| 242 张原始小图，空结果 | 0 | 0 |
| 24 张无文字控制图，有输出 | 6 | 6 |

词框计分将标注坐标按源图至缩略图的尺寸比率换算，要求词文字完全相等且交并比 ≥ 0.5。艺术字图恢复了 `FIND` 和 `NO`。远处反光标牌依然为空。242 张原始小图和 24 张无文字控制图的 JSON 输出逐图一致。Linux 和 Chromium 在九张新增文本的真实样本及一张合成小字图上输出相同的文本、行框和词框。发行验收使用 360 × 224 像素的合成图，核对 `Open Gate` 和原图内坐标。

```sh
python3 benchmarks/hiertext_thumbnails.py hiertext-full-manifest.json document-empty.json .assets/hiertext-small
/path/to/baseline/moonglyph-ocr --preset document --recover-sideways --words \
  --batch .assets/hiertext-small/thumb-paths.json > base.ndjson
/path/to/candidate/moonglyph-ocr --preset document --recover-sideways --words \
  --batch .assets/hiertext-small/thumb-paths.json > retry.ndjson
python3 benchmarks/release_scores.py .assets/hiertext-small/thumb-cases.json base=base.ndjson retry=retry.ndjson
```

### 空白页与小图重试开销

v0.33.0 在文字 OCR 中直接返回纯色或全透明图像的空结果。多页 PDF 里的空白页保留页码、渲染尺寸和空的 `regions`。仍需放大重试时，双三次插值只缓存当前用到的四行水平中间数据。以 768 × 512 输入为例，这部分缓存从 12 MiB 降到 96 KiB，放大图的像素与原实现一致。

在 Intel Core Ultra 9 285K 的 Linux 主机上使用 PP-OCRv6 Tiny、`document` 预设和横置恢复，与 v0.32.0 交替测试各三次，表中取中位数。Linux CLI 绑定单逻辑核，计入进程启动、模型初始化和 PDF 渲染。桌面 Chromium 156 绑定两个逻辑核，用已加载的 OCR 模型开始计时，包含文件加载、解码和识别，PDF 还计入逐页渲染。

| 输入与指标 | v0.32.0 | v0.33.0 |
| --- | ---: | ---: |
| Linux CLI，五页合成 PDF（两页文字、三页纯色），总耗时 | 6.17 s | 0.63 s |
| 同一 Linux PDF 任务，进程峰值 RSS | 464 MiB | 99 MiB |
| Chromium，同一份五页 PDF，总耗时 | 9.76 s | 1.15 s |
| 同一 Chromium PDF 任务，浏览器进程组峰值 PSS | 854 MiB | 501 MiB |
| Chromium，768 × 512 纯色图，单次耗时 | 2.47 s | 0.089 s |
| 同一 Chromium 任务，浏览器进程组峰值 PSS | 604 MiB | 454 MiB |
| Chromium，同尺寸图，仅最后一个像素颜色不同，单次耗时 | 2.73 s | 2.41 s |

两端都按 896 像素长边渲染 PDF。Linux 分页 JSON 逐字节一致，Chromium 逐页结果也一致。上一节的 71 张真实缩略图在 Linux 上输出逐字节一致，另在 Chromium 复测十张放大恢复的图，文字、行框和词框与原版一致。Linux 与浏览器的发行验收各使用一个三页 PDF，检查空白页两侧的正文、页码和空结果。 [验收用例](../tools/check_release.sh) · [内存采样](web_host.mjs)

### 低置信度页面的方向恢复

v0.25.0 增加了 `--recover-sideways`。它包含空结果重试，并允许在文档或表单仅有少量高置信度文字时尝试左右各转 90°。旋转结果需要达到最低识别量，明显强于反向结果，并至少拥有原方向四倍的加权证据，才会替换整页结果。JavaScript 使用 `recoverSideways: true`，MoonBit 使用 `@browser.Engine::open(..., preset=Document, recover_sideways=true)`。行框和词框仍使用输入图的像素坐标。

从 HierText 布局确认集和 XFUND 中文确认集分别取第 13 至 24 张，与上节的前 12 张错开。将图片缩放到长边至多 1800 像素，每种保留正向图和交替旋转后的副本。同一 PP-OCRv6 Tiny 模型在 Linux 上对比两个重试选项。

| 样本 | 数量 | 空结果重试 CER | 低置信度方向恢复 CER | 字符错误有减少的页数 |
| --- | ---: | ---: | ---: | ---: |
| 横置确认图 | 24 | 97.81% | 51.47% | 21 |
| 同批图的正向版本 | 24 | 47.30% | 47.30% | 0 |
| 正向短文本合成图 | 12 | 0.00% | 0.00% | 0 |
| HierText 低置信度开发图 | 49 | 96.86% | 79.98% | 19 |

横置确认图的字符覆盖率由 3.31% 提升至 83.44%。正向版本、短文本和 24 张无文字控制图的输出逐条一致。另取 20 张图在 Chromium Worker 复测，文字、行框和词框均与 Linux 一致。发行校验使用一张横置正文叠有正向短标记的合成图，检查空结果重试保留短标记、方向恢复读取正文及坐标回映。该模式选择整页方向，适用于文字主体方向统一的页面。

```sh
"$NATIVE" --preset document --recover-empty --words --batch sideways.json > empty.ndjson
"$NATIVE" --preset document --recover-sideways --words --batch sideways.json > sideways.ndjson
```

### 方向重试的检测开销

v0.26.0 对启用 `--recover-sideways` 的大图先做一次低分辨率整页检测，最多选六个较宽的文字框，在两个方向识别同一组文字。试读和正式识别都支持同一方向时，只对该方向做高分辨率识别。证据不足时，仍用两次高分辨率识别比较方向。

另取 24 张确认图，包含 HierText 布局确认集第 25 至 36 张和 XFUND 中文另一分组的前 12 张。统一缩放至长边至多 1800 像素，交替向左或向右旋转，并保留正向版本。使用 PP-OCRv6 Tiny 对比 v0.25.0 和 v0.26.0，两版均启用 `--recover-sideways --words`。横置图中有 8 张走了提前确认路径，48 张正向与横置图的 Linux 输出逐条一致。另有 141 张开发图和控制图的输出一致。Chromium Worker 的 34 张对照图逐条一致。

在 HierText 全量 1,634 张图上，9 张提前确认方向，两版输出逐条一致。发行回归覆盖提前确认后的正文与原图词框。复跑耗时时，可用上一节的批处理命令在固定逻辑核上交替运行两版，分别记录整批耗时。

历史 RDTAG 第二批的 99.72% 对 97.57% 只计双方正确定位加识别的 619 / 8,050 个词。23 / 30 页有可计词对，最大三页占约 62.1%。两批 RDTAG 的源书刊重叠，适合作为版面回归。 [词框与阅读顺序历史](README.md#rdtag-文档阅读顺序)

## 真实中日韩文档

中、日文使用 XFUND v1.0 的验证表单各 25 页。韩文使用 KoOCR-Bench v2 中韩国政府公报和 KDI 报告，每一来源取一页，再按 ID 排序抽取 31 页。三个子集有 18、15 和 17 页的参考文本同时含 ASCII 字母。英语和对应语言包一同用于 Tesseract 5.5.5 的全页自动分割模式 `--psm 3`。MoonGlyph OCR 用文档预设、完整 ORT 1.30.0 和语言对应的 PP-OCRv5 识别模型。 [XFUND](https://github.com/doc-analysis/XFUND/releases/tag/v1.0) · [KoOCR-Bench v2](https://huggingface.co/datasets/schift-io/koocr-bench-v2) · [Tesseract 语种权重](https://github.com/tesseract-ocr/tessdata_fast/tree/4.1.0)

| 语料 | MoonGlyph OCR CER | Tesseract CER | MoonGlyph OCR 字符覆盖 | Tesseract 字符覆盖 |
| --- | ---: | ---: | ---: | ---: |
| XFUND 中文 25 页 | 62.46% | 56.63% | 93.99% | 83.98% |
| XFUND 日文 25 页 | 37.97% | 44.35% | 91.11% | 87.05% |
| KoOCR-Bench 韩文 31 页 | 42.09% | 44.38% | 97.64% | 79.56% |

XFUND 的整页参考按标注字段顺序拼接，字段顺序可能与视觉上的阅读顺序不同。字符覆盖忽略空白和先后顺序，以同一页内相同字符的最小出现次数计数，可能把错位或落在别处的字符计入。整页中文转录在这组表单上仍由 Tesseract 领先，三组均有较大绝对错误率。语言权重由调用方按已知语种选择，未验证自动识别语种。

## 复跑

在干净工作区使用固定 MoonBit 工具链，按发行检查流程安装已固定的 npm 与 Python 依赖，验证至少一张真实推理图片和坏输入处理。检查流程构建完整 ONNX Runtime 发行包，包含项目和第三方许可及 SHA-256 清单。可单独利用原生和 Web 打包脚本把 [历史基准所述的精简运行时](README.md#linux-精简推理库) 和对应的 ORT 权重放入更小的归档。

```sh
sudo apt-get install poppler-utils
python -m pip install 'onnxruntime==1.30.0' 'onnx==1.23.2' 'Pillow==12.2.0' 'rapidfuzz==3.14.3'
npm install --prefix .assets/ci --omit=optional --save-exact onnxruntime-web@1.30.0 playwright-core@1.65.1 pdfjs-dist@6.5.438
node .assets/ci/node_modules/playwright-core/cli.js install chromium
sh tools/check_release.sh .assets/ci

python benchmarks/independent_pages.py en .assets/release-en
python benchmarks/independent_pages.py en .assets/release-en-confirm \
  --exclude-english .assets/release-en/cases.json
python benchmarks/independent_pages.py ko .assets/release-ko
# 将 XFUND 的 zh.val.json / zh.val.zip 和 ja.val.json / ja.val.zip 放入 .assets/xfund
python benchmarks/independent_pages.py zh .assets/release-zh --xfund .assets/xfund
python benchmarks/independent_pages.py ja .assets/release-ja --xfund .assets/xfund

NATIVE=.assets/ci/native-package/moonglyph-ocr-linux-x86_64/moonglyph-ocr
"$NATIVE" --words --batch .assets/release-en/paths.json > moon-document.ndjson
"$NATIVE" --preset fast --words --batch .assets/release-en/paths.json > moon-fast.ndjson
env RTEN_NUM_THREADS=1 RAYON_NUM_THREADS=1 OCR_BENCH_LAYOUT=1 OCR_BENCH_WORDS=1 \
  /path/to/ocrs_warm /path/to/ocrs-det.onnx /path/to/ocrs-rec.onnx \
  .assets/release-en/cases.json 1 > ocrs.ndjson
python benchmarks/release_scores.py .assets/release-en/cases.json \
  document=moon-document.ndjson fast=moon-fast.ndjson ocrs=ocrs.ndjson
```

用 `benchmarks/native_cold.py` 和 `benchmarks/web_cold.mjs` 复跑冷请求，传给两个工具的清单均取英文清单每类第一项。主表计时使用当轮精简发行包。语言对照在完整 Runtime 上使用 `tools/fetch_models.mbtx --with-east-asian` 获取的权重，CLI 参数为 `--model RUNTIME DETECTOR RECOGNIZER --preset document --words --batch paths.json`。装好对应的 Tesseract 语种包后，用 `benchmarks/tesseract_baseline.py` 生成基线日志，再把两个日志传给 `release_scores.py`。

项目以 GitHub Actions 工作流记录这些常规发行检查。精简包仍需要单独构建对应的精简运行时。Linux 精简包当前的最低要求为 `GLIBC_2.38` 和 `GLIBCXX_3.4.31`，完整运行时包为 `GLIBC_2.34` 和 `GLIBCXX_3.4.22`。完整包已在 Debian 12 容器中实际识别图片。

| 归档，MiB | 精简运行时 | 完整运行时 |
| --- | ---: | ---: |
| Linux x86-64 | 7.72 | 16.77 |
| 浏览器 | 6.50 | 9.22 |

干净检出已跑通三套各 44 项测试、从空目录下载权重和完整运行时发行检查。模型服务的备用下载路径也通过故障注入和权重摘要校验。构建命令故障注入分别覆盖非零退出的编译、WASM 优化和原生补丁。发行检查还验证超限 GIF、64 MiB 以上的编码输入、批次内单页失败后的继续处理，以及浏览器从本地归档识别。精简浏览器包在 Chromium、Firefox 和 WebKit 验证。以同一批编译产物重复打包，两个精简归档的 SHA-256 均一致。不同检出路径重新编译所得的完整归档具有不同摘要。
