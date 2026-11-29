import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import { join, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { moonRoutes, withBrowser } from "./web_host.mjs";

const [npmDir, chromium, detector, recognizer, png, jpeg, nativePng, nativeJpeg, bundle] =
  process.argv.slice(2);
if (!nativeJpeg) {
  throw new Error("Usage: node benchmarks/web_smoke.mjs NPM_DIR CHROMIUM DET REC PNG JPEG NATIVE_PNG_JSON NATIVE_JPEG_JSON [BUNDLE_DIR]");
}
const root = fileURLToPath(new URL("../", import.meta.url));
const modules = resolve(npmDir, "node_modules");
const dist = join(modules, "onnxruntime-web", "dist");
const routes = new Map([
  ...moonRoutes(root, dist, bundle),
  ["/detector.onnx", resolve(detector)],
  ["/recognizer.onnx", resolve(recognizer)],
  ["/sample.png", resolve(png)],
  ["/sample.jpg", resolve(jpeg)],
]);
await withBrowser(modules, chromium, routes, async (page) => {
  const result = await page.evaluate(async () => {
    const [core, runtime, { createOcr }] = await Promise.all([
      import("/core.mjs"), import("/ort.wasm.min.mjs"), import("/ocr.mjs"),
    ]);
    runtime.env.wasm.numThreads = 1;
    const modelResponse = await fetch("/recognizer.onnx");
    if (!modelResponse.ok) throw new Error("Unable to load recognizer");
    const modelBytes = new Uint8Array(await modelResponse.arrayBuffer());
    const paddedModel = new Uint8Array(modelBytes.length + 8);
    paddedModel.set(modelBytes, 4);
    const models = {
      core, runtime, detector: "/detector.onnx",
      recognizer: paddedModel.subarray(4, 4 + modelBytes.length),
    };
    const engine = await createOcr(models);
    const corrupt = engine.recognize(new Uint8Array([0])).then(() => false, () => true);
    const invalidRgba = engine.recognizeImageData({
      width: 2, height: 1, data: new Uint8Array(4),
    }).then(() => false, (error) => error instanceof RangeError);
    const first = engine.recognize("/sample.png");
    const second = engine.recognize(await (await fetch("/sample.jpg")).blob());
    const closing = engine.close();
    const sameClose = closing === engine.close();
    const closed = await engine.recognize("/sample.png").then(() => false, () => true);
    const [png, jpeg, rejectedCorrupt, rejectedRgba] = await Promise.all([
      first, second, corrupt, invalidRgba, closing,
    ]);
    const tiled = await createOcr({
      ...models, tileSize: 640, anchorLayout: true, sectionLayout: true,
    });
    let tiledPng;
    try {
      tiledPng = await tiled.recognize("/sample.png");
    } finally {
      await tiled.close();
    }
    const constrained = await createOcr({ ...models, allowedChars: "Why Rust?", beamSearch: true });
    try {
      const constrainedPng = await constrained.recognize("/sample.png");
      return { png, jpeg, tiledPng, constrainedPng, rejectedCorrupt, rejectedRgba, sameClose, closed };
    } finally {
      await constrained.close();
    }
  });
  assert.equal(result.rejectedCorrupt, true);
  assert.equal(result.rejectedRgba, true);
  assert.equal(result.sameClose, true);
  assert.equal(result.closed, true);
  assert(result.tiledPng.some(({ text }) => text === "Why Rust?"));
  assert(result.constrainedPng.some(({ text }) => text === "Why Rust?"));
  assert(result.constrainedPng.every(({ text }) =>
    [...text].every((character) => "Why Rust?".includes(character))));
  for (const [image, actual, baseline] of [
    ["PNG", result.png, nativePng], ["JPEG", result.jpeg, nativeJpeg],
  ]) {
    const expected = JSON.parse(await readFile(baseline, "utf8"));
    assert.deepEqual(
      actual.map(({ text, bounds }) => ({ text, bounds })),
      expected.map(({ text, bounds }) => ({ text, bounds })),
      image + " browser and Native results differ",
    );
  }
  console.log(JSON.stringify({
    pngRegions: result.png.length,
    jpegRegions: result.jpeg.length,
    tiledPngRegions: result.tiledPng.length,
  }));
});
