///|
pub struct DetectionTile {
  window : @ocr.Box
  core : @ocr.Box
}

///|
priv struct TileSpan {
  start : Int32
  end : Int32
  window_start : Int32
  window_end : Int32
}

///|
fn tile_spans(length : Int32, size : Int32) -> Array[TileSpan] {
  if length <= size {
    return [{ start: 0, end: length, window_start: 0, window_end: length, }]
  }
  let halo = size / 8
  let step = size - 2 * halo
  // The first and last cores can use their outer margins at the page edge.
  let count = 2 + (length - size - 1) / step
  let extra = length - (count - 1) * step - step
  let leading = (extra - halo).max(0)
  Array::makei(count, index => {
    let start = if index == 0 { 0 } else { index * step + leading }
    let end = if index == count - 1 {
      length
    } else {
      (index + 1) * step + leading
    }
    {
      start,
      end,
      window_start: (start - halo).max(0),
      window_end: end + halo.min(length - end),
    }
  })
}

///|
/// Divide an image into disjoint cores with overlapping sampling windows.
/// Use the page-edge margins before allocating another window.
pub fn detection_tiles(
  width : Int32,
  height : Int32,
  size : Int32,
) -> Array[DetectionTile] {
  let result : Array[DetectionTile] = []
  if width <= 0 || height <= 0 || size < 8 {
    return result
  }
  let columns = tile_spans(width, size)
  for row in tile_spans(height, size) {
    for column in columns {
      result.push({
        core: @ocr.Box::new(column.start, row.start, column.end, row.end),
        window: @ocr.Box::new(
          column.window_start,
          row.window_start,
          column.window_end,
          row.window_end,
        ),
      })
    }
  }
  result
}

///|
/// Cover the page with full-width detection windows that overlap vertically.
pub fn detection_strips(
  width : Int32,
  height : Int32,
  size : Int32,
) -> Array[DetectionTile] {
  if width <= 0 || height <= size || size < 8 {
    return []
  }
  tile_spans(height, size).map(row => {
    core: @ocr.Box::new(0, row.start, width, row.end),
    window: @ocr.Box::new(0, row.window_start, width, row.window_end),
  })
}

///|
/// Append tile detections whose centers belong to the core, omitting candidates
/// already covered by the whole-image detector or a preceding tile.
pub fn merge_tile_crops(
  target : Array[TextCrop],
  tile : DetectionTile,
  candidates : Array[TextCrop],
) -> Unit {
  for candidate in candidates {
    let x = tile.window.left
    let y = tile.window.top
    fn translate(box : @ocr.Box) -> @ocr.Box {
      @ocr.Box::new(box.left + x, box.top + y, box.right + x, box.bottom + y)
    }
    let bounds = translate(candidate.bounds)
    let center_x = bounds.left + (bounds.right - bounds.left) / 2
    let center_y = bounds.top + (bounds.bottom - bounds.top) / 2
    let core = tile.core
    if center_x < core.left ||
      center_x >= core.right ||
      center_y < core.top ||
      center_y >= core.bottom {
      continue
    }
    if target.any(existing => mostly_covered(existing.bounds, bounds)) {
      continue
    }
    let offset_y = @float.Float::from_int(y)
    target.push({
      bounds,
      text_bounds: translate(candidate.text_bounds()),
      top: candidate.top + offset_y,
      bottom: candidate.bottom + offset_y,
      slope: candidate.slope,
    })
  }
}

///|
fn area(bounds : @ocr.Box) -> Int64 {
  (bounds.right.to_int64() - bounds.left.to_int64()) *
  (bounds.bottom.to_int64() - bounds.top.to_int64())
}

///|
fn mostly_covered(a : @ocr.Box, b : @ocr.Box) -> Bool {
  let w = a.right.min(b.right) - a.left.max(b.left)
  let h = a.bottom.min(b.bottom) - a.top.max(b.top)
  w > 0 &&
  h > 0 &&
  w.to_int64() * h.to_int64() * 10L >= area(a).min(area(b)) * 7L
}
