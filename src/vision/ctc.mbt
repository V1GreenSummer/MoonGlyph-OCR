///|
/// Decode one [time, class] probability sequence with blank at index zero.
pub fn ctc(
  probabilities : Array[Float],
  labels : Array[String],
) -> (String, Float) {
  ctc_view(probabilities[:], labels.length() + 1, labels, None)
}

///|
fn ctc_view(
  probabilities : ArrayView[Float],
  classes : Int32,
  labels : Array[String],
  candidates : ArrayView[Int32]?,
  symbols? : Array[Int32],
) -> (String, Float) {
  let text = StringBuilder()
  let mut previous = 0
  let mut score = 0.0F
  let mut count = 0
  for step in 0..<(probabilities.length() / classes) {
    let offset = step * classes
    let mut best = 0
    match candidates {
      Some(allowed) =>
        for c in allowed {
          if probabilities[offset + c] > probabilities[offset + best] {
            best = c
          }
        }
      None =>
        for c in 1..<classes {
          if probabilities[offset + c] > probabilities[offset + best] {
            best = c
          }
        }
    }
    if best != 0 && best != previous {
      write_ctc_label(text, labels, best)
      if symbols is Some(output) {
        output.push(best)
      }
      score += probabilities[offset + best]
      count += 1
    }
    previous = best
  }
  (
    text.to_string(),
    if count == 0 {
      0.0F
    } else {
      score / @float.Float::from_int(count)
    },
  )
}

///|
fn write_ctc_label(
  text : StringBuilder,
  labels : Array[String],
  class : Int32,
) -> Unit {
  text.write_string(ctc_label(labels, class))
}

///|
fn ctc_label(labels : Array[String], class : Int32) -> String {
  if class <= labels.length() {
    labels[class - 1]
  } else {
    " "
  }
}
