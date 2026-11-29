import { createServer } from "node:http";
import { readFile } from "node:fs/promises";
import { extname, join } from "node:path";
import { pathToFileURL } from "node:url";
import { setTimeout as delay } from "node:timers/promises";

export function moonRoutes(root, dist, bundle) {
  const runtime = bundle ?? dist;
  const adapter = bundle ?? join(root, "web");
  return new Map([
    ["/core.mjs", bundle ? join(bundle, "vision.mjs") : join(root, "_build/js/release/build/web/web.js")],
    ["/ocr.mjs", join(adapter, "ocr.mjs")],
    ["/onnx-metadata.mjs", join(adapter, "onnx-metadata.mjs")],
    ["/ort.wasm.min.mjs", join(runtime, "ort.wasm.min.mjs")],
    ["/ort-wasm-simd-threaded.mjs", join(runtime, "ort-wasm-simd-threaded.mjs")],
    ["/ort-wasm-simd-threaded.wasm", join(runtime, "ort-wasm-simd-threaded.wasm")],
  ]);
}

const types = new Map([
  [".mjs", "text/javascript"], [".js", "text/javascript"], [".wasm", "application/wasm"],
  [".png", "image/png"], [".jpg", "image/jpeg"], [".html", "text/html"],
]);

export async function withBrowser(modules, chromium, routes, run, onAsset, { pace } = {}) {
  const playwright = await import(
    pathToFileURL(join(modules, "playwright-core", "index.mjs"))
  );
  const name = process.env.MOONBIT_OCR_TEST_BROWSER ?? "chromium";
  if (!["chromium", "firefox", "webkit"].includes(name)) {
    throw new Error("Unknown test browser: " + name);
  }
  const browserType = playwright[name];
  const device = process.env.MOONBIT_OCR_TEST_DEVICE;
  const contextOptions = device ? playwright.devices[device] : undefined;
  if (device && !contextOptions) throw new Error("Unknown Playwright device: " + device);
  const server = createServer(async (request, response) => {
    const path = new URL(request.url, "http://127.0.0.1").pathname;
    if (path === "/" && !routes.has(path)) {
      response.writeHead(200, { "Content-Type": "text/html" });
      response.end("<!doctype html><meta charset=utf-8><title>MoonGlyph OCR integration test</title>");
      return;
    }
    const asset = routes.get(path);
    if (!asset) {
      response.writeHead(404).end();
      return;
    }
    try {
      const file = typeof asset === "string";
      const body = file ? await readFile(asset) : asset.body;
      const headers = {
        "Content-Type": types.get(extname(file ? asset : path)) ?? "application/octet-stream",
        "Content-Length": body.length,
      };
      if (!file && asset.encoding) {
        headers["Content-Encoding"] = asset.encoding;
      }
      if (pace) await pace(body.length);
      response.writeHead(200, headers);
      response.end(body);
      onAsset?.(path, body.length);
    } catch {
      response.writeHead(404).end();
    }
  });
  await new Promise((ready, reject) => {
    server.once("error", reject);
    server.listen(0, "127.0.0.1", ready);
  });
  let browser;
  try {
    browser = await browserType.launch({
      executablePath: chromium === "-" ? undefined : chromium,
      headless: true,
    });
    const page = await browser.newPage(contextOptions);
    await page.goto("http://127.0.0.1:" + server.address().port);
    return await run(page);
  } finally {
    await browser?.close();
    server.close();
  }
}

export async function measureBrowserPss(page, operation) {
  const cdp = await page.context().browser().newBrowserCDPSession();
  const interval = 100;
  async function sample() {
    const { processInfo } = await cdp.send("SystemInfo.getProcessInfo");
    const pids = [...new Set(processInfo.map(({ id }) => id))];
    const values = await Promise.all(pids.map(async (pid) => {
      try {
        const stats = await readFile(`/proc/${pid}/smaps_rollup`, "utf8");
        const pss = stats.match(/^Pss:\s+(\d+) kB$/m);
        if (!pss) throw new Error(`No PSS in Chromium process ${pid}`);
        return Number(pss[1]);
      } catch (error) {
        if (error.code === "ENOENT" || error.code === "ESRCH") return 0;
        throw error;
      }
    }));
    if (!values.some((value) => value > 0)) throw new Error("No Chromium PSS samples");
    return values.reduce((total, value) => total + value, 0);
  }
  try {
    const baseline = await sample();
    let peak = baseline;
    let samples = 1;
    const stop = new AbortController();
    const polling = (async () => {
      while (!stop.signal.aborted) {
        await delay(interval, undefined, { signal: stop.signal });
        peak = Math.max(peak, await sample());
        ++samples;
      }
    })().catch((error) => {
      if (error.name !== "AbortError") return error;
    });
    let records;
    try {
      records = await operation();
    } finally {
      stop.abort();
      const failure = await polling;
      if (failure) throw failure;
    }
    peak = Math.max(peak, await sample());
    ++samples;
    return {
      records,
      memory: { baseline_pss_kib: baseline, peak_pss_kib: peak, samples, interval_ms: interval },
    };
  } finally {
    await cdp.detach();
  }
}
