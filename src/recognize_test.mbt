///|
test "recognizes digits in two lines with exclusive bounds" {
  let source =
    #|P1
    #|# Two glyphs
    #|3 11
    #|111
    #|101
    #|101
    #|101
    #|111
    #|000
    #|111
    #|001
    #|111
    #|100
    #|111
  let image = @ocr.Image::from_pbm(source)
  let lines = @ocr.recognize(image, @ocr.digit_templates())
  assert_eq(lines.map(line => line.text), ["0", "2"])
  let bounds = lines[1].glyphs[0].bounds
  assert_eq([bounds.left, bounds.top, bounds.right, bounds.bottom], [
    0, 6, 3, 11,
  ])
}

///|
test "classifies a custom label and marks ambiguous glyphs" {
  let image = @ocr.Image::from_pbm("P1 3 5 111 101 101 101 111")
  let first = @ocr.Template::new("口", ["111", "101", "101", "101", "111"])
  assert_eq(@ocr.recognize(image, [first])[0].text, "口")
  let second = @ocr.Template::new("O", ["111", "101", "101", "101", "111"])
  assert_eq(@ocr.recognize(image, [first, second])[0].text, "�")
}

///|
test "rejects malformed, truncated, and oversized bitmaps" {
  for
    input in ["P4 1 1", "P1 2 2 0", "P1 1 1 00", "P1 99999999 2", "P1 2 2 1020"] {
    let rejected = try {
      ignore(@ocr.Image::from_pbm(input))
      false
    } catch {
      @ocr.InvalidImage(_) => true
      _ => false
    }
    assert_true(rejected)
  }
}
