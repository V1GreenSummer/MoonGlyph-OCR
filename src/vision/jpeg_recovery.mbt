///|
/// Find complete scan boundaries in a progressive JPEG with an end marker.
/// Entropy bytes escape 0xff; restart markers stay inside the current scan.
fn progressive_jpeg_scan_ends(encoded : Bytes) -> Array[Int32] {
  let ends : Array[Int32] = []
  let mut offset = 2
  let mut progressive = false
  let mut in_scan = false
  let mut saw_initial_ac = false
  while offset < encoded.length() {
    if in_scan {
      while offset < encoded.length() && encoded[offset] != b'\xff' {
        offset += 1
      }
    }
    guard offset < encoded.length() && encoded[offset] == b'\xff' else {
      return []
    }
    let marker_start = offset
    while offset < encoded.length() && encoded[offset] == b'\xff' {
      offset += 1
    }
    guard offset < encoded.length() else { return [] }
    let marker = encoded[offset].to_int()
    offset += 1
    if in_scan {
      if marker == 0 || (marker >= 0xd0 && marker <= 0xd7) {
        continue
      }
      if saw_initial_ac {
        ends.push(marker_start)
        if ends.length() > 64 {
          return []
        }
      }
      in_scan = false
    }
    if marker == 0xd9 {
      return if offset == encoded.length() { ends } else { [] }
    }
    guard marker >= 0xc0 &&
      marker != 0xd8 &&
      !(marker >= 0xd0 && marker <= 0xd7) &&
      encoded.length() - offset >= 2 else {
      return []
    }
    let length = read_be(encoded, offset, 2).to_int()
    guard length >= 2 && length <= encoded.length() - offset else { return [] }
    if marker == 0xc2 {
      progressive = true
    } else if marker == 0xc0 || marker == 0xc1 {
      return []
    } else if marker == 0xda {
      guard progressive && length >= 8 else { return [] }
      let components = encoded[offset + 2].to_int()
      guard components > 0 && length == 6 + 2 * components else { return [] }
      let spectral = offset + 3 + 2 * components
      if encoded[spectral] != b'\x00' && encoded[spectral + 2].to_int() < 16 {
        saw_initial_ac = true
      }
      in_scan = true
    }
    offset += length
  }
  []
}

///|
/// Later scans refine existing coefficients. Decode the longest intact prefix
/// so a premature entropy marker does not discard the earlier scan data.
fn recover_progressive_jpeg(
  encoded : Bytes,
) -> @image.ImageData? raise DecodeLimitError {
  guard allow_jpeg_retry(encoded) else { return None }
  let ends = progressive_jpeg_scan_ends(encoded)
  let mut low = 0
  // The complete file already failed. Earlier valid prefixes are monotone.
  let mut high = ends.length() - 1
  let mut recovered = None
  while low < high {
    let middle = low + (high - low) / 2
    let end = ends[middle]
    let prefix = Bytes::makei(end + 2, index => {
      if index < end {
        encoded[index]
      } else if index == end {
        b'\xff'
      } else {
        b'\xd9'
      }
    })
    match (Some(@image.decode_image_upright(prefix)) catch { _ => None }) {
      Some(image) => {
        recovered = Some(image)
        low = middle + 1
      }
      None => high = middle
    }
  }
  recovered
}
