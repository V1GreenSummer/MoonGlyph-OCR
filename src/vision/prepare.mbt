///|
/// A uniformly colored or fully transparent raster contains no text.
pub fn is_uniform_page(page : @image.ImageData) -> Bool {
  let samples = page.data
  guard samples.length() >= 4 else { return false }
  let alpha = samples[3]
  if alpha == b'\x00' {
    for pixel in 1..<(samples.length() / 4) {
      if samples[pixel * 4 + 3] != b'\x00' { return false }
    }
    return true
  }
  let (red, green, blue) = (samples[0], samples[1], samples[2])
  for pixel in 1..<(samples.length() / 4) {
    let offset = pixel * 4
    if samples[offset] != red || samples[offset + 1] != green ||
      samples[offset + 2] != blue || samples[offset + 3] != alpha {
      return false
    }
  }
  true
}

///|
/// Convert a region into a planar BGR image with half-pixel bilinear sampling.
pub fn planar_bgr(
  image : @image.ImageData,
  left~ : Int32,
  top~ : Int32,
  right~ : Int32,
  bottom~ : Int32,
  width~ : Int32,
  height~ : Int32,
  padded_width~ : Int32,
  detection~ : Bool,
) -> Array[Float] {
  sample_bgr(
    image,
    axis_crop(@ocr.Box::new(left, top, right, bottom)),
    width,
    height,
    padded_width,
    detection,
  )
}

///|
/// Sample a deskewed text crop into a recognizer tensor.
pub fn crop_bgr(
  image : @image.ImageData,
  crop : TextCrop,
  width~ : Int32,
  height~ : Int32,
  padded_width~ : Int32,
) -> Array[Float] {
  sample_bgr(image, crop, width, height, padded_width, false)
}

///|
fn sample_bgr(
  image : @image.ImageData,
  crop : TextCrop,
  width : Int32,
  height : Int32,
  padded_width : Int32,
  detection : Bool,
) -> Array[Float] {
  let data = Array::make(padded_width * height * 3, 0.0F)
  sample_bgr_into(
    image,
    crop,
    width,
    height,
    padded_width,
    detection,
    data.mut_view(),
  )
  data
}

///|
let bgr_channels : FixedArray[Int] = [2, 1, 0]

///|
let rgb_channels : FixedArray[Int] = [0, 1, 2]

///|
fn sample_bgr_into(
  image : @image.ImageData,
  crop : TextCrop,
  width : Int32,
  height : Int32,
  padded_width : Int32,
  detection : Bool,
  data : MutArrayView[Float],
  rgb~ : Bool = false,
  rotation~ : PageRotation = Unrotated,
) -> Unit {
  let { left, top, right, bottom, } = crop.bounds
  let plane = padded_width * height
  guard data.length() == plane * 3 else {
    abort("expected a three-channel input buffer")
  }
  let scale_x = @float.Float::from_int(right - left) /
    @float.Float::from_int(width)
  let scale_y = crop.height() / @float.Float::from_int(height)
  let crop_center = @float.Float::from_int(left + right - 1) * 0.5F
  let tilted = crop.slope != 0.0F
  let min_y = if tilted { 0 } else { top }
  let (_, oriented_height) = rotation.oriented_size(image)
  let max_y = if tilted { oriented_height - 1 } else { bottom - 1 }
  let (origin, x_stride, y_stride) = rotation.rgba_strides(image)
  let std = [0.229F, 0.224F, 0.225F]
  let mean = [0.485F, 0.456F, 0.406F]
  let channels = if rgb { rgb_channels } else { bgr_channels }
  let columns = FixedArray::makei(width, x => {
    let sx = ((@float.Float::from_int(x) + 0.5F) * scale_x - 0.5F)
      .max(0.0F)
      .min(@float.Float::from_int(right - left - 1))
    let x0 = sx.to_int() + left
    let x1 = (x0 + 1).min(right - 1)
    let dx = sx - @float.Float::from_int(x0 - left)
    let shift = (sx + @float.Float::from_int(left) - crop_center) * crop.slope
    (x0 * x_stride, x1 * x_stride, dx, shift)
  })
  let min_y_float = @float.Float::from_int(min_y)
  let max_y_float = @float.Float::from_int(max_y)
  fn rows_at(sy : Float) -> (Int32, Int32, Float) {
    let sy = sy.max(min_y_float).min(max_y_float)
    let y0 = sy.to_int()
    let y1 = (y0 + 1).min(max_y)
    (origin + y0 * y_stride, origin + y1 * y_stride, sy - @float.Float::from_int(y0))
  }
  for y in 0..<height {
    let sample_y = (@float.Float::from_int(y) + 0.5F) * scale_y -
      0.5F +
      crop.top
    let straight_rows = rows_at(sample_y)
    for x in 0..<width {
      let (x0, x1, dx, shift) = columns[x]
      let (y0, y1, dy) = if tilted {
        rows_at(sample_y + shift)
      } else {
        straight_rows
      }
      let p00 = y0 + x0
      let p10 = y0 + x1
      let p01 = y1 + x0
      let p11 = y1 + x1
      let a00 = byte_intensity(image.data[p00 + 3])
      let a10 = byte_intensity(image.data[p10 + 3])
      let a01 = byte_intensity(image.data[p01 + 3])
      let a11 = byte_intensity(image.data[p11 + 3])
      for c in 0..<3 {
        let channel = channels[c]
        let a = composite_white(image.data[p00 + channel], a00) * (1.0F - dx) +
          composite_white(image.data[p10 + channel], a10) * dx
        let b = composite_white(image.data[p01 + channel], a01) * (1.0F - dx) +
          composite_white(image.data[p11 + channel], a11) * dx
        let v = a * (1.0F - dy) + b * dy
        data[c * plane + y * padded_width + x] = if detection {
          (v - mean[c]) / std[c]
        } else {
          v * 2.0F - 1.0F
        }
      }
    }
    for c in 0..<3 {
      for x in width..<padded_width {
        data[c * plane + y * padded_width + x] = 0.0F
      }
    }
  }
}

///|
let byte_intensities : FixedArray[Float] = FixedArray::makei(256, n => {
  @float.Float::from_int(n) / 255.0F
})

///|
fn byte_intensity(value : Byte) -> Float {
  byte_intensities[value.to_int()]
}

///|
fn composite_white(value : Byte, alpha : Float) -> Float {
  byte_intensity(value) * alpha + 1.0F - alpha
}

///|
fn pixel(image : @image.ImageData, offset : Int32, channel : Int32) -> Float {
  composite_white(
    image.data[offset + channel],
    byte_intensity(image.data[offset + 3]),
  )
}
