///|
/// A whitespace-delimited span and its estimated rectangle in image pixels.
#derive(ToJson)
pub struct LocatedWord {
  text : String
  bounds : @ocr.Box
  confidence : Float
}

///|
pub extend LocatedWord with ToJson::{to_json}

///|
pub fn LocatedWord::new(
  text : String,
  bounds : @ocr.Box,
  confidence : Float,
) -> LocatedWord {
  { text, bounds, confidence, }
}

///|
pub fn LocatedWord::with_bounds(
  self : LocatedWord,
  bounds : @ocr.Box,
) -> LocatedWord {
  { ..self, bounds, }
}

///|
priv struct TokenSpan {
  mut start : Int32
  mut end : Int32
  mut confidence : Float
}

///|
/// Align the selected CTC symbols to the most likely compatible frame path.
/// Repeated copies of the same symbol require an intervening blank state.
fn align_tokens(
  probabilities : ArrayView[Float],
  classes : Int32,
  symbols : Array[Int32],
) -> Array[TokenSpan] {
  let steps = probabilities.length() / classes
  let states = symbols.length() * 2 + 1
  guard !symbols.is_empty() &&
    symbols.length() <= steps &&
    steps <= 2_147_483_647 / states else {
    return []
  }
  let labels = Array::makei(states, i => {
    if i % 2 == 1 {
      symbols[i / 2]
    } else {
      0
    }
  })
  let trace = FixedArray::make(steps * states, b'\x00')
  let mut previous = Array::make(states, 0.0)
  let mut current = Array::make(states, 0.0)
  previous[0] = 1.0
  for step in 0..<steps {
    let mut scale = 0.0
    for state in 0..<states {
      let mut best = previous[state]
      let mut back = b'\x00'
      if state > 0 && previous[state - 1] > best {
        best = previous[state - 1]
        back = b'\x01'
      }
      if state >= 2 &&
        labels[state] != 0 &&
        labels[state] != labels[state - 2] &&
        previous[state - 2] > best {
        best = previous[state - 2]
        back = b'\x02'
      }
      let score = best *
        probabilities[step * classes + labels[state]].to_double()
      current[state] = score
      scale = scale.max(score)
      trace[step * states + state] = back
    }
    guard scale > 0.0 else { return [] }
    for state in 0..<states {
      current[state] /= scale
    }
    let swap = previous
    previous = current
    current = swap
  }
  let mut state = if previous[states - 1] >= previous[states - 2] {
    states - 1
  } else {
    states - 2
  }
  guard previous[state] > 0.0 else { return [] }
  let spans = Array::makei(symbols.length(), _ => {
    start: steps,
    end: 0,
    confidence: 0.0F,
  })
  for index in 0..<steps {
    let step = steps - 1 - index
    if state % 2 == 1 {
      let span = spans[state / 2]
      span.start = step
      span.end = span.end.max(step + 1)
      span.confidence = span.confidence.max(
        probabilities[step * classes + labels[state]],
      )
    }
    state -= trace[step * states + state].to_int()
  }
  spans
}

///|
fn TextCrop::span_bounds(
  self : TextCrop,
  start : Double,
  end : Double,
  steps : Int32,
  width_limit : Int32,
) -> @ocr.Box {
  let outline = self.text_bounds
  let width = recognizer_width(self, width_limit)
  let model_width = recognizer_padded_width(width)
  let pixels_per_frame = (self.bounds.right - self.bounds.left).to_double() *
    model_width.to_double() /
    (width.to_double() * steps.to_double())
  let origin = self.bounds.left.to_double()
  // Shift the span half a frame left while retaining the surrounding margin.
  let left = (origin + (start - 1.0) * pixels_per_frame + 0.5)
    .floor()
    .to_int()
    .max(outline.left)
    .min(outline.right - 1)
  let right = (origin + end * pixels_per_frame + 0.5)
    .floor()
    .to_int()
    .max(left + 1)
    .min(outline.right)
  let center = (self.bounds.left + self.bounds.right - 1).to_double() * 0.5
  let offset_left = (left.to_double() - center) * self.slope.to_double()
  let offset_right = ((right - 1).to_double() - center) * self.slope.to_double()
  let top = (self.top.to_double() + offset_left.min(offset_right))
    .floor()
    .to_int()
    .max(outline.top)
    .min(outline.bottom - 1)
  let bottom = (self.bottom.to_double() + offset_left.max(offset_right))
    .ceil()
    .to_int()
    .max(top + 1)
    .min(outline.bottom)
  @ocr.Box::new(left, top, right, bottom)
}

///|
/// Decode the same transcript and line confidence as decode, then locate each
/// whitespace-delimited word by aligning its selected labels to the CTC frames.
pub fn CtcDecoder::decode_words(
  self : CtcDecoder,
  probabilities : ArrayView[Float],
  classes : Int32,
  crop : TextCrop,
  image? : @image.ImageData,
  width_limit~ : Int32 = default_recognizer_limit,
  rotation~ : PageRotation = Unrotated,
) -> (String, Float, Array[LocatedWord])? {
  let symbols = []
  guard decode_ctc(
      probabilities,
      classes,
      self.labels,
      self.candidates,
      self.beam_search,
      symbols~,
    )
    is Some((text, confidence)) else {
    return None
  }
  let spans = align_tokens(probabilities, classes, symbols)
  let steps = probabilities.length() / classes
  let words : Array[LocatedWord] = []
  let mut word = StringBuilder()
  let mut start = 0.0
  let mut end = 0.0
  let mut score = 0.0F
  let mut count = 0
  fn flush() -> Unit {
    if count != 0 {
      words.push({
        text: word.to_string(),
        bounds: crop.span_bounds(start, end, steps, width_limit),
        confidence: score / @float.Float::from_int(count),
      })
      word = StringBuilder()
      score = 0.0F
      count = 0
    }
  }
  for index, span in spans {
    let label = ctc_label(self.labels, symbols[index]).to_array()
    let stride = (span.end - span.start).to_double() /
      label.length().to_double()
    for offset, character in label {
      if character.is_whitespace() {
        flush()
      } else {
        if count == 0 {
          start = span.start.to_double() + offset.to_double() * stride
        }
        word.write_char(character)
        end = span.start.to_double() + (offset + 1).to_double() * stride
        score += span.confidence
        count += 1
      }
    }
  }
  flush()
  if words.length() == 1 {
    words[0] = { ..words[0], bounds: crop.text_bounds, }
  }
  if image is Some(image) {
    for index, word in words {
      words[index] = {
        ..word,
        bounds: word_ink_bounds(
          image,
          word.bounds,
          word.text.to_array().length(),
          rotation~,
        ),
      }
    }
  }
  Some((text, confidence, words))
}

///|
/// Wide detections can span adjacent fields in a form row.
pub fn TextCrop::can_split_form_fields(self : TextCrop) -> Bool {
  let { left, top, right, bottom } = self.text_bounds
  bottom > top && right - left >= 4 * (bottom - top)
}

///|
/// Split a form line at gaps at least as wide as a full line height.
/// Return no fragments when the word alignment cannot reproduce the line.
pub fn TextCrop::split_form_fields(
  self : TextCrop,
  text : String,
  words : Array[LocatedWord],
) -> Array[(String, @ocr.Box, Array[LocatedWord])] {
  guard self.can_split_form_fields() else { return [] }
  let line = self.text_bounds
  let gap = (line.bottom - line.top).max(12)
  let cuts = []
  for i in 1..<words.length() {
    if words[i].bounds.left - words[i - 1].bounds.right >= gap {
      cuts.push(i)
    }
  }
  if cuts.is_empty() || words.map(word => word.text).join(" ") != text.trim().to_owned() {
    return []
  }
  cuts.push(words.length())
  let mut start = 0
  cuts.map(end => {
    let group = words[start:end].to_owned()
    start = end
    let first = group[0].bounds
    let mut left = first.left
    let mut top = first.top
    let mut right = first.right
    let mut bottom = first.bottom
    for word in group {
      left = left.min(word.bounds.left)
      top = top.min(word.bounds.top)
      right = right.max(word.bounds.right)
      bottom = bottom.max(word.bounds.bottom)
    }
    (group.map(word => word.text).join(" "), @ocr.Box::new(left, top, right, bottom), group)
  })
}
