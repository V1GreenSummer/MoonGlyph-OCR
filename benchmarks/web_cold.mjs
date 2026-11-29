import { readFile, writeFile } from "node:fs/promises";
import { join, resolve } from "node:path";
import { withBrowser, moonRoutes } from "./web_host.mjs";

const [, , modules, browser, moonDir, ocrsDir, ocrsDet, ocrsRec, manifest, output, repeatText = "3"] = process.argv;
const repeats = Number(repeatText);
if (!output || !Number.isInteger(repeats) || repeats < 1 || repeats > 10) {
  throw new Error("Usage: web_cold.mjs NODE_MODULES BROWSER|- MOON_BUNDLE OCRS_BUNDLE OCRS_DET OCRS_REC CASES.json OUTPUT.json [REPEATS]");
}
const moon = resolve(moonDir);
const routes = moonRoutes(process.cwd(), moon, moon);
routes.set("/detector.ort", join(moon, "models/PP-OCRv6_det_tiny.ort"));
routes.set("/recognizer.ort", join(moon, "models/PP-OCRv6_rec_tiny.ort"));
routes.set("/ocrs.js", resolve(ocrsDir, "ocrs.js"));
routes.set("/ocrs_bg.wasm", resolve(ocrsDir, "ocrs_bg.wasm"));
routes.set("/ocrs-det.onnx", resolve(ocrsDet));
routes.set("/ocrs-rec.onnx", resolve(ocrsRec));
const cases = JSON.parse(await readFile(manifest, "utf8"));
const engines = ["fast", "document", "ocrs"];

function trial(page, engine, imagePath) {
  return page.evaluate(async ({ engine, imagePath }) => {
    async function fetchImage(path) {
      const response = await fetch(path);
      if (!response.ok) throw new Error("Cannot load " + path);
      return response;
    }
    async function model(path) {
      return new Uint8Array(await (await fetchImage(path)).arrayBuffer());
    }
    const start = performance.now();
    let loaded;
    let text;
    if (engine === "ocrs") {
      const rust = await import("/ocrs.js");
      await rust.default();
      const init = new rust.OcrEngineInit();
      init.setDetectionModel(await model("/ocrs-det.onnx"));
      init.setRecognitionModel(await model("/ocrs-rec.onnx"));
      const engine = new rust.OcrEngine(init);
      loaded = performance.now();
      const bitmap = await createImageBitmap(await (await fetchImage(imagePath)).blob());
      const canvas = document.createElement("canvas");
      canvas.width = bitmap.width;
      canvas.height = bitmap.height;
      const context = canvas.getContext("2d");
      context.drawImage(bitmap, 0, 0);
      bitmap.close();
      const rgba = context.getImageData(0, 0, canvas.width, canvas.height);
      const input = engine.loadImage(rgba.width, rgba.height, new Uint8Array(rgba.data));
      try {
        text = engine.getText(input);
      } finally {
        input.free();
      }
      const end = performance.now();
      engine.free();
      return { startup_ms: loaded - start, total_ms: end - start, text };
    }
    const [core, runtime, { createOcr }] = await Promise.all([
      import("/core.mjs"), import("/ort.wasm.min.mjs"), import("/ocr.mjs"),
    ]);
    runtime.env.wasm.numThreads = 1;
    const ocr = await createOcr({
      core, runtime, preset: engine, detector: "/detector.ort", recognizer: "/recognizer.ort",
    });
    loaded = performance.now();
    text = (await ocr.recognize(imagePath)).map((region) => region.text).join("\n");
    const end = performance.now();
    await ocr.close();
    return { startup_ms: loaded - start, total_ms: end - start, text };
  }, { engine, imagePath });
}

const records = [];
for (const [index, sample] of cases.entries()) {
  const imagePath = "/sample.jpg";
  routes.set(imagePath, resolve(sample.image));
  const casesForPage = {};
  for (let repeat = 0; repeat < repeats; repeat++) {
    for (let offset = 0; offset < engines.length; offset++) {
      const engine = engines[(index + repeat + offset) % engines.length];
      const stats = await withBrowser(resolve(modules), browser, routes, (page) => trial(page, engine, imagePath));
      (casesForPage[engine] ??= []).push(stats);
    }
  }
  records.push({ image: sample.image, engines: casesForPage });
  console.log("Completed", index + 1, "/", cases.length);
}
await writeFile(output, JSON.stringify(records) + "\n", { flag: "wx" });
