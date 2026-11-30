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

///|
test "dense table scales only the text image and maps words to source pixels" {
  let image : @image.ImageData = {
    width: 2,
    height: 1,
    data: b"\xff\x00\x00\xff\xff\x00\x00\x00",
  }
  let cell : TableCell = {
    row: 0,
    column: 0,
    rowspan: 1,
    colspan: 1,
    header: false,
    bounds: None,
    text: "",
  }
  let layout : TableLayout = {
    rows: 1,
    columns: 300,
    cells: Array::make(300, cell),
  }
  let (enlarged, scale) = layout.prepare_text_image(image)
  assert_eq((enlarged.width, enlarged.height, scale), (6, 3, 3))
  assert_eq(enlarged.data[:4].to_owned(), b"\xff\x00\x00\xff")
  assert_eq(enlarged.data[20:24].to_owned(), b"\xff\xff\xff\xff")
  let source = table_text_source_bounds(@ocr.Box::new(1, 2, 5, 3), scale)
  assert_eq((source.left, source.top, source.right, source.bottom), (0, 0, 2, 1))
  let (_, ordinary_scale) = { ..layout, cells: [cell] }.prepare_text_image(image)
  assert_eq(ordinary_scale, 1)
}
