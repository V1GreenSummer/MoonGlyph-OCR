///|
/// Encode a copy of an RGBA raster with the given text bounds outlined.
pub fn annotated_png(
  image : @image.ImageData,
  boxes : Array[@ocr.Box],
) -> Bytes raise @image.EncodeError {
  if image.width <= 0 || image.height <= 0 {
    raise @image.InvalidDimensions("expected a positive image size")
  }
  if image.data.length() % 4 != 0 ||
    image.width.to_int64() * image.height.to_int64() !=
    (image.data.length() / 4).to_int64() {
    raise @image.InvalidData("expected four RGBA bytes per pixel")
  }
  if boxes.is_empty() {
    return @image.encode_png(image)
  }
  let pixels = FixedArray::make(image.data.length(), b'\x00')
  pixels.blit_from_bytes(0, image.data, 0, image.data.length())
  for bounds in boxes {
    let left = bounds.left.max(0)
    let top = bounds.top.max(0)
    let right = bounds.right.min(image.width)
    let bottom = bounds.bottom.min(image.height)
    if left >= right || top >= bottom {
      continue
    }
    for y in top..<bottom {
      if y < top + 2 || y >= bottom - 2 {
        for x in left..<right {
          mark_pixel(pixels, (y * image.width + x) * 4)
        }
      } else {
        for x in left..<(left + 2).min(right) {
          mark_pixel(pixels, (y * image.width + x) * 4)
        }
        for x in (right - 2).max(left + 2)..<right {
          mark_pixel(pixels, (y * image.width + x) * 4)
        }
      }
    }
  }
  @image.encode_png({ ..image, data: Bytes::from_array(pixels[:]), })
}

///|
fn mark_pixel(pixels : FixedArray[Byte], offset : Int32) -> Unit {
  pixels[offset] = b'\xff'
  pixels[offset + 1] = b'\x35'
  pixels[offset + 2] = b'\x13'
  pixels[offset + 3] = b'\xff'
}
