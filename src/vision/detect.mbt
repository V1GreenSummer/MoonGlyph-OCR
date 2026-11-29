///|
/// Extract connected text regions from a DB probability map.
pub fn text_regions(
  probabilities : Array[Float],
  width~ : Int32,
  height~ : Int32,
  image_width~ : Int32,
  image_height~ : Int32,
) -> Array[@ocr.Box] {
  text_crops(probabilities, width~, height~, image_width~, image_height~).map(crop => {
    crop.text_bounds()
  })
}

///|
/// Detect text envelopes and estimate the baseline tilt for long regions.
pub fn text_crops(
  probabilities : Array[Float],
  width~ : Int32,
  height~ : Int32,
  image_width~ : Int32,
  image_height~ : Int32,
) -> Array[TextCrop] {
  text_crops_view(
    probabilities[:],
    width~,
    height~,
    image_width~,
    image_height~,
  )
}

///|
let detection_threshold : Float = 0.3F

///|
/// Detect crops without copying a borrowed probability buffer.
pub fn text_crops_view(
  probabilities : ArrayView[Float],
  width~ : Int32,
  height~ : Int32,
  image_width~ : Int32,
  image_height~ : Int32,
) -> Array[TextCrop] {
  if width <= 0 ||
    height <= 0 ||
    image_width <= 0 ||
    image_height <= 0 ||
    width > probabilities.length() / height ||
    probabilities.length() != width * height {
    return []
  }
  text_crops_by(
    width,
    height,
    image_width,
    image_height,
    i => probabilities[i],
    _ => (0, width),
  )
}

///|
fn text_crops_by(
  width : Int32,
  height : Int32,
  image_width : Int32,
  image_height : Int32,
  probability : (Int32) -> Float,
  row_range : (Int32) -> (Int32, Int32),
) -> Array[TextCrop] {
  let crops : Array[TextCrop] = []
  let count = width * height
  let seen = FixedArray::make((count - 1) / 32 + 1, 0U)
  let queue : Array[Int32] = []
  for row in 0..<height {
    let (first, last) = row_range(row)
    let offset = row * width
    for seed in (offset + first)..<(offset + last) {
      if was_seen(seen, seed) || !(probability(seed) >= detection_threshold) {
        continue
      }
      queue.clear()
      queue.push(seed)
      mark_seen(seen, seed)
      let mut left = seed % width
      let mut right = left
      let mut top = seed / width
      let mut bottom = top
      let mut sum = 0.0F
      let mut head = 0
      while head < queue.length() {
        let point = queue[head]
        let x = point % width
        let y = point / width
        left = left.min(x)
        right = right.max(x)
        top = top.min(y)
        bottom = bottom.max(y)
        sum += probability(point)
        if x > 0 {
          enqueue(point - 1, probability, seen, queue)
        }
        if x + 1 < width {
          enqueue(point + 1, probability, seen, queue)
        }
        if y > 0 {
          enqueue(point - width, probability, seen, queue)
        }
        if y + 1 < height {
          enqueue(point + width, probability, seen, queue)
        }
        head += 1
      }
      let w = right - left + 1
      let h = bottom - top + 1
      if w < 3 || h < 3 || sum / @float.Float::from_int(queue.length()) < 0.5F {
        continue
      }
      fn envelope(padding : Int32) -> @ocr.Box {
        @ocr.Box::new(
          (left - padding).max(0) * image_width / width,
          (top - padding).max(0) * image_height / height,
          ((right + 1 + padding).min(width) * image_width + width - 1) / width,
          ((bottom + 1 + padding).min(height) * image_height + height - 1) /
          height,
        )
      }
      let padding = w * h * 3 / (4 * (w + h))
      let bounds = envelope(padding.max(1))
      let crop = fit_crop(
        bounds, queue, width, height, image_width, image_height, w, h,
      )
      // The recognizer uses surrounding pixels that are outside the reported text.
      crops.push({ ..crop, text_bounds: envelope((padding / 2).max(1)), })
    }
  }
  crops
}

///|
fn enqueue(
  point : Int32,
  probability : (Int32) -> Float,
  seen : FixedArray[UInt32],
  queue : Array[Int32],
) -> Unit {
  if !was_seen(seen, point) && probability(point) >= detection_threshold {
    mark_seen(seen, point)
    queue.push(point)
  }
}

///|
fn was_seen(seen : FixedArray[UInt32], point : Int32) -> Bool {
  (seen[point >> 5] & (1U << (point & 31))) != 0U
}

///|
fn mark_seen(seen : FixedArray[UInt32], point : Int32) -> Unit {
  let word = point >> 5
  seen[word] = seen[word] | (1U << (point & 31))
}
