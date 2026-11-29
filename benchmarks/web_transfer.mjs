import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import { join, resolve } from "node:path";
import { setTimeout as delay } from "node:timers/promises";
import { gzipSync } from "node:zlib";
import { withBrowser } from "./web_host.mjs";

const [, , modules, browser, bundle, image, bandwidth = "20", repeatCount = "3"] = process.argv;
const mbps = Number(bandwidth);
const repeats = Number(repeatCount);
if (!image || !Number.isFinite(mbps) || mbps <= 0 ||
    !Number.isInteger(repeats) || repeats < 1 || repeats > 10) {
  throw new Error("Usage: web_transfer.mjs NODE_MODULES BROWSER|- WEB_BUNDLE IMAGE [MBPS] [REPEATS]");
}
const names = [
  "browser.mjs", "ocr-worker.mjs", "ocr.mjs", "onnx-metadata.mjs", "vision.mjs",
  "ort.wasm.min.mjs", "ort-wasm-simd-threaded.mjs", "ort-wasm-simd-threaded.wasm",
  "models/PP-OCRv6_det_tiny.ort", "models/PP-OCRv6_rec_tiny.ort",
];
const assets = await Promise.all(names.map(name => readFile(join(bundle, name))));
const imageBytes = await readFile(image);
const routes = Object.fromEntries(["identity", "gzip"].map(encoding => [
  encoding,
  new Map([
    ["/sample.png", { body: imageBytes }],
    ...names.map((name, index) => ["/ocr/" + name, {
      body: encoding === "gzip" ? gzipSync(assets[index], { level: 6 }) : assets[index],
      encoding: encoding === "gzip" ? encoding : undefined,
    }]),
  ]),
]));

async function trial(encoding) {
  let occupiedUntil = 0;
  let assetBytes = 0;
  const served = new Set();
  const stats = await withBrowser(resolve(modules), browser, routes[encoding], async page => {
    return page.evaluate(async () => {
      const image = new Uint8Array(await (await fetch("/sample.png")).arrayBuffer());
      const start = performance.now();
      const { createBrowserOcr } = await import("/ocr/browser.mjs");
      const engine = await createBrowserOcr({ preset: "fast", words: true });
      const startupMs = performance.now() - start;
      try {
        const regions = await engine.recognize(image);
        return { startup_ms: startupMs, total_ms: performance.now() - start, regions };
      } finally {
        await engine.close();
      }
    });
  }, (path, bytes) => {
    if (path.startsWith("/ocr/")) {
      served.add(path);
      assetBytes += bytes;
    }
  }, {
    // The benchmark server releases response bodies under one shared budget.
    // Running compression ahead of time keeps server CPU out of the comparison.
    async pace(bytes) {
      const now = performance.now();
      occupiedUntil = Math.max(occupiedUntil, now) + bytes * 8 / (mbps * 1000);
      await delay(occupiedUntil - now);
    },
  });
  assert.equal(served.size, names.length);
  assert.ok(stats.regions.length, "fixture should produce text");
  return { ...stats, asset_bytes: assetBytes, unique_assets: served.size };
}

const results = { identity: [], gzip: [] };
let reference;
for (let pass = 0; pass < repeats; pass++) {
  for (const encoding of pass % 2 ? ["gzip", "identity"] : ["identity", "gzip"]) {
    const { regions, ...stats } = await trial(encoding);
    reference ??= regions;
    assert.deepEqual(regions, reference);
    results[encoding].push(stats);
  }
}
console.log(JSON.stringify({
  browser: process.env.MOONBIT_OCR_TEST_BROWSER ?? "chromium",
  device_profile: process.env.MOONBIT_OCR_TEST_DEVICE ?? null,
  mbps,
  results,
  identical_regions: true,
}, null, 2));
