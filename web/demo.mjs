import { createBrowserOcr } from "./browser.mjs";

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
      active = await createBrowserOcr({ preset });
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
