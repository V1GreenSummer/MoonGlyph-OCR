///|
/// Extract invoice and ticket identifiers from a recognition result or from
/// the regions of one PDF page. All identifier values retain leading zeroes.
pub fn extract_invoice_identifiers(
  regions : Array[Region],
) -> Map[@invoice.Field, String] {
  @invoice.extract(invoice_lines(regions))
}

///|
/// Extract a printed Chinese invoice total as a decimal string.
pub fn extract_invoice_total(regions : Array[Region]) -> String? {
  @invoice.extract_total(invoice_lines(regions))
}

///|
/// Extract printed issue and charge dates from one page's OCR regions.
pub fn extract_invoice_dates(regions : Array[Region]) -> Map[@invoice.DateField, String] {
  @invoice.extract_dates(invoice_lines(regions))
}

///|
fn invoice_lines(regions : Array[Region]) -> Array[@invoice.Line] {
  regions.map(region => {
    let bounds = region.bounds
    {
      text: region.text,
      bounds: Some(@ocr.Box::new(bounds.left, bounds.top, bounds.right, bounds.bottom)),
    }
  })
}

///|
/// Collect all supported Chinese invoice fields from one page's OCR regions.
pub fn extract_invoice_fields(regions : Array[Region]) -> Map[String, String] {
  @invoice.extract_fields(invoice_lines(regions))
}
