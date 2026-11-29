///|
test "rejects an oversized PNG from its dimensions before decoding" {
  let bytes = b"\x89PNG\r\n\x1a\n\x00\x00\x00\x0dIHDR\x00\x00\x13\x88\x00\x00\x13\x88"
  let too_large = try {
    ignore(@vision.decode_page(bytes))
    false
  } catch {
    @vision.InvalidRasterSize(5000L, 5000L) => true
    _ => false
  }
  assert_true(too_large)
}

///|
test "rejects oversized JPEG frame dimensions after a metadata segment" {
  let bytes = b"\xff\xd8\xff\xe0\x00\x04AB\xff\xff\xc2\x00\x07\x08\x0b\xb8\x17\x70"
  let too_large = try {
    ignore(@vision.decode_page(bytes))
    false
  } catch {
    @vision.InvalidRasterSize(6000L, 3000L) => true
    _ => false
  }
  assert_true(too_large)
}

///|
test "host JPEG retry requires an end marker and bounded frame dimensions" {
  let complete = b"\xff\xd8\xff\xc2\x00\x07\x08\x00\x20\x00\x10\xff\xd9"
  let incomplete = b"\xff\xd8\xff\xc2\x00\x07\x08\x00\x20\x00\x10"
  let oversized = b"\xff\xd8\xff\xc2\x00\x07\x08\x0b\xb8\x17\x70\xff\xd9"
  assert_true(@vision.allow_jpeg_retry(complete))
  assert_false(@vision.allow_jpeg_retry(incomplete))
  let rejected = try {
    ignore(@vision.allow_jpeg_retry(oversized))
    false
  } catch {
    @vision.InvalidRasterSize(6000L, 3000L) => true
    _ => false
  }
  assert_true(rejected)
}

///|
test "rejects oversized GIF screen and first frame dimensions before decoding" {
  let screen = b"GIF89a\x68\x10\xa0\x0f\x00\x00\x00"
  let frame = b"GIF89a\x01\x00\x01\x00\x00\x00\x00\x21\xfe\x01a\x00\x2c\x00\x00\x00\x00\x68\x10\xa0\x0f\x00"
  for bytes in [screen, frame] {
    let rejected = try {
      ignore(@vision.decode_page(bytes))
      false
    } catch {
      @vision.InvalidRasterSize(4200L, 4000L) => true
      _ => false
    }
    assert_true(rejected)
  }
}

///|
test "rejects oversized BMP, TIFF and WebP before decoding their raster" {
  let bmp = b"BM\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x28\x00\x00\x00\x68\x10\x00\x00\x60\xf0\xff\xff"
  let tiff = b"MM\x00\x2a\x00\x00\x00\x08\x00\x02\x01\x00\x00\x03\x00\x00\x00\x01\x10\x68\x00\x00\x01\x01\x00\x04\x00\x00\x00\x01\x00\x00\x0f\xa0"
  let webp = b"RIFF\x16\x00\x00\x00WEBPVP8X\x0a\x00\x00\x00\x00\x00\x00\x00\x67\x10\x00\x9f\x0f\x00"
  for bytes in [bmp, tiff, webp] {
    let rejected = try {
      ignore(@vision.decode_page(bytes))
      false
    } catch {
      @vision.InvalidRasterSize(4200L, 4000L) => true
      _ => false
    }
    assert_true(rejected)
  }
}

///|
test "encoded input size limit is inclusive" {
  let limit = @vision.max_encoded_image_bytes
  @vision.check_encoded_image_size(limit)
  let rejected = try {
    @vision.check_encoded_image_size(limit + 1)
    false
  } catch {
    @vision.EncodedImageTooLarge => true
    _ => false
  }
  assert_true(rejected)
}
