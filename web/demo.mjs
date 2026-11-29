import * as core from "./vision.mjs";
import * as runtime from "./ort.wasm.min.mjs";
import { createOcr } from "./ocr.mjs";

runtime.env.wasm.numThreads = 1;

const form = document.querySelector("form");
const input = form.elements.namedItem("image");
const select = form.elements.namedItem("preset");
const button = form.querySelector("button");
const status = document.querySelector("#status");
const text = document.querySelector("textarea");
let active;
let activePreset;

form.addEventListener("submit", async (event) => {
  event.preventDefault();
  const file = input.files[0];
  if (!file) return;
  const preset = select.value;
  button.disabled = true;
  text.value = "";
  try {
    if (preset !== activePreset) {
      const previous = active;
      active = undefined;
      activePreset = undefined;
      await previous?.close();
      status.textContent = "Loading OCR models…";
      active = await createOcr({
        core, runtime, preset,
        detector: new URL("./models/PP-OCRv6_det_tiny.ort", import.meta.url),
        recognizer: new URL("./models/PP-OCRv6_rec_tiny.ort", import.meta.url),
      });
      activePreset = preset;
    }
    status.textContent = "Recognizing…";
    const regions = await active.recognize(file);
    text.value = regions.map(({ text }) => text).join("\n");
    status.textContent = regions.length ? "Recognition complete." : "No text found.";
  } catch (error) {
    status.textContent = error instanceof Error ? error.message : String(error);
  } finally {
    button.disabled = false;
  }
});
