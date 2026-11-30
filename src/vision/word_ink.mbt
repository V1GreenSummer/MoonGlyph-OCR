///|
fn contrast_luma(image : @image.ImageData, offset : Int32) -> Int32 {
  let data = image.data
  let luma = (
      77 * data[offset].to_int() +
      150 * data[offset + 1].to_int() +
      29 * data[offset + 2].to_int() +
      128
    ) /
    256
  let alpha = data[offset + 3].to_int()
  (luma * alpha + 255 * (255 - alpha) + 127) / 255
}

///|
/// Trim vertical padding using horizontal stroke contrast. The same projection
/// works for light and dark text because it uses absolute differences.
fn word_ink_bounds(
  image : @image.ImageData,
  bounds : @ocr.Box,
  characters : Int32,
  rotation~ : PageRotation = Unrotated,
) -> @ocr.Box {
  let { left, top, right, bottom, } = bounds
  let width = right - left
  let height = bottom - top
  let (page_width, page_height) = rotation.oriented_size(image)
  let (origin, x_stride, y_stride) = rotation.rgba_strides(image)
  let difference = (height / 12).max(1)
  // Short glyphs can have low-contrast ascenders and descenders, so require
  // room beyond the expected glyph height before trusting the projection.
  guard width >= 8 &&
    height >= 8 &&
    height.to_int64() * characters.to_int64() >= 2L * width.to_int64() &&
    difference < width &&
    left >= 0 &&
    top >= 0 &&
    right <= page_width &&
    bottom <= page_height else {
    return bounds
  }
  let column_step = (width - difference - 1) / 96 + 1
  let row_step = (height - 1) / 64 + 1
  let rows = (height - 1) / row_step + 1
  let columns = (width - difference - 1) / column_step + 1
  let contrast = Array::makei(rows, row => {
    let start = origin + (top + row * row_step) * y_stride + left * x_stride
    let mut sum = 0
    for column in 0..<columns {
      let first = start + column * column_step * x_stride
      let second = first + difference * x_stride
      sum += (contrast_luma(image, first) - contrast_luma(image, second)).abs()
    }
    sum
  })
  let levels = contrast.copy()
  levels.sort()
  let background = levels[rows / 5]
  guard levels[rows - 1] - background >= columns * 8 else { return bounds }
  let total = contrast.fold(init=0, (sum, row) => sum + row)
  let mut prefix = 0
  let mut first = -1
  let mut last = rows
  for row, score in contrast {
    prefix += score
    if first < 0 && prefix * 100 >= total * 7 {
      first = row
    }
    if prefix * 100 >= total * 93 {
      last = row + 1
      break
    }
  }
  // Keep at least the central half of the CTC box on textured photos.
  let margin = height / 4
  let upper = (first.max(0) * row_step).min(margin)
  let lower = (height - last * row_step).max(0).min(margin)
  guard (upper + lower) * 3 >= height else { return bounds }
  // Retain part of the margin for weak strokes that the projection missed.
  @ocr.Box::new(
    left,
    top + (upper * 3 + 2) / 5,
    right,
    bottom - (lower * 3 + 2) / 5,
  )
}
