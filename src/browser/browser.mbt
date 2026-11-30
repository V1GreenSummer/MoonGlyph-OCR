///|
pub(all) enum Preset {
  Fast
  Document
  Form
  Line
}

///|
#derive(@json.FromJson, @json.ToJson)
pub(all) struct Bounds {
  left : Int32
  top : Int32
  right : Int32
  bottom : Int32
}

///|
#derive(@json.FromJson, @json.ToJson)
pub(all) struct Word {
  text : String
  bounds : Bounds
  confidence : Double
}

///|
#derive(@json.FromJson, @json.ToJson)
pub(all) struct Region {
  text : String
  bounds : Bounds
  confidence : Double
  words : Array[Word]
}

///|
#derive(@json.FromJson, @json.ToJson)
pub(all) struct PdfPage {
  page : Int32
  width : Int32
  height : Int32
  regions : Array[Region]
}

///|
#derive(@json.FromJson, @json.ToJson)
pub(all) struct TableCell {
  row : Int
  column : Int
  rowspan : Int
  colspan : Int
  header : Bool
  bounds : Bounds?
  text : String
}

///|
#derive(@json.FromJson, @json.ToJson)
pub(all) struct Table {
  rows : Int
  columns : Int
  cells : Array[TableCell]
}

///|
#derive(@json.FromJson, @json.ToJson)
pub(all) struct PdfTablePage {
  page : Int32
  width : Int32
  height : Int32
  table : Table
}

///|
#derive(@json.FromJson, @json.ToJson)
pub(all) struct DetectedTable {
  bounds : Bounds
  confidence : Double
  table : Table?
  error : String?
}

///|
#derive(@json.FromJson, @json.ToJson)
pub(all) struct PdfTablesPage {
  page : Int32
  width : Int32
  height : Int32
  tables : Array[DetectedTable]
}

///|
/// A PNG Blob generated from the same PDF raster as the OCR coordinates.
#external
pub type PdfPreview

///|
#external
pub type PdfCancellation

///|
pub extern "js" fn PdfCancellation::new() -> PdfCancellation =
  #| () => new AbortController()

///|
pub extern "js" fn PdfCancellation::abort(self : PdfCancellation) -> Unit =
  #| controller => controller.abort()

///|
#external
pub type ImageSource

///|
pub extern "js" fn ImageSource::from_bytes(data : Bytes) -> ImageSource =
  #| data => data

///|
pub extern "js" fn ImageSource::from_url(url : String) -> ImageSource =
  #| url => url

///|
#external
pub type Engine

///|
extern "js" fn open_browser(
  module_url : String,
  preset : String,
  words : Bool,
  detector_url : String,
  recognizer_url : String,
  table_url : String,
  table_detector_url : String,
  recover_empty : Bool,
  recover_sideways : Bool,
  has_detector_limit : Bool,
  detector_limit : Int32,
) -> @js_async.Promise[Engine] =
  #| async (moduleUrl, preset, words, detectorUrl, recognizerUrl, tableUrl, tableDetectorUrl, recoverEmpty, recoverSideways, hasDetectorLimit, detectorLimit) => {
  #|   const { createBrowserOcr } = await import(new URL(moduleUrl, document.baseURI).href);
  #|   const options = { preset, words, recoverEmpty, recoverSideways };
  #|   if (hasDetectorLimit) options.detectorLimit = detectorLimit;
  #|   if (detectorUrl) options.detector = detectorUrl;
  #|   if (recognizerUrl) options.recognizer = recognizerUrl;
  #|   if (tableUrl) options.tableModel = tableUrl;
  #|   if (tableDetectorUrl) options.tableDetectorModel = tableDetectorUrl;
  #|   return createBrowserOcr(options);
  #| }

///|
/// Load the browser bundle and keep the model sessions for subsequent calls.
pub async fn Engine::open(
  module_url : String,
  preset~ : Preset = Fast,
  words~ : Bool = false,
  detector_url? : String,
  recognizer_url? : String,
  table_model_url? : String,
  table_detector_url? : String,
  recover_empty~ : Bool = false,
  recover_sideways~ : Bool = false,
  detector_limit? : Int32,
) -> Engine {
  let name = match preset {
    Fast => "fast"
    Document => "document"
    Form => "form"
    Line => "line"
  }
  open_browser(
    module_url,
    name,
    words,
    detector_url.unwrap_or(""),
    recognizer_url.unwrap_or(""),
    table_model_url.unwrap_or(""),
    table_detector_url.unwrap_or(""),
    recover_empty,
    recover_sideways,
    detector_limit is Some(_),
    detector_limit.unwrap_or(0),
  ).wait()
}

///|
extern "js" fn recognize_json(
  engine : Engine,
  image : ImageSource,
) -> @js_async.Promise[String] =
  #| async (engine, image) => JSON.stringify(
  #|   (await engine.recognize(image)).map(region => ({ ...region, words: region.words ?? [] }))
  #| )

///|
/// Return recognized lines in reading order with bounds in source pixels.
/// When word boxes are disabled, each region has an empty words array.
pub async fn Engine::recognize(
  self : Engine,
  image : ImageSource,
) -> Array[Region] {
  @json.from_json(@json.parse(recognize_json(self, image).wait()))
}

///|
extern "js" fn recognize_table_json(
  engine : Engine,
  image : ImageSource,
  region : String,
) -> @js_async.Promise[String] =
  #| async (engine, image, region) => JSON.stringify(
  #|   await engine.recognizeTable(image, region ? { region: JSON.parse(region) } : undefined)
  #| )

///|
/// A region selects a table in an upright image. Cell bounds use source pixels.
pub async fn Engine::recognize_table(
  self : Engine,
  image : ImageSource,
  region? : Bounds,
) -> Table {
  let bounds = region.map(box => ToJson::to_json(box).stringify()).unwrap_or("")
  @json.from_json(@json.parse(recognize_table_json(self, image, bounds).wait()))
}

///|
extern "js" fn recognize_tables_json(
  engine : Engine,
  image : ImageSource,
) -> @js_async.Promise[String] =
  #| async (engine, image) => JSON.stringify(await engine.recognizeTables(image), (_, value) => value ?? undefined)

///|
/// Locate tables using PP-DocLayout-S or PicoDet_layout_1x_table, then recognize each with SLANet.
pub async fn Engine::recognize_tables(
  self : Engine,
  image : ImageSource,
) -> Array[DetectedTable] {
  @json.from_json(@json.parse(recognize_tables_json(self, image).wait()))
}

///|
extern "js" fn recognize_pdf_table_json(
  engine : Engine,
  source : ImageSource,
  module_url : String,
  worker_url : String,
  page : Int32,
  region : String,
  raster_long_edge : Int32,
  cancellation : PdfCancellation,
) -> @js_async.Promise[String] =
  #| async (engine, source, pdfModuleUrl, pdfWorkerUrl, page, region, rasterLongEdge, cancellation) =>
  #|   JSON.stringify(await engine.recognizePdfTable(source, {
  #|     pdfModuleUrl, pdfWorkerUrl, page, region: region ? JSON.parse(region) : undefined,
  #|     rasterLongEdge, signal: cancellation.signal,
  #|   }))

///|
/// Recognize a table on a 1-based PDF page. The optional region and cell bounds
/// use rendered page pixels at the given long edge.
pub async fn Engine::recognize_pdf_table(
  self : Engine,
  source : ImageSource,
  pdf_module_url~ : String,
  pdf_worker_url~ : String,
  page~ : Int32,
  region? : Bounds,
  raster_long_edge~ : Int32 = 2400,
  cancellation? : PdfCancellation,
) -> PdfTablePage {
  let bounds = region.map(box => ToJson::to_json(box).stringify()).unwrap_or("")
  let result = recognize_pdf_table_json(
    self, source, pdf_module_url, pdf_worker_url, page, bounds, raster_long_edge,
    cancellation.unwrap_or(PdfCancellation::new()),
  )
  @json.from_json(@json.parse(result.wait()))
}

///|
extern "js" fn recognize_pdf_tables_json(
  engine : Engine,
  source : ImageSource,
  module_url : String,
  worker_url : String,
  page : Int32,
  raster_long_edge : Int32,
  cancellation : PdfCancellation,
) -> @js_async.Promise[String] =
  #| async (engine, source, pdfModuleUrl, pdfWorkerUrl, page, rasterLongEdge, cancellation) =>
  #|   JSON.stringify(await engine.recognizePdfTables(source, {
  #|     pdfModuleUrl, pdfWorkerUrl, page, rasterLongEdge, signal: cancellation.signal,
  #|   }), (_, value) => value ?? undefined)

///|
/// Locate and recognize all detected tables on the selected 1-based PDF page.
pub async fn Engine::recognize_pdf_tables(
  self : Engine,
  source : ImageSource,
  pdf_module_url~ : String,
  pdf_worker_url~ : String,
  page~ : Int32,
  raster_long_edge~ : Int32 = 2400,
  cancellation? : PdfCancellation,
) -> PdfTablesPage {
  let result = recognize_pdf_tables_json(
    self, source, pdf_module_url, pdf_worker_url, page, raster_long_edge,
    cancellation.unwrap_or(PdfCancellation::new()),
  )
  @json.from_json(@json.parse(result.wait()))
}

///|
extern "js" fn recognize_pdf_json(
  engine : Engine,
  source : ImageSource,
  module_url : String,
  worker_url : String,
  first_page : Int32,
  last_page : Int32,
  has_last_page : Bool,
  raster_long_edge : Int32,
  preview_long_edge : Int32,
  prefer_text_layer : Bool,
  collect_pages : Bool,
  cancellation : PdfCancellation,
  notify : Bool,
  continue_on_error : Bool,
  preview : Bool,
  on_page : (String, Int32) -> Unit raise,
  on_page_error : (Int32, String, Int32) -> Unit raise,
  on_page_preview : (String, PdfPreview, Int32) -> Unit raise,
) -> @js_async.Promise[String] =
  #| async (engine, source, pdfModuleUrl, pdfWorkerUrl, firstPage, lastPage, hasLastPage, rasterLongEdge, previewLongEdge, preferTextLayer, collectPages, cancellation, notify, continueOnError, preview, onPage, onPageError, onPagePreview) => {
  #|   const normalize = page => ({
  #|     ...page, regions: page.regions.map(region => ({ ...region, words: region.words ?? [] }))
  #|   });
  #|   const options = { pdfModuleUrl, pdfWorkerUrl, firstPage, rasterLongEdge, preferTextLayer, collectPages, signal: cancellation.signal };
  #|   if (hasLastPage) options.lastPage = lastPage;
  #|   if (preview) {
  #|     options.includePreview = true;
  #|     options.previewLongEdge = previewLongEdge;
  #|   }
  #|   if (notify || preview) options.onPage = (page, image, total) => {
  #|     const result = JSON.stringify(normalize(page));
  #|     if (notify) onPage(result, total);
  #|     if (preview) onPagePreview(result, image, total);
  #|   };
  #|   if (continueOnError) options.onPageError = (page, error, total) => {
  #|     onPageError(page, error?.message ?? String(error), total);
  #|   };
  #|   const pages = await engine.recognizePdf(source, options);
  #|   return JSON.stringify(pages.map(normalize));
  #| }

///|
/// Recognize a PDF locally. Bounds follow the page's raster coordinate space.
/// When prefer_text_layer is true, supported text-only pages supply line boxes
/// directly. Open the engine without word boxes or OCR character/orientation filters.
/// Either callback can receive pages in order with collect_pages=false.
/// on_page_preview also supplies a PNG Blob at up to preview_long_edge pixels.
/// Passing on_page_error lets later pages proceed after a page fails. Its
/// arguments are the original page number, error message, and selected page count.
pub async fn Engine::recognize_pdf(
  self : Engine,
  source : ImageSource,
  pdf_module_url~ : String,
  pdf_worker_url~ : String,
  first_page~ : Int32 = 1,
  last_page? : Int32,
  raster_long_edge~ : Int32 = 2400,
  prefer_text_layer~ : Bool = false,
  collect_pages~ : Bool = true,
  preview_long_edge~ : Int32 = 960,
  cancellation? : PdfCancellation,
  on_page? : (PdfPage, Int32) -> Unit raise,
  on_page_error? : (Int32, String, Int32) -> Unit raise,
  on_page_preview? : (PdfPage, PdfPreview, Int32) -> Unit raise,
) -> Array[PdfPage] {
  let result = recognize_pdf_json(
    self,
    source,
    pdf_module_url,
    pdf_worker_url,
    first_page,
    last_page.unwrap_or(0),
    last_page is Some(_),
    raster_long_edge,
    preview_long_edge,
    prefer_text_layer,
    collect_pages,
    cancellation.unwrap_or(PdfCancellation::new()),
    on_page is Some(_),
    on_page_error is Some(_),
    on_page_preview is Some(_),
    fn(json, total) raise {
      if on_page is Some(callback) {
        callback(@json.from_json(@json.parse(json)), total)
      }
    },
    fn(page, message, total) raise {
      if on_page_error is Some(callback) {
        callback(page, message, total)
      }
    },
    fn(json, image, total) raise {
      if on_page_preview is Some(callback) {
        callback(@json.from_json(@json.parse(json)), image, total)
      }
    },
  )
  @json.from_json(@json.parse(result.wait()))
}

///|
extern "js" fn close_browser(engine : Engine) -> @js_async.Promise[Unit] =
  #| engine => engine.close()

///|
/// Finish queued requests and release model sessions.
pub async fn Engine::close(self : Engine) -> Unit {
  close_browser(self).wait()
}
