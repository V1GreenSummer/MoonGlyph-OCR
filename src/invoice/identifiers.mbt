///|
/// An OCR line and its optional bounds in source pixels.
pub(all) struct Line {
  text : String
  bounds : @ocr.Box?
}

///|
/// Number categories kept separate even when their values have the same shape.
#derive(Eq, Hash)
pub(all) enum Field {
  InvoiceCode
  InvoiceNumber
  ReceiptCode
  ReceiptNumber
  ElectronicReceiptCode
  ElectronicReceiptNumber
  PrintSerial
  AirTicketNumber
  RailTicketNumber
}

///|
/// The canonical Chinese label used by the JSON extraction example.
pub fn Field::label(self : Field) -> String {
  match self {
    InvoiceCode => "发票代码"
    InvoiceNumber => "发票号码"
    ReceiptCode => "票据代码"
    ReceiptNumber => "票据号码"
    ElectronicReceiptCode => "电子票据代码"
    ElectronicReceiptNumber => "电子票据号码"
    PrintSerial => "印刷序号"
    AirTicketNumber => "电子客票号码"
    RailTicketNumber => "车票号"
  }
}

///|
let labels : ReadOnlyArray[(String, Field)] = [
  ("电子票据代码", ElectronicReceiptCode),
  ("电子票据号码", ElectronicReceiptNumber),
  ("电子客票号码", AirTicketNumber),
  ("发票代码", InvoiceCode),
  ("发票号码", InvoiceNumber),
  ("票据代码", ReceiptCode),
  ("票据号码", ReceiptNumber),
  ("印刷序号", PrintSerial),
  ("车票号码", RailTicketNumber),
  ("发票号", InvoiceNumber),
  ("票据号", ReceiptNumber),
  ("车票号", RailTicketNumber),
]

///|
let excluded_labels : ReadOnlyArray[String] = [
  "原发票", "原票据", "原电子票据", "原车票", "历史", "关联", "校对",
  "医保", "身份证", "订单", "电话", "纳税人",
]

///|
let trailing_labels : ReadOnlyArray[String] = [
  "收款日期:", "收费日期:", "开票日期:", "打印日期:", "收费时间:",
  "开票时间:", "校验码:", "收款人:",
]

///|
fn compact(text : String) -> String {
  let builder = StringBuilder()
  for char in text {
    if char.is_whitespace() {
      continue
    }
    let code = char.to_int()
    let ascii = if code >= 0xff01 && code <= 0xff5e {
      (code - 0xfee0).to_char().unwrap_or(char)
    } else {
      char
    }
    builder.write_char(ascii)
  }
  builder.to_string().to_upper()
}

///|
fn StringView::ascii_digits(self : StringView) -> Bool {
  self.iter().all(c => c.is_ascii_digit())
}

///|
fn rail_serial(text : StringView) -> Bool {
  text.length() == 10 &&
  text[:3].ascii_digits() &&
  text.get(3) is Some(c) &&
  c >= 'A'.to_int().to_uint16() &&
  c <= 'Z'.to_int().to_uint16() &&
  text[4:].ascii_digits()
}

///|
fn Field::identifier(self : Field, input : StringView) -> String? {
  let trimmed = input.trim(chars=":#")
  let text = if self == AirTicketNumber {
    String::from_iter(
      trimmed.iter().filter(c => !"-‐‑–"[:].iter().any(d => d == c)),
    )
  } else {
    trimmed.to_owned()
  }
  let n = text.length()
  let length_ok = match self {
    InvoiceCode => n == 10 || n == 12
    InvoiceNumber => (n >= 8 && n <= 10) || n == 12 || n == 20
    ReceiptCode => n >= 5 && n <= 12
    ReceiptNumber => n >= 6 && n <= 20
    ElectronicReceiptCode => n == 8 || n == 9
    ElectronicReceiptNumber => n == 10
    PrintSerial => n >= 8 && n <= 12
    AirTicketNumber => n == 13
    RailTicketNumber =>
      return if rail_serial(text[:]) { Some(text) } else { None }
  }
  if length_ok && text[:].ascii_digits() {
    Some(text)
  } else {
    None
  }
}

///|
fn next_label(text : StringView) -> (Int32, Int32, Field)? {
  let mut result = None
  let mut earliest = text.length()
  for entry in labels {
    let (label, field) = entry
    if text.find(label[:]) is Some(start) && start < earliest {
      earliest = start
      result = Some((start, start + label.length(), field))
    }
  }
  result
}

///|
fn right_neighbors(
  lines : Array[Line],
  box : @ocr.Box,
  height : Double,
  max_gap : Double,
  max_offset : Double,
) -> Array[(Double, Line)] {
  let center = (box.top.to_double() + box.bottom.to_double()) / 2.0
  let neighbors = []
  for line in lines {
    guard line.bounds is Some(other) else { continue }
    let other_height = other.bottom.to_double() - other.top.to_double()
    let gap = other.left.to_double() - box.right.to_double()
    let offset = ((other.top.to_double() + other.bottom.to_double()) / 2.0 -
    center).abs()
    if other_height > 0.0 &&
      -height / 2.0 <= gap &&
      gap <= max_gap * height &&
      other.right > box.right &&
      offset <= max_offset * height.min(other_height) {
      neighbors.push((gap, line))
    }
  }
  neighbors
}

///|
fn nearest_value(
  lines : Array[Line],
  index : Int32,
  decode : (StringView) -> String?,
  max_gap~ : Double = 8.0,
  max_offset~ : Double = 0.7,
) -> String? {
  guard lines[index].bounds is Some(box) else { return None }
  let height = box.bottom.to_double() - box.top.to_double()
  guard height > 0.0 else { return None }
  let neighbors = right_neighbors(lines, box, height, max_gap, max_offset)
  let mut nearest_gap = (max_gap + 1.0) * height
  for entry in neighbors {
    nearest_gap = nearest_gap.min(entry.0)
  }
  let mut closest : String?? = None
  for entry in neighbors {
    let (gap, line) = entry
    if gap <= nearest_gap + height / 2.0 {
      let value = decode(line.text[:])
      if closest is Some(previous) && previous != value {
        return None
      }
      closest = Some(value)
    }
  }
  closest.unwrap_or(None)
}

///|
fn train_number(text : StringView) -> Bool {
  guard text.length() >= 2 && text.length() <= 5 else { return false }
  "GDKTZCYSL"[:].contains(text[:1]) && text[1:].ascii_digits()
}

///|
fn station_name(text : StringView) -> Bool {
  guard text.strip_suffix("站") is Some(name) &&
    !name.is_empty() &&
    name.length() <= 12 else {
    return false
  }
  name.iter().all(c => c >= '一' && c <= '鿿')
}

///|
fn seat_number(text : StringView) -> Bool {
  guard text.find("车") is Some(car_end) &&
    car_end >= 1 &&
    car_end <= 2 &&
    text[:car_end].ascii_digits() else {
    return false
  }
  let seat = text[car_end + 1:]
  let seat = seat.strip_suffix("号").unwrap_or(seat)
  let end = seat.length()
  guard end > 0 else { return false }
  let digits = if "ABCDEF"[:].contains(seat[end - 1:]) {
    seat[:end - 1]
  } else {
    seat
  }
  digits.length() >= 1 && digits.length() <= 3 && digits.ascii_digits()
}

///|
fn unlabelled_rail_serial(lines : Array[Line]) -> String? {
  let mut train = false
  let mut seat = false
  let stations : Set[String] = Set([])
  let mut serial = None
  for line in lines {
    let text = line.text[:]
    train = train || train_number(text)
    seat = seat || seat_number(text)
    if station_name(text) {
      stations.insert(line.text)
    }
    if rail_serial(text) {
      if serial is Some(previous) && previous != line.text {
        return None
      }
      serial = Some(line.text)
    }
  }
  if train && seat && stations.length() >= 2 {
    serial
  } else {
    None
  }
}

///|
/// Extract identifiers from one image or document page. Values retain leading
/// zeroes. Fields without an unambiguous candidate are absent from the result.
pub fn extract(lines : Array[Line]) -> Map[Field, String] {
  let lines = lines.map(line => { ..line, text: compact(line.text), })
  let candidates : Map[Field, String?] = Map([])
  let mut rail_label = false
  for index, line in lines {
    let mut text = line.text[:]
    let mut label = next_label(text)
    let mut first = true
    while label is Some((_, end, field)) {
      let prefix = text[:end]
      text = text[end:]
      label = next_label(text)
      if !excluded_labels.iter().any(mark => prefix.contains(mark[:])) {
        rail_label = rail_label || field == RailTicketNumber
        let suffix = match label {
          Some((start, _, _)) => text[:start]
          None => text
        }
        let mut cutoff = suffix.length()
        for trailing in trailing_labels {
          if suffix.find(trailing[:]) is Some(offset) {
            cutoff = cutoff.min(offset)
          }
        }
        let value = suffix[:cutoff].trim(chars=":#")
        let decoded = if first &&
          label is None &&
          cutoff == suffix.length() &&
          value.is_empty() {
          nearest_value(lines, index, value => field.identifier(value))
        } else {
          field.identifier(value)
        }
        if decoded is Some(value) {
          match candidates.get(field) {
            None => candidates[field] = Some(value)
            Some(Some(previous)) if previous != value =>
              candidates[field] = None
            _ => ()
          }
        }
      }
      first = false
    }
  }
  if !rail_label && unlabelled_rail_serial(lines) is Some(serial) {
    candidates[RailTicketNumber] = Some(serial)
  }
  let output : Map[Field, String] = Map([])
  for field, value in candidates {
    if value is Some(value) {
      output[field] = value
    }
  }
  output
}
