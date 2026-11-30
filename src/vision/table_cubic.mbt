///|
priv struct CubicSample {
  indices : FixedArray[Int]
  weights : FixedArray[Float]
}

///|
// OpenCV INTER_CUBIC uses a = -0.75 and replicated edge pixels.
fn cubic_weight(distance : Float) -> Float {
  let x = distance.abs()
  if x <= 1.0F {
    ((1.25F * x - 2.25F) * x) * x + 1.0F
  } else {
    ((-0.75F * x + 3.75F) * x - 6.0F) * x + 3.0F
  }
}

///|
fn cubic_axis(source : Int, target : Int) -> FixedArray[CubicSample] {
  let scale = @float.Float::from_int(source) / @float.Float::from_int(target)
  FixedArray::makei(target, index => {
    let center = (@float.Float::from_int(index) + 0.5F) * scale - 0.5F
    let base = center.floor().to_int()
    {
      indices: FixedArray::makei(4, tap => (base + tap - 1).max(0).min(source - 1)),
      weights: FixedArray::makei(4, tap => cubic_weight(
        center - @float.Float::from_int(base + tap - 1),
      )),
    }
  })
}

///|
fn cubic_rgb_row(
  image : @image.ImageData,
  row : Int,
  columns : FixedArray[CubicSample],
  output : FixedArray[Float],
) -> Unit {
  let start = row * image.width * 4
  for x, sample in columns {
    for channel in 0..<3 {
      let mut value = 0.0F
      for tap in 0..<4 {
        let offset = start + sample.indices[tap] * 4
        value += sample.weights[tap] * pixel(image, offset, channel)
      }
      output[x * 3 + channel] = value
    }
  }
}

///|
fn for_each_cubic_rgb_row(
  image : @image.ImageData,
  width : Int32,
  height : Int32,
  consume : (Int32, FixedArray[Byte]) -> Unit,
) -> Unit {
  let columns = cubic_axis(image.width, width)
  let rows = cubic_axis(image.height, height)
  let cache = FixedArray::makei(4, _ => FixedArray::make(width * 3, 0.0F))
  let cached_rows = FixedArray::make(4, -1)
  let output = FixedArray::make(width * 3, b'\x00')
  for y, sample in rows {
    // At most four consecutive source rows are needed per output row.
    let inputs = FixedArray::makei(4, tap => {
      let row = sample.indices[tap]
      let slot = row % 4
      if cached_rows[slot] != row {
        cubic_rgb_row(image, row, columns, cache[slot])
        cached_rows[slot] = row
      }
      cache[slot]
    })
    for i in 0..<output.length() {
      let mut value = 0.0F
      for tap in 0..<4 {
        value += sample.weights[tap] * inputs[tap][i]
      }
      output[i] = (value.max(0.0F).min(1.0F) * 255.0F + 0.5F).to_int().to_byte()
    }
    consume(y, output)
  }
}

///|
fn sample_cubic_rgb(
  image : @image.ImageData,
  width : Int32,
  height : Int32,
  output : MutArrayView[Float],
) -> Unit {
  let plane = width * height
  let mean = [0.485F, 0.456F, 0.406F]
  let std = [0.229F, 0.224F, 0.225F]
  for_each_cubic_rgb_row(image, width, height, (y, row) => {
    for x in 0..<width {
      for channel in 0..<3 {
        let value = byte_intensities[row[3 * x + channel].to_int()]
        output[channel * plane + y * width + x] = (value - mean[channel]) /
          std[channel]
      }
    }
  })
}

///|
/// Enlarge low-resolution dense tables for OCR while preserving source geometry.
/// The returned integer scale maps OCR bounds back onto the original image.
pub fn TableLayout::prepare_text_image(
  self : TableLayout,
  image : @image.ImageData,
) -> (@image.ImageData, Int32) {
  let long_edge = image.width.max(image.height)
  if self.cells.length() < 300 ||
    image.height > self.rows * 14 ||
    long_edge > 960 {
    return (image, 1)
  }
  let scale = (1920 / long_edge).min(3)
  (resize_table_rgba(image, image.width * scale, image.height * scale), scale)
}

///|
fn resize_table_rgba(
  image : @image.ImageData,
  width : Int,
  height : Int,
) -> @image.ImageData {
  let data = FixedArray::make(width * height * 4, b'\xff')
  for_each_cubic_rgb_row(image, width, height, (y, row) => {
    for x in 0..<width {
      let offset = (y * width + x) * 4
      for channel in 0..<3 {
        data[offset + channel] = row[x * 3 + channel]
      }
    }
  })
  { width, height, data: Bytes::from_array(data) }
}

///|
pub fn table_text_source_bounds(bounds : @ocr.Box, scale : Int32) -> @ocr.Box {
  @ocr.Box::new(
    bounds.left / scale,
    bounds.top / scale,
    (bounds.right + scale - 1) / scale,
    (bounds.bottom + scale - 1) / scale,
  )
}
