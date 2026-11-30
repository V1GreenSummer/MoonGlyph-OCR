///|
/// A cell in the logical grid and its optional upright image bounding box.
#derive(ToJson)
pub struct TableCell {
  row : Int32
  column : Int32
  rowspan : Int32
  colspan : Int32
  header : Bool
  bounds : @ocr.Box?
  text : String
}

///|
#derive(ToJson)
pub struct TableLayout {
  rows : Int32
  columns : Int32
  cells : Array[TableCell]
}

///|
pub extend TableLayout with ToJson::{to_json}

///|
pub suberror TableDecodeError {
  InvalidTable(String)
}

///|
/// Crop an upright RGBA page using half-open bounds in decoded image pixels.
pub fn crop_table_region(
  page : @image.ImageData,
  region : @ocr.Box,
) -> @image.ImageData raise TableDecodeError {
  let { left, top, right, bottom } = region
  guard left >= 0 && top >= 0 && right <= page.width && bottom <= page.height &&
    left < right && top < bottom else {
    raise InvalidTable("table region must be nonempty and inside the image")
  }
  let width = right - left
  let height = bottom - top
  if width == page.width && height == page.height {
    return page
  }
  let stride = width * 4
  let data = FixedArray::make(stride * height, b'\x00')
  for y in 0..<height {
    data.blit_from_bytes(y * stride, page.data, ((top + y) * page.width + left) * 4, stride)
  }
  { width, height, data: Bytes::from_array(data), }
}

///|
pub fn TableLayout::translate(
  self : TableLayout,
  x : Int32,
  y : Int32,
) -> TableLayout {
  if x == 0 && y == 0 {
    return self
  }
  {
    ..self,
    cells: self.cells.map(cell => {
      ..cell,
      bounds: cell.bounds.map(box => @ocr.Box::new(
        box.left + x, box.top + y, box.right + x, box.bottom + y,
      )),
    }),
  }
}

///|
pub impl Show for TableDecodeError with fn output(self, logger) {
  let InvalidTable(message) = self
  logger.write_string(message)
}

///|
pub let table_input_size : Int32 = 488

///|
pub let table_sequence_limit_error : String = "table model reached its structure token limit"

///|
pub let legacy_table_sequence_limit : Int = 501

///|
/// Interpret the sequence budget advertised by a prepared table model.
pub fn table_sequence_limit(metadata : String) -> Int {
  match metadata {
    "" => legacy_table_sequence_limit
    "1024" => 1024
    _ => 0
  }
}

///|
pub fn is_table_alphabet(labels : Array[String]) -> Bool {
  labels.length() == 48 && labels.contains("<td></td>")
}

///|
/// Build the top-left padded BGR input expected by the SLANet Plus model.
pub fn table_input(image : @image.ImageData) -> Array[Float] {
  let size = table_input_size
  let long_edge = image.width.max(image.height)
  let width = (image.width * size / long_edge).max(1)
  let height = (image.height * size / long_edge).max(1)
  let active = planar_bgr(
    image,
    left=0,
    top=0,
    right=image.width,
    bottom=image.height,
    width~,
    height~,
    padded_width=size,
    detection=true,
  )
  if height == size {
    return active
  }
  let plane = size * size
  let used = height * size
  let padded = Array::make(plane * 3, 0.0F)
  for channel in 0..<3 {
    for i in 0..<used {
      padded[channel * plane + i] = active[channel * used + i]
    }
  }
  padded
}

///|
fn cell_bounds(
  points : ArrayView[Float],
  width : Int32,
  height : Int32,
  image_coordinates : Bool,
) -> @ocr.Box? {
  let long_edge = width.max(height)
  let scale_x = @float.Float::from_int(
    if image_coordinates {
      width
    } else {
      long_edge
    },
  )
  let scale_y = @float.Float::from_int(
    if image_coordinates {
      height
    } else {
      long_edge
    },
  )
  let mut left = width
  let mut top = height
  let mut right = 0
  let mut bottom = 0
  for i in 0..<4 {
    let x = points[2 * i]
    let y = points[2 * i + 1]
    if !(x >= -1.0F && x <= 2.0F && y >= -1.0F && y <= 2.0F) {
      return None
    }
    let x = (x * scale_x).to_int().max(0).min(width)
    let y = (y * scale_y).to_int().max(0).min(height)
    left = left.min(x)
    right = right.max(x)
    top = top.min(y)
    bottom = bottom.max(y)
  }
  if right <= left || bottom <= top {
    None
  } else {
    Some(@ocr.Box::new(left, top, right, bottom))
  }
}

///|
fn span_value(token : String, start : Int32) -> Int32 raise TableDecodeError {
  let digits = token[start:token.length() - 1]
  let mut value = 0
  for digit in digits {
    if digit < '0' || digit > '9' || value > 20 {
      raise InvalidTable("invalid cell span")
    }
    value = value * 10 + digit.to_int() - '0'.to_int()
  }
  guard value >= 2 && value <= 20 else {
    raise InvalidTable("invalid cell span")
  }
  value
}

///|
fn bounded_rowspan(
  alphabet : Array[String],
  scores : ArrayView[Float],
  chosen : Int32,
  available : Int32,
) -> Int32 raise TableDecodeError {
  let span = span_value(alphabet[chosen - 1], 10)
  if span <= available {
    return span
  }
  // Reuse a supported alternative from this token position. Avoid inferring
  // an extra row or clamping to a span the model gave little support.
  let minimum = (scores[chosen] / 8.0F).max(0.10F)
  let mut alternative = None
  let mut best_score = 0.0F
  for index, token in alphabet {
    let confidence = scores[index + 1]
    if confidence >= minimum &&
      confidence > best_score &&
      token.has_prefix(" rowspan=\"") &&
      token.has_suffix("\"") {
      let candidate = span_value(token, 10) catch { _ => continue }
      if candidate <= available {
        alternative = Some(candidate)
        best_score = confidence
      }
    }
  }
  guard alternative is Some(span) else {
    raise InvalidTable("cell spans beyond the last row")
  }
  span
}

///|
/// Decode SLANet structure tokens without rendering model text as HTML.
/// Geometry uses half-open bounds and logical grid indices are zero-based.
/// Enable image_coordinates for models normalized by original width and height.
pub fn decode_table(
  probabilities : ArrayView[Float],
  coordinates : ArrayView[Float],
  alphabet : Array[String],
  width~ : Int32,
  height~ : Int32,
  image_coordinates~ : Bool = false,
  sequence_limit~ : Int = legacy_table_sequence_limit,
) -> TableLayout raise TableDecodeError {
  let classes = alphabet.length() + 2
  let steps = probabilities.length() / classes
  guard (sequence_limit == legacy_table_sequence_limit || sequence_limit == 1024) &&
    steps > 0 &&
    steps <= sequence_limit.max(512) &&
    probabilities.length() == steps * classes &&
    coordinates.length() == steps * 8 &&
    width > 0 &&
    height > 0 else {
    raise InvalidTable("invalid table predictions")
  }
  let tokens : Array[Int32] = []
  let mut row_count = 0
  let mut ended = false
  for step in 0..<steps {
    let base = step * classes
    let mut best = 0
    for index in 1..<classes {
      if probabilities[base + index] > probabilities[base + best] {
        best = index
      }
    }
    if best == classes - 1 {
      ended = true
      break
    }
    tokens.push(best)
    if best > 0 && alphabet[best - 1] == "<tr>" {
      row_count += 1
    }
  }
  guard ended else {
    if steps >= sequence_limit {
      raise InvalidTable(table_sequence_limit_error)
    }
    raise InvalidTable("incomplete table structure")
  }
  let cells : Array[TableCell] = []
  let occupied_until : Array[Int32] = []
  let mut row = -1
  let mut column = 0
  let mut in_row = false
  let mut header = false
  let mut pending : (TableCell, Bool)? = None
  fn append(cell : TableCell) -> Unit {
    // Find the first contiguous range available in this row.
    let mut offset = 0
    while offset < cell.colspan {
      if occupied_until.get(column + offset).unwrap_or(0) > row {
        column += offset + 1
        offset = 0
      } else {
        offset += 1
      }
    }
    while occupied_until.length() < column + cell.colspan {
      occupied_until.push(0)
    }
    for col in column..<(column + cell.colspan) {
      occupied_until[col] = row + cell.rowspan
    }
    cells.push({ ..cell, column, })
    column += cell.colspan
  }
  for step, best in tokens {
    if best == 0 {
      continue
    }
    let token = alphabet[best - 1]
    match token {
      "<thead>" if !in_row => header = true
      "</thead>" | "<tbody>" if !in_row => header = false
      "</tbody>" if !in_row => ()
      "<tr>" if !in_row => {
        row += 1
        column = 0
        in_row = true
      }
      "</tr>" if in_row && pending is None => in_row = false
      "<td></td>" | "<td" if in_row && pending is None => {
        let cell = {
          row,
          column,
          rowspan: 1,
          colspan: 1,
          header,
          bounds: cell_bounds(
            coordinates[step * 8:step * 8 + 8],
            width,
            height,
            image_coordinates,
          ),
          text: "",
        }
        if token == "<td></td>" {
          append(cell)
        } else {
          pending = Some((cell, false))
        }
      }
      ">" if pending is Some((cell, false)) => pending = Some((cell, true))
      "</td>" if pending is Some((cell, true)) => {
        append(cell)
        pending = None
      }
      _ if pending is Some((cell, false)) && token.has_suffix("\"") =>
        if token.has_prefix(" rowspan=\"") && cell.rowspan == 1 {
          let base = step * classes
          let rowspan = bounded_rowspan(
            alphabet,
            probabilities[base:base + classes],
            best,
            row_count - row,
          )
          pending = Some(({ ..cell, rowspan, }, false))
        } else if token.has_prefix(" colspan=\"") && cell.colspan == 1 {
          pending = Some(({ ..cell, colspan: span_value(token, 10), }, false))
        } else {
          raise InvalidTable("invalid cell attribute")
        }
      _ => raise InvalidTable("invalid table structure token sequence")
    }
  }
  guard !in_row && pending is None && !cells.is_empty() else {
    raise InvalidTable("incomplete table structure")
  }
  { rows: row + 1, columns: occupied_until.length(), cells, }
}

///|
/// Assign OCR words in reading order. Small cell-boundary errors are tolerated
/// when the word center is close and the word still overlaps the cell.
pub fn TableLayout::with_text(
  self : TableLayout,
  words : Array[(String, @ocr.Box)],
) -> TableLayout {
  let contents = Array::makei(self.cells.length(), _ => StringBuilder())
  for word in words {
    let (text, bounds) = word
    let word_width = bounds.right - bounds.left
    let word_height = bounds.bottom - bounds.top
    if word_width <= 0 || word_height <= 0 {
      continue
    }
    let area = word_width * word_height
    // Work in doubled coordinates so a center can lie between two pixels.
    let center_x = bounds.left + bounds.right
    let center_y = bounds.top + bounds.bottom
    let margin = (word_height / 2).min(8)
    let mut best = -1
    let mut largest = 0
    for index, cell in self.cells {
      if cell.bounds is Some(box) {
        let width = bounds.right.min(box.right) - bounds.left.max(box.left)
        let height = bounds.bottom.min(box.bottom) - bounds.top.max(box.top)
        let overlap = width.max(0) * height.max(0)
        let near_center = center_x >= 2 * box.left - margin &&
          center_x <= 2 * box.right + margin &&
          center_y >= 2 * box.top - margin &&
          center_y <= 2 * box.bottom + margin
        if overlap > largest &&
          (overlap * 2 >= area || (overlap * 4 >= area && near_center)) {
          best = index
          largest = overlap
        }
      }
    }
    if best >= 0 {
      let content = contents[best]
      if !content.is_empty() {
        content.write_char(' ')
      }
      content.write_string(text)
    }
  }
  {
    ..self,
    cells: self.cells.mapi((index, cell) => {
      ..cell,
      text: contents[index].to_string(),
    }),
  }
}
