///|
let total_labels : ReadOnlyArray[(String, Int)] = [
  ("价税合计(小写)", 3), ("价税合计小写", 3), ("合计金额(小写)", 3),
  ("金额合计(小写)", 3), ("合计(小写)", 3), ("合计小写", 3), ("价税合计", 2),
  ("合计金额", 2), ("金额合计", 2), ("费用合计", 2), ("收费总金额", 2),
  ("收款总金额", 2), ("总金额", 2), ("总合计", 2), ("合计", 1),
]

///|
fn total_label(text : StringView) -> (StringView, Int)? {
  for label in total_labels {
    let (name, priority) = label
    if text.strip_prefix(name[:]) is Some(rest) {
      return Some((rest, priority))
    }
  }
  None
}

///|
fn complete_amount(text : StringView) -> String? {
  let input = text.trim(chars=":")
  let input = if input.strip_prefix("(") is Some(inner) &&
    inner.strip_suffix(")") is Some(value) && value.has_suffix("元") {
    value
  } else {
    input
  }
  let value = input.strip_suffix("元").unwrap_or(input)
  let leading_sign = value.has_prefix("-") || value.has_prefix("−")
  let value = if leading_sign { value[1:] } else { value }
  let has_symbol = value.has_prefix("¥") || value.has_prefix("￥")
  let value = if has_symbol { value[1:].trim_start(chars=":") } else { value }
  let inner_sign = has_symbol && !leading_sign &&
    (value.has_prefix("-") || value.has_prefix("−"))
  let value = if inner_sign { value[1:] } else { value }
  let negative = leading_sign || inner_sign
  let currency = has_symbol || input.has_suffix("元")
  let (whole, fraction) = if value.find(".") is Some(dot) {
    let fraction = value[dot + 1:]
    guard !fraction.is_empty() && fraction.length() <= 2 &&
      fraction.ascii_digits() else { return None }
    (value[:dot], fraction)
  } else {
    guard currency else { return None }
    (value, "00"[:])
  }
  let groups = whole.split(",").to_array()
  let digits = StringBuilder()
  for index, group in groups {
    guard !group.is_empty() && group.ascii_digits() else { return None }
    if groups.length() > 1 && (group.length() > 3 || (index > 0 && group.length() != 3)) {
      return None
    }
    digits.write_stringview(group)
  }
  let digits = digits.to_string()
  guard !digits.is_empty() && digits.length() <= 12 else { return None }
  let significant = digits[:].trim_start(chars="0")
  let integer = if significant.is_empty() { "0" } else { significant.to_owned() }
  let cents = if fraction.length() == 1 {
    fraction.to_owned() + "0"
  } else {
    fraction.to_owned()
  }
  let sign = if negative && (integer != "0" || cents != "00") { "-" } else { "" }
  Some(sign + integer + "." + cents)
}

///|
let following_amount_labels : ReadOnlyArray[String] = [
  "医保余额:", "医保支付额:", "医保支付金额:", "个人支付金额:",
  "现金支付金额:", "个人自付金额:", "自费金额:", "自付金额:",
]

///|
fn recover_inline_total(suffix : StringView) -> String? {
  for label in following_amount_labels {
    if suffix.find(label[:]) is Some(end) &&
      complete_amount(suffix[:end]) is Some(amount) {
      return Some(amount)
    }
  }
  None
}

///|
fn split_decimal_total(lines : Array[Line], box : @ocr.Box) -> String? {
  let height = box.bottom.to_double() - box.top.to_double()
  guard height > 0.0 else { return None }
  let neighbors = right_neighbors(lines, box, height, 11.0, 0.55)
  neighbors.sort_by((a, b) => a.0.compare(b.0))
  guard neighbors is [(_, integer_line), (_, fraction_line), ..] &&
    integer_line.bounds is Some(integer_box) &&
    fraction_line.bounds is Some(fraction_box) else {
    return None
  }
  let space = fraction_box.left.to_double() - integer_box.right.to_double()
  let vertical_offset = (fraction_box.top.to_double() +
    fraction_box.bottom.to_double() -
    integer_box.top.to_double() -
    integer_box.bottom.to_double()).abs() /
    2.0
  guard space >= 0.0 &&
    space <= 0.4 * height &&
    vertical_offset <= 0.35 * height &&
    integer_line.text[:].has_suffix(".") else {
    return None
  }
  let fraction = fraction_line.text[:]
  let digits = fraction.strip_suffix("元").unwrap_or(fraction)
  guard digits.length() == 2 && digits.ascii_digits() else { return None }
  // An overlapping third fragment makes the decimal boundary ambiguous.
  if neighbors is [_, _, (next_gap, _), ..] &&
    next_gap < fraction_box.right.to_double() - box.right.to_double() {
    return None
  }
  complete_amount((integer_line.text + fraction_line.text)[:])
}

///|
fn adjacent_total(lines : Array[Line], index : Int32) -> String? {
  guard lines[index].bounds is Some(box) else { return None }
  match split_decimal_total(lines, box) {
    Some(amount) => Some(amount)
    // A staggered box must still begin directly next to the label.
    None =>
      nearest_value(lines, index, complete_amount, max_gap=1.0, max_offset=0.85)
  }
}

///|
priv enum TotalMatching {
  Direct
  Recovery
  AdjacentBoxes
}

///|
fn total_candidates(
  lines : Array[Line],
  matching : TotalMatching,
) -> Set[String] {
  let recover = !(matching is Direct)
  let mut best_priority = 0
  let mut totals : Set[String] = Set([])
  for index, line in lines {
    let text = line.text[:]
    let currency_before_label = recover &&
      (text.has_prefix("¥") || text.has_prefix("￥"))
    let text = if currency_before_label {
      text[1:].trim_start(chars=":")
    } else {
      text
    }
    guard total_label(text) is Some((suffix, priority)) &&
      priority >= best_priority &&
      (!currency_before_label || priority >= 2) else {
      continue
    }
    let suffix = if recover { suffix.trim_start(chars=":") } else { suffix }
    let suffix = suffix.strip_prefix("(元)").unwrap_or(suffix).trim(chars=":")
    let value = if matching is AdjacentBoxes {
      if suffix.is_empty() {
        adjacent_total(lines, index)
      } else {
        None
      }
    } else if suffix.is_empty() {
      let max_gap = if recover && priority >= 2 { 10.0 } else { 8.0 }
      nearest_value(lines, index, complete_amount, max_gap~)
    } else {
      match complete_amount(suffix) {
        Some(amount) => Some(amount)
        None => if recover { recover_inline_total(suffix) } else { None }
      }
    }
    if value is Some(amount) {
      if priority > best_priority {
        best_priority = priority
        totals = Set([])
      }
      totals.insert(amount)
    }
  }
  totals
}

///|
fn printed_decimal(text : StringView) -> String? {
  let digits = text.strip_suffix("元").unwrap_or(text)
  guard !text.contains(":") &&
    digits.find(".") is Some(point) &&
    digits.length() - point == 3 else {
    return None
  }
  complete_amount(text)
}

///|
fn repeated_amount(lines : Array[Line], label : @ocr.Box) -> String? {
  let height = label.bottom.to_double() - label.top.to_double()
  guard height > 0.0 else { return None }
  let neighbors = right_neighbors(lines, label, height, 16.0, 0.65)
  guard neighbors is [(_, candidate)] &&
    candidate.bounds is Some(box) &&
    printed_decimal(candidate.text[:]) is Some(value) else {
    return None
  }
  let center = (box.top.to_double() + box.bottom.to_double()) / 2.0
  for line in lines {
    guard line.bounds is Some(other) && other.bottom > other.top else {
      continue
    }
    let below = (other.top.to_double() + other.bottom.to_double()) / 2.0 -
      center
    if below >= 2.5 * height &&
      below <= 8.0 * height &&
      (other.right.to_double() - box.right.to_double()).abs() <= 0.6 * height &&
      printed_decimal(line.text[:]) == Some(value) {
      return Some(value)
    }
  }
  None
}

///|
fn repeated_total_candidates(lines : Array[Line]) -> Set[String] {
  let totals : Set[String] = Set([])
  for line in lines {
    let label = line.text[:].trim_end(chars=":")
    if (label == "合计金额" || label == "合计金额(元)") &&
      line.bounds is Some(box) &&
      repeated_amount(lines, box) is Some(amount) {
      totals.insert(amount)
    }
  }
  totals
}

///|
/// Extract the printed numeric total on one Chinese invoice or receipt page.
/// Return a decimal string with two fractional digits. Conflicting totals at
/// the same label priority leave the result empty.
pub fn extract_total(lines : Array[Line]) -> String? {
  let lines = lines.map(line => { ..line, text: compact(line.text), })
  let mut totals = total_candidates(lines, Direct)
  if totals.is_empty() {
    totals = total_candidates(lines, Recovery)
  }
  if totals.is_empty() {
    totals = total_candidates(lines, AdjacentBoxes)
  }
  if totals.is_empty() {
    totals = repeated_total_candidates(lines)
  }
  if totals.length() == 1 {
    totals.iter().next()
  } else {
    None
  }
}
