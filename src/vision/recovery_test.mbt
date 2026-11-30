///|
test "empty retry changes detection and respects a tiled request" {
  assert_eq(@vision.empty_detection_retry(768, 0, 1200, 0), Some((1792, 320)))
  assert_eq(@vision.empty_detection_retry(1792, 320, 1200, 0), Some((1792, 0)))
  assert_eq(@vision.empty_detection_retry(1792, 320, 240, 0), None)
  assert_eq(@vision.empty_detection_retry(768, 0, 1200, 640), None)
}

///|
test "empty retry retains confident transcriptions with multiple characters" {
  assert_true(@vision.keep_recovered_region("A1", 0.7F))
  assert_true(@vision.keep_recovered_region("文件", 0.8F))
  assert_false(@vision.keep_recovered_region("Title", 0.69F))
  assert_false(@vision.keep_recovered_region("  A /", 0.9F))
  assert_false(@vision.keep_recovered_region("  ...", 0.95F))
}

///|
test "sideways recovery requires substantial high-confidence text and a clear winner" {
  assert_eq(@vision.recovery_evidence("22 lorem / ?", 1.0F), 7.0)
  assert_eq(@vision.recovery_evidence("Long but uncertain text", 0.69F), 0.0)
  assert_eq(@vision.recovery_evidence("文字辨識", 1.0F), 4.0)
  assert_true(@vision.sideways_recovery_rotation(30.0, 15.0) is Clockwise)
  assert_true(@vision.sideways_recovery_rotation(0.0, 16.0) is Counterclockwise)
  assert_true(@vision.sideways_recovery_rotation(15.9, 0.0) is Unrotated)
  assert_true(@vision.sideways_recovery_rotation(32.0, 26.0) is Unrotated)
}

///|
test "sideways recovery asks for stronger evidence before replacing a nonempty result" {
  assert_true(@vision.needs_sideways_retry(7.9))
  assert_false(@vision.needs_sideways_retry(8.0))
  assert_true(@vision.sideways_recovery_rotation(20.0, 8.0, original=6.0) is Unrotated)
  assert_true(@vision.sideways_recovery_rotation(27.0, 8.0, original=6.0) is Clockwise)
}

///|
test "sideways probe waits for several strong lines and confirms full OCR" {
  assert_true(@vision.use_sideways_probe(1200, 900, 1792))
  assert_false(@vision.use_sideways_probe(1199, 900, 1792))
  assert_false(@vision.use_sideways_probe(1800, 900, 768))
  assert_true(@vision.sideways_probe_rotation(40.0, 3, 9.0, 2) is Clockwise)
  assert_true(@vision.sideways_probe_rotation(7.0, 1, 40.0, 3) is Counterclockwise)
  assert_true(@vision.sideways_probe_rotation(40.0, 2, 1.0, 0) is Unrotated)
  assert_true(@vision.sideways_probe_rotation(40.0, 3, 11.0, 3) is Unrotated)
  assert_true(@vision.confirms_sideways_probe(40.0, 34.0, 7.0))
  assert_false(@vision.confirms_sideways_probe(30.0, 34.0, 7.0))
  assert_false(@vision.confirms_sideways_probe(27.0, 26.0, 7.0))
}

///|
test "empty small-page enlargement has an exact two-to-one mapping" {
  let image : @image.ImageData = {
    width: 3,
    height: 2,
    data: Bytes::make(24, b'\xff'),
  }
  assert_true(@vision.enlarge_empty_page(image, 5) is None)
  guard @vision.enlarge_empty_page(image, 6) is Some(enlarged) else { fail("expected doubled raster") }
  assert_eq((enlarged.width, enlarged.height), (6, 4))
  let bounds = @vision.halve_bounds(@ocr.Box::new(1, 1, 3, 3))
  assert_eq((bounds.left, bounds.top, bounds.right, bounds.bottom), (0, 0, 2, 2))
}

///|
test "streamed bicubic rows match the general resizer including alpha and edges" {
  for (width, height) in [(1, 1), (1, 9), (9, 1), (2, 3), (17, 11), (63, 79)] {
    let image : @image.ImageData = {
      width,
      height,
      data: Bytes::makei(width * height * 4, i => ((i * 73) ^ (i / 11) ^ (i / 4)).to_byte()),
    }
    let reference = @image.resize(image, width * 2, height * 2, Bicubic)
    guard @vision.enlarge_empty_page(image, 2048) is Some(result) else { fail("expected doubled raster") }
    assert_eq(result.data, reference.data)
  }
}

///|
test "empty page checks include transparency and the last visible pixel" {
  fn page(data : Bytes) -> @image.ImageData {
    { width: data.length() / 4, height: 1, data }
  }
  assert_true(@vision.is_uniform_page(page(b"\x01\x02\x03\xff\x01\x02\x03\xff")))
  assert_true(@vision.is_uniform_page(page(b"\x01\x02\x03\x00\xff\xfe\xfd\x00")))
  assert_false(@vision.is_uniform_page(page(b"\x01\x02\x03\x00\xff\xfe\xfd\x01")))
  assert_false(@vision.is_uniform_page(page(b"\x01\x02\x03\xff\x01\x02\x00\xff")))
}
