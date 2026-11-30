///|
#export_name("openOcr")
pub fn open_ocr(bundle_url : String) -> @js_async.Promise[@browser.Engine] {
  @js_async.Promise::from_async(() => {
    @browser.Engine::open(bundle_url, preset=Document, words=true)
  })
}

///|
#export_name("openOcrAtDetectorLimit")
pub fn open_ocr_at_detector_limit(
  bundle_url : String,
  detector_limit : Int32,
) -> @js_async.Promise[@browser.Engine] {
  @js_async.Promise::from_async(() => {
    @browser.Engine::open(bundle_url, preset=Document, detector_limit~)
  })
}

///|
#export_name("openRecoveringOcr")
pub fn open_recovering_ocr(bundle_url : String) -> @js_async.Promise[@browser.Engine] {
  @js_async.Promise::from_async(() => {
    @browser.Engine::open(bundle_url, preset=Fast, recover_empty=true)
  })
}

///|
#export_name("openTableOcr")
pub fn open_table_ocr(
  bundle_url : String,
  model_url : String,
) -> @js_async.Promise[@browser.Engine] {
  @js_async.Promise::from_async(() => {
    @browser.Engine::open(bundle_url, preset=Form, table_model_url=model_url)
  })
}

///|
#export_name("openAutomaticTableOcr")
pub fn open_automatic_table_ocr(
  bundle_url : String,
  structure_url : String,
  detector_url : String,
) -> @js_async.Promise[@browser.Engine] {
  @js_async.Promise::from_async(() => {
    @browser.Engine::open(
      bundle_url, preset=Form, table_model_url=structure_url, table_detector_url=detector_url,
    )
  })
}

///|
#export_name("readTables")
pub fn read_tables(
  engine : @browser.Engine,
  image : @browser.ImageSource,
) -> @js_async.Promise[String] {
  @js_async.Promise::from_async(() => {
    ToJson::to_json(engine.recognize_tables(image)).stringify()
  })
}

///|
#export_name("readPdfTables")
pub fn read_pdf_tables(
  engine : @browser.Engine,
  file : @browser.ImageSource,
  page : Int32,
  raster_long_edge : Int32,
) -> @js_async.Promise[String] {
  @js_async.Promise::from_async(() => {
    let result = engine.recognize_pdf_tables(
      file, pdf_module_url="./ocr/pdfjs/pdf.mjs", pdf_worker_url="./ocr/pdfjs/pdf.worker.mjs",
      page~, raster_long_edge~,
    )
    ToJson::to_json(result).stringify()
  })
}

///|
#export_name("readTable")
pub fn read_table(
  engine : @browser.Engine,
  image : @browser.ImageSource,
) -> @js_async.Promise[String] {
  @js_async.Promise::from_async(() => {
    ToJson::to_json(engine.recognize_table(image)).stringify()
  })
}

///|
#export_name("readTableRegion")
pub fn read_table_region(
  engine : @browser.Engine,
  image : @browser.ImageSource,
  left : Int32,
  top : Int32,
  right : Int32,
  bottom : Int32,
) -> @js_async.Promise[String] {
  @js_async.Promise::from_async(() => {
    let region : @browser.Bounds = { left, top, right, bottom, }
    ToJson::to_json(engine.recognize_table(image, region~)).stringify()
  })
}

///|
#export_name("readFile")
pub fn read_file(
  engine : @browser.Engine,
  file : @browser.ImageSource,
) -> @js_async.Promise[String] {
  @js_async.Promise::from_async(() => {
    ToJson::to_json(engine.recognize(file)).stringify()
  })
}

///|
#export_name("readBytes")
pub fn read_bytes(
  engine : @browser.Engine,
  data : Bytes,
) -> @js_async.Promise[String] {
  read_file(engine, @browser.ImageSource::from_bytes(data))
}

///|
#export_name("readUrl")
pub fn read_url(
  engine : @browser.Engine,
  url : String,
) -> @js_async.Promise[String] {
  read_file(engine, @browser.ImageSource::from_url(url))
}

///|
#export_name("readPdf")
pub fn read_pdf(
  engine : @browser.Engine,
  file : @browser.ImageSource,
) -> @js_async.Promise[String] {
  @js_async.Promise::from_async(() => {
    let pages = engine.recognize_pdf(
      file,
      pdf_module_url="./ocr/pdfjs/pdf.mjs",
      pdf_worker_url="./ocr/pdfjs/pdf.worker.mjs",
    )
    ToJson::to_json(pages).stringify()
  })
}

///|
#export_name("readPdfAtSize")
pub fn read_pdf_at_size(
  engine : @browser.Engine,
  file : @browser.ImageSource,
  raster_long_edge : Int32,
) -> @js_async.Promise[String] {
  @js_async.Promise::from_async(() => {
    let pages = engine.recognize_pdf(
      file,
      pdf_module_url="./ocr/pdfjs/pdf.mjs",
      pdf_worker_url="./ocr/pdfjs/pdf.worker.mjs",
      raster_long_edge~,
    )
    ToJson::to_json(pages).stringify()
  })
}

///|
#export_name("readPdfTable")
pub fn read_pdf_table(
  engine : @browser.Engine,
  file : @browser.ImageSource,
  page : Int32,
  region : @browser.Bounds,
  raster_long_edge : Int32,
) -> @js_async.Promise[String] {
  @js_async.Promise::from_async(() => {
    let result = engine.recognize_pdf_table(
      file,
      pdf_module_url="./ocr/pdfjs/pdf.mjs",
      pdf_worker_url="./ocr/pdfjs/pdf.worker.mjs",
      page~,
      region~,
      raster_long_edge~,
    )
    ToJson::to_json(result).stringify()
  })
}

///|
#export_name("readPdfWithProgress")
pub fn read_pdf_with_progress(
  engine : @browser.Engine,
  file : @browser.ImageSource,
  cancellation : @browser.PdfCancellation,
  report : (Int32, Int32) -> Unit,
) -> @js_async.Promise[String] {
  @js_async.Promise::from_async(() => {
    let pages = engine.recognize_pdf(
      file,
      pdf_module_url="./ocr/pdfjs/pdf.mjs",
      pdf_worker_url="./ocr/pdfjs/pdf.worker.mjs",
      cancellation~,
      on_page=(page, total) => report(page.page, total),
    )
    ToJson::to_json(pages).stringify()
  })
}

///|
#export_name("previewPdf")
pub fn preview_pdf(
  engine : @browser.Engine,
  file : @browser.ImageSource,
  cancellation : @browser.PdfCancellation,
  render : (String, @browser.PdfPreview, Int32) -> Unit,
  failed : (Int32, String, Int32) -> Unit,
) -> @js_async.Promise[Unit] {
  @js_async.Promise::from_async(() => {
    ignore(engine.recognize_pdf(
      file,
      pdf_module_url="./ocr/pdfjs/pdf.mjs",
      pdf_worker_url="./ocr/pdfjs/pdf.worker.mjs",
      collect_pages=false,
      cancellation~,
      on_page_error=(page, message, total) => failed(page, message, total),
      on_page_preview=(page, image, total) => {
        render(ToJson::to_json(page).stringify(), image, total)
      },
    ))
  })
}

///|
#export_name("closeOcr")
pub fn close_ocr(engine : @browser.Engine) -> @js_async.Promise[Unit] {
  @js_async.Promise::from_async(() => engine.close())
}
