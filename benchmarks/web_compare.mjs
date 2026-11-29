import { mkdir, readFile, writeFile } from "node:fs/promises";
import { join, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { setTimeout as delay } from "node:timers/promises";
import { moonRoutes, withBrowser } from "./web_host.mjs";

const [npmDir, chromium, ocrsDir, moonDet, moonRec, ocrsDet, ocrsRec, manifest, repeats, output, bundle] =
  process.argv.slice(2);
const trials = Number(repeats);
const tileSize = Number(process.env.MOONBIT_OCR_WEB_TILE_SIZE ?? 0);
const stripHeight = Number(process.env.MOONBIT_OCR_WEB_STRIP_HEIGHT ?? 0);
const detectorLimit = Number(process.env.MOONBIT_OCR_WEB_DETECTOR_LIMIT ?? 768);
const recognizerLimit = Number(process.env.MOONBIT_OCR_WEB_RECOGNIZER_LIMIT ?? 768);
const anchorLayout = process.env.MOONBIT_OCR_WEB_ANCHOR_LAYOUT === "1";
const sectionLayout = process.env.MOONBIT_OCR_WEB_SECTION_LAYOUT === "1";
const previousBundle = process.env.MOONBIT_OCR_WEB_PREVIOUS_BUNDLE;
const measureMemory = process.env.MOONBIT_OCR_WEB_MEASURE_PSS === "1";
if (!output || !Number.isInteger(trials) || trials < 1 || trials > 100) {
  throw new Error(
    "Usage: node benchmarks/web_compare.mjs NPM_DIR CHROMIUM OCRS_WEB_DIR MOON_DET MOON_REC OCRS_DET OCRS_REC CASES.json REPEATS NEW_OUTPUT_DIR [BUNDLE_DIR]",
  );
}
if (!Number.isInteger(tileSize) || (tileSize !== 0 && (tileSize < 256 || tileSize > 2048))) {
  throw new Error("MOONBIT_OCR_WEB_TILE_SIZE must be zero or an integer from 256 to 2048");
}
for (const [name, value] of [
  ["MOONBIT_OCR_WEB_DETECTOR_LIMIT", detectorLimit],
  ["MOONBIT_OCR_WEB_RECOGNIZER_LIMIT", recognizerLimit],
]) {
  if (!Number.isInteger(value) || value < 32 || value > 2048) {
    throw new Error(name + " must be an integer from 32 to 2048");
  }
}
if (!Number.isInteger(stripHeight) ||
    (stripHeight !== 0 && (stripHeight < 256 || stripHeight > detectorLimit || tileSize !== 0))) {
  throw new Error("MOONBIT_OCR_WEB_STRIP_HEIGHT must be zero or an integer from 256 through the detector limit, with tiles disabled");
}
if (measureMemory && (process.platform !== "linux" ||
    (process.env.MOONBIT_OCR_TEST_BROWSER ?? "chromium") !== "chromium")) {
  throw new Error("Browser PSS measurement requires Chromium on Linux");
}
if (measureMemory && previousBundle) {
  throw new Error("Run PSS measurements with one MoonGlyph OCR build at a time");
}
const root = fileURLToPath(new URL("../", import.meta.url));
const modules = resolve(npmDir, "node_modules");
const dist = join(modules, "onnxruntime-web", "dist");
const cases = JSON.parse(await readFile(manifest, "utf8"));
if (!Array.isArray(cases) || !cases.length || !cases.every((sample) => typeof sample?.image === "string")) {
  throw new Error("Expected a nonempty benchmark manifest");
}
await mkdir(output);
const routes = new Map([
  ...moonRoutes(root, dist, bundle),
  ["/moon-det.onnx", resolve(moonDet)], ["/moon-rec.onnx", resolve(moonRec)],
  ["/ocrs-det.onnx", resolve(ocrsDet)], ["/ocrs-rec.onnx", resolve(ocrsRec)],
  ["/ocrs.js", resolve(ocrsDir, "ocrs.js")],
  ["/ocrs_bg.wasm", resolve(ocrsDir, "ocrs_bg.wasm")],
]);
if (previousBundle) {
  for (const name of ["vision.mjs", "ocr.mjs", "onnx-metadata.mjs"]) {
    routes.set("/previous/" + name, resolve(previousBundle, name));
  }
}
const images = cases.map(({ image }, index) => {
  const path = "/sample/" + index;
  routes.set(path, resolve(image));
  return { image, path };
});

async function recognize(page, engines) {
  return page.evaluate(async ({
    images, trials, tileSize, stripHeight, detectorLimit, recognizerLimit, anchorLayout, sectionLayout, engines,
  }) => {
    async function model(path) {
      const response = await fetch(path);
      if (!response.ok) throw new Error("Failed to load " + path);
      return new Uint8Array(await response.arrayBuffer());
    }
    let ocrs;
    const moon = new Map();
    try {
      if (engines.includes("ocrs")) {
        const rust = await import("/ocrs.js");
        await rust.default();
        const init = new rust.OcrEngineInit();
        init.setDetectionModel(await model("/ocrs-det.onnx"));
        init.setRecognitionModel(await model("/ocrs-rec.onnx"));
        ocrs = new rust.OcrEngine(init);
      }
      for (const engine of engines.filter((name) => name !== "ocrs")) {
        const [core, runtime, { createOcr }] = await Promise.all([
          import(engine === "moon" ? "/core.mjs" : "/previous/vision.mjs"),
          import("/ort.wasm.min.mjs"),
          import(engine === "moon" ? "/ocr.mjs" : "/previous/ocr.mjs"),
        ]);
        runtime.env.wasm.numThreads = 1;
        moon.set(engine, await createOcr({
          core, runtime, detector: "/moon-det.onnx", recognizer: "/moon-rec.onnx",
          tileSize, stripHeight, detectorLimit, recognizerLimit, anchorLayout, sectionLayout,
        }));
      }
      const records = Object.fromEntries(engines.map((engine) => [engine, []]));
      const canvas = document.createElement("canvas");
      const context = canvas.getContext("2d", { willReadFrequently: true });
      for (const [index, { image, path }] of images.entries()) {
        const response = await fetch(path);
        if (!response.ok) throw new Error("Failed to load " + path);
        const bitmap = await createImageBitmap(await response.blob());
        canvas.width = bitmap.width;
        canvas.height = bitmap.height;
        context.drawImage(bitmap, 0, 0);
        bitmap.close();
        const rgba = context.getImageData(0, 0, canvas.width, canvas.height);
        const pixels = new Uint8Array(rgba.data.buffer, rgba.data.byteOffset, rgba.data.byteLength);
        const runs = Object.fromEntries([...moon].map(([name, engine]) => [
          name, async () => (await engine.recognizeImageData(rgba)).map(({ text }) => text).join("\n"),
        ]));
        if (ocrs) {
          runs.ocrs = () => {
            const input = ocrs.loadImage(rgba.width, rgba.height, pixels);
            try {
              return ocrs.getText(input);
            } finally {
              input.free();
            }
          };
        }
        if (index === 0) {
          for (const engine of engines) await runs[engine]();
        }
        const observations = Object.fromEntries(
          engines.map((engine) => [engine, { image, elapsed_ms: [], text: "" }]),
        );
        for (let trial = 0; trial < trials; ++trial) {
          for (let offset = 0; offset < engines.length; offset++) {
            const engine = engines[(index + trial + offset) % engines.length];
            const start = performance.now();
            const text = await runs[engine]();
            observations[engine].elapsed_ms.push(Math.floor(performance.now() - start));
            if (trial === 0) observations[engine].text = text;
          }
        }
        for (const engine of engines) records[engine].push(observations[engine]);
      }
      return records;
    } finally {
      try {
        await Promise.all([...moon.values()].map((engine) => engine.close()));
      } finally {
        ocrs?.free();
      }
    }
  }, { images, trials, tileSize, stripHeight, detectorLimit, recognizerLimit, anchorLayout, sectionLayout, engines });
}

async function measurePss(page, engine) {
  const cdp = await page.context().browser().newBrowserCDPSession();
  const interval = 100;
  async function sample() {
    const { processInfo } = await cdp.send("SystemInfo.getProcessInfo");
    const pids = [...new Set(processInfo.map(({ id }) => id))];
    const values = await Promise.all(pids.map(async (pid) => {
      try {
        const stats = await readFile(`/proc/${pid}/smaps_rollup`, "utf8");
        const pss = stats.match(/^Pss:\s+(\d+) kB$/m);
        if (!pss) throw new Error(`No PSS in Chromium process ${pid}`);
        return Number(pss[1]);
      } catch (error) {
        if (error.code === "ENOENT" || error.code === "ESRCH") return 0;
        throw error;
      }
    }));
    if (!values.some((value) => value > 0)) throw new Error("No Chromium PSS samples");
    return values.reduce((total, value) => total + value, 0);
  }
  try {
    const baseline = await sample();
    let peak = baseline;
    let samples = 1;
    const stop = new AbortController();
    const polling = (async () => {
      while (!stop.signal.aborted) {
        await delay(interval, undefined, { signal: stop.signal });
        peak = Math.max(peak, await sample());
        ++samples;
      }
    })().catch((error) => {
      if (error.name !== "AbortError") return error;
    });
    let records;
    try {
      records = await recognize(page, [engine]);
    } finally {
      stop.abort();
      const failure = await polling;
      if (failure) throw failure;
    }
    peak = Math.max(peak, await sample());
    ++samples;
    return {
      records,
      memory: { baseline_pss_kib: baseline, peak_pss_kib: peak, samples, interval_ms: interval },
    };
  } finally {
    await cdp.detach();
  }
}

let records;
if (measureMemory) {
  records = {};
  const memory = {};
  for (const engine of ["moon", "ocrs"]) {
    const result = await withBrowser(modules, chromium, routes, (page) => measurePss(page, engine));
    records[engine] = result.records[engine];
    memory[engine] = result.memory;
  }
  await writeFile(join(output, "memory.json"), JSON.stringify(memory) + "\n", { flag: "wx" });
} else {
  const engines = previousBundle ? ["previous", "moon", "ocrs"] : ["moon", "ocrs"];
  records = await withBrowser(modules, chromium, routes, (page) => recognize(page, engines));
}
for (const [engine, samples] of Object.entries(records)) {
  await writeFile(
    join(output, engine + ".ndjson"),
    samples.map((sample) => JSON.stringify(sample)).join("\n") + "\n",
    { flag: "wx" },
  );
}
console.log(JSON.stringify({ cases: images.length, trials, output }));
