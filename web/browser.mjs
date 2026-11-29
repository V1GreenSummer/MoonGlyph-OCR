import { createOcr } from "./ocr.mjs";

/** Open the OCR component with assets resolved relative to this module. */
export async function createBrowserOcr({
  detector = new URL("./models/PP-OCRv6_det_tiny.ort", import.meta.url),
  recognizer = new URL("./models/PP-OCRv6_rec_tiny.ort", import.meta.url),
  ...options
} = {}) {
  const [core, runtime] = await Promise.all([
    import("./vision.mjs"),
    import("./ort.wasm.min.mjs"),
  ]);
  runtime.env.wasm.numThreads = 1;
  return createOcr({ ...options, core, runtime, detector, recognizer });
}
