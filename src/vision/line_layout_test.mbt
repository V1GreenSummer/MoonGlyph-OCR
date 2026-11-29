///|
test "cropped line suppresses overlapping boxes and preserves separate fragments" {
  let cases = [
    ("last", @ocr.Box::new(122, 20, 186, 48)),
    ("duplicate", @ocr.Box::new(25, 18, 78, 44)),
    ("first", @ocr.Box::new(10, 20, 105, 48)),
    ("invalid", @ocr.Box::new(210, 20, 210, 48)),
  ]
  assert_eq(
    @vision.line_order_by(cases, entry => entry.1).map(entry => entry.0),
    ["first", "last"],
  )
}
