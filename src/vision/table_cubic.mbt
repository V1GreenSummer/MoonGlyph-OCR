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
fn sample_cubic_rgb(
  image : @image.ImageData,
  width : Int,
  height : Int,
  output : MutArrayView[Float],
) -> Unit {
  let columns = cubic_axis(image.width, width)
  let rows = cubic_axis(image.height, height)
  let cache = FixedArray::makei(4, _ => FixedArray::make(width * 3, 0.0F))
  let cached_rows = FixedArray::make(4, -1)
  let plane = width * height
  let mean = [0.485F, 0.456F, 0.406F]
  let std = [0.229F, 0.224F, 0.225F]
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
    for x in 0..<width {
      for channel in 0..<3 {
        let mut value = 0.0F
        for tap in 0..<4 {
          value += sample.weights[tap] * inputs[tap][x * 3 + channel]
        }
        let quantized = (value.max(0.0F).min(1.0F) * 255.0F + 0.5F).to_int()
        output[channel * plane + y * width + x] =
          (byte_intensities[quantized] - mean[channel]) / std[channel]
      }
    }
  }
}
