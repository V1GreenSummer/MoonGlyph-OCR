///|
pub struct ModelInput {
  width : Int32
  height : Int32
  values : Array[Float]
}

///|
/// Resize a detector window, rounding both model dimensions to multiples of 32.
pub fn detector_input(
  image : @image.ImageData,
  area : @ocr.Box,
  limit : Int32,
  centered : Bool,
  rotation~ : PageRotation = Unrotated,
) -> ModelInput {
  build_detector_input(image, area, limit, centered, allocate_model_input, rotation~)
}

///|
/// Fill a caller-provided planar buffer. The area uses the rotated page's
/// coordinates. The allocator provides storage for three channels.
pub fn[T] build_detector_input(
  image : @image.ImageData,
  area : @ocr.Box,
  limit : Int32,
  centered : Bool,
  allocate : (Int32, Int32) -> (T, MutArrayView[Float]),
  rotation~ : PageRotation = Unrotated,
) -> T {
  let source_width = area.right - area.left
  let source_height = area.bottom - area.top
  let scale = (@float.Float::from_int(limit) /
  @float.Float::from_int(source_width.max(source_height))).min(1.0F)
  let width = ((@float.Float::from_int(source_width) * scale + 16.0F).to_int() /
    32).max(1) *
    32
  let height = ((@float.Float::from_int(source_height) * scale + 16.0F).to_int() /
    32).max(1) *
    32
  let (input, buffer) = allocate(width, height)
  sample_bgr_into(
    image,
    axis_crop(area),
    width,
    height,
    width,
    !centered,
    buffer,
    rotation~,
  )
  input
}

///|
pub let default_recognizer_limit : Int32 = 768

///|
/// Prepare the 48-pixel-high PP-OCR recognizer input.
pub fn recognizer_input(
  image : @image.ImageData,
  crop : TextCrop,
  width_limit~ : Int32 = default_recognizer_limit,
  rotation~ : PageRotation = Unrotated,
) -> ModelInput {
  build_recognizer_input(image, crop, allocate_model_input, width_limit~, rotation~)
}

///|
/// Fill a caller-provided planar buffer from a crop in rotated page coordinates.
pub fn[T] build_recognizer_input(
  image : @image.ImageData,
  crop : TextCrop,
  allocate : (Int32, Int32) -> (T, MutArrayView[Float]),
  width_limit~ : Int32 = default_recognizer_limit,
  rotation~ : PageRotation = Unrotated,
) -> T {
  let height = 48
  let width = recognizer_width(crop, width_limit)
  let padded_width = recognizer_padded_width(width)
  let (input, buffer) = allocate(padded_width, height)
  sample_bgr_into(image, crop, width, height, padded_width, false, buffer, rotation~)
  input
}

///|
fn recognizer_width(crop : TextCrop, width_limit : Int32) -> Int32 {
  (@float.Float::from_int(48 * (crop.bounds.right - crop.bounds.left)) /
  crop.height())
  .ceil()
  .to_int()
  .max(1)
  .min(width_limit.max(32).min(2048))
}

///|
fn recognizer_padded_width(width : Int32) -> Int32 {
  ((width + 7) / 8 * 8).max(32)
}

///|
fn allocate_model_input(
  width : Int32,
  height : Int32,
) -> (ModelInput, MutArrayView[Float]) {
  let values = Array::make(width * height * 3, 0.0F)
  ({ width, height, values, }, values.mut_view())
}

///|
/// Parse a PP-OCR alphabet, preserving a literal space character.
pub fn parse_alphabet(alphabet : String) -> Array[String] {
  let labels : Array[String] = []
  for raw_line in alphabet.split("\n") {
    let line = raw_line.trim_end(chars="\r").to_owned()
    if line != "" {
      labels.push(line)
    }
  }
  labels
}

///|
/// Decode model probabilities. Some PP-OCR models append a final space class.
pub fn decode_model_text(
  probabilities : Array[Float],
  classes : Int32,
  labels : Array[String],
) -> (String, Float)? {
  decode_model_text_view(probabilities[:], classes, labels)
}

///|
/// Decode model probabilities directly from a borrowed buffer.
pub fn decode_model_text_view(
  probabilities : ArrayView[Float],
  classes : Int32,
  labels : Array[String],
) -> (String, Float)? {
  decode_ctc(probabilities, classes, labels, None, false)
}

///|
/// Precompute allowed model classes from a Unicode character set. The CTC
/// blank remains available. An explicitly empty set permits just the blank.
pub struct CtcDecoder {
  priv labels : Array[String]
  priv candidates : Array[Int32]?
  priv beam_search : Bool
}

///|
pub fn CtcDecoder::new(
  labels : Array[String],
  allowed_chars? : String,
  beam_search~ : Bool = false,
) -> CtcDecoder {
  let labels = labels.copy()
  let candidates = match allowed_chars {
    None => None
    Some(chars) => {
      let allowed = @hashset.HashSet::from_iter(chars.iter())
      let classes = []
      for index, label in labels {
        if label.iter().all(character => allowed.contains(character)) {
          classes.push(index + 1)
        }
      }
      if allowed.contains(' ') {
        classes.push(labels.length() + 1)
      }
      Some(classes)
    }
  }
  { labels, candidates, beam_search, }
}

///|
pub fn CtcDecoder::label_count(self : CtcDecoder) -> Int32 {
  self.labels.length()
}

///|
pub fn CtcDecoder::decode(
  self : CtcDecoder,
  probabilities : ArrayView[Float],
  classes : Int32,
) -> (String, Float)? {
  decode_ctc(
    probabilities,
    classes,
    self.labels,
    self.candidates,
    self.beam_search,
  )
}

///|
fn decode_ctc(
  probabilities : ArrayView[Float],
  classes : Int32,
  labels : Array[String],
  candidates : Array[Int32]?,
  beam_search : Bool,
  symbols? : Array[Int32],
) -> (String, Float)? {
  if classes < labels.length() + 1 ||
    classes > labels.length() + 2 ||
    probabilities.length() % classes != 0 {
    return None
  }
  let view = candidates.map(allowed => {
    let length = allowed.length()
    if allowed.get(length - 1) == Some(classes) {
      allowed[:length - 1]
    } else {
      allowed[:]
    }
  })
  Some(
    if beam_search {
      ctc_beam(probabilities, classes, labels, view, output?=symbols)
    } else {
      ctc_view(probabilities, classes, labels, view, symbols?)
    },
  )
}
