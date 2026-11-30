///|
extern "C" fn exit_process(code : Int32) -> Unit = "exit"

///|
priv enum ModelRequest {
  Single(String, OutputFormat, String?)
  Batch(String)
}

///|
priv struct ModelOptions {
  request : ModelRequest
  preset : Preset?
  detector_path : String?
  detector_limit : Int32?
  recognizer_path : String?
  alphabet_path : String?
  allowed_chars : String?
  beam_search : Bool
  ocr_threads : Int32
  rotation : @vision.PageRotation
  words : Bool
  invoice_fields : Bool
  orientation_path : String?
  table_path : String?
  table_detector_path : String?
  table_region : @pipeline.Box?
  table_page : Int32?
  pdf_raster_long_edge : Int32
  prefer_pdf_text_layer : Bool
  recover_empty : Bool
  recover_sideways : Bool
}

///|
priv enum Preset {
  Fast
  Document
  Form
  Line
}

///|
priv enum OutputFormat {
  PlainText
  StructuredJson
  AnnotatedPng
}

///|
priv suberror CliError {
  InvalidBatch(String)
  InvalidUsage(String)
}

///|
impl Show for CliError with fn output(self, logger) {
  match self {
    InvalidBatch(message) | InvalidUsage(message) => logger.write_string(message)
  }
}

///|
async fn main {
  let args = @env.args()
  match args {
    [_, "--help"] | [_, "--model", _, _, _, "--help"] => println(usage)
    [_, "--model", runtime, detector, recognizer, ..] =>
      try {
        let options = parse_model_args(args[5:])
        run_model(runtime, detector, recognizer, options)
      } catch {
        InvalidUsage(message) => {
          eprintln(message)
          eprintln(usage)
          exit_process(2)
        }
        error => {
          eprintln("OCR failed: \{error}")
          exit_process(1)
        }
      }
    [_, "--model", ..] => {
      eprintln(usage)
      exit_process(2)
    }
    [_, path] => run(path, false)
    [_, path, "--json"] => run(path, true)
    _ => {
      eprintln(usage)
      exit_process(2)
    }
  }
}

///|
let usage = "Usage: ocr IMAGE.pbm [--json]\n       ocr --model RUNTIME DETECTOR RECOGNIZER [IMAGE|PDF|-] [--json|--png] [--output FILE]\n       ocr --model RUNTIME DETECTOR RECOGNIZER --batch PATHS.json\n\nNeural options: --preset fast|document|form|line, --alphabet-file FILE,\n                --detector-model FILE, --recognizer-model FILE,\n                --detector-limit PIXELS,\n                --allowed-chars CHARACTERS, --beam, --ocr-threads N,\n                --recover-empty | --recover-sideways,\n                --rotate 0|90|180|270 or --orientation-model FILE,\n                --words, -j/--json, -p/--png, -o/--output.\nUse --preset line with an image cropped to one text line.\nUse --table-model SLANET_PLUS.onnx for cell JSON. Select a PDF page with --table-page N.\nUse --table-region LEFT,TOP,RIGHT,BOTTOM to select a table in an image or rendered PDF page.\nUse --table-detector MODEL.onnx to find tables (PP-DocLayout-S or PicoDet_layout_1x_table).\nNeural input defaults to stdin. Batch writes JSON lines to stdout.\nPDF inputs use Poppler (pdfinfo and pdftoppm), with text or JSON output.\nUse --pdf-raster-long-edge PIXELS to set the page size (320–2400, default 2400).\nUse --prefer-pdf-text-layer to read text and bounds from eligible PDF pages.\nUse --invoice-fields to include structured Chinese invoice fields in JSON output."

///|
fn parse_model_args(options : ArrayView[String]) -> ModelOptions raise CliError {
  let mut input = None
  let mut manifest = None
  let mut format = None
  let mut preset : Preset? = None
  let mut detector_path = None
  let mut detector_limit = None
  let mut recognizer_path = None
  let mut output = None
  let mut alphabet_path = None
  let mut allowed_chars = None
  let mut beam_search = false
  let mut ocr_threads = None
  let mut words = false
  let mut invoice_fields = false
  let mut rotation : @vision.PageRotation? = None
  let mut orientation_path = None
  let mut table_path = None
  let mut table_detector_path = None
  let mut table_region = None
  let mut table_page = None
  let mut pdf_raster_long_edge = None
  let mut prefer_pdf_text_layer = false
  let mut recover_empty = false
  let mut recover_sideways = false
  let mut literal = false
  let mut index = 0
  while index < options.length() {
    let option = options[index]
    index += 1
    if !literal {
      match option {
        "--table-page" => {
          let message = "--table-page requires one PDF page number from 1 to 100"
          guard table_page is None && options.get(index) is Some(value) else {
            raise InvalidUsage(message)
          }
          let page = @string.parse_int(value) catch {
            _ => raise InvalidUsage(message)
          }
          guard page >= 1 && page <= 100 else { raise InvalidUsage(message) }
          table_page = Some(page)
          index += 1
          continue
        }
        "--table-region" => {
          guard table_region is None else {
            raise InvalidUsage("duplicate option: --table-region")
          }
          table_region = Some(parse_table_region(options.get(index)))
          index += 1
          continue
        }
        "--" => {
          literal = true
          continue
        }
        "--json" | "-j" | "--png" | "-p" => {
          guard format is None else {
            raise InvalidUsage("select one output format")
          }
          format = Some(
            if option == "--json" || option == "-j" {
              StructuredJson
            } else {
              AnnotatedPng
            },
          )
          continue
        }
        "--output"
        | "-o"
        | "--batch"
        | "--alphabet-file"
        | "--detector-model"
        | "--recognizer-model"
        | "--table-model"
        | "--table-detector"
        | "--orientation-model" => {
          guard options.get(index) is Some(value) && value != "" else {
            raise InvalidUsage("\{option} requires a path")
          }
          index += 1
          match option {
            "--output" | "-o" if output is None => output = Some(value)
            "--batch" if manifest is None => manifest = Some(value)
            "--alphabet-file" if alphabet_path is None =>
              alphabet_path = Some(value)
            "--detector-model" if detector_path is None => detector_path = Some(value)
            "--recognizer-model" if recognizer_path is None =>
              recognizer_path = Some(value)
            "--table-model" if table_path is None => table_path = Some(value)
            "--table-detector" if table_detector_path is None =>
              table_detector_path = Some(value)
            "--orientation-model" if orientation_path is None =>
              orientation_path = Some(value)
            _ => raise InvalidUsage("duplicate option: \{option}")
          }
          continue
        }
        "--allowed-chars" => {
          guard options.get(index) is Some(value) && allowed_chars is None else {
            raise InvalidUsage("--allowed-chars requires one character set")
          }
          index += 1
          allowed_chars = Some(value)
          continue
        }
        "--beam" => {
          beam_search = true
          continue
        }
        "--recover-empty" => {
          recover_empty = true
          continue
        }
        "--recover-sideways" => {
          recover_sideways = true
          continue
        }
        "--prefer-pdf-text-layer" => {
          prefer_pdf_text_layer = true
          continue
        }
        "--detector-limit" => {
          let message = "--detector-limit requires one integer from 32 to 2048"
          guard detector_limit is None && options.get(index) is Some(value) else {
            raise InvalidUsage(message)
          }
          let size = @string.parse_int(value) catch {
            _ => raise InvalidUsage(message)
          }
          guard size >= 32 && size <= 2048 else { raise InvalidUsage(message) }
          detector_limit = Some(size)
          index += 1
          continue
        }
        "--ocr-threads" => {
          let message = "--ocr-threads requires one positive integer"
          guard ocr_threads is None && options.get(index) is Some(value) else {
            raise InvalidUsage(message)
          }
          let count = @string.parse_int(value) catch {
            _ => raise InvalidUsage(message)
          }
          guard count > 0 else { raise InvalidUsage(message) }
          ocr_threads = Some(count)
          index += 1
          continue
        }
        "--pdf-raster-long-edge" => {
          guard pdf_raster_long_edge is None && options.get(index) is Some(value) else {
            raise InvalidUsage("--pdf-raster-long-edge requires one size")
          }
          let size = @string.parse_int(value) catch {
            _ => raise InvalidUsage("--pdf-raster-long-edge requires an integer from 320 to 2400")
          }
          guard size >= 320 && size <= 2400 else {
            raise InvalidUsage("--pdf-raster-long-edge requires an integer from 320 to 2400")
          }
          pdf_raster_long_edge = Some(size)
          index += 1
          continue
        }
        "--preset" => {
          guard preset is None else {
            raise InvalidUsage("duplicate option: --preset")
          }
          let name : Preset = match options.get(index) {
            Some("fast") => Fast
            Some("document") => Document
            Some("form") => Form
            Some("line") => Line
            _ => raise InvalidUsage("--preset requires fast, document, form, or line")
          }
          preset = Some(name)
          index += 1
          continue
        }
        "--words" => {
          words = true
          continue
        }
        "--invoice-fields" => {
          invoice_fields = true
          continue
        }
        "--rotate" => {
          guard rotation is None else {
            raise InvalidUsage("duplicate option: --rotate")
          }
          let parsed : @vision.PageRotation = match options.get(index) {
            Some("0") => Unrotated
            Some("90") => Clockwise
            Some("180") => HalfTurn
            Some("270") => Counterclockwise
            _ => raise InvalidUsage("--rotate requires 0, 90, 180, or 270")
          }
          rotation = Some(parsed)
          index += 1
          continue
        }
        _ if option != "-" && option.has_prefix("-") =>
          raise InvalidUsage("unknown option: \{option}")
        _ => ()
      }
    }
    guard input is None && option != "" else {
      raise InvalidUsage("expected one input image or PDF")
    }
    input = Some(option)
  }
  if invoice_fields && (format is Some(AnnotatedPng) || table_path is Some(_)) {
    raise InvalidUsage("--invoice-fields expects image or PDF text recognition with JSON output")
  }
  if table_region is Some(_) && table_path is None {
    raise InvalidUsage("--table-region requires --table-model")
  }
  if table_detector_path is Some(_) && (table_path is None || table_region is Some(_)) {
    raise InvalidUsage("--table-detector requires --table-model and selects regions automatically")
  }
  if table_page is Some(_) && table_path is None {
    raise InvalidUsage("--table-page requires --table-model")
  }
  if table_page is Some(_) && prefer_pdf_text_layer {
    raise InvalidUsage("--table-page uses raster OCR")
  }
  if table_path is Some(_) &&
    (
      manifest is Some(_) ||
      format is Some(AnnotatedPng) ||
      orientation_path is Some(_) ||
      rotation.unwrap_or(Unrotated).degrees() != 0
    ) {
    raise InvalidUsage(
      "--table-model expects a single upright image or PDF page and JSON output",
    )
  }
  let request = if manifest is Some(path) {
    guard input is None && format is None && output is None else {
      raise InvalidUsage(
        "--batch takes a manifest and writes JSON lines to stdout",
      )
    }
    Batch(path)
  } else {
    let default_format = if words || invoice_fields || table_path is Some(_) {
      StructuredJson
    } else {
      PlainText
    }
    Single(input.unwrap_or("-"), format.unwrap_or(default_format), output)
  }
  let rotation = rotation.unwrap_or(Unrotated)
  if orientation_path is Some(_) && rotation.degrees() != 0 {
    raise InvalidUsage("use either --rotate or --orientation-model")
  }
  if prefer_pdf_text_layer &&
    (orientation_path is Some(_) || allowed_chars is Some(_) || rotation.degrees() != 0) {
    raise InvalidUsage("--prefer-pdf-text-layer expects no OCR character or orientation filters")
  }
  {
    request,
    preset,
    detector_path,
    detector_limit,
    recognizer_path,
    alphabet_path,
    allowed_chars,
    beam_search,
    ocr_threads: ocr_threads.unwrap_or(1),
    rotation,
    words,
    invoice_fields,
    orientation_path,
    table_path,
    table_detector_path,
    table_region,
    table_page,
    pdf_raster_long_edge: pdf_raster_long_edge.unwrap_or(2400),
    prefer_pdf_text_layer,
    recover_empty,
    recover_sideways,
  }
}

///|
fn parse_table_region(value : String?) -> @pipeline.Box raise CliError {
  let message = "--table-region requires LEFT,TOP,RIGHT,BOTTOM in image pixels"
  guard value is Some(value) &&
    value.split(",").to_array() is [left, top, right, bottom] else {
    raise InvalidUsage(message)
  }
  let (left, top, right, bottom) = (
    @string.parse_int(left),
    @string.parse_int(top),
    @string.parse_int(right),
    @string.parse_int(bottom),
  ) catch {
    _ => raise InvalidUsage(message)
  }
  guard left >= 0 && top >= 0 && left < right && top < bottom else {
    raise InvalidUsage(message)
  }
  @pipeline.Box::new(left, top, right, bottom)
}

///|
async fn run_model(
  runtime : String,
  detector : String,
  recognizer : String,
  options : ModelOptions,
) -> Unit {
  let success = try {
    let profile = @env.get_env_var("MOONBIT_OCR_PROFILE") == Some("1")
    let centered = @env.get_env_var("MOONBIT_OCR_DETECTOR_CENTERED") == Some("1")
    let preset = match options.preset {
      Some(value) => Some(value)
      None =>
        match @env.get_env_var("MOONBIT_OCR_PRESET") {
          Some("document") => Some(Document)
          Some("fast") => Some(Fast)
          Some("form") => Some(Form)
          Some("line") => Some(Line)
          None => None
          Some(_) => raise InvalidUsage("MOONBIT_OCR_PRESET requires fast, document, form, or line")
        }
    }
    let rows = preset is Some(Form)
    let line = preset is Some(Line)
    let document = preset is Some(Document) || rows || line
    if line && options.table_path is Some(_) {
      raise InvalidUsage("the line preset expects an image cropped to one text line")
    }
    let detector_limit = match options.detector_limit {
      Some(limit) => limit
      None =>
        match @env.get_env_var("MOONBIT_OCR_DETECTOR_LIMIT") {
          Some(value) => @string.parse_int(value)
          None if document => 1792
          None if centered || preset is Some(Fast) => 768
          None => 960
        }
    }
    let recognizer_limit = match
      @env.get_env_var("MOONBIT_OCR_RECOGNIZER_LIMIT") {
      Some(value) => Some(@string.parse_int(value))
      None if document => Some(1280)
      None => None
    }
    let tile_size = match @env.get_env_var("MOONBIT_OCR_TILE_SIZE") {
      Some(value) => Some(@string.parse_int(value))
      None => None
    }
    let strip_height = match @env.get_env_var("MOONBIT_OCR_STRIP_HEIGHT") {
      Some("0") => None
      Some(value) => Some(@string.parse_int(value))
      None if document && tile_size is None && detector_limit >= 320 => Some(320)
      None => None
    }
    let section_layout = match @env.get_env_var("MOONBIT_OCR_SECTION_LAYOUT") {
      Some(value) => value == "1"
      None => document && !line
    }
    let mut previous = @env.now()
    fn stage(name : String) -> Unit {
      if profile {
        let now = @env.now()
        eprintln("\{name}: \{now - now.min(previous)} ms")
        previous = now
      }
    }
    let alphabet = match options.alphabet_path {
      Some(path) => Some(@fs.read_file_to_string(path))
      None => None
    }
    let engine = @neural.Engine::open(
      runtime_path=runtime,
      detector_path=options.detector_path.unwrap_or(detector),
      recognizer_path=options.recognizer_path.unwrap_or(recognizer),
      alphabet?,
      allowed_chars?=options.allowed_chars,
      beam_search=options.beam_search,
      threads=options.ocr_threads,
      centered_detector=centered,
      anchor_layout=@env.get_env_var("MOONBIT_OCR_TILE_LAYOUT") ==
        Some("anchored"),
      section_layout~,
      row_layout=rows,
      line_layout=line,
      rotation=options.rotation,
      orientation_path?=options.orientation_path,
      words=options.words || options.table_path is Some(_),
      recognizer_limit?,
      strip_height?,
      recover_empty=options.recover_empty,
      recover_sideways=options.recover_sideways,
    )
    defer (engine.close() catch { _ => () })
    stage("model load")
    match options.request {
      Single(path, format, output) => {
        let input = if path == "-" {
          read_encoded(@stdio.stdin)
        } else {
          read_encoded_file(path)
        }
        stage("file read")
        let data = if options.table_path is Some(model_path) {
          let image = match (is_pdf(input), options.table_page) {
            (true, Some(page)) =>
              render_pdf_table_page(input, page, options.pdf_raster_long_edge)
            (true, None) =>
              raise InvalidUsage("PDF table recognition requires --table-page")
            (false, Some(_)) =>
              raise InvalidUsage("--table-page requires PDF input")
            (false, None) => input
          }
          let table = @neural.TableEngine::open(
            runtime_path=runtime,
            model_path~,
          )
          defer (table.close() catch { _ => () })
          let fields = match options.table_page {
            Some(page) =>
              {
                "page": ToJson::to_json(page),
                "width": ToJson::to_json(png_dimension(image, 16)),
                "height": ToJson::to_json(png_dimension(image, 20)),
              }
            None => {}
          }
          let result = match options.table_detector_path {
            Some(model_path) => {
              let detector = @neural.TableDetector::open(runtime_path=runtime, model_path~)
              defer (detector.close() catch { _ => () })
              let detected = engine.recognize_tables(
                detector, table, image, detector_limit~, tile_size?, stage~,
              )
              fields["tables"] = ToJson::to_json(detected)
              Json::object(fields)
            }
            None => {
              let layout = engine.recognize_table(
                table, image, region?=options.table_region, detector_limit~, tile_size?, stage~,
              ).to_json()
              if options.table_page is Some(_) {
                fields["table"] = layout
                Json::object(fields)
              } else {
                layout
              }
            }
          }
          @utf8.encode((result.stringify() + "\n")[:])
        } else if is_pdf(input) {
          if line {
            raise InvalidUsage("the line preset expects an image cropped to one text line")
          }
          if format is AnnotatedPng {
            raise PdfFailure(
              "PDF output supports text and JSON; --png expects an image",
            )
          }
          let pages = recognize_pdf(
            input, options.pdf_raster_long_edge,
            page => engine.recognize(page, detector_limit~, tile_size?, stage~),
            prefer_text_layer=options.prefer_pdf_text_layer, words=options.words,
          )
          let text = if format is StructuredJson {
            ({ "pages": pages_json(pages, options.invoice_fields) } : Json).stringify() + "\n"
          } else {
            document_text(pages)
          }
          @utf8.encode(text[:])
        } else {
          match format {
            AnnotatedPng =>
              engine.recognize_annotated(
                input,
                detector_limit~,
                tile_size?,
                stage~,
              )
            StructuredJson => {
              let regions = engine.recognize(
                input,
                detector_limit~,
                tile_size?,
                stage~,
              )
              let result : Json = if options.invoice_fields {
                { "regions": regions_json(regions), "fields": invoice_fields_json(regions) }
              } else {
                regions_json(regions)
              }
              @utf8.encode((result.stringify() + "\n")[:])
            }
            PlainText => {
              let regions = engine.recognize(
                input,
                detector_limit~,
                tile_size?,
                stage~,
              )
              let builder = StringBuilder()
              for region in regions {
                builder.write_string(region.text)
                builder.write_char('\n')
              }
              @utf8.encode(builder.to_string()[:])
            }
          }
        }
        match output {
          Some(path) if path != "-" => @fs.write_bytes_to_file(path, data)
          _ => @stdio.stdout.write(data[:])
        }
        true
      }
      Batch(manifest) =>
        run_batch(engine, manifest, detector_limit, tile_size, options, line, stage)
    }
  } catch {
    InvalidBatch(message) => {
      eprintln("OCR failed: \{message}")
      false
    }
    error => {
      eprintln("OCR failed: \{error}")
      false
    }
  }
  if !success {
    exit_process(1)
  }
}

///|
async fn[R : @io.BinaryReader] read_encoded(reader : R) -> Bytes {
  let data = Buffer()
  while reader.read() is Some(chunk) {
    @vision.check_encoded_image_size(data.length() + chunk.length())
    data.write_bytesview(chunk[:])
  }
  data.to_bytes()
}

///|
async fn read_encoded_file(path : String) -> Bytes {
  let file = @async_fs.open(path[:], mode=ReadOnly)
  defer file.close()
  read_encoded(file)
}

///|
fn regions_json(regions : Array[@neural.TextRegion]) -> Json {
  Json::array(regions.map(region => region.to_json()))
}

///|
fn invoice_fields_json(regions : Array[@neural.TextRegion]) -> Json {
  let lines : Array[@invoice.Line] = regions.map(region => {
    text: region.text, bounds: Some(region.bounds),
  })
  ToJson::to_json(@invoice.extract_fields(lines))
}

///|
async fn run_batch(
  engine : @neural.Engine,
  manifest : String,
  detector_limit : Int32,
  tile_size : Int32?,
  options : ModelOptions,
  line : Bool,
  stage : (String) -> Unit,
) -> Bool {
  guard @json.parse(@fs.read_file_to_string(manifest)) is Array(entries) &&
    !entries.is_empty() else {
    raise InvalidBatch("expected a nonempty JSON array of image and PDF paths")
  }
  let paths : Array[String] = []
  for entry in entries {
    guard entry is String(path) && path != "" else {
      raise InvalidBatch("input paths must be nonempty strings")
    }
    paths.push(path)
  }
  let mut success = true
  for path in paths {
    let image = ToJson::to_json(path)
    let record : Json = try {
      let bytes = read_encoded_file(path)
      stage("file read")
      if is_pdf(bytes) {
        if line {
          raise InvalidUsage("the line preset expects an image cropped to one text line")
        }
        let pages = recognize_pdf(
          bytes, options.pdf_raster_long_edge,
          page => engine.recognize(page, detector_limit~, tile_size?, stage~),
          prefer_text_layer=options.prefer_pdf_text_layer, words=options.words,
        )
        { "image": image, "pages": pages_json(pages, options.invoice_fields) }
      } else {
        let regions = engine.recognize(bytes, detector_limit~, tile_size?, stage~)
        let record = { "image": image, "regions": regions_json(regions) }
        if options.invoice_fields {
          record["fields"] = invoice_fields_json(regions)
        }
        Json::object(record)
      }
    } catch {
      error => {
        success = false
        { "image": image, "error": ToJson::to_json(error.to_string()) }
      }
    }
    println(record.stringify())
  }
  success
}

///|
async fn run(path : String, json : Bool) -> Unit {
  try {
    let image = @pipeline.Image::from_pbm(@utf8.decode(read_encoded_file(path)[:]))
    let lines = @pipeline.recognize(image, @pipeline.digit_templates())
    if json {
      println(Json::array(lines.map(line => line.to_json())).stringify())
    } else {
      for line in lines {
        println(line.text)
      }
    }
  } catch {
    error => {
      eprintln("OCR failed: \{error}")
      exit_process(1)
    }
  }
}
