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

///|
test "whole line recovery uses the dimensions of the source image" {
  let image : @image.ImageData = {
    width: 4,
    height: 2,
    data: Bytes::make(32, b'\xff'),
  }
  let box = @vision.whole_line_crop(image).text_bounds()
  assert_eq((box.left, box.top, box.right, box.bottom), (0, 0, 4, 2))
}

///|
test "form fields split at wide gaps without losing word boxes" {
  let image : @image.ImageData = {
    width: 240,
    height: 24,
    data: Bytes::make(240 * 24 * 4, b'\xff'),
  }
  let crop = @vision.whole_line_crop(image)
  let words = [
    @vision.LocatedWord::new("Invoice", @ocr.Box::new(2, 2, 55, 21), 0.95F),
    @vision.LocatedWord::new("ID", @ocr.Box::new(62, 3, 84, 20), 0.95F),
    @vision.LocatedWord::new("0012", @ocr.Box::new(143, 1, 181, 22), 0.95F),
  ]
  let fields = crop.split_form_fields("Invoice ID 0012", words)
  assert_eq(fields.map(field => field.0), ["Invoice ID", "0012"])
  assert_eq(fields.map(field => field.2.length()), [2, 1])
  assert_eq(fields.map(field => (field.1.left, field.1.top, field.1.right, field.1.bottom)),
    [(2, 2, 84, 21), (143, 1, 181, 22)])
  assert_true(crop.split_form_fields("Invoice ID0012", words).is_empty())
}
