///|
/// Collect recognized identifiers, printed dates, and the currency total under
/// their canonical Chinese field names. Values retain their string precision.
pub fn extract_fields(lines : Array[Line]) -> Map[String, String] {
  let fields = Map([])
  for field, value in extract(lines) {
    fields[field.label()] = value
  }
  for field, value in extract_dates(lines) {
    fields[field.label()] = value
  }
  if extract_total(lines) is Some(total) {
    fields["合计金额"] = total
  }
  fields
}
