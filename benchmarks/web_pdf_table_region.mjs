import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import { resolve } from "node:path";
import { withBrowser, measureBrowserPss } from "./web_host.mjs";

const [modules, chrome, baseline, candidate, model, pdf, manifest, repetitions = "1"] = process.argv.slice(2);
const rounds = Number(repetitions);
if (!manifest || !Number.isInteger(rounds) || rounds < 1) {
  throw new Error("Usage: node benchmarks/web_pdf_table_region.mjs MODULES CHROMIUM BASELINE_WEB CANDIDATE_WEB TABLE_MODEL PDF MANIFEST [ROUNDS]");
}
const measureMemory = process.env.MOONBIT_OCR_WEB_MEASURE_PSS === "1";
const inputs = JSON.parse(await readFile(manifest, "utf8"));
assert.ok(Array.isArray(inputs) && inputs.length > 0);
const names = [
  "browser.mjs", "ocr-worker.mjs", "ocr.mjs", "vision.mjs", "onnx-metadata.mjs", "ort.wasm.min.mjs",
  "ort-wasm-simd-threaded.mjs", "ort-wasm-simd-threaded.wasm",
  "models/PP-OCRv6_det_tiny.ort", "models/PP-OCRv6_rec_tiny.ort",
  "pdfjs/pdf.mjs", "pdfjs/pdf.worker.mjs",
];
const index = { baseline, candidate };
const observations = { baseline: [], candidate: [] };
let expected;
for (let round = 0; round < rounds; round++) {
  for (const mode of round % 2 ? ["candidate", "baseline"] : ["baseline", "candidate"]) {
    const routes = new Map(names.map(name => ["/" + name, resolve(index[mode], name)]));
    routes.set("/table.onnx", resolve(model));
    routes.set("/document.pdf", resolve(pdf));
    const result = await withBrowser(modules, chrome, routes, async page => {
      await page.evaluate(async () => {
        const send = Worker.prototype.postMessage;
        globalThis.tablePixelBytes = [];
        Worker.prototype.postMessage = function (message, ...args) {
          if (message.method === "table-pixels") tablePixelBytes.push(message.input.image.data.byteLength);
          return send.call(this, message, ...args);
        };
        const { createBrowserOcr } = await import("/browser.mjs");
        globalThis.engine = await createBrowserOcr({ preset: "form", tableModel: "/table.onnx" });
      });
      try {
        const work = () => page.evaluate(async (inputs) => {
          const start = performance.now();
          const tables = [];
          for (const input of inputs) {
            tables.push(await engine.recognizePdfTable("/document.pdf", {
              ...input, pdfModuleUrl: "/pdfjs/pdf.mjs", pdfWorkerUrl: "/pdfjs/pdf.worker.mjs",
            }));
          }
          return { tables, elapsed_ms: performance.now() - start, pixel_bytes: tablePixelBytes };
        }, inputs);
        return measureMemory ? await measureBrowserPss(page, work) : { records: await work() };
      } finally {
        await page.evaluate(() => engine.close());
      }
    });
    const { records: { tables, ...stats }, memory: pss } = result;
    expected ??= tables;
    assert.deepEqual(tables, expected);
    assert.ok(tables.every(page => page.table.cells.length > 0));
    observations[mode].push({ ...stats, ...pss });
  }
}
console.log(JSON.stringify({
  pages: inputs.length,
  cells: expected.reduce((sum, page) => sum + page.table.cells.length, 0),
  ...observations,
}, null, 2));
