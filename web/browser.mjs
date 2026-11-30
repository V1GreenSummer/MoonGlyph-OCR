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

const plainPdfOperators = [
  "dependency", "save", "restore", "transform", "beginText", "endText", "setCharSpacing",
  "setWordSpacing", "setHScale", "setLeading", "setFont", "setTextRise", "moveText",
  "setLeadingMoveText", "setTextMatrix", "nextLine", "showText", "showSpacedText",
  "nextLineShowText", "nextLineSetSpacingShowText", "setFillRGBColor", "setFillGray",
  "setFillColorSpace", "setFillColor", "setStrokeRGBColor", "setStrokeGray",
  "setStrokeColorSpace", "setStrokeColor", "beginMarkedContent", "endMarkedContent",
];

async function pdfTextRegions(page, viewport, width, height, pdfjs, signal) {
  if (viewport.rotation !== 0 || !pdfjs.OPS) return undefined;
  const { items, styles } = await page.getTextContent();
  signal?.throwIfAborted();
  if (!items.some(item => item.str?.trim())) return undefined;
  const { fnArray, argsArray } = await page.getOperatorList();
  signal?.throwIfAborted();
  const operators = new Set(plainPdfOperators.map(name => pdfjs.OPS[name]).filter(Number.isInteger));
  const renderingMode = pdfjs.OPS.setTextRenderingMode;
  if (fnArray.some((op, index) => !operators.has(op) &&
      !(op === renderingMode && argsArray[index]?.[0] === 0))) return undefined;

  const scale = viewport.transform[0];
  const lines = [];
  let previous;
  for (const item of items) {
    const text = item.str?.trim();
    if (!text) {
      if (item.hasEOL) previous = undefined;
      continue;
    }
    const [a, b, c, d, x, y] = item.transform;
    const style = styles[item.fontName];
    if (item.dir !== "ltr" || style?.vertical || /[\p{Co}\p{Cc}\ufffd]/u.test(text) ||
        ![a, b, c, d, x, y, item.width].every(Number.isFinite) ||
        a <= 0 || d <= 0 || Math.abs(b) > 0.001 || Math.abs(c) > 0.001 || item.width <= 0) {
      return undefined;
    }
    const [left, baseline] = viewport.convertToViewportPoint(x, y);
    const fontHeight = d * scale;
    const ascent = Number.isFinite(style?.ascent) && style.ascent > 0 ? style.ascent : 0.8;
    const descent = Number.isFinite(style?.descent) && style.descent < 0 ? style.descent : -0.2;
    const right = left + item.width * scale;
    const bounds = {
      left: Math.max(0, Math.floor(left)), top: Math.max(0, Math.floor(baseline - ascent * fontHeight)),
      right: Math.min(width, Math.ceil(right)), bottom: Math.min(height, Math.ceil(baseline - descent * fontHeight)),
    };
    if (left < -1 || right > width + 1 || bounds.left >= bounds.right || bounds.top >= bounds.bottom) {
      return undefined;
    }
    const gap = left - (previous?.right ?? left);
    if (previous && gap >= -1 && gap <= fontHeight * 0.8 &&
        Math.abs(baseline - previous.baseline) <= Math.min(fontHeight, previous.fontHeight) * 0.2) {
      const separator = /\s$/.test(previous.raw) || /^\s/.test(item.str) || gap > fontHeight * 0.15 ? " " : "";
      previous.line.text += separator + text;
      previous.line.bounds.top = Math.min(previous.line.bounds.top, bounds.top);
      previous.line.bounds.right = Math.max(previous.line.bounds.right, bounds.right);
      previous.line.bounds.bottom = Math.max(previous.line.bounds.bottom, bounds.bottom);
    } else {
      lines.push({ text, bounds, confidence: 1, words: [] });
    }
    previous = item.hasEOL ? undefined : { raw: item.str, right, baseline, fontHeight, line: lines.at(-1) };
  }
  return lines.length ? lines : undefined;
}

function pdfTablePixelWindow(region, width, height) {
  if (region === undefined) return undefined;
  const { left, top, right, bottom } = region ?? {};
  if ([left, top, right, bottom].every(Number.isInteger) &&
      0 <= left && left < right && right <= width &&
      0 <= top && top < bottom && bottom <= height) {
    return [left, top, right - left, bottom - top];
  }
  // Keep validation and error reporting for invalid regions in the OCR engine.
  return undefined;
}

async function recognizePdfPages(recognizePage, source, {
  pdfModuleUrl, pdfWorkerUrl, pdfOptions, firstPage = 1, lastPage, signal, onPage, onPageError, includePreview = false,
  rasterLongEdge = 2400, previewLongEdge = rasterLongEdge, preferTextLayer = false, collectPages = true,
} = {}, tableRegion) {
  if (!Number.isInteger(rasterLongEdge) || rasterLongEdge < 320 || rasterLongEdge > 2400) {
    throw new RangeError("PDF raster long edge must be an integer from 320 to 2400");
  }
  if (!Number.isInteger(previewLongEdge) || previewLongEdge < 1 || previewLongEdge > 2400) {
    throw new RangeError("PDF preview long edge must be an integer from 1 to 2400");
  }
  if (typeof preferTextLayer !== "boolean") throw new TypeError("preferTextLayer must be a boolean");
  if (typeof collectPages !== "boolean") throw new TypeError("collectPages must be a boolean");
  if (onPageError !== undefined && typeof onPageError !== "function") {
    throw new TypeError("onPageError must be a callback");
  }
  if (!collectPages && typeof onPage !== "function") {
    throw new TypeError("PDF streaming requires an onPage callback");
  }
  if (!pdfModuleUrl || !pdfWorkerUrl) {
    throw new TypeError("PDF recognition requires PDF.js module and worker URLs");
  }
  const encoded = await readOcrInput(source, signal);
  // PDF.js transfers the buffer to its worker. Copy only caller-owned bytes.
  const data = source instanceof Uint8Array || source instanceof ArrayBuffer ? encoded.slice() : encoded;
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
        async function readPage(page) {
          const input = await pdf.getPage(page);
          let regions;
          let width;
          let height;
          try {
            const size = input.getViewport({ scale: 1 });
            const viewport = input.getViewport({ scale: rasterLongEdge / Math.max(size.width, size.height) });
            width = Math.max(1, Math.min(rasterLongEdge, Math.ceil(viewport.width)));
            height = Math.max(1, Math.min(rasterLongEdge, Math.ceil(viewport.height)));
            if (preferTextLayer) {
              try {
                regions = await pdfTextRegions(input, viewport, width, height, pdfjs, signal);
              } catch {
                signal?.throwIfAborted();
              }
            }
            if (!regions || (onPage && includePreview)) {
              canvas.width = width;
              canvas.height = height;
              const context = canvas.getContext("2d", { willReadFrequently: !regions });
              renderTask = input.render({ canvas, canvasContext: context, viewport });
              await renderTask.promise;
            }
          } finally {
            renderTask = undefined;
            input.cleanup();
          }
          signal?.throwIfAborted();
          const pixelWindow = pdfTablePixelWindow(tableRegion, width, height);
          const pixels = regions ? undefined : canvas.getContext("2d").getImageData(...(pixelWindow ?? [0, 0, width, height]));
          const previewTask = onPage && includePreview ? makePdfPreview(canvas, previewLongEdge) : undefined;
          // Preview encoding has captured its bitmap. Release the render canvas before inference.
          canvas.width = canvas.height = 0;
          // Wait for both tasks so a failed preview cannot leave the OCR worker busy.
          const content = regions ? { regions } : recognizePage(pixels, signal, pixelWindow?.slice(0, 2));
          const [ocr, preview] = await Promise.allSettled([content, previewTask]);
          if (ocr.status === "rejected") throw ocr.reason;
          if (preview.status === "rejected") throw preview.reason;
          return {
            result: { page, width, height, ...ocr.value },
            preview: preview.value,
          };
        }
        try {
          const total = end - firstPage + 1;
          for (let page = firstPage; page <= end; page++) {
            signal?.throwIfAborted();
            let rendered;
            try {
              rendered = await readPage(page);
            } catch (error) {
              signal?.throwIfAborted();
              if (!onPageError) throw error;
              canvas.width = canvas.height = 0;
              await onPageError(page, error, total);
              signal?.throwIfAborted();
              continue;
            }
            if (collectPages) pages.push(rendered.result);
            signal?.throwIfAborted();
            if (onPage) await onPage(rendered.result, rendered.preview, total);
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
    tableDetectorModel: sourceUrl(options.tableDetectorModel),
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
  async function recognizePixels(image, signal, tableOptions) {
    signal?.throwIfAborted();
    const current = await getWorker();
    signal?.throwIfAborted();
    const abort = () => {
      worker = undefined;
      current.stop(signal.reason);
    };
    signal?.addEventListener("abort", abort, { once: true });
    try {
      const buffers = [image.data.buffer];
      if (tableOptions === undefined) return await current.call("pixels", image, buffers);
      if (tableOptions.automatic) return await current.call("tables-pixels", image, buffers);
      return await current.call("table-pixels", { image, region: tableOptions.region, origin: tableOptions.origin }, buffers);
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
  function recognizePdfTablePage(source, {
    page, region, pdfModuleUrl, pdfWorkerUrl, pdfOptions, rasterLongEdge, signal,
  } = {}, automatic = false) {
    return enqueue(async () => {
      if (!Number.isInteger(page) || page < 1 || page > 100) {
        throw new RangeError("PDF table recognition requires an integer page number from 1 to 100");
      }
      const tableRegion = automatic ? undefined : region;
      const [result] = await recognizePdfPages(async (image, signal, origin) => {
        const tables = await recognizePixels(image, signal, {
          automatic, region: origin === undefined ? tableRegion : undefined, origin,
        });
        return automatic ? { tables } : { table: tables };
      }, source, {
        pdfModuleUrl, pdfWorkerUrl, pdfOptions, rasterLongEdge, signal, firstPage: page, lastPage: page,
      }, tableRegion);
      return result;
    });
  }
  return {
    recognize: source => enqueue(async () => (await getWorker()).call("image", sourceUrl(source))),
    recognizeTable: (source, { region } = {}) => enqueue(async () =>
      (await getWorker()).call("table", { source: sourceUrl(source), region })),
    recognizeTables: source => enqueue(async () => (await getWorker()).call("tables", sourceUrl(source))),
    recognizeImageData: image => enqueue(async () => (await getWorker()).call("pixels", image)),
    recognizePdf: (source, pdfOptions) => enqueue(() => {
      if (options.preset === "line") {
        throw new Error("The line preset expects an image cropped to one text line");
      }
      if (pdfOptions?.preferTextLayer && (options.words || options.allowedChars ||
          options.orientationModel || (options.rotation ?? 0) !== 0)) {
        throw new Error("PDF text-layer extraction requires line boxes without OCR character or orientation filters");
      }
      return recognizePdfPages(async (image, signal) => ({
        regions: await recognizePixels(image, signal),
      }), source, pdfOptions);
    }),
    recognizePdfTable: (source, settings) => recognizePdfTablePage(source, settings),
    recognizePdfTables: (source, settings) => recognizePdfTablePage(source, settings, true),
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
