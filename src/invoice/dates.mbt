///|
/// Date fields with distinct labels on printed Chinese invoices and receipts.
#derive(Eq, Hash)
pub(all) enum DateField {
  IssueDate
  ChargeDate
}

///|
pub fn DateField::label(self : DateField) -> String {
  match self {
    IssueDate => "开票日期"
    ChargeDate => "收费日期"
  }
}

///|
let date_labels : ReadOnlyArray[(String, DateField)] = [
  ("开票日期", IssueDate), ("开票时间", IssueDate), ("开具日期", IssueDate),
  ("开具时间", IssueDate), ("发票日期", IssueDate), ("收费日期", ChargeDate),
  ("收费时间", ChargeDate),
]

///|
fn date_number(value : StringView, min_length : Int, max_length : Int) -> Int? {
  guard value.length() >= min_length && value.length() <= max_length &&
    value.ascii_digits() else { return None }
  Some(value.iter().fold(init=0, (number, c) => number * 10 + c.to_int() - '0'.to_int()))
}

///|
fn date_component(value : Int) -> String {
  if value < 10 { "0\{value}" } else { value.to_string() }
}

///|
fn days_in_month(year : Int, month : Int) -> Int {
  match month {
    2 => if year % 4 == 0 && (year % 100 != 0 || year % 400 == 0) { 29 } else { 28 }
    4 | 6 | 9 | 11 => 30
    _ => 31
  }
}

///|
fn valid_date_tail(tail : StringView) -> Bool {
  if tail.is_empty() { return true }
  let time = tail.strip_prefix("T").unwrap_or(tail)
  let pieces = time.split(":").to_array()
  guard pieces.length() == 2 || pieces.length() == 3 else { return false }
  guard date_number(pieces[0], 2, 2) is Some(hour) && hour < 24 else { return false }
  for piece in pieces[1:] {
    guard date_number(piece, 2, 2) is Some(value) && value < 60 else { return false }
  }
  true
}

///|
fn full_date(
  year : Int, prefix : String, month : Int, value : StringView,
  day_separator : String, day_digits : Int,
) -> String? {
  guard value.length() >= day_digits &&
    date_number(value[:day_digits], day_digits, day_digits) is Some(day) &&
    day >= 1 && day <= days_in_month(year, month) else { return None }
  guard value[day_digits:].strip_prefix(day_separator[:]) is Some(tail) &&
    valid_date_tail(tail) else { return None }
  Some(prefix + "-" + date_component(day))
}

///|
fn complete_date(text : StringView) -> String? {
  let text = text.trim(chars=":")
  guard text.length() >= 6 && date_number(text[:4], 4, 4) is Some(year) && year > 0 else {
    return None
  }
  let year_text = text[:4].to_owned()
  let rest = text[4:]
  for separator in ["-", "/", ".", "年"] {
    guard rest.strip_prefix(separator[:]) is Some(value) else { continue }
    let month_separator = if separator == "年" { "月" } else { separator }
    let date = value.find(month_separator[:])
    let month_end = date.unwrap_or(value.length())
    guard date_number(value[:month_end], 1, 2) is Some(month) &&
      1 <= month && month <= 12 else { return None }
    let prefix = year_text + "-" + date_component(month)
    guard date is Some(end) else {
      return if separator == "年" { None } else { Some(prefix) }
    }
    let day = value[end + month_separator.length():]
    if separator == "年" && day.is_empty() { return Some(prefix) }
    let suffix = if separator == "年" { "日" } else { "" }
    if full_date(year, prefix, month, day, suffix, 2) is Some(date) {
      return Some(date)
    }
    return full_date(year, prefix, month, day, suffix, 1)
  }
  guard date_number(rest[:2], 2, 2) is Some(month) && 1 <= month && month <= 12 else {
    return None
  }
  full_date(year, year_text + "-" + date_component(month), month, rest[2:], "", 2)
}

///|
fn date_after_identifier(text : StringView, name : StringView) -> String? {
  guard text.find(name) is Some(start) &&
    next_label(text) is Some((0, end, identifier)) && start >= end &&
    identifier.identifier(text[end:start]) is Some(_) &&
    text[start + name.length():].strip_prefix(":") is Some(value) else { return None }
  complete_date(value)
}

///|
/// Extract explicitly labelled dates. A printed month stays YYYY-MM.
/// Return complete dates as YYYY-MM-DD and omit conflicting values.
pub fn extract_dates(lines : Array[Line]) -> Map[DateField, String] {
  let lines = lines.map(line => { ..line, text: compact(line.text) })
  let result : Map[DateField, String] = Map([])
  let conflicts = Set([])
  for index, line in lines {
    for label in date_labels {
      let (name, field) = label
      guard !conflicts.contains(field) else { continue }
      let text = line.text[:]
      let value = if text.strip_prefix(name[:]) is Some(suffix) {
        let suffix = suffix.trim(chars=":")
        if suffix.is_empty() {
          nearest_value(lines, index, complete_date)
        } else {
          complete_date(suffix)
        }
      } else {
        date_after_identifier(text, name[:])
      }
      if value is Some(value) {
        if result.get(field) is Some(previous) && previous != value {
          result.remove(field)
          conflicts.insert(field)
        } else {
          result[field] = value
        }
        break
      }
    }
  }
  result
}
