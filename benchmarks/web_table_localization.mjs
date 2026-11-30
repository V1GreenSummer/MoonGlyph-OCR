import { readFile, writeFile } from "node:fs/promises";
import { join, resolve } from "node:path";
import { withBrowser } from "./web_host.mjs";

const [, , modules, executable, bundle, cases, structure, detector, output] = process.argv;
if (!output) {
  throw new Error("Usage: web_table_localization.mjs NODE_MODULES BROWSER|- BUNDLE CASES STRUCTURE DETECTOR|- OUTPUT");
}
const pages = JSON.parse(await readFile(cases, "utf8"));
if (!pages.length) throw new Error("The case manifest must contain at least one page");
const cropped = detector === "-";
const routes = new Map([["/structure.onnx", resolve(structure)]]);
if (!cropped) routes.set("/detector.onnx", resolve(detector));
for (const asset of [
  "browser.mjs", "ocr-worker.mjs", "vision.mjs", "ocr.mjs", "onnx-metadata.mjs",
  "ort.wasm.min.mjs", "ort-wasm-simd-threaded.mjs", "ort-wasm-simd-threaded.wasm",
  "models/PP-OCRv6_det_tiny.ort", "models/PP-OCRv6_rec_tiny.ort",
]) {
  routes.set("/ocr/" + asset, resolve(join(bundle, asset)));
}
const inputs = pages.map(({ image, offset }) => {
  const url = "/cases/" + offset + (cropped ? ".png" : ".jpg");
  routes.set(url, resolve(image));
  return { url, offset };
});
const results = await withBrowser(resolve(modules), executable, routes, page => page.evaluate(async ({ inputs, cropped }) => {
  const { createBrowserOcr } = await import("/ocr/browser.mjs");
  const engine = await createBrowserOcr({
    preset: "form", tableModel: "/structure.onnx",
    ...(!cropped && { tableDetectorModel: "/detector.onnx" }),
  });
  try {
    const recognize = cropped
      ? url => engine.recognizeTable(url)
      : url => engine.recognizeTables(url);
    await recognize(inputs[0].url);
    const results = [];
    for (const { offset, url } of inputs) {
      const start = performance.now();
      const result = await recognize(url);
      results.push({
        offset, elapsed_ms: performance.now() - start,
        ...(cropped ? { table: result } : { tables: result }),
      });
    }
    return results;
  } finally {
    await engine.close();
  }
}, { inputs, cropped }));
await writeFile(output, JSON.stringify(results) + "\n");
console.log(`Recorded ${results.length} pages`);
