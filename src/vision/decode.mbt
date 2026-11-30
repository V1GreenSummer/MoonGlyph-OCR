///|
pub suberror DecodeLimitError {
  InvalidRasterSize(Int64, Int64)
  EncodedImageTooLarge
  InvalidTiffDimensions
}

///|
pub impl Show for DecodeLimitError with fn output(self, logger) {
  match self {
    InvalidRasterSize(width, height) =>
      logger.write_string("image dimensions exceed OCR limits: \{width} × \{height}")
    EncodedImageTooLarge => logger.write_string("encoded image exceeds 64 MiB")
    InvalidTiffDimensions => logger.write_string("cannot read TIFF image dimensions")
  }
}

///|
pub let max_encoded_image_bytes : Int32 = 64 * 1024 * 1024

///|
pub fn check_encoded_image_size(length : Int32) -> Unit raise DecodeLimitError {
  if length > max_encoded_image_bytes {
    raise EncodedImageTooLarge
  }
}

///|
/// Check the same input limits before retrying a complete JPEG with a host decoder.
pub fn allow_jpeg_retry(encoded : Bytes) -> Bool raise DecodeLimitError {
  let end = encoded.length()
  check_encoded_image_size(end)
  guard end >= 4 &&
    encoded[:2] == b"\xff\xd8"[:] &&
    encoded[end - 2:end] == b"\xff\xd9"[:] &&
    jpeg_size(encoded) is Some((width, height)) else {
    return false
  }
  check_raster_size(width, height)
  true
}

///|
/// Decode an upright image within the OCR page limits.
pub fn decode_page(encoded : Bytes) -> @image.ImageData raise {
  check_encoded_image_size(encoded.length())
  let header_size = match @image.detect_image_format(encoded) {
    Some(Png) => png_size(encoded, 0)
    Some(Jpeg) => jpeg_size(encoded)
    Some(Gif) => gif_size(encoded)
    Some(Bmp) => bmp_size(encoded)
    Some(Tiff) => {
      guard tiff_size(encoded) is Some(size) else { raise InvalidTiffDimensions }
      Some(size)
    }
    Some(WebP) => webp_size(encoded)
    Some(Ico) => ico_size(encoded)
    None => None
  }
  if header_size is Some((width, height)) {
    check_raster_size(width, height)
  }
  let image = @image.decode_image_upright(encoded) catch {
    @image.CorruptData("unexpected end of JPEG data") as error =>
      match recover_progressive_jpeg(encoded) {
        Some(image) => image
        None => raise error
      }
    error => raise error
  }
  check_raster_size(image.width.to_int64(), image.height.to_int64())
  image
}

///|
fn check_raster_size(
  width : Int64,
  height : Int64,
) -> Unit raise DecodeLimitError {
  if width <= 0L ||
    height <= 0L ||
    width.max(height) > 32_768L ||
    width > 16_000_000L / height {
    raise InvalidRasterSize(width, height)
  }
}

///|
fn png_size(bytes : Bytes, offset : Int32) -> (Int64, Int64)? {
  guard bytes.length() - offset >= 24 &&
    bytes[offset + 12:offset + 16] == b"IHDR"[:] else { return None }
  Some((read_be(bytes, offset + 16, 4), read_be(bytes, offset + 20, 4)))
}

///|
fn jpeg_size(bytes : Bytes) -> (Int64, Int64)? {
  jpeg_frame(bytes).map(frame => (frame.1, frame.2))
}

///|
/// Check the frame marker before choosing the browser's progressive JPEG path.
pub fn is_progressive_jpeg(bytes : Bytes) -> Bool {
  bytes.length() >= 4 && bytes[:2] == b"\xff\xd8"[:] &&
  jpeg_frame(bytes) is Some((0xc2, _, _))
}

///|
fn jpeg_frame(bytes : Bytes) -> (Int32, Int64, Int64)? {
  let mut offset = 2
  while offset < bytes.length() && bytes[offset] == 0xff {
    while offset < bytes.length() && bytes[offset] == 0xff {
      offset += 1
    }
    if bytes.length() - offset < 3 {
      break
    }
    let marker = bytes[offset].to_int()
    offset += 1
    if marker == 0x00 || marker == 0xda || marker == 0xd9 {
      break
    }
    if marker == 0x01 || (marker >= 0xd0 && marker <= 0xd8) {
      continue
    }
    let length = read_be(bytes, offset, 2).to_int()
    if length < 2 || length > bytes.length() - offset {
      break
    }
    if marker >= 0xc0 &&
      marker <= 0xcf &&
      marker != 0xc4 &&
      marker != 0xc8 &&
      marker != 0xcc &&
      length >= 7 {
      return Some(
        (marker, read_be(bytes, offset + 5, 2), read_be(bytes, offset + 3, 2)),
      )
    }
    offset += length
  }
  None
}

///|
fn read_be(bytes : Bytes, offset : Int32, size : Int32) -> Int64 {
  let mut value = 0L
  for index in offset..<(offset + size) {
    value = value * 256L + bytes[index].to_int().to_int64()
  }
  value
}

///|
fn read_le(bytes : Bytes, offset : Int32, size : Int32) -> Int64 {
  let mut value = 0L
  for index in 0..<size {
    value += bytes[offset + index].to_int().to_int64() << (8 * index)
  }
  value
}

///|
fn signed_le32(bytes : Bytes, offset : Int32) -> Int64 {
  read_le(bytes, offset, 4).to_int().to_int64()
}

///|
fn gif_size(bytes : Bytes) -> (Int64, Int64)? raise DecodeLimitError {
  guard bytes.length() >= 13 else { return None }
  let width = read_le(bytes, 6, 2)
  let height = read_le(bytes, 8, 2)
  check_raster_size(width, height)
  let flags = bytes[10].to_int()
  let mut offset = 13 + (if (flags & 0x80) != 0 { 3 << ((flags & 7) + 1) } else { 0 })
  while offset < bytes.length() {
    match bytes[offset] {
      b'\x2c' => {
        // The library decodes only the first frame, which can have its own size.
        if bytes.length() - offset >= 10 {
          check_raster_size(read_le(bytes, offset + 5, 2), read_le(bytes, offset + 7, 2))
        }
        break
      }
      b'\x21' => {
        offset += 2
        while offset < bytes.length() {
          let size = bytes[offset].to_int()
          offset += 1 + size
          if size == 0 {
            break
          }
        }
      }
      _ => break
    }
  }
  Some((width, height))
}

///|
fn bmp_size(bytes : Bytes) -> (Int64, Int64)? {
  guard bytes.length() >= 26 else { return None }
  if read_le(bytes, 14, 4) == 12L {
    Some((read_le(bytes, 18, 2), read_le(bytes, 20, 2)))
  } else {
    Some((signed_le32(bytes, 18), signed_le32(bytes, 22).abs()))
  }
}

///|
fn tiff_size(bytes : Bytes) -> (Int64, Int64)? {
  guard bytes.length() >= 8 else { return None }
  let read = if bytes[0] == b'I' { read_le } else { read_be }
  let start = read(bytes, 4, 4)
  guard start <= (bytes.length() - 2).to_int64() else { return None }
  let offset = start.to_int()
  let entries = read(bytes, offset, 2).to_int()
  guard entries <= (bytes.length() - offset - 2) / 12 else { return None }
  let mut width = 0L
  let mut height = 0L
  for index in 0..<entries {
    let entry = offset + 2 + index * 12
    let tag = read(bytes, entry, 2)
    if tag != 256L && tag != 257L {
      continue
    }
    let size = match read(bytes, entry + 2, 2) {
      1L | 6L | 7L => 1
      3L | 8L => 2
      4L | 9L => 4
      _ => return None
    }
    let count = read(bytes, entry + 4, 4)
    guard count > 0L else { return None }
    let value_offset = if count * size.to_int64() <= 4L {
      (entry + 8).to_int64()
    } else {
      read(bytes, entry + 8, 4)
    }
    guard value_offset <= (bytes.length() - size).to_int64() else { return None }
    let value = read(bytes, value_offset.to_int(), size)
    if tag == 256L {
      width = value
    } else {
      height = value
    }
  }
  Some((width, height))
}

///|
fn webp_size(bytes : Bytes) -> (Int64, Int64)? {
  guard bytes.length() >= 12 else { return None }
  let end = 8L + read_le(bytes, 4, 4)
  guard end <= bytes.length().to_int64() else { return None }
  let mut offset = 12
  while offset <= end.to_int() - 8 {
    let size = read_le(bytes, offset + 4, 4)
    let start = offset + 8
    guard size <= end - start.to_int64() else { return None }
    match bytes[offset:offset + 4] {
      tag if tag == b"VP8X"[:] && offset == 12 && size >= 10L =>
        return Some((read_le(bytes, start + 4, 3) + 1L, read_le(bytes, start + 7, 3) + 1L))
      tag if tag == b"VP8L"[:] && size >= 5L =>
        return Some(((read_le(bytes, start + 1, 2) & 0x3fffL) + 1L,
          ((read_le(bytes, start + 1, 4) >> 14) & 0x3fffL) + 1L))
      tag if tag == b"VP8 "[:] && size >= 10L =>
        return Some((read_le(bytes, start + 6, 2) & 0x3fffL,
          read_le(bytes, start + 8, 2) & 0x3fffL))
      _ => ()
    }
    offset = start + size.to_int() + (size.to_int() & 1)
  }
  None
}

///|
fn ico_size(bytes : Bytes) -> (Int64, Int64)? {
  guard bytes.length() >= 6 else { return None }
  let count = read_le(bytes, 4, 2).to_int()
  guard count > 0 && count <= (bytes.length() - 6) / 16 else { return None }
  // Match the decoder's selection of the largest icon at the highest bit depth.
  let mut best_offset = 0L
  let mut best_size = 0L
  let mut best_area = 0
  let mut best_bpp = 0L
  for index in 0..<count {
    let entry = 6 + index * 16
    let size = read_le(bytes, entry + 8, 4)
    let offset = read_le(bytes, entry + 12, 4)
    guard size > 0L && size + offset <= bytes.length().to_int64() else { return None }
    let width = bytes[entry].to_int()
    let height = bytes[entry + 1].to_int()
    let area = (if width == 0 { 256 } else { width }) *
      (if height == 0 { 256 } else { height })
    let bpp = read_le(bytes, entry + 6, 2)
    if area > best_area || (area == best_area && bpp > best_bpp) {
      best_area = area
      best_bpp = bpp
      best_size = size
      best_offset = offset
    }
  }
  let start = best_offset.to_int()
  if best_size >= 24L && bytes[start:start + 8] == b"\x89PNG\r\n\x1a\n"[:] {
    png_size(bytes, start)
  } else if best_size >= 40L {
    Some((signed_le32(bytes, start + 4), signed_le32(bytes, start + 8).abs() / 2L))
  } else {
    None
  }
}
