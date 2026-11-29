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
/// Treat short marks and low-confidence transcriptions conservatively on retry.
pub fn keep_recovered_region(text : String, confidence : Float) -> Bool {
  if !(confidence >= 0.7F) {
    return false
  }
  let mut count = 0
  for character in text {
    if (!character.is_ascii() && !character.is_whitespace()) ||
      character.is_ascii_alphabetic() || character.is_ascii_digit() {
      count += 1
      if count == 2 {
        return true
      }
    }
  }
  false
}
