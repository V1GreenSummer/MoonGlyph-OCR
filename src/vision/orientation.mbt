///|
/// Sample a centered 224×224 RGB crop at the scale of a 256-pixel short side.
pub fn[T] build_orientation_input(
  page : @image.ImageData,
  turns : Int32,
  whole_page : Bool,
  allocate : (Int32, Int32) -> (T, MutArrayView[Float]),
) -> T {
  let size = 224
  let plane = size * size
  let (input, buffer) = allocate(size, size)
  let scale = if whole_page {
    @float.Float::from_int(page.width.max(page.height)) / 224.0F
  } else {
    @float.Float::from_int(page.width.min(page.height)) / 256.0F
  }
  let cx = @float.Float::from_int(page.width - 1) * 0.5F
  let cy = @float.Float::from_int(page.height - 1) * 0.5F
  let mean = [0.485F, 0.456F, 0.406F]
  let std = [0.229F, 0.224F, 0.225F]
  for y in 0..<size {
    let dy = (@float.Float::from_int(y) - 111.5F) * scale
    for x in 0..<size {
      let dx = (@float.Float::from_int(x) - 111.5F) * scale
      let (ox, oy) = match turns {
        1 => (dy, -dx)
        2 => (-dx, -dy)
        3 => (-dy, dx)
        _ => (dx, dy)
      }
      if ox.abs() > cx + 0.5F || oy.abs() > cy + 0.5F {
        for c in 0..<3 {
          buffer[c * plane + y * size + x] = (1.0F - mean[c]) / std[c]
        }
        continue
      }
      let sx = (cx + ox).max(0.0F).min(cx * 2.0F)
      let sy = (cy + oy).max(0.0F).min(cy * 2.0F)
      let x0 = sx.to_int()
      let y0 = sy.to_int()
      let x1 = (x0 + 1).min(page.width - 1)
      let y1 = (y0 + 1).min(page.height - 1)
      let fx = sx - @float.Float::from_int(x0)
      let fy = sy - @float.Float::from_int(y0)
      let p00 = (y0 * page.width + x0) * 4
      let p10 = (y0 * page.width + x1) * 4
      let p01 = (y1 * page.width + x0) * 4
      let p11 = (y1 * page.width + x1) * 4
      for c in 0..<3 {
        let a = pixel(page, p00, c) * (1.0F - fx) + pixel(page, p10, c) * fx
        let b = pixel(page, p01, c) * (1.0F - fx) + pixel(page, p11, c) * fx
        let v = a * (1.0F - fy) + b * fy
        buffer[c * plane + y * size + x] = (v - mean[c]) / std[c]
      }
    }
  }
  input
}

///|
pub fn orientation_input(
  page : @image.ImageData,
  turns : Int32,
  whole_page : Bool,
) -> ModelInput {
  build_orientation_input(page, turns, whole_page, allocate_model_input)
}

///|
/// Add classifier probabilities in the original image's frame of reference.
pub fn add_orientation_scores(
  sums : MutArrayView[Float],
  probabilities : ArrayView[Float],
  turns : Int32,
) -> Bool {
  if sums.length() != 4 ||
    probabilities.length() != 4 ||
    turns < 0 ||
    turns >= 4 {
    return false
  }
  let mut total = 0.0F
  for probability in probabilities {
    if !probability.is_finite() || probability < 0.0F || probability > 1.0F {
      return false
    }
    total += probability
  }
  if (total - 1.0F).abs() > 0.01F {
    return false
  }
  for index in 0..<4 {
    sums[index] += probabilities[(index + turns) % 4]
  }
  true
}

///|
/// Select a correction after four views if the winning average reaches 0.5
/// and leads the runner-up by at least 0.16.
pub fn orientation_correction(sums : ArrayView[Float]) -> PageRotation? {
  guard sums.length() == 4 else { return None }
  let mut best = 0
  let mut runner_up = 0.0F
  for i in 1..<4 {
    if sums[i] > sums[best] {
      runner_up = sums[best]
      best = i
    } else {
      runner_up = runner_up.max(sums[i])
    }
  }
  if sums[best] < 2.0F || sums[best] - runner_up < 0.64F {
    return None
  }
  match best {
    1 => Some(Counterclockwise)
    2 => Some(HalfTurn)
    3 => Some(Clockwise)
    _ => Some(Unrotated)
  }
}
