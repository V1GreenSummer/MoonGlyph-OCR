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
