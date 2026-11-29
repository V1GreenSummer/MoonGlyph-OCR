///|
/// Extract invoice and ticket identifiers from a recognition result or from
/// the regions of one PDF page. All identifier values retain leading zeroes.
pub fn extract_invoice_identifiers(
  regions : Array[Region],
) -> Map[@invoice.Field, String] {
  @invoice.extract(
    regions.map(region => {
      let bounds = region.bounds
      {
        text: region.text,
        bounds: Some(
          @ocr.Box::new(bounds.left, bounds.top, bounds.right, bounds.bottom),
        ),
      }
    }),
  )
}
