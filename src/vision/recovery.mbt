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
