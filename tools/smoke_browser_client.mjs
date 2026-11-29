import assert from "node:assert/strict";
import { join, resolve } from "node:path";
import { withBrowser } from "../benchmarks/web_host.mjs";

const [, , modules, browser, site, image, expected] = process.argv;
if (!expected) {
  throw new Error("Usage: smoke_browser_client.mjs NODE_MODULES BROWSER|- SITE IMAGE EXPECTED_TEXT");
}
const root = resolve(site);
const routes = new Map([
  ["/", join(root, "index.html")],
  ["/client.mjs", join(root, "client.mjs")],
  ["/sample.png", resolve(image)],
]);
for (const asset of [
  "browser.mjs", "vision.mjs", "ocr.mjs", "onnx-metadata.mjs", "ort.wasm.min.mjs",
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
  const fromFile = JSON.parse(await page.locator("pre").textContent());
  const outputs = await page.evaluate(async () => {
    const { openOcr, readBytes, readUrl, closeOcr } = await import("/client.mjs");
    const engine = await openOcr("/ocr/browser.mjs");
    const bytes = new Uint8Array(await (await fetch("/sample.png")).arrayBuffer());
    try {
      await readBytes(engine, new Uint8Array([0]));
      throw new Error("bad image produced a result");
    } catch (error) {
      if (error.message === "bad image produced a result") throw error;
    }
    const pending = [readBytes(engine, bytes), readUrl(engine, "/sample.png")];
    await Promise.all([...pending, closeOcr(engine)]);
    const results = await Promise.all(pending);
    try {
      await readBytes(engine, bytes);
      throw new Error("closed engine produced a result");
    } catch (error) {
      if (error.message === "closed engine produced a result") throw error;
    }
    return results.map(text => JSON.parse(text));
  });
  assert.deepEqual(outputs, [fromFile, fromFile]);
  const line = fromFile.find(region => region.text.includes(expected));
  assert.ok(line);
  assert.ok(line.bounds.right > line.bounds.left && line.bounds.bottom > line.bounds.top);
  assert.ok(line.words.length > 0);
  assert.deepEqual(external, []);
});
