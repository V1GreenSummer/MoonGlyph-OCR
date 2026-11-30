///|
// At a 2x scale the Catmull-Rom taps repeat at offsets -1/4 and +1/4.
// The taps below use a denominator of 128.
let left_cubic_taps : FixedArray[Int] = [-3, 29, 111, -9]

///|
let right_cubic_taps : FixedArray[Int] = [-9, 111, 29, -3]

///|
fn double_bicubic(page : @image.ImageData) -> @image.ImageData {
  let width = page.width
  let height = page.height
  let stride = 8 * width
  let rows = FixedArray::make(4 * stride, 0)
  let cached_rows = FixedArray::make(4, -1)
  let offsets = FixedArray::make(4, 0)
  let mut weights = left_cubic_taps

  fn load_row(y : Int, slot : Int) -> Unit {
    let source = y * width * 4
    let target = slot * stride
    for x in 0..<width {
      let a = source + (x - 2).max(0) * 4
      let b = source + (x - 1).max(0) * 4
      let c = source + x * 4
      let d = source + (x + 1).min(width - 1) * 4
      let e = source + (x + 2).min(width - 1) * 4
      for channel in 0..<4 {
        let p0 = page.data[a + channel].to_int()
        let p1 = page.data[b + channel].to_int()
        let p2 = page.data[c + channel].to_int()
        let p3 = page.data[d + channel].to_int()
        let p4 = page.data[e + channel].to_int()
        // Keep six fractional bits until after the vertical pass.
        rows[target + x * 8 + channel] = (-3 * p0 + 29 * p1 + 111 * p2 - 9 * p3 + 1) >> 1
        rows[target + x * 8 + channel + 4] = (-9 * p1 + 111 * p2 + 29 * p3 - 3 * p4 + 1) >> 1
      }
    }
  }

  // Adjacent output rows share their horizontal taps. At most four
  // consecutive source rows are needed, including clamped edge rows.
  let data = Bytes::makei(stride * height * 2, index => {
    let column = index % stride
    if column == 0 {
      let y = index / stride
      let even = y % 2 == 0
      weights = if even { left_cubic_taps } else { right_cubic_taps }
      let first = y / 2 - (if even { 2 } else { 1 })
      for tap in 0..<4 {
        let row = (first + tap).max(0).min(height - 1)
        let slot = row % 4
        if cached_rows[slot] != row {
          cached_rows[slot] = row
          load_row(row, slot)
        }
        offsets[tap] = slot * stride
      }
    }
    let mut sample = 4096
    for tap in 0..<4 {
      sample += rows[offsets[tap] + column] * weights[tap]
    }
    ((sample >> 13).max(0).min(255)).to_byte()
  })
  { width: width * 2, height: height * 2, data }
}
