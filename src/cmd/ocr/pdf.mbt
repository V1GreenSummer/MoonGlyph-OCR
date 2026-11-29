///|
priv suberror PdfError {
  PdfFailure(String)
}

///|
impl Show for PdfError with fn output(self, logger) {
  let PdfFailure(message) = self
  logger.write_string(message)
}

///|
priv struct RecognizedPage {
  number : Int
  width : Int
  height : Int
  regions : Array[@neural.TextRegion]
}

///|
fn is_pdf(input : Bytes) -> Bool {
  // Accept leading PDF transport whitespace and an optional UTF-8 BOM.
  let mut offset = if input.length() >= 3 && input[:3] == b"\xef\xbb\xbf"[:] {
    3
  } else {
    0
  }
  while offset < input.length().min(1024) {
    if input[offset] != b' ' && input[offset] != b'\t' &&
      input[offset] != b'\r' && input[offset] != b'\n' &&
      input[offset] != b'\x0c' {
      break
    }
    offset += 1
  }
  input.length() - offset >= 5 && input[offset:offset + 5] == b"%PDF-"[:]
}

///|
async fn run_pdf_tool(command : String, arguments : Array[String]) -> Bytes {
  let result = @process.run(
    command,
    arguments[:],
    stdin=Empty,
    stdout=Collect,
    stderr=Collect,
    extra_env={ "LC_ALL": "C" },
    accepted_exit_code=_ => true,
  ) catch {
    error => raise PdfFailure("could not start \{command}; install Poppler (poppler-utils): \{error}")
  }
  guard result.exit_code == 0 else {
    raise PdfFailure("\{command}: \{result.stderr_text().trim()}")
  }
  result.stdout_binary()
}

///|
fn read_page_count(info : String) -> Int raise {
  for line in info.split("\n") {
    if line.has_prefix("Pages:") {
      let count = @string.parse_int(line[6:].trim())
      guard count > 0 && count <= 100 else {
        raise PdfFailure("PDF must contain between 1 and 100 pages")
      }
      return count
    }
  }
  raise PdfFailure("could not determine the PDF page count")
}

///|
fn png_dimension(png : Bytes, offset : Int) -> Int {
  (png[offset].to_int() << 24) |
  (png[offset + 1].to_int() << 16) |
  (png[offset + 2].to_int() << 8) |
  png[offset + 3].to_int()
}

///|
async fn[T] with_pdf_file(
  input : Bytes,
  run : async (String) -> T,
) -> T {
  let file = @process.run(
    "mktemp",
    ["-t", "moonglyph-ocr.XXXXXXXX"],
    stdout=Collect,
  ).stdout_text().trim().to_owned()
  defer @async.protect_from_cancel(async fn() {
    ignore(@process.run("rm", ["-f", "--", file])) catch { _ => () }
  })
  @fs.write_bytes_to_file(file, input)
  run(file)
}

///|
async fn raster_pdf_page(file : String, number : Int, long_edge : Int) -> Bytes {
  let page = number.to_string()
  run_pdf_tool("pdftoppm", [
    "-f", page, "-l", page, "-singlefile", "-scale-to", long_edge.to_string(), "-png", file,
  ])
}

///|
async fn render_pdf_table_page(input : Bytes, number : Int, long_edge : Int) -> Bytes {
  with_pdf_file(input, file => {
    let report = run_pdf_tool("pdfinfo", [file])
    let total = read_page_count(@utf8.decode(report[:]))
    guard number >= 1 && number <= total else {
      raise PdfFailure("table page \{number} is outside the PDF's \{total} pages")
    }
    raster_pdf_page(file, number, long_edge)
  })
}

///|
async fn recognize_pdf(
  input : Bytes,
  raster_long_edge : Int32,
  recognize : (Bytes) -> Array[@neural.TextRegion] raise,
  prefer_text_layer~ : Bool,
  words~ : Bool,
) -> Array[RecognizedPage] {
  with_pdf_file(input, file => {
    let report = run_pdf_tool("pdfinfo", if prefer_text_layer { ["-f", "1", "-l", "100", file] } else { [file] })
    let info = @utf8.decode(report[:])
    let total = read_page_count(info)
    let rotations = if prefer_text_layer { pdf_page_rotations(info, total) } else { None }
    let image_pages = if rotations is Some(_) &&
      read_pdf_metadata("pdfimages", ["-list", file]) is Some(metadata) {
      image_page_numbers(metadata, total)
    } else {
      None
    }
    let pages = []
    for number in 1..=total {
      let page = number.to_string()
      if rotations is Some(rotations) && image_pages is Some(images) && !images.contains(number) &&
        read_pdf_metadata("pdftotext", ["-tsv", "-enc", "UTF-8", "-f", page, "-l", page, file, "-"]) is Some(metadata) &&
        parse_pdf_text_page(metadata, number, raster_long_edge, words, rotations[number - 1]) is Some(text_page) {
        pages.push(text_page)
        continue
      }
      let png = raster_pdf_page(file, number, raster_long_edge)
      let regions = recognize(png)
      pages.push({
        number,
        width: png_dimension(png, 16),
        height: png_dimension(png, 20),
        regions,
      })
    }
    pages
  })
}

///|
fn pages_json(pages : Array[RecognizedPage], include_invoice_fields : Bool) -> Json {
  Json::array(
    pages.map(page => {
      let record = {
        "page": ToJson::to_json(page.number),
        "width": ToJson::to_json(page.width),
        "height": ToJson::to_json(page.height),
        "regions": regions_json(page.regions),
      }
      if include_invoice_fields {
        record["fields"] = invoice_fields_json(page.regions)
      }
      Json::object(record)
    }),
  )
}

///|
fn document_text(pages : Array[RecognizedPage]) -> String {
  let output = StringBuilder()
  for index, page in pages {
    if index > 0 {
      output.write_char('\u{000c}')
      output.write_char('\n')
    }
    for region in page.regions {
      output.write_string(region.text)
      output.write_char('\n')
    }
  }
  output.to_string()
}
