///|
priv struct DetectionRow {
  start : Int32
  values : FixedArray[Float]
}

///|
/// Assemble strip probabilities in page coordinates before extracting text.
pub struct DetectionMosaic {
  priv image_width : Int32
  priv image_height : Int32
  priv width : Int32
  priv height : Int32
  priv rows : FixedArray[DetectionRow?]
  priv scratch : FixedArray[Float]
  priv allocate : (Int32) -> FixedArray[Float]
  priv mut next_row : Int32
}

///|
pub fn DetectionMosaic::new(
  image_width : Int32,
  image_height : Int32,
  map_width : Int32,
  allocate~ : (Int32) -> FixedArray[Float] = size => {
    FixedArray::make(size, 0.0F)
  },
) -> DetectionMosaic {
  let width = map_width.max(0).min(2048)
  let height = image_height.max(0).min(2048)
  {
    image_width,
    image_height,
    width,
    height,
    rows: FixedArray::make(height, None),
    scratch: allocate(width),
    allocate,
    next_row: 0,
  }
}

///|
/// Copy core rows from the strip map, interpolating vertically if necessary.
/// Each source row belongs to one core and is written once.
pub fn DetectionMosaic::add(
  self : DetectionMosaic,
  strip : DetectionTile,
  width : Int32,
  height : Int32,
  values : ArrayView[Float],
) -> Bool {
  let { core, window, } = strip
  guard width > 0 &&
    width == self.width &&
    height > 0 &&
    height <= 2048 &&
    width * height == values.length() &&
    core.left == 0 &&
    window.left == 0 &&
    core.right == self.image_width &&
    window.right == self.image_width &&
    window.top >= 0 &&
    window.top <= core.top &&
    core.top == self.next_row &&
    core.top < core.bottom &&
    core.bottom <= window.bottom &&
    window.bottom <= self.image_height else {
    return false
  }
  fn grid_row(source_row : Int32) -> Int32 {
    let numerator = source_row.to_int64() * self.height.to_int64() +
      (self.image_height / 2).to_int64()
    (numerator / self.image_height.to_int64()).to_int()
  }
  let ratio = @float.Float::from_int(height) /
    @float.Float::from_int(window.bottom - window.top)
  let page_scale = @float.Float::from_int(self.image_height) /
    @float.Float::from_int(self.height)
  let top = @float.Float::from_int(window.top)
  let last = @float.Float::from_int(height - 1)
  for y in grid_row(core.top)..<grid_row(core.bottom) {
    let center = (@float.Float::from_int(y) + 0.5F) * page_scale - top
    let sample = (center * ratio - 0.5F).max(0.0F).min(last)
    let row = sample.to_int()
    let frac = sample - @float.Float::from_int(row)
    let first = row * width
    let next = (row + 1).min(height - 1) * width
    for x in 0..<width {
      self.scratch[x] = values[first + x] * (1.0F - frac) +
        values[next + x] * frac
    }
    // Read back the interpolated values before testing the threshold. The
    // browser allocator stores Float32 values, including at the boundary.
    let mut left = 0
    while left < width && !(self.scratch[left] >= detection_threshold) {
      left += 1
    }
    // Pixels outside this span cannot belong to a connected component.
    if left < width {
      let mut right = width
      while !(self.scratch[right - 1] >= detection_threshold) {
        right -= 1
      }
      let count = right - left
      let saved = (self.allocate)(count)
      for x in 0..<count {
        saved[x] = self.scratch[left + x]
      }
      self.rows[y] = Some({ start: left, values: saved, })
    }
  }
  self.next_row = core.bottom
  true
}

///|
pub fn DetectionMosaic::crops(self : DetectionMosaic) -> Array[TextCrop] {
  guard self.next_row == self.image_height &&
    self.width > 0 &&
    self.height > 0 &&
    self.image_width > 0 else {
    return []
  }
  text_crops_by(
    self.width,
    self.height,
    self.image_width,
    self.image_height,
    index => {
      if self.rows[index / self.width] is Some(row) {
        let x = index % self.width - row.start
        if x >= 0 && x < row.values.length() {
          row.values[x]
        } else {
          0.0F
        }
      } else {
        0.0F
      }
    },
    y => {
      if self.rows[y] is Some(row) {
        (row.start, row.start + row.values.length())
      } else {
        (0, 0)
      }
    },
  )
}
