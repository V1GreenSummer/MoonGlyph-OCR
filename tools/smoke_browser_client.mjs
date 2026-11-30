import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import { join, resolve } from "node:path";
import { withBrowser } from "../benchmarks/web_host.mjs";

const [, , modules, browser, site, image, expected, ...pdfs] = process.argv;
if (!expected) {
  throw new Error("Usage: smoke_browser_client.mjs NODE_MODULES BROWSER|- SITE IMAGE EXPECTED_TEXT [PDF ...]");
}
const pdfBytes = await Promise.all(pdfs.map(async path => Array.from(await readFile(path))));
const root = resolve(site);
const routes = new Map([
  ["/", join(root, "index.html")],
  ["/client.mjs", join(root, "client.mjs")],
  ["/sample.png", resolve(image)],
]);
const tableModel = process.env.MOONBIT_OCR_TEST_TABLE_MODEL;
const tableImage = process.env.MOONBIT_OCR_TEST_TABLE_IMAGE;
const denseTable = process.env.MOONBIT_OCR_TEST_DENSE_TABLE;
const tablePage = process.env.MOONBIT_OCR_TEST_TABLE_PAGE;
const tablePdf = process.env.MOONBIT_OCR_TEST_TABLE_PDF;
const tableDetector = process.env.MOONBIT_OCR_TEST_TABLE_DETECTOR;
const autoTableImage = process.env.MOONBIT_OCR_TEST_AUTO_TABLE_IMAGE;
const autoTablePdf = process.env.MOONBIT_OCR_TEST_AUTO_TABLE_PDF;
const recoveryImage = process.env.MOONBIT_OCR_TEST_RECOVERY_IMAGE;
if (recoveryImage) routes.set("/small-print.png", resolve(recoveryImage));
if (tableModel && tableImage) {
  routes.set("/table-model.onnx", resolve(tableModel));
  routes.set("/table-sample.png", resolve(tableImage));
  if (denseTable) routes.set("/dense-table.png", resolve(denseTable));
  if (tablePage) routes.set("/table-page.png", resolve(tablePage));
  if (tablePdf) routes.set("/table-page.pdf", resolve(tablePdf));
}
if (tableDetector && autoTableImage && autoTablePdf) {
  routes.set("/table-detector.onnx", resolve(tableDetector));
  routes.set("/two-tables.png", resolve(autoTableImage));
  routes.set("/two-tables.pdf", resolve(autoTablePdf));
}
if (pdfs.length || tablePdf || autoTablePdf) {
  for (const asset of ["pdf.mjs", "pdf.worker.mjs"]) {
    routes.set("/ocr/pdfjs/" + asset, join(root, "ocr", "pdfjs", asset));
  }
}
for (const asset of [
  "browser.mjs", "ocr-worker.mjs", "vision.mjs", "jpeg-decode.wasm", "ocr.mjs", "onnx-metadata.mjs", "ort.wasm.min.mjs",
  "ort-wasm-simd-threaded.mjs", "ort-wasm-simd-threaded.wasm",
  "models/PP-OCRv6_det_tiny.ort", "models/PP-OCRv6_rec_tiny.ort",
]) {
  routes.set("/ocr/" + asset, join(root, "ocr", asset));
}
await withBrowser(resolve(modules), browser, routes, async (page) => {
  const origin = new URL(page.url()).origin;
  const external = [];
  await page.route("**/*", async (route) => {
    const url = route.request().url();
    if (new URL(url).origin === origin) {
      await route.continue();
    } else {
      external.push(url);
      await route.abort();
    }
  });
  await page.locator("input[type=file]").setInputFiles(resolve(image));
  await page.getByRole("button", { name: "Recognize" }).click();
  await page.getByRole("status").getByText("Recognition complete.").waitFor();
  const imageText = await page.locator("textarea").inputValue();
  assert.ok(imageText.includes(expected));
  assert.equal(await page.locator("figure").count(), 1);
  assert.ok(await page.locator(".preview span").count());
  await page.evaluate(() => {
    Object.defineProperty(navigator, "clipboard", {
      configurable: true,
      value: { writeText: async text => { window.copiedText = text; } },
    });
  });
  await page.getByRole("button", { name: "Copy text" }).click();
  await page.getByRole("status").getByText("Text copied.").waitFor();
  assert.equal(await page.evaluate(() => window.copiedText), imageText);
  if (recoveryImage) {
    const recovery = await page.evaluate(async () => {
      const { createBrowserOcr } = await import("/ocr/browser.mjs");
      const { openRecoveringOcr, readUrl, closeOcr } = await import("/client.mjs");
      const baseline = await createBrowserOcr({ preset: "fast" });
      let before;
      try {
        before = await baseline.recognize("/small-print.png");
      } finally {
        await baseline.close();
      }
      const retry = await openRecoveringOcr("/ocr/browser.mjs");
      try {
        return { before, after: JSON.parse(await readUrl(retry, "/small-print.png")) };
      } finally {
        await closeOcr(retry);
      }
    });
    assert.deepEqual(recovery.before, []);
    assert.ok(recovery.after.some(region => region.text === "Recovery check"));
  }
  if (tableModel && tableImage) {
    const { table, dense, fromPage, invalid, fromPdf, invalidPage, invalidRegion, cancelled, pixelBytes } = await page.evaluate(async ({ imagePage, pdfPage, denseImage }) => {
      const { openTableOcr, readTable, readTableRegion, readPdfTable, closeOcr } = await import("/client.mjs");
      const engine = await openTableOcr("/ocr/browser.mjs", "/table-model.onnx");
      try {
        const table = JSON.parse(await readTable(engine, "/table-sample.png"));
        const dense = denseImage ? JSON.parse(await readTable(engine, "/dense-table.png")) : undefined;
        if (!imagePage) return { table, dense };
        const invalid = await engine.recognizeTable("/table-page.png", {
          region: { left: 147, top: 93, right: 931, bottom: 453 },
        }).then(() => null, error => error.name);
        const fromPage = JSON.parse(await readTableRegion(engine, "/table-page.png", 147, 93, 787, 453));
        if (!pdfPage) return { table, dense, fromPage, invalid };
        const region = { left: 147, top: 93, right: 787, bottom: 453 };
        const pdfOptions = {
          pdfModuleUrl: "/ocr/pdfjs/pdf.mjs", pdfWorkerUrl: "/ocr/pdfjs/pdf.worker.mjs",
          rasterLongEdge: 930, region,
        };
        const invalidPage = await engine.recognizePdfTable("/table-page.pdf", { ...pdfOptions, page: 3 })
          .then(() => null, error => error.name);
        const controller = new AbortController();
        controller.abort();
        const cancelled = await engine.recognizePdfTable("/table-page.pdf", {
          ...pdfOptions, page: 2, signal: controller.signal,
        }).then(() => null, error => error.name);
        const invalidRegion = await engine.recognizePdfTable("/table-page.pdf", {
          ...pdfOptions, region: { ...region, right: 931 }, page: 2,
        }).then(() => null, error => error.name);
        const send = Worker.prototype.postMessage;
        const pixelBytes = [];
        Worker.prototype.postMessage = function (message, ...args) {
          if (message.method === "table-pixels") pixelBytes.push(message.input.image.data.byteLength);
          return send.call(this, message, ...args);
        };
        try {
          const fromPdf = JSON.parse(await readPdfTable(engine, "/table-page.pdf", 2, region, 930));
          return { table, dense, fromPage, invalid, fromPdf, invalidPage, invalidRegion, cancelled, pixelBytes };
        } finally {
          Worker.prototype.postMessage = send;
        }
      } finally {
        await closeOcr(engine);
      }
    }, { imagePage: Boolean(tablePage), pdfPage: Boolean(tablePdf), denseImage: Boolean(denseTable) });
    assert.deepEqual([table.rows, table.columns], [3, 2]);
    assert.equal(table.cells.length, 6);
    assert.equal(table.cells.find(cell => cell.row === 1 && cell.column === 0).text, "Apple");
    if (denseTable) {
      assert.deepEqual([dense.rows, dense.columns, dense.cells.length], [45, 10, 450]);
      assert.deepEqual(dense.cells.filter(cell => cell.row === 44).map(cell => cell.text),
        Array.from({ length: 10 }, (_, col) => String(4400 + col)));
    }
    if (tablePage) {
      assert.equal(invalid, "RangeError");
      for (const cell of table.cells) {
        if (cell.bounds) {
          cell.bounds.left += 147;
          cell.bounds.right += 147;
          cell.bounds.top += 93;
          cell.bounds.bottom += 93;
        }
      }
      assert.deepEqual(fromPage, table);
    }
    if (tablePdf) {
      assert.equal(invalidPage, "RangeError");
      assert.equal(invalidRegion, "RangeError");
      assert.deepEqual(pixelBytes, [640 * 360 * 4]);
      assert.equal(cancelled, "AbortError");
      assert.deepEqual(fromPdf, { page: 2, width: 930, height: 600, table: fromPage });
    }
  }
  if (tableModel && tableDetector && autoTableImage && autoTablePdf) {
    const result = await page.evaluate(async () => {
      const { openAutomaticTableOcr, readTables, readPdfTables, closeOcr } = await import("/client.mjs");
      const engine = await openAutomaticTableOcr("/ocr/browser.mjs", "/table-model.onnx", "/table-detector.onnx");
      try {
        return {
          image: JSON.parse(await readTables(engine, "/two-tables.png")),
          pdf: JSON.parse(await readPdfTables(engine, "/two-tables.pdf", 2, 1220)),
          empty: JSON.parse(await readTables(engine, "/sample.png")),
        };
      } finally {
        await closeOcr(engine);
      }
    });
    assert.deepEqual(result.empty, []);
    assert.deepEqual(result.pdf, { page: 2, width: 930, height: 1220, tables: result.image });
    assert.equal(result.image.length, 2);
    assert.ok(result.image[0].bounds.bottom < result.image[1].bounds.top);
    for (const table of result.image) {
      assert.equal(table.error ?? null, null);
      assert.deepEqual(table.table.cells.map(cell => cell.text), ["Item", "Price", "Apple", "4.50", "Pear", "6.25"]);
    }
  }
  if (pdfs.length) {
    await page.locator("input[type=file]").setInputFiles(resolve(pdfs[0]));
    await page.evaluate(() => {
      const previews = document.querySelector("#previews");
      const observer = new MutationObserver(() => {
        if (!previews.querySelector("figcaption")) return;
        observer.disconnect();
        document.querySelector("#cancel").click();
      });
      observer.observe(previews, { childList: true });
    });
    await page.getByRole("button", { name: "Recognize" }).click();
    await page.getByRole("status").getByText("Recognition cancelled.").waitFor();
    assert.deepEqual(await page.locator("figcaption").allTextContents(), ["Page 1"]);
    assert.ok((await page.locator("textarea").inputValue()).includes(expected));
  }
  for (const pdf of pdfs) {
    await page.locator("input[type=file]").setInputFiles(resolve(pdf));
    await page.getByRole("button", { name: "Recognize" }).click();
    await page.waitForFunction(() => !document.querySelector("button[type=submit]").disabled);
    assert.equal(await page.getByRole("status").textContent(), "Recognition complete.");
    assert.deepEqual(await page.locator("figcaption").allTextContents(), ["Page 1", "Page 2"]);
    const pages = (await page.locator("textarea").inputValue()).split("\n\n");
    assert.equal(pages.length, 2);
    assert.ok(pages.every(text => text.includes(expected)));
    for (const figure of await page.locator("figure").all()) {
      await figure.scrollIntoViewIfNeeded();
      await figure.locator("img").evaluate(img => img.decode());
      assert.equal(await figure.locator("img").evaluate(img => Math.max(img.naturalWidth, img.naturalHeight)), 960);
      assert.ok(await figure.locator(".preview span[title]").count());
    }
    assert.ok(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth));
  }
  if (process.env.MOONBIT_OCR_TEST_DAMAGED_PDF) {
    await page.locator("input[type=file]").setInputFiles(resolve(process.env.MOONBIT_OCR_TEST_DAMAGED_PDF));
    await page.getByRole("button", { name: "Recognize" }).click();
    await page.waitForFunction(() => !document.querySelector("button[type=submit]").disabled);
    assert.equal(await page.getByRole("status").textContent(), "Recognition complete. 1 page failed.");
    assert.deepEqual(await page.locator("figcaption").allTextContents(), ["Page 1", "Page 3"]);
    assert.match(await page.locator("#previews").innerText(), /Could not recognize page 2 of 3/);
    const pages = (await page.locator("textarea").inputValue()).split("\n\n");
    assert.equal(pages.length, 2);
    assert.ok(pages.every(text => text.includes(expected)));
  }
  const atDetectorLimit = await page.evaluate(async () => {
    const { openOcrAtDetectorLimit, readUrl, closeOcr } = await import("/client.mjs");
    const invalid = await openOcrAtDetectorLimit("/ocr/browser.mjs", 0)
      .then(async engine => { await closeOcr(engine); return false; }, () => true);
    const engine = await openOcrAtDetectorLimit("/ocr/browser.mjs", 896);
    try {
      return { invalid, regions: JSON.parse(await readUrl(engine, "/sample.png")) };
    } finally {
      await closeOcr(engine);
    }
  });
  assert.equal(atDetectorLimit.invalid, true);
  assert.ok(atDetectorLimit.regions.some(region => region.text.includes(expected)));
  const outputs = await page.evaluate(async (documents) => {
    const { openOcr, readBytes, readUrl, readPdf, readPdfAtSize, closeOcr } = await import("/client.mjs");
    const engine = await openOcr("/ocr/browser.mjs");
    const bytes = new Uint8Array(await (await fetch("/sample.png")).arrayBuffer());
    try {
      await readBytes(engine, new Uint8Array([0]));
      throw new Error("bad image produced a result");
    } catch (error) {
      if (error.message === "bad image produced a result") throw error;
    }
    for (const pdf of documents) {
      let rejected = false;
      try {
        await readBytes(engine, new Uint8Array(pdf));
      } catch {
        rejected = true;
      }
      if (!rejected) throw new Error("PDF bytes unexpectedly produced an OCR result");
    }
    if (documents.length) {
      let rejected = false;
      try {
        await readPdf(engine, new TextEncoder().encode("%PDF-1.7\ninvalid"));
      } catch {
        rejected = true;
      }
      if (!rejected) throw new Error("Invalid PDF unexpectedly produced an OCR result");
      const pages = JSON.parse(await readPdfAtSize(engine, new Uint8Array(documents[0]), 1600));
      if (pages.length !== 2 || pages.some(page => Math.max(page.width, page.height) !== 1600)) {
        throw new Error("MoonBit PDF component did not use the requested raster size");
      }
    }
    const pending = [readBytes(engine, bytes), readUrl(engine, "/sample.png")];
    const finalPdf = documents.length ? readPdf(engine, new Uint8Array(documents[0])) : undefined;
    await Promise.all([...pending, finalPdf, closeOcr(engine)]);
    if (finalPdf && JSON.parse(await finalPdf).length !== 2) {
      throw new Error("Closing the engine did not finish queued PDF pages");
    }
    const results = await Promise.all(pending);
    try {
      await readBytes(engine, bytes);
      throw new Error("closed engine produced a result");
    } catch (error) {
      if (error.message === "closed engine produced a result") throw error;
    }
    return results.map(text => JSON.parse(text));
  }, pdfBytes);
  assert.deepEqual(outputs[0], outputs[1]);
  assert.equal(outputs[0].map(region => region.text).join("\n"), imageText);
  const line = outputs[0].find(region => region.text.includes(expected));
  assert.ok(line);
  assert.ok(line.bounds.right > line.bounds.left && line.bounds.bottom > line.bounds.top);
  assert.ok(line.words.length > 0);
  assert.deepEqual(external, []);
});
