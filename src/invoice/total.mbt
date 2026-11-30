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
fn total_candidates(lines : Array[Line], recover : Bool) -> Set[String] {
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
    let value = if suffix.is_empty() {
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
/// Extract the printed numeric total on one Chinese invoice or receipt page.
/// Return a decimal string with two fractional digits. Conflicting totals at
/// the same label priority leave the result empty.
pub fn extract_total(lines : Array[Line]) -> String? {
  let lines = lines.map(line => { ..line, text: compact(line.text), })
  let direct = total_candidates(lines, false)
  let totals = if direct.is_empty() {
    total_candidates(lines, true)
  } else {
    direct
  }
  if totals.length() == 1 {
    totals.iter().next()
  } else {
    None
  }
}
