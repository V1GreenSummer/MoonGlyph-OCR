///|
/// Choose one different detection pass after an empty result.
/// A zero strip height requests whole-page detection.
pub fn empty_detection_retry(
  detector_limit : Int32,
  strip_height : Int32,
  page_height : Int32,
  tile_size : Int32,
) -> (Int32, Int32)? {
  if tile_size > 0 {
    None
  } else if strip_height > 0 && strip_height < page_height {
    Some((detector_limit, 0))
  } else if detector_limit < 1792 {
    Some((1792, 320))
  } else {
    None
  }
}

///|
/// Double a small image when the detector can use the whole enlarged raster.
pub fn enlarge_empty_page(
  page : @image.ImageData,
  detector_limit : Int32,
) -> @image.ImageData? {
  guard page.width.max(page.height) <= detector_limit / 2 else { return None }
  Some(@image.resize(page, page.width * 2, page.height * 2, Bicubic)) catch {
    _ => None
  }
}

///|
/// Map the enlarged half-open bounds back to the source pixels.
pub fn halve_bounds(box : @ocr.Box) -> @ocr.Box {
  @ocr.Box::new(box.left / 2, box.top / 2, (box.right + 1) / 2, (box.bottom + 1) / 2)
}

///|
/// Treat short marks and low-confidence transcriptions conservatively on retry.
pub fn keep_recovered_region(text : String, confidence : Float) -> Bool {
  if !(confidence >= 0.7F) {
    return false
  }
  let mut count = 0
  for character in text {
    if recovery_character(character) {
      count += 1
      if count == 2 {
        return true
      }
    }
  }
  false
}

///|
fn recovery_character(character : Char) -> Bool {
  (!character.is_ascii() && !character.is_whitespace()) ||
  character.is_ascii_alphabetic() || character.is_ascii_digit()
}

///|
/// Count high-confidence text for comparing two sideways page corrections.
pub fn recovery_evidence(text : String, confidence : Float) -> Double {
  if !(confidence >= 0.7F) {
    return 0.0
  }
  let count = text.iter().fold(init=0, (count, character) => {
    if recovery_character(character) { count + 1 } else { count }
  })
  let confidence = confidence.to_double()
  count.to_double() * confidence * confidence
}

///|
/// Choose a quarter turn only when its text is substantial and clearly stronger.
pub fn sideways_recovery_rotation(
  clockwise : Double,
  counterclockwise : Double,
  original~ : Double = 0.0,
) -> PageRotation {
  let minimum = 16.0.max(4.0 * original)
  if clockwise >= minimum && clockwise >= 1.5 * counterclockwise {
    Clockwise
  } else if counterclockwise >= minimum && counterclockwise >= 1.5 * clockwise {
    Counterclockwise
  } else {
    Unrotated
  }
}


///|
/// Try alternate orientations only if the original has little confident text.
pub fn needs_sideways_retry(evidence : Double) -> Bool {
  evidence < 8.0
}

///|
/// A smaller whole-page detector pass suffices to sample long text lines.
pub let sideways_probe_detector_limit : Int32 = 640

///|
pub let sideways_probe_recognizer_limit : Int32 = 384

///|
pub fn use_sideways_probe(width : Int32, height : Int32, detector_limit : Int32) -> Bool {
  width.max(height) >= 1200 && detector_limit >= 1024
}

///|
/// Use the widest detected rows. Reading a small fixed number bounds probe cost.
pub fn sideways_probe_crops(crops : Array[TextCrop]) -> Array[TextCrop] {
  crops.sort_by((a, b) => {
    let first = a.bounds.right - a.bounds.left
    let second = b.bounds.right - b.bounds.left
    let order = second.compare(first)
    if order != 0 { order } else { a.bounds.top.compare(b.bounds.top) }
  })
  Array::makei(crops.length().min(6), index => crops[index])
}

///|
pub fn sideways_probe_rotation(
  clockwise : Double,
  clockwise_lines : Int32,
  counterclockwise : Double,
  counterclockwise_lines : Int32,
) -> PageRotation {
  if clockwise >= 32.0 && clockwise_lines >= 3 && clockwise >= 4.0 * counterclockwise {
    Clockwise
  } else if counterclockwise >= 32.0 && counterclockwise_lines >= 3 &&
    counterclockwise >= 4.0 * clockwise {
    Counterclockwise
  } else {
    Unrotated
  }
}

///|
pub fn confirms_sideways_probe(full : Double, probe : Double, original : Double) -> Bool {
  full >= probe.max(16.0).max(4.0 * original)
}

///|
/// Both opposite views contain the same rows. Map the probe crops after a half turn.
pub fn opposite_sideways_probe_crops(
  page : @image.ImageData,
  crops : Array[TextCrop],
  frame~ : PageRotation = Unrotated,
) -> Array[TextCrop] {
  let (width, height) = frame.oriented_size(page)
  let edge = @float.Float::from_int(height)
  crops.map(crop => {
    ..crop,
    bounds: half_turn_bounds(width, height, crop.bounds),
    text_bounds: half_turn_bounds(width, height, crop.text_bounds),
    top: edge - crop.bottom,
    bottom: edge - crop.top,
  })
}
