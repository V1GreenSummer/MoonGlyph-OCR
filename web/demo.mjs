import { createBrowserOcr } from "./browser.mjs";

const form = document.querySelector("form");
const input = form.elements.namedItem("image");
const select = form.elements.namedItem("preset");
const button = form.querySelector("button");
const status = document.querySelector("#status");
const text = document.querySelector("textarea");
const previews = document.querySelector("#previews");
const cancel = document.querySelector("#cancel");
const previewUrls = [];
if (form.hasAttribute("data-pdf")) input.accept += ",.pdf,application/pdf";
let active;
let activePreset;

function addPreview(file, { page, width, height, regions }) {
  const figure = document.createElement("figure");
  if (page) {
    const caption = document.createElement("figcaption");
    caption.textContent = "Page " + page;
    figure.append(caption);
  }
  const preview = document.createElement("div");
  preview.className = "preview";
  const image = document.createElement("img");
  const url = URL.createObjectURL(file);
  previewUrls.push(url);
  image.src = url;
  image.alt = page ? "PDF page " + page : "Source image";
  image.loading = "lazy";
  image.width = width;
  image.height = height;
  preview.append(image);
  for (const region of regions) {
    for (const { text, bounds } of region.words?.length ? region.words : [region]) {
      const box = document.createElement("span");
      box.title = text;
      box.style.left = (bounds.left / width * 100) + "%";
      box.style.top = (bounds.top / height * 100) + "%";
      box.style.width = ((bounds.right - bounds.left) / width * 100) + "%";
      box.style.height = ((bounds.bottom - bounds.top) / height * 100) + "%";
      preview.append(box);
    }
  }
  figure.append(preview);
  previews.append(figure);
}

form.addEventListener("submit", async (event) => {
  event.preventDefault();
  const file = input.files[0];
  if (!file) return;
  const pdf = file.type === "application/pdf" || /\.pdf$/i.test(file.name);
  if (pdf && !form.hasAttribute("data-pdf")) {
    status.textContent = "PDF recognition requires the browser package with PDF.js.";
    return;
  }
  const controller = pdf ? new AbortController() : undefined;
  cancel.hidden = !pdf;
  cancel.onclick = () => controller?.abort();
  const preset = select.value;
  button.disabled = true;
  text.value = "";
  previews.replaceChildren();
  for (const url of previewUrls.splice(0)) URL.revokeObjectURL(url);
  try {
    if (preset !== activePreset) {
      const previous = active;
      active = undefined;
      activePreset = undefined;
      await previous?.close();
      status.textContent = "Loading OCR models…";
      active = await createBrowserOcr({ preset, words: true });
      activePreset = preset;
    }
    status.textContent = "Recognizing…";
    let failedPages = 0;
    if (pdf) {
      await active.recognizePdf(file, {
        pdfModuleUrl: "./pdfjs/pdf.mjs",
        pdfWorkerUrl: "./pdfjs/pdf.worker.mjs",
        pdfOptions: { standardFontDataUrl: new URL("./pdfjs/standard_fonts/", document.baseURI).href },
        includePreview: true,
        previewLongEdge: 960,
        collectPages: false,
        signal: controller.signal,
        onPageError(page, error, total) {
          failedPages++;
          const message = document.createElement("p");
          message.textContent = `Could not recognize page ${page} of ${total}. ${error?.message ?? String(error)}`;
          previews.append(message);
        },
        onPage(page, preview, total) {
          addPreview(preview, page);
          const pageText = page.regions.map(({ text }) => text).join("\n");
          text.value += (page.page > 1 ? "\n\n" : "") + pageText;
          status.textContent = "Recognized " + page.page + " of " + total + " pages…";
        },
      });
    } else {
      const regions = await active.recognize(file);
      text.value = regions.map(({ text }) => text).join("\n");
      const image = await createImageBitmap(file).catch(() => null);
      if (image) {
        addPreview(file, { width: image.width, height: image.height, regions });
        image.close();
      }
    }
    const completion = text.value.trim() ? "Recognition complete." : "No text found.";
    status.textContent = failedPages ? `${completion} ${failedPages} ${failedPages === 1 ? "page" : "pages"} failed.` : completion;
  } catch (error) {
    status.textContent = controller?.signal.aborted ? "Recognition cancelled." :
      error instanceof Error ? error.message : String(error);
  } finally {
    cancel.hidden = true;
    cancel.onclick = null;
    button.disabled = false;
  }
});
