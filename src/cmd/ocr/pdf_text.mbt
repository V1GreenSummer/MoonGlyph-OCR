///|
async fn read_pdf_metadata(command : String, arguments : Array[String]) -> String? {
  let mut metadata = None
  @async.with_task_group(group => {
    let process = @process.spawn(
      group,
      command[:],
      arguments[:],
      stdin=Empty,
      stdout=Collect,
      stderr=DuplicateStdout,
      extra_env={ "LC_ALL": "C" },
      cancel_handler=@process.hard_cancel(),
    )
    defer process.stdout.close()
    let data = Buffer()
    while process.stdout.read() is Some(chunk) {
      if chunk.length() > 8 * 1024 * 1024 - data.length() {
        process.cancel()
        return
      }
      data.write_bytesview(chunk[:])
    }
    if process.wait() == 0 {
      let bytes = data.to_bytes()
      metadata = Some(@utf8.decode(bytes[:]))
    }
  }) catch {
    error => if @async.is_being_cancelled() { raise error } else { return None }
  }
  metadata
}

///|
fn image_page_numbers(metadata : String, total : Int) -> Set[Int]? {
  let rows = metadata.split("\n")
  guard rows.next() is Some(header) && header.trim().has_prefix("page ") &&
    rows.next() is Some(separator) && separator.has_prefix("---") else { return None }
  let pages = Set([])
  for row in rows {
    let row = row.trim()
    guard !row.is_empty() else { continue }
    guard row.split(" ").next() is Some(field) else { return None }
    let page = @string.parse_int(field) catch { _ => return None }
    guard page >= 1 && page <= total else { return None }
    pages.insert(page)
  }
  Some(pages)
}

///|
fn pdf_page_rotations(info : String, total : Int) -> Array[Int]? {
  let rotations = Array::make(total, -1)
  for row in info.split("\n") {
    guard row.has_prefix("Page ") && row.contains(" rot:") else { continue }
    let fields = row.split(" ").filter(field => !field.is_empty()).to_array()
    guard fields.length() == 4 && fields[2] == "rot:" else { return None }
    let page = @string.parse_int(fields[1]) catch { _ => return None }
    let rotation = @string.parse_int(fields[3]) catch { _ => return None }
    guard page >= 1 && page <= total && rotations[page - 1] < 0 else { return None }
    match rotation {
      0 | 90 | 180 | 270 => rotations[page - 1] = rotation
      _ => return None
    }
  }
  if rotations.any(rotation => rotation < 0) { None } else { Some(rotations) }
}

///|
priv struct PdfTextFrame {
  scale : Double
  width : Int
  height : Int
}

///|
fn pdf_text_frame(line : Array[StringView], raster_long_edge : Int, rotation : Int) -> PdfTextFrame? {
  let width = @string.parse_double(line[8]) catch { _ => return None }
  let height = @string.parse_double(line[9]) catch { _ => return None }
  // TSV word positions reflect rotation, but the TSV page row uses the media box.
  let (width, height) = if rotation == 90 || rotation == 270 { (height, width) } else { (width, height) }
  guard width.is_finite() && height.is_finite() && width > 0.0 && height > 0.0 else {
    return None
  }
  let scale = raster_long_edge.to_double() / width.max(height)
  let width_px = if width >= height { raster_long_edge } else { (width * scale).ceil().to_int() }
  let height_px = if height >= width { raster_long_edge } else { (height * scale).ceil().to_int() }
  Some({ scale, width: width_px, height: height_px })
}

///|
fn pdf_text_word(line : Array[StringView], frame : PdfTextFrame) -> @vision.LocatedWord? {
  let text = line[11].trim()
  guard !text.is_empty() && text.iter().all(c => {
    let code = c.to_int()
    c != '\u{fffd}' && code >= 32 && (code < 0xe000 || code > 0xf8ff)
  }) else { return None }
  let left = (@string.parse_double(line[6]) catch { _ => return None }) * frame.scale
  let top = (@string.parse_double(line[7]) catch { _ => return None }) * frame.scale
  let right = left + (@string.parse_double(line[8]) catch { _ => return None }) * frame.scale
  let bottom = top + (@string.parse_double(line[9]) catch { _ => return None }) * frame.scale
  guard left >= -0.5 && top >= -0.5 && right > left && bottom > top &&
    right <= frame.width.to_double() + 0.5 && bottom <= frame.height.to_double() + 0.5 else {
    return None
  }
  let bounds = @pipeline.Box::new(
    left.floor().to_int().max(0), top.floor().to_int().max(0),
    right.ceil().to_int().min(frame.width), bottom.ceil().to_int().min(frame.height),
  )
  guard bounds.left < bounds.right && bounds.top < bounds.bottom else { return None }
  Some(@vision.LocatedWord::new(text.to_owned(), bounds, 1.0F))
}

///|
fn add_pdf_text_line(
  regions : Array[@neural.TextRegion],
  words : Array[@vision.LocatedWord],
  include_words : Bool,
) -> Unit {
  guard words.get(0) is Some(first) else { return }
  let text = words.map(word => word.text).join(" ")
  let mut bounds = first.bounds
  for word in words {
    let box = word.bounds
    bounds = @pipeline.Box::new(
      bounds.left.min(box.left), bounds.top.min(box.top),
      bounds.right.max(box.right), bounds.bottom.max(box.bottom),
    )
  }
  let words = if include_words { Some(words) } else { None }
  regions.push(@neural.TextRegion::new(text, bounds, 1.0F, words?))
}

///|
fn parse_pdf_text_page(
  metadata : String,
  page : Int,
  raster_long_edge : Int,
  include_words : Bool,
  rotation : Int,
) -> RecognizedPage? {
  let rows = metadata.split("\n")
  guard rows.next() is Some(header) && header.trim() ==
    "level\tpage_num\tpar_num\tblock_num\tline_num\tword_num\tleft\ttop\twidth\theight\tconf\ttext" &&
    rows.next() is Some(row) else { return None }
  let fields = row.trim().split("\t").to_array()
  let page_number = page.to_string()
  guard fields.length() == 12 && fields[0] == "1" && fields[1] == page_number[:] &&
    pdf_text_frame(fields, raster_long_edge, rotation) is Some(frame) else { return None }
  let regions = []
  let mut line : Array[@vision.LocatedWord] = []
  let mut has_line = false
  for row in rows {
    let row = row.trim_end(chars="\r")
    guard !row.is_empty() else { continue }
    let fields = row.split("\t").to_array()
    guard fields.length() == 12 && fields[1] == page_number[:] else { return None }
    match fields[0] {
      "2" | "3" | "4" => {
        add_pdf_text_line(regions, line, include_words)
        line = []
        has_line = fields[0] == "4"
      }
      "5" => {
        guard has_line && pdf_text_word(fields, frame) is Some(word) else { return None }
        line.push(word)
      }
      _ => return None
    }
  }
  add_pdf_text_line(regions, line, include_words)
  guard !regions.is_empty() else { return None }
  Some({ number: page, width: frame.width, height: frame.height, regions })
}
