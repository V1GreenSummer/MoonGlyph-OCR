///|
extern "js" fn pdf_test_engine() -> @browser.Engine =
  #| () => ({ async recognizePdf(_source, options) {
  #|   if (options.preferTextLayer !== true || options.rasterLongEdge !== 1600) {
  #|     throw new Error("PDF options did not reach the browser engine");
  #|   }
  #|   const page = { page: 1, width: 1600, height: 550, regions: [
  #|     { text: "PDF text", bounds: { left: 10, top: 20, right: 80, bottom: 35 }, confidence: 1 }
  #|   ] };
  #|   await options.onPage(page, undefined, 1);
  #|   return [page];
  #| } })

///|
async test "PDF text-layer option and page callback use typed results" {
  let seen = []
  let pages = pdf_test_engine().recognize_pdf(
    @browser.ImageSource::from_url("sample.pdf"),
    pdf_module_url="pdf.mjs",
    pdf_worker_url="pdf.worker.mjs",
    raster_long_edge=1600,
    prefer_text_layer=true,
    on_page=(page, total) => seen.push((page.page, total)),
  )
  assert_eq(seen, [(1, 1)])
  assert_eq(pages[0].regions[0].text, "PDF text")
  assert_true(pages[0].regions[0].words.is_empty())
}
