import * as core from "./vision.mjs";
import * as runtime from "./ort.wasm.min.mjs";
import { createOcr } from "./ocr.mjs";

runtime.env.wasm.numThreads = 1;
let engine;

const browserCore = {
  ...core,
  async decodePage(encoded) {
    try {
      return core.decodePage(encoded);
    } catch (error) {
      if (typeof createImageBitmap !== "function" || typeof OffscreenCanvas !== "function" ||
          !core.allowJpegRetry(encoded)) throw error;
      const bitmap = await createImageBitmap(new Blob([encoded], { type: "image/jpeg" }));
      let canvas;
      try {
        if (Math.max(bitmap.width, bitmap.height) > 32768 || bitmap.width * bitmap.height > 16_000_000) {
          throw new RangeError("Decoded JPEG exceeds OCR image limits");
        }
        canvas = new OffscreenCanvas(bitmap.width, bitmap.height);
        const context = canvas.getContext("2d", { willReadFrequently: true });
        context.drawImage(bitmap, 0, 0);
        const { width, height, data } = context.getImageData(0, 0, bitmap.width, bitmap.height);
        return core.rgbaPage(new Uint8Array(data.buffer), width, height);
      } finally {
        bitmap.close();
        if (canvas) canvas.width = canvas.height = 0;
      }
    }
  },
};

self.addEventListener("message", async ({ data: { method, input } }) => {
  try {
    let result;
    switch (method) {
      case "open":
        engine = await createOcr({ ...input, core: browserCore, runtime });
        break;
      case "image":
        result = await engine.recognize(input);
        break;
      case "table":
        result = await engine.recognizeTable(input.source, { region: input.region });
        break;
      case "tables":
        result = await engine.recognizeTables(input);
        break;
      case "pixels":
        result = await engine.recognizeImageData(input);
        break;
      case "table-pixels":
        result = await engine.recognizeTableImageData(input.image, { region: input.region, origin: input.origin });
        break;
      case "tables-pixels":
        result = await engine.recognizeTablesImageData(input);
        break;
      case "close":
        await engine.close();
        break;
      default:
        throw new Error("Invalid OCR worker request");
    }
    self.postMessage({ result });
  } catch (error) {
    self.postMessage({
      error: { name: error?.name ?? "Error", message: error?.message ?? String(error) },
    });
  }
});
