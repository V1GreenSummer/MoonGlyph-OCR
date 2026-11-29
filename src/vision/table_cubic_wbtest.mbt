///|
test "cubic table input matches OpenCV at replicated edges" {
  let image : @image.ImageData = {
    width: 2,
    height: 1,
    data: b"\xff\x00\x00\xff\x00\x00\xff\xff",
  }
  let values = Array::make(36, 0.0F)
  sample_cubic_rgb(image, 4, 3, values.mut_view())
  let red = [255.0F, 197.0F, 58.0F, 0.0F]
  for y in 0..<3 {
    for x in 0..<4 {
      let index = y * 4 + x
      let expected_red = (red[x] / 255.0F - 0.485F) / 0.229F
      let expected_blue = (red[3 - x] / 255.0F - 0.406F) / 0.225F
      assert_true((values[index] - expected_red).abs() < 0.001F)
      assert_true((values[24 + index] - expected_blue).abs() < 0.001F)
    }
  }
}
