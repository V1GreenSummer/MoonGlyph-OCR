///|
/// Retain separated fragments from a cropped line and remove regions covered
/// by wider regions on that line. Returned fragments run from left to right.
pub fn[T] line_order_by(
  regions : Array[T],
  bounds : (T) -> @ocr.Box,
) -> Array[T] {
  let positions = Array::makei(regions.length(), i => i)
  positions.sort_by((a, b) => {
    let first = bounds(regions[a])
    let second = bounds(regions[b])
    let width = (second.right - second.left).compare(first.right - first.left)
    if width == 0 {
      a.compare(b)
    } else {
      width
    }
  })
  let kept : Array[Int32] = []
  for position in positions {
    let box = bounds(regions[position])
    let width = box.right - box.left
    let height = box.bottom - box.top
    if width <= 0 || height <= 0 {
      continue
    }
    let covered = kept
      .iter()
      .any(other => {
        let wider = bounds(regions[other])
        let horizontal = box.right.min(wider.right) - box.left.max(wider.left)
        let vertical = box.bottom.min(wider.bottom) - box.top.max(wider.top)
        horizontal.to_int64() * 10 >= width.to_int64() * 9 &&
        vertical.to_int64() * 2 >= height.to_int64()
      })
    if !covered {
      kept.push(position)
    }
  }
  kept.sort_by((a, b) => {
    let left = bounds(regions[a]).left.compare(bounds(regions[b]).left)
    if left == 0 {
      a.compare(b)
    } else {
      left
    }
  })
  kept.map(i => regions[i])
}
