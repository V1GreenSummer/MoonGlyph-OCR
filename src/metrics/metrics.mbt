///|
/// Count single-character insertions, deletions, and replacements using
/// Unicode code points. Whitespace and punctuation count as characters.
pub fn character_edits(reference : String, hypothesis : String) -> Int32 {
  let reference = reference.to_array()
  let hypothesis = hypothesis.to_array()
  let (rows, columns) = if reference.length() >= hypothesis.length() {
    (reference, hypothesis)
  } else {
    (hypothesis, reference)
  }
  let width = columns.length() + 1
  let mut previous = Array::makei(width, i => i)
  let mut current = Array::make(width, 0)
  for i in 0..<rows.length() {
    current[0] = i + 1
    for j in 0..<columns.length() {
      let penalty = if rows[i] == columns[j] { 0 } else { 1 }
      current[j + 1] = (current[j] + 1)
        .min(previous[j + 1] + 1)
        .min(previous[j] + penalty)
    }
    let swap = previous
    previous = current
    current = swap
  }
  previous[width - 1]
}

///|
/// Count word insertions, deletions, or substitutions after ignoring order.
/// Repeated words are counted separately.
pub fn word_bag_edits(
  reference : ArrayView[String],
  hypothesis : ArrayView[String],
) -> Int32 {
  let counts : Map[String, Int32] = Map([])
  for word in reference {
    counts[word] = counts.get(word).unwrap_or(0) + 1
  }
  let mut matches = 0
  for word in hypothesis {
    if counts.get(word) is Some(count) && count > 0 {
      counts[word] = count - 1
      matches += 1
    }
  }
  reference.length().max(hypothesis.length()) - matches
}
