// Compare deployed OCR workers using identical local images and fresh browser instances.
import { readdir, readFile, writeFile } from "node:fs/promises";
import { resolve } from "node:path";
import { measureBrowserPss, withBrowser } from "./web_host.mjs";

const [, , modules, browser, moonSite, paddleSite, manifest, output, repetitions = "1"] = process.argv;
const repeats = Number(repetitions);
const moonPreset = process.env.MOONBIT_OCR_WEB_MOONGLYPH_PRESET ?? "document";
if (!output || !Number.isInteger(repeats) || repeats < 1) {
  throw new Error("Usage: paddle_browser.mjs MODULES BROWSER|- MOON_WEB_BUNDLE PADDLE_SITE CASES.json OUTPUT.json [REPETITIONS]");
}
if (!["document", "form"].includes(moonPreset)) {
  throw new Error("MOONBIT_OCR_WEB_MOONGLYPH_PRESET must be document or form");
}
const cases = JSON.parse(await readFile(manifest, "utf8"));
if (!cases.length) throw new Error("The manifest must contain images");
const sources = new Map(cases.map(({ image }, index) => ["/image/" + index, resolve(image)]));

async function addSite(routes, site, prefix) {
  const assets = await readdir(site, { recursive: true, withFileTypes: true });
  for (const entry of assets) {
    if (!entry.isFile() || entry.name.endsWith(".map")) continue;
    const path = resolve(entry.parentPath, entry.name);
    routes.set(prefix + path.slice(resolve(site).length), path);
  }
}

async function trial(engine) {
  const routes = new Map(sources);
  const loadedAssets = {};
  await addSite(routes, engine === "moonglyph" ? moonSite : paddleSite, engine === "moonglyph" ? "/moon" : "/paddle");
  return withBrowser(resolve(modules), browser, routes, async page => {
    const origin = new URL(page.url()).origin;
    const external = [];
    await page.route("**/*", route => {
      const url = route.request().url();
      if (new URL(url).origin === origin) return route.continue();
      external.push(url);
      return route.abort();
    });
    const measure = () => page.evaluate(async ({ engine, paths, moonPreset }) => {
      const start = performance.now();
      let run;
      let close;
      if (engine === "moonglyph") {
        const { createBrowserOcr } = await import("/moon/browser.mjs");
        const ocr = await createBrowserOcr({ preset: moonPreset, words: true });
        run = file => ocr.recognize(file);
        close = () => ocr.close();
      } else {
        const { PaddleOCR } = await import("/paddle/paddle.mjs");
        const ocr = await PaddleOCR.create({
          worker: true,
          textDetectionModelName: "PP-OCRv6_tiny_det",
          textRecognitionModelName: "PP-OCRv6_tiny_rec",
          textDetectionModelAsset: { url: new URL("/paddle/models/PP-OCRv6_tiny_det_onnx_infer.tar", location.href).href },
          textRecognitionModelAsset: { url: new URL("/paddle/models/PP-OCRv6_tiny_rec_onnx_infer.tar", location.href).href },
          ortOptions: { backend: "wasm", numThreads: 1, wasmPaths: new URL("/paddle/ort/", location.href).href },
        });
        run = async file => (await ocr.predict(file))[0].items.map(({ text, score, poly }) => {
          const [xs, ys] = [poly.map(point => point[0]), poly.map(point => point[1])];
          return {
            text, confidence: score,
            bounds: { left: Math.min(...xs), top: Math.min(...ys), right: Math.max(...xs), bottom: Math.max(...ys) },
          };
        });
        close = () => ocr.dispose();
      }
      const startup_ms = performance.now() - start;
      const rows = [];
      try {
        for (const path of paths) {
          const tick = performance.now();
          const response = await fetch(path);
          if (!response.ok) throw new Error("Failed to load " + path);
          const regions = await run(await response.blob());
          rows.push({ duration_ms: performance.now() - tick, regions });
        }
      } finally {
        await close();
      }
      return { startup_ms, rows };
    }, { engine, paths: [...sources.keys()], moonPreset });
    const { records, memory } = process.env.MOONBIT_OCR_WEB_MEASURE_PSS === "1" ?
      await measureBrowserPss(page, measure) : { records: await measure() };
    if (external.length) throw new Error("Unexpected external requests: " + external.join(", "));
    return { ...records, assets: loadedAssets, memory };
  }, (path, length) => {
    if (!sources.has(path)) loadedAssets[path] = length;
  });
}

const result = {
  cases: cases.map(({ image, reference, language }) => ({ image, reference, language })),
  moonglyphPreset: moonPreset,
  moonglyph: [],
  paddle: [],
};
for (let iteration = 0; iteration < repeats; iteration++) {
  for (const engine of iteration % 2 ? ["paddle", "moonglyph"] : ["moonglyph", "paddle"]) {
    result[engine].push(await trial(engine));
    console.error("Completed %s round %d/%d", engine, iteration + 1, repeats);
  }
}
await writeFile(output, JSON.stringify(result) + "\n", { flag: "wx" });
