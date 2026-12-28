import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import { join, resolve } from "node:path";
import { withBrowser } from "../benchmarks/web_host.mjs";

const [, , modulesPath, browser, bundlePath, image, expected, oversize, oversizedBytes, pdf, mixedPdf, lineFixtures] = process.argv;
if (!expected) {
  throw new Error("Usage: smoke_release.mjs NODE_MODULES BROWSER|- WEB_BUNDLE IMAGE EXPECTED_TEXT");
}
const bundle = resolve(bundlePath);
const routes = new Map([["/", join(bundle, "index.html")]]);
for (const name of [
  "demo.mjs", "browser.mjs", "ocr-worker.mjs", "vision.mjs", "jpeg-decode.wasm", "ocr.mjs", "onnx-metadata.mjs", "ort.wasm.min.mjs",
  "ort-wasm-simd-threaded.mjs", "ort-wasm-simd-threaded.wasm",
  "models/PP-OCRv6_det_tiny.ort", "models/PP-OCRv6_rec_tiny.ort",
]) {
  routes.set("/" + name, join(bundle, name));
}
if (pdf) {
  routes.set("/sample.pdf", resolve(pdf));
  routes.set("/mobile_pdf.html", join(bundle, "mobile_pdf.html"));
  for (const name of ["pdf.mjs", "pdf.worker.mjs"]) {
    routes.set("/pdfjs/" + name, join(bundle, "pdfjs", name));
  }
}
const fontPath = "/pdfjs/standard_fonts/LiberationSans-Regular.ttf";
if (mixedPdf) {
  routes.set("/mixed.pdf", resolve(mixedPdf));
  routes.set(fontPath, join(bundle, fontPath));
}
let fontLoaded = false;
if (pdf && lineFixtures) {
  for (const name of ["blank-page-check.pdf", "damaged-page.pdf"]) {
    routes.set("/" + name, resolve(lineFixtures, name));
  }
}
if (lineFixtures) {
  for (const name of ["progressive-partial.jpg", "empty-detector.onnx", "recovery-line.png", "recovery-line-sideways.png", "recovery-blank.png", "recovery-sideways.png", "recovery-sideways-stamp.png", "recovery-sideways-large.png", "recovery-tiny.png"]) {
    routes.set("/" + name, resolve(lineFixtures, name));
  }
}
let jpegDecoderLoaded = false;
await withBrowser(resolve(modulesPath), browser, routes, async (page) => {
  const externalRequests = [];
  const origin = new URL(page.url()).origin;
  await page.route("**/*", async (route) => {
    const url = route.request().url();
    if (new URL(url).origin === origin) {
      await route.continue();
    } else {
      externalRequests.push(url);
      await route.abort();
    }
  });
  const input = page.locator("input[type=file]");
  const button = page.getByRole("button", { name: "Recognize" });
  const formOrder = await page.evaluate(async () => {
    const { rowOrderWithSlope } = await import("/vision.mjs");
    const boxes = [[10, 14, 70, 34], [210, 34, 270, 54], [10, 39, 70, 59], [210, 59, 270, 79]];
    return Array.from(rowOrderWithSlope(boxes, [0.1, 0.1, 0.1, 0.1]));
  });
  assert.deepEqual(formOrder, [0, 1, 2, 3]);
  assert.equal(await page.locator("select").inputValue(), "document");
  for (const preset of ["fast", "document", "form", "line"]) {
    await page.locator("select").selectOption(preset);
    await input.setInputFiles(resolve(image));
    await button.click();
    await page.waitForFunction(
      () => document.querySelector("#status").textContent !== "" &&
        !document.querySelector("button").disabled,
      null, { timeout: 60_000 },
    );
    assert.equal(await page.locator("#status").textContent(), "Recognition complete.");
    assert.ok((await page.locator("textarea").inputValue()).includes(expected));
    assert.ok(await page.locator(".preview span").count());
  }
  if (lineFixtures) {
    const jpeg = await page.evaluate(async () => {
      const core = await import("/vision.mjs");
      const { createBrowserOcr } = await import("/browser.mjs");
      const url = "/progressive-partial.jpg";
      const bytes = new Uint8Array(await (await fetch(url)).arrayBuffer());
      const { width, height } = core.decodePage(bytes);
      const engine = await createBrowserOcr({ words: true });
      try {
        const regions = await engine.recognize(url);
        let rejected;
        try {
          await engine.recognize(bytes.subarray(0, -2));
        } catch (error) {
          rejected = error.message;
        }
        return { width, height, regions, rejected };
      } finally {
        await engine.close();
      }
    });
    assert.equal(jpegDecoderLoaded, true);
    assert.deepEqual([jpeg.width, jpeg.height], [700, 180]);
    assert.match(jpeg.rejected, /unexpected end of JPEG data/);
    assert.ok(jpeg.regions.some(region => region.text === expected && region.words.length > 0));
    const results = await page.evaluate(async () => {
      const { createBrowserOcr } = await import("/browser.mjs");
      const attempts = [];
      for (const recoverEmpty of [false, true]) {
        const engine = await createBrowserOcr({
          preset: "line", detector: "/empty-detector.onnx", words: true, recoverEmpty,
        });
        try {
          attempts.push(await engine.recognize("/recovery-line.png"));
          if (recoverEmpty) attempts.push(await engine.recognize("/recovery-blank.png"));
        } finally {
          await engine.close();
        }
      }
      const rotated = await createBrowserOcr({
        preset: "line", detector: "/empty-detector.onnx", words: true, recoverEmpty: true, rotation: 90,
      });
      try {
        attempts.push(await rotated.recognize("/recovery-line-sideways.png"));
      } finally {
        await rotated.close();
      }
      return attempts;
    });
    const [withoutRecovery, recovered, blank, rotated] = results;
    assert.deepEqual(withoutRecovery, []);
    assert.deepEqual(blank, []);
    assert.equal(recovered.length, 1);
    assert.equal(recovered[0].text, expected);
    assert.deepEqual(recovered[0].bounds, { left: 0, top: 0, right: 345, bottom: 58 });
    assert.ok(recovered[0].words?.length > 0);
    assert.equal(rotated.length, 1);
    assert.equal(rotated[0].text, expected);
    assert.deepEqual(rotated[0].bounds, { left: 0, top: 0, right: 58, bottom: 345 });
    assert.ok(rotated[0].words?.length > 0);

    const [sideways, smallText, stampOnly, stampRecovered, largeRecovered] = await page.evaluate(async () => {
      const { createBrowserOcr } = await import("/browser.mjs");
      const results = [];
      for (const recoverSideways of [false, true]) {
        const engine = await createBrowserOcr({
          preset: "document", words: true, recoverEmpty: !recoverSideways, recoverSideways,
        });
        try {
          if (!recoverSideways) {
            results.push(await engine.recognize("/recovery-sideways.png"));
            results.push(await engine.recognize("/recovery-tiny.png"));
          }
          results.push(await engine.recognize("/recovery-sideways-stamp.png"));
          if (recoverSideways) results.push(await engine.recognize("/recovery-sideways-large.png"));
        } finally {
          await engine.close();
        }
      }
      return results;
    });
    const gate = smallText.find(({ text }) => text === "Open Gate");
    assert.ok(gate);
    assert.deepEqual(gate.words.map(({ text }) => text), ["Open", "Gate"]);
    for (const { bounds } of [gate, ...gate.words]) {
      assert.ok(0 <= bounds.left && bounds.left < bounds.right && bounds.right <= 360);
      assert.ok(0 <= bounds.top && bounds.top < bounds.bottom && bounds.bottom <= 224);
    }
    assert.deepEqual(stampOnly.map(({ text }) => text), ["OK"]);
    for (const [regions, width, height] of [
      [sideways, 600, 750], [stampRecovered, 600, 750], [largeRecovered, 1200, 1500],
    ]) {
      assert.deepEqual(regions.map(({ text }) => text),
        Array.from({ length: 6 }, (_, index) => "Page orientation check " + (index + 1)));
      for (const region of regions) {
        assert.ok(region.words?.length);
        for (const { bounds: b } of [region, ...region.words]) {
          assert.ok(0 <= b.left && b.left < b.right && b.right <= width);
          assert.ok(0 <= b.top && b.top < b.bottom && b.bottom <= height);
        }
        const b = region.bounds;
        assert.ok(b.bottom - b.top > b.right - b.left);
      }
    }
  }
  if (pdf && lineFixtures) {
    const pages = await page.evaluate(async () => {
      const { createBrowserOcr } = await import("/browser.mjs");
      const engine = await createBrowserOcr({ preset: "document", recoverSideways: true });
      try {
        return await engine.recognizePdf("/blank-page-check.pdf", {
          pdfModuleUrl: "/pdfjs/pdf.mjs", pdfWorkerUrl: "/pdfjs/pdf.worker.mjs", rasterLongEdge: 896,
        });
      } finally {
        await engine.close();
      }
    });
    assert.deepEqual(pages.map(page => page.page), [1, 2, 3]);
    assert.deepEqual(pages[1].regions, []);
    assert.ok([pages[0], pages[2]].every(page => page.regions.some(region => region.text === expected)));
  }
  if (pdf && lineFixtures) {
    const result = await page.evaluate(async () => {
      const { createBrowserOcr } = await import("/browser.mjs");
      const engine = await createBrowserOcr({ words: true });
      try {
        const source = "/damaged-page.pdf";
        const settings = {
          pdfModuleUrl: "/pdfjs/pdf.mjs", pdfWorkerUrl: "/pdfjs/pdf.worker.mjs",
          rasterLongEdge: 896, previewLongEdge: 450, includePreview: true,
        };
        const strictPages = [];
        let strictFailure;
        try {
          await engine.recognizePdf(source, { ...settings, onPage: page => strictPages.push(page.page) });
        } catch (error) {
          strictFailure = error.message;
        }
        const events = [];
        const pages = await engine.recognizePdf(source, {
          ...settings,
          onPage(page, preview, total) {
            events.push({ page: page.page, total, preview: preview.size });
          },
          async onPageError(page, error, total) {
            await new Promise(resolve => setTimeout(resolve, 10));
            events.push({ page, total, error: error.message });
          },
        });
        const stopped = [];
        const controller = new AbortController();
        let cancellation;
        try {
          await engine.recognizePdf(source, {
            ...settings, includePreview: false, signal: controller.signal,
            onPage(page) { stopped.push(page.page); },
            onPageError() { controller.abort("stop at damaged page"); },
          });
        } catch (error) {
          cancellation = String(error);
        }
        let consumerFailure;
        let recovered = 0;
        try {
          await engine.recognizePdf(source, {
            ...settings,
            onPage() { throw new Error("consumer rejected page"); },
            onPageError() { recovered++; },
          });
        } catch (error) {
          consumerFailure = error.message;
        }
        return { strictPages, strictFailure, events, pages, stopped, cancellation, consumerFailure, recovered };
      } finally {
        await engine.close();
      }
    });
    assert.deepEqual(result.strictPages, [1]);
    assert.match(result.strictFailure, /kids object is not an array/);
    assert.deepEqual(result.events.map(event => [event.page, event.total]), [[1, 3], [2, 3], [3, 3]]);
    assert.match(result.events[1].error, /kids object is not an array/);
    assert.ok(result.events[0].preview > 0 && result.events[2].preview > 0);
    assert.deepEqual(result.pages.map(page => page.page), [1, 3]);
    assert.ok(result.pages.every(page => page.regions.some(region => region.text === expected)));
    assert.deepEqual(result.stopped, [1]);
    assert.equal(result.cancellation, "stop at damaged page");
    assert.equal(result.consumerFailure, "consumer rejected page");
    assert.equal(result.recovered, 0);
  }
  if (pdf) {
    await page.setViewportSize({ width: 320, height: 568 });
    assert.ok((await input.getAttribute("accept")).includes("application/pdf"));
    await input.setInputFiles(resolve(pdf));
    await button.click();
    await page.waitForFunction(() => !document.querySelector("button").disabled);
    assert.match(await page.locator("#status").textContent(), /image cropped to one text line/);
    await page.locator("select").selectOption("form");
    await button.click();
    await page.waitForFunction(() => !document.querySelector("button").disabled);
    assert.equal(await page.locator("#status").textContent(), "Recognition complete.");
    assert.equal(await page.locator("figcaption").allTextContents().then(texts => texts.join(",")), "Page 1,Page 2");
    const textPages = (await page.locator("textarea").inputValue()).split("\n\n");
    assert.equal(textPages.length, 2);
    assert.ok(textPages.every(text => text.split("\n").includes(expected)));
    assert.equal(await page.locator("figure").filter({ has: page.locator(".preview span[title=Open]") }).count(), 2);
    await page.waitForFunction(() => [...document.querySelectorAll("figure img")].every(img => img.naturalWidth > 0));
    assert.deepEqual(await page.locator("figure img").evaluateAll(
      images => images.map(img => Math.max(img.naturalWidth, img.naturalHeight)),
    ), [960, 960]);
    assert.ok(await page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth));
    const lifecycle = await page.evaluate(async () => {
      const { createBrowserOcr } = await import("/browser.mjs");
      const engine = await createBrowserOcr({ preset: "document" });
      const setup = { pdfModuleUrl: "/pdfjs/pdf.mjs", pdfWorkerUrl: "/pdfjs/pdf.worker.mjs" };
      try {
        const seen = [];
        const controller = new AbortController();
        let aborted = false;
        try {
          await engine.recognizePdf("/sample.pdf", {
            ...setup,
            signal: controller.signal,
            onPage(page, preview, total) {
              seen.push([page.page, total, preview === undefined]);
              controller.abort();
            },
          });
        } catch (error) {
          aborted = error.name === "AbortError";
        }
        const active = new AbortController();
        let activeAborted = false;
        const originalPostMessage = Worker.prototype.postMessage;
        Worker.prototype.postMessage = function (message, ...rest) {
          originalPostMessage.call(this, message, ...rest);
          if (message?.method === "pixels") queueMicrotask(() => active.abort());
        };
        try {
          await engine.recognizePdf("/sample.pdf", { ...setup, signal: active.signal });
        } catch (error) {
          activeAborted = error.name === "AbortError";
        } finally {
          Worker.prototype.postMessage = originalPostMessage;
        }
        let invalidSize = false;
        try {
          await engine.recognizePdf("/sample.pdf", { ...setup, rasterLongEdge: 2401 });
        } catch (error) {
          invalidSize = error instanceof RangeError;
        }
        let previewFailed = false;
        const toBlob = HTMLCanvasElement.prototype.toBlob;
        HTMLCanvasElement.prototype.toBlob = callback => callback(null);
        try {
          await engine.recognizePdf("/sample.pdf", {
            ...setup, firstPage: 1, lastPage: 1, includePreview: true, onPage() {},
          });
        } catch (error) {
          previewFailed = error.message === "PDF preview failed";
        } finally {
          HTMLCanvasElement.prototype.toBlob = toBlob;
        }
        const previews = [];
        const previewOptions = {
          ...setup, firstPage: 2, lastPage: 2, rasterLongEdge: 1600, includePreview: true,
          async onPage(_page, preview) {
            const bitmap = await createImageBitmap(preview);
            try {
              previews.push(Math.max(bitmap.width, bitmap.height));
            } finally {
              bitmap.close();
            }
          },
        };
        const pageRange = await engine.recognizePdf("/sample.pdf", previewOptions);
        const previewRange = await engine.recognizePdf("/sample.pdf", { ...previewOptions, previewLongEdge: 640 });
        const bytes = new Uint8Array(await (await fetch("/sample.pdf")).arrayBuffer());
        const source = bytes.slice();
        const streamed = [];
        const streamReturn = await engine.recognizePdf(bytes, {
          ...setup, firstPage: 2, lastPage: 2, rasterLongEdge: 1600, collectPages: false,
          async onPage(page, _preview, total) {
            await Promise.resolve();
            streamed.push([page, total]);
          },
        });
        let invalidStream = false;
        try {
          await engine.recognizePdf("/sample.pdf", { ...setup, collectPages: false });
        } catch (error) {
          invalidStream = error instanceof TypeError;
        }
        return { seen, aborted, activeAborted, invalidSize, previewFailed, invalidStream,
          previews, sameRegions: JSON.stringify(previewRange) === JSON.stringify(pageRange),
          sameStream: JSON.stringify(streamed) === JSON.stringify([[pageRange[0], 1]]),
          streamReturn: streamReturn.length,
          bytesPreserved: bytes.length === source.length && bytes.every((byte, index) => byte === source[index]),
          range: pageRange.map(page => [page.page, Math.max(page.width, page.height)]) };
      } finally {
        await engine.close();
      }
    });
    assert.deepEqual(lifecycle, { seen: [[1, 2, true]], aborted: true, activeAborted: true,
      invalidSize: true, previewFailed: true, invalidStream: true, previews: [1600, 640],
      sameRegions: true, sameStream: true, streamReturn: 0, bytesPreserved: true, range: [[2, 1600]] });
  }
  if (mixedPdf) {
    const hybrid = await page.evaluate(async () => {
      const { createBrowserOcr } = await import("/browser.mjs");
      const engine = await createBrowserOcr();
      const pdf = {
        pdfModuleUrl: "/pdfjs/pdf.mjs", pdfWorkerUrl: "/pdfjs/pdf.worker.mjs",
        pdfOptions: { standardFontDataUrl: new URL("/pdfjs/standard_fonts/", location.href).href, useSystemFonts: false },
        rasterLongEdge: 1600, previewLongEdge: 640, preferTextLayer: true, includePreview: true,
      };
      let pixelRequests = 0;
      const post = Worker.prototype.postMessage;
      Worker.prototype.postMessage = function(message, ...transfer) {
        if (message?.method === "pixels") pixelRequests++;
        return post.call(this, message, ...transfer);
      };
      const previews = [];
      try {
        const pages = await engine.recognizePdf("/mixed.pdf", {
          ...pdf,
          async onPage(page, preview, total) {
            const bitmap = await createImageBitmap(preview);
            try {
              previews.push([page.page, total, Math.max(bitmap.width, bitmap.height)]);
            } finally {
              bitmap.close();
            }
          },
        });
        const requests = pixelRequests;
        const cancel = new AbortController();
        let aborted = false;
        try {
          await engine.recognizePdf("/mixed.pdf", {
            ...pdf, includePreview: false, signal: cancel.signal, onPage: () => cancel.abort(),
          });
        } catch (error) {
          aborted = error.name === "AbortError";
        }
        return { pages, previews, requests, aborted, abortRequests: pixelRequests - requests };
      } finally {
        Worker.prototype.postMessage = post;
        await engine.close();
      }
    });
    assert.ok(fontLoaded, "Helvetica fallback must load the packaged Liberation Sans font");
    assert.equal(hybrid.requests, 2);
    assert.deepEqual(hybrid.previews, [[1, 3, 640], [2, 3, 640], [3, 3, 640]]);
    assert.equal(hybrid.aborted, true);
    assert.equal(hybrid.abortRequests, 0);
    assert.deepEqual(hybrid.pages[0].regions.map(region => region.text), ["Embedded text 2026"]);
    assert.ok(hybrid.pages.slice(1).every(page => page.regions.some(region => region.text.includes(expected))));
    for (const page of hybrid.pages) for (const { bounds } of page.regions) {
      assert.ok(0 <= bounds.left && bounds.left < bounds.right && bounds.right <= page.width);
      assert.ok(0 <= bounds.top && bounds.top < bounds.bottom && bounds.bottom <= page.height);
    }
  }
  for (const [file, message] of [[oversize, "4200"], [oversizedBytes, "64 MiB"]]) {
    if (!file) continue;
    await input.setInputFiles(resolve(file));
    await button.click();
    await page.waitForFunction(
      () => !document.querySelector("button[type=submit]").disabled,
    );
    const failure = await page.locator("#status").textContent();
    assert.ok(failure.includes(message), "Expected " + message + " in the error, got: " + failure);
    assert.equal(await page.locator("textarea").inputValue(), "");
  }
  if (process.env.MOONBIT_OCR_TEST_JPEG_RETRY) {
    await input.setInputFiles(resolve(process.env.MOONBIT_OCR_TEST_JPEG_RETRY));
    await button.click();
    await page.waitForFunction(() => !document.querySelector("button[type=submit]").disabled);
    assert.equal(await page.locator("#status").textContent(), "Recognition complete.");
    assert.ok((await page.locator("textarea").inputValue()).trim().length > 0);
  }
  if (pdf) {
    await page.goto(origin + "/mobile_pdf.html");
    await page.getByLabel("Device and OS").fill("Desktop browser with test viewport");
    await page.getByLabel("Browser and version").fill("Playwright");
    await page.getByLabel("Build tag or commit").fill("release check");
    await page.getByLabel("Cache state").selectOption("repeat");
    await page.getByLabel("PDF raster long edge in pixels").fill("896");
    await page.getByLabel("Scan PDF").setInputFiles(resolve(pdf));
    await page.getByRole("button", { name: "Run once" }).click();
    await page.getByRole("status").getByText("Complete.", { exact: true }).waitFor();
    const downloadButton = page.getByRole("button", { name: "Download JSON" });
    const download = page.waitForEvent("download");
    await downloadButton.click();
    const file = await download;
    assert.equal(file.suggestedFilename(), "moonglyph-pdf-run.json");
    const record = JSON.parse(await page.getByLabel("Run JSON").inputValue());
    assert.deepEqual(JSON.parse(await readFile(await file.path(), "utf8")), record);
    assert.equal(record.cache_state, "repeat");
    assert.ok(record.viewport_css_pixels.width > 0 && record.device_pixel_ratio > 0);
    assert.deepEqual(record.pages.map(page => page.page), [1, 2]);
    assert.ok(record.pages.every(page => page.regions > 0 && page.preview_bytes > 0));
    assert.ok(record.first_page_ms > 0 && record.total_ms >= record.first_page_ms);
    await file.delete();
  }
  assert.deepEqual(externalRequests, []);
}, path => {
  if (path === fontPath) fontLoaded = true;
  if (path === "/jpeg-decode.wasm") jpegDecoderLoaded = true;
});
