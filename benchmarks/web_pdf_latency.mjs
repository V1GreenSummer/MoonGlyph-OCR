import { resolve } from "node:path";
import { measureBrowserPss, withBrowser } from "./web_host.mjs";

const [, , modules, browser, baseline, candidate, sample, repetitions = "3", preset = "document"] = process.argv;
const count = Number(repetitions);
if (!sample || !Number.isInteger(count) || count < 1 || !["fast", "document", "form"].includes(preset)) {
  throw new Error("Usage: web_pdf_latency.mjs MODULES BROWSER|- BASELINE_SITE|- CANDIDATE_SITE PDF [REPETITIONS] [PRESET]");
}

async function trial(site) {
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
    const measure = () => page.evaluate(async preset => {
      const { createBrowserOcr } = await import("/ocr/browser.mjs");
      const engine = await createBrowserOcr({ preset, words: true });
      const longTasks = [];
      const supportsLongTasks = PerformanceObserver.supportedEntryTypes.includes("longtask");
      const observer = new PerformanceObserver(list => longTasks.push(...list.getEntries().map(task => task.duration)));
      if (supportsLongTasks) observer.observe({ type: "longtask" });
      let firstPage;
      const start = performance.now();
      try {
        const pages = await engine.recognizePdf("/sample.pdf", {
          pdfModuleUrl: "/ocr/pdfjs/pdf.mjs",
          pdfWorkerUrl: "/ocr/pdfjs/pdf.worker.mjs",
          includePreview: true,
          onPage() { firstPage ??= performance.now() - start; },
        });
        const total = performance.now() - start;
        await new Promise(done => setTimeout(done, 50));
        return {
          first_page_ms: firstPage,
          total_ms: total,
          page_text: pages.map(page => page.regions.map(region => region.text).join("\n")),
          main_thread_long_tasks_ms: supportsLongTasks ? longTasks : null,
        };
      } finally {
        observer.disconnect();
        await engine.close();
      }
    }, preset);
    if (process.env.MOONBIT_OCR_WEB_MEASURE_PSS !== "1") return measure();
    const { records, memory } = await measureBrowserPss(page, measure);
    return { ...records, memory };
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
    results[label].push(await trial(site));
  }
}
console.log(JSON.stringify(results, null, 2));
