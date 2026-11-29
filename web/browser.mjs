import { readOcrInput } from "./ocr.mjs";

function createWorker() {
  const worker = new Worker(new URL("./ocr-worker.mjs", import.meta.url), { type: "module" });
  let request;
  let failure;

  function stop(error) {
    failure = error;
    worker.terminate();
    request?.reject(error);
    request = undefined;
  }
  worker.onmessage = ({ data }) => {
    const current = request;
    request = undefined;
    if (!current) return;
    if (data.error) {
      const error = new Error(data.error.message);
      error.name = data.error.name;
      current.reject(error);
    } else {
      current.resolve(data.result);
    }
  };
  worker.onerror = event => stop(new Error(event.message || "OCR worker could not start"));
  worker.onmessageerror = () => stop(new Error("Could not read the OCR worker response"));

  return {
    stop,
    call(method, input, transfer) {
      return new Promise((resolve, reject) => {
        if (failure) throw failure;
        if (request) throw new Error("OCR worker already has an active request");
        request = { resolve, reject };
        try {
          worker.postMessage({ method, input }, transfer);
        } catch (error) {
          request = undefined;
          throw error;
        }
      });
    },
  };
}

function sourceUrl(source) {
  if (typeof source === "string" || source instanceof URL) {
    return new URL(source, document.baseURI).href;
  }
  return source;
}

function encodePng(canvas) {
  return new Promise((resolve, reject) => {
    canvas.toBlob(blob => blob ? resolve(blob) : reject(new Error("PDF preview failed")));
  });
}

async function makePdfPreview(canvas, longEdge) {
  const scale = longEdge / Math.max(canvas.width, canvas.height);
  if (scale >= 1) return encodePng(canvas);
  const preview = document.createElement("canvas");
  preview.width = Math.max(1, Math.round(canvas.width * scale));
  preview.height = Math.max(1, Math.round(canvas.height * scale));
  try {
    preview.getContext("2d").drawImage(canvas, 0, 0, preview.width, preview.height);
    return await encodePng(preview);
  } finally {
    preview.width = preview.height = 0;
  }
}

async function recognizePdf(recognizePixels, source, {
  pdfModuleUrl, pdfWorkerUrl, pdfOptions, firstPage = 1, lastPage, signal, onPage, includePreview = false,
  rasterLongEdge = 2400, previewLongEdge = rasterLongEdge,
} = {}) {
  if (!Number.isInteger(rasterLongEdge) || rasterLongEdge < 320 || rasterLongEdge > 2400) {
    throw new RangeError("PDF raster long edge must be an integer from 320 to 2400");
  }
  if (!Number.isInteger(previewLongEdge) || previewLongEdge < 1 || previewLongEdge > 2400) {
    throw new RangeError("PDF preview long edge must be an integer from 1 to 2400");
  }
  if (!pdfModuleUrl || !pdfWorkerUrl) {
    throw new TypeError("PDF recognition requires PDF.js module and worker URLs");
  }
  const data = (await readOcrInput(source, signal)).slice();
  const pdfjs = await import(new URL(pdfModuleUrl, document.baseURI).href);
  signal?.throwIfAborted();
  const port = new Worker(new URL(pdfWorkerUrl, document.baseURI), { type: "module" });
  try {
    const worker = new pdfjs.PDFWorker({ port });
    try {
      const task = pdfjs.getDocument({ ...pdfOptions, data, worker, isEvalSupported: false, stopAtErrors: true });
      let renderTask;
      let destroyed;
      const destroy = () => destroyed ??= task.destroy();
      const abort = () => {
        renderTask?.cancel();
        void destroy().catch(() => {});
      };
      signal?.addEventListener("abort", abort, { once: true });
      try {
        const pdf = await task.promise;
        if (pdf.numPages < 1 || pdf.numPages > 100) {
          throw new RangeError("PDF must contain between 1 and 100 pages");
        }
        const end = lastPage ?? pdf.numPages;
        if (!Number.isInteger(firstPage) || !Number.isInteger(end) ||
            firstPage < 1 || end < firstPage || end > pdf.numPages) {
          throw new RangeError("Invalid PDF page range");
        }
        const pages = [];
        const canvas = document.createElement("canvas");
        try {
          for (let page = firstPage; page <= end; page++) {
            signal?.throwIfAborted();
            const input = await pdf.getPage(page);
            try {
              const size = input.getViewport({ scale: 1 });
              const viewport = input.getViewport({ scale: rasterLongEdge / Math.max(size.width, size.height) });
              canvas.width = Math.max(1, Math.min(rasterLongEdge, Math.ceil(viewport.width)));
              canvas.height = Math.max(1, Math.min(rasterLongEdge, Math.ceil(viewport.height)));
              const context = canvas.getContext("2d", { willReadFrequently: true });
              renderTask = input.render({ canvas, canvasContext: context, viewport });
              await renderTask.promise;
            } finally {
              renderTask = undefined;
              input.cleanup();
            }
            signal?.throwIfAborted();
            const { width, height } = canvas;
            const pixels = canvas.getContext("2d").getImageData(0, 0, width, height);
            const previewTask = onPage && includePreview ? makePdfPreview(canvas, previewLongEdge) : undefined;
            // Preview encoding has captured its bitmap. Release the render canvas before inference.
            canvas.width = canvas.height = 0;
            // Wait for both tasks so a failed preview cannot leave the OCR worker busy.
            const [ocr, preview] = await Promise.allSettled([recognizePixels(pixels, signal), previewTask]);
            if (ocr.status === "rejected") throw ocr.reason;
            if (preview.status === "rejected") throw preview.reason;
            const regions = ocr.value;
            const result = { page, width, height, regions };
            pages.push(result);
            signal?.throwIfAborted();
            if (onPage) await onPage(result, preview.value, end - firstPage + 1);
            signal?.throwIfAborted();
          }
          return pages;
        } finally {
          canvas.width = canvas.height = 0;
        }
      } catch (error) {
        signal?.throwIfAborted();
        throw error;
      } finally {
        signal?.removeEventListener("abort", abort);
        try {
          await destroy();
        } catch (error) {
          if (!signal?.aborted) throw error;
        }
      }
    } finally {
      worker.destroy();
    }
  } finally {
    port.terminate();
  }
}

/** Open the OCR component with assets resolved relative to this module. */
export async function createBrowserOcr({
  detector = new URL("./models/PP-OCRv6_det_tiny.ort", import.meta.url),
  recognizer = new URL("./models/PP-OCRv6_rec_tiny.ort", import.meta.url),
  ...options
} = {}) {
  const configuration = {
    ...options,
    detector: sourceUrl(detector),
    recognizer: sourceUrl(recognizer),
    orientationModel: sourceUrl(options.orientationModel),
    tableModel: sourceUrl(options.tableModel),
  };
  let worker;
  async function getWorker() {
    if (worker) return worker;
    const created = createWorker();
    try {
      await created.call("open", configuration);
      worker = created;
      return worker;
    } catch (error) {
      created.stop(error);
      throw error;
    }
  }
  await getWorker();
  async function recognizePixels(image, signal) {
    signal?.throwIfAborted();
    const current = await getWorker();
    signal?.throwIfAborted();
    const abort = () => {
      worker = undefined;
      current.stop(signal.reason);
    };
    signal?.addEventListener("abort", abort, { once: true });
    try {
      return await current.call("pixels", image, [image.data.buffer]);
    } finally {
      signal?.removeEventListener("abort", abort);
    }
  }
  // Keep the whole document in the queue and let close wait for its last page.
  let pending = Promise.resolve();
  let closing;
  function enqueue(operation) {
    if (closing) return Promise.reject(new Error("OCR engine is closed"));
    const task = pending.then(operation);
    pending = task.catch(() => {});
    return task;
  }
  return {
    recognize: source => enqueue(async () => (await getWorker()).call("image", sourceUrl(source))),
    recognizeTable: source => enqueue(async () => (await getWorker()).call("table", sourceUrl(source))),
    recognizeImageData: image => enqueue(async () => (await getWorker()).call("pixels", image)),
    recognizePdf: (source, pdfOptions) => enqueue(() => {
      if (options.preset === "line") {
        throw new Error("The line preset expects an image cropped to one text line");
      }
      return recognizePdf(recognizePixels, source, pdfOptions);
    }),
    close() {
      closing ??= pending.then(async () => {
        try {
          await worker?.call("close");
        } finally {
          worker?.stop(new Error("OCR engine is closed"));
        }
      });
      return closing;
    },
  };
}
