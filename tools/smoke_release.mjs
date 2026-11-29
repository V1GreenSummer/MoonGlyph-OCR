import assert from "node:assert/strict";
import { join, resolve } from "node:path";
import { withBrowser } from "../benchmarks/web_host.mjs";

const [, , modulesPath, browser, bundlePath, image, expected, oversize, oversizedBytes] = process.argv;
if (!expected) {
  throw new Error("Usage: smoke_release.mjs NODE_MODULES BROWSER|- WEB_BUNDLE IMAGE EXPECTED_TEXT");
}
const bundle = resolve(bundlePath);
const routes = new Map([["/", join(bundle, "index.html")]]);
for (const name of [
  "demo.mjs", "browser.mjs", "vision.mjs", "ocr.mjs", "onnx-metadata.mjs", "ort.wasm.min.mjs",
  "ort-wasm-simd-threaded.mjs", "ort-wasm-simd-threaded.wasm",
  "models/PP-OCRv6_det_tiny.ort", "models/PP-OCRv6_rec_tiny.ort",
]) {
  routes.set("/" + name, join(bundle, name));
}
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
  assert.equal(await page.locator("select").inputValue(), "document");
  for (const preset of ["fast", "document"]) {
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
  }
  for (const [file, message] of [[oversize, "4200"], [oversizedBytes, "64 MiB"]]) {
    if (!file) continue;
    await input.setInputFiles(resolve(file));
    await button.click();
    await page.waitForFunction(
      (expected) => document.querySelector("#status").textContent.includes(expected) &&
        !document.querySelector("button").disabled,
      message, { timeout: 5_000 },
    );
    assert.equal(await page.locator("textarea").inputValue(), "");
  }
  assert.deepEqual(externalRequests, []);
});
