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
