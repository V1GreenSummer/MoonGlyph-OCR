import { resolve } from "node:path";
import { measureBrowserPss, withBrowser } from "./web_host.mjs";

const [, , modules, browser, baseline, candidate, sample, repetitions = "3", preset = "document", edge = "2400"] = process.argv;
const count = Number(repetitions);
const rasterLongEdge = Number(edge);
const candidatePreview = Number(process.env.MOONBIT_OCR_PDF_PREVIEW_LONG_EDGE ?? edge);
const compareTextLayer = process.env.MOONBIT_OCR_PDF_COMPARE_TEXT_LAYER === "1";
const compareStreaming = process.env.MOONBIT_OCR_PDF_COMPARE_STREAM === "1";
const measureHeap = process.env.MOONBIT_OCR_PDF_MEASURE_HEAP === "1";
if (!sample || !Number.isInteger(count) || count < 1 || !["fast", "document", "form"].includes(preset) ||
    !Number.isInteger(rasterLongEdge) || rasterLongEdge < 320 || rasterLongEdge > 2400 ||
    !Number.isInteger(candidatePreview) || candidatePreview < 1 || candidatePreview > 2400) {
  throw new Error("Usage: web_pdf_latency.mjs MODULES BROWSER|- BASELINE_SITE|- CANDIDATE_SITE PDF [REPETITIONS] [PRESET] [CANDIDATE_RASTER_LONG_EDGE]");
}

async function trial(site, size, previewSize, preferTextLayer, collectPages) {
  const routes = new Map([
    ["/sample.pdf", resolve(sample)],
    ...[
      "browser.mjs", "ocr-worker.mjs", "vision.mjs", "ocr.mjs", "onnx-metadata.mjs", "ort.wasm.min.mjs",
      "ort-wasm-simd-threaded.mjs", "ort-wasm-simd-threaded.wasm",
      "models/PP-OCRv6_det_tiny.ort", "models/PP-OCRv6_rec_tiny.ort",
      "pdfjs/pdf.mjs", "pdfjs/pdf.worker.mjs",
    ].map(asset => ["/ocr/" + asset, resolve(site, "ocr", asset)]),
  ]);
  return withBrowser(resolve(modules), browser, routes, async page => {
    const cdp = measureHeap ? await page.context().newCDPSession(page) : undefined;
    const pageHeap = [];
    if (cdp) {
      await page.exposeFunction("samplePdfHeap", async (pageNumber) => {
        await cdp.send("HeapProfiler.collectGarbage");
        const { usedSize } = await cdp.send("Runtime.getHeapUsage");
        pageHeap.push({ page: pageNumber, used_bytes: usedSize });
      });
    }
    const measure = () => page.evaluate(async ({
      preset, size, previewSize, compareTextLayer, preferTextLayer, collectPages, measureHeap,
    }) => {
      const { createBrowserOcr } = await import("/ocr/browser.mjs");
      const engine = await createBrowserOcr({ preset, words: !compareTextLayer });
      const longTasks = [];
      const supportsLongTasks = PerformanceObserver.supportedEntryTypes.includes("longtask");
      const observer = new PerformanceObserver(list => longTasks.push(...list.getEntries().map(task => task.duration)));
      if (supportsLongTasks) observer.observe({ type: "longtask" });
      let firstPage;
      let previewBytes = 0;
      const pageSizes = [];
      const pageText = [];
      const start = performance.now();
      try {
        const pages = await engine.recognizePdf("/sample.pdf", {
          pdfModuleUrl: "/ocr/pdfjs/pdf.mjs",
          pdfWorkerUrl: "/ocr/pdfjs/pdf.worker.mjs",
          rasterLongEdge: size,
          includePreview: true,
          previewLongEdge: previewSize,
          collectPages,
          ...(preferTextLayer ? { preferTextLayer } : {}),
          onPage({ page, width, height, regions }, preview) {
            firstPage ??= performance.now() - start;
            previewBytes += preview?.size ?? 0;
            pageSizes.push([width, height]);
            pageText.push(regions.map(region => region.text).join("\n"));
            if (measureHeap) return window.samplePdfHeap(page);
          },
        });
        const total = performance.now() - start;
        await new Promise(done => setTimeout(done, 50));
        return {
          first_page_ms: firstPage,
          total_ms: total,
          preview_bytes: previewBytes,
          page_sizes: pageSizes,
          page_text: pageText,
          returned_pages: pages.length,
          main_thread_long_tasks_ms: supportsLongTasks ? longTasks : null,
        };
      } finally {
        observer.disconnect();
        await engine.close();
      }
    }, { preset, size, previewSize, compareTextLayer, preferTextLayer, collectPages, measureHeap });
    try {
      const { records, memory } = process.env.MOONBIT_OCR_WEB_MEASURE_PSS === "1" ?
        await measureBrowserPss(page, measure) : { records: await measure() };
      return { ...records, memory, ...(cdp ? { page_heap: pageHeap } : {}) };
    } finally {
      await cdp?.detach();
    }
  });
}

const results = { baseline: [], candidate: [] };
for (let repeat = 0; repeat < count; repeat++) {
  const builds = [["candidate", candidate]];
  if (baseline !== "-") {
    if (repeat % 2) builds.push(["baseline", baseline]);
    else builds.unshift(["baseline", baseline]);
  }
  for (const [label, site] of builds) {
    const candidateTrial = label === "candidate";
    const controlled = candidateTrial || compareTextLayer || compareStreaming;
    results[label].push(await trial(site, controlled ? rasterLongEdge : 2400,
      controlled ? candidatePreview : 2400, candidateTrial && compareTextLayer,
      !(candidateTrial && compareStreaming)));
  }
}
console.log(JSON.stringify(results, null, 2));
