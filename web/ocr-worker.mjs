import * as core from "./vision.mjs";
import * as runtime from "./ort.wasm.min.mjs";
import { createOcr } from "./ocr.mjs";

runtime.env.wasm.numThreads = 1;
let engine;

self.addEventListener("message", async ({ data: { method, input } }) => {
  try {
    let result;
    switch (method) {
      case "open":
        engine = await createOcr({ ...input, core, runtime });
        break;
      case "image":
        result = await engine.recognize(input);
        break;
      case "pixels":
        result = await engine.recognizeImageData(input);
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
