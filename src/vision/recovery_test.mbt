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
