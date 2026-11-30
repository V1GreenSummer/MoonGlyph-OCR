import assert from "node:assert/strict";
import { resolve } from "node:path";
import { measureBrowserPss, withBrowser } from "./web_host.mjs";

const [, , modules, browser, baseline, candidate, image, repetitions = "3"] = process.argv;
const count = Number(repetitions);
const preset = process.env.MOONBIT_OCR_WEB_MOONGLYPH_PRESET ?? "document";
if (!image || !Number.isInteger(count) || count < 1 || count > 10) {
  throw new Error("Usage: web_image_memory.mjs NODE_MODULES BROWSER|- BASELINE_WEB CANDIDATE_WEB IMAGE [REPETITIONS]");
}
if (process.platform !== "linux" || (process.env.MOONBIT_OCR_TEST_BROWSER ?? "chromium") !== "chromium") {
  throw new Error("PSS sampling requires Chromium on Linux");
}

async function trial(bundle) {
  const paths = [
    "browser.mjs", "ocr-worker.mjs", "ocr.mjs", "vision.mjs", "onnx-metadata.mjs", "ort.wasm.min.mjs",
    "ort-wasm-simd-threaded.mjs", "ort-wasm-simd-threaded.wasm", "jpeg-decode.wasm",
    "models/PP-OCRv6_det_tiny.ort", "models/PP-OCRv6_rec_tiny.ort",
  ];
  const routes = new Map(paths.map(name => ["/" + name, resolve(bundle, name)]));
  routes.set("/image", resolve(image));
  return withBrowser(resolve(modules), browser, routes, async page => {
    await page.evaluate(async preset => {
      const { createBrowserOcr } = await import("/browser.mjs");
      globalThis.imageMemoryEngine = await createBrowserOcr({
        preset, words: true, recoverSideways: true,
      });
    }, preset);
    try {
      return await measureBrowserPss(page, () => page.evaluate(async () => {
        const start = performance.now();
        const regions = await globalThis.imageMemoryEngine.recognize("/image");
        return { regions, elapsed_ms: performance.now() - start };
      }));
    } finally {
      await page.evaluate(() => globalThis.imageMemoryEngine.close());
    }
  });
}

const results = { baseline: [], candidate: [] };
let expected;
for (let round = 0; round < count; round++) {
  const order = round % 2 ? ["candidate", "baseline"] : ["baseline", "candidate"];
  for (const mode of order) {
    const { records: { elapsed_ms, regions }, memory } = await trial(mode === "baseline" ? baseline : candidate);
    assert.ok(regions.length, "fixture should produce text");
    expected ??= regions;
    assert.deepEqual(regions, expected);
    results[mode].push({ elapsed_ms, ...memory });
  }
}
console.log(JSON.stringify({
  device_profile: process.env.MOONBIT_OCR_TEST_DEVICE ?? null,
  preset,
  identical_regions: true,
  ...results,
}, null, 2));
