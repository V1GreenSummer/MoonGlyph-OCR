///|
/// Order regions from left to right within rows, and top to bottom within columns.
pub fn reading_order(boxes : Array[@ocr.Box]) -> Array[@ocr.Box] {
  reading_order_by(boxes, box => box)
}

///|
priv struct Placed[T] {
  value : T
  bounds : @ocr.Box
  anchor : Bool
}

///|
/// Read aligned fields from left to right within each visual row.
pub fn[T] row_order_by(items : Array[T], bounds : (T) -> @ocr.Box) -> Array[T] {
  order_rows(items, bounds, 0.0F)
}

///|
/// Order form fields by the page's dominant baseline without changing their bounds.
pub fn[T] row_order_with_slope_by(
  items : Array[T],
  bounds : (T) -> @ocr.Box,
  baseline_slope : (T) -> Float,
) -> Array[T] {
  order_rows(items, bounds, dominant_skew(items, bounds, baseline_slope))
}

///|
fn[T] order_rows(
  items : Array[T],
  bounds : (T) -> @ocr.Box,
  skew : Float,
) -> Array[T] {
  let positions = items.map(value => {
    { value, bounds: deskew_bounds(bounds(value), skew), anchor: false }
  })
  positions.sort_by((a, b) => {
    let first = a.bounds
    let second = b.bounds
    (first.top + first.bottom, first.left).compare(
      (second.top + second.bottom, second.left),
    )
  })
  let ordered = []
  let row = []
  let mut center_sum = 0.0
  let mut height_sum = 0.0
  for item in positions {
    let box = item.bounds
    let center = (box.top + box.bottom).to_double() * 0.5
    let height = (box.bottom - box.top).to_double()
    if !row.is_empty() {
      let count = row.length().to_double()
      let reference_height = height.min(height_sum / count).max(1.0)
      if center - center_sum / count > reference_height * 0.8 {
        append_row(row, ordered)
        row.clear()
        center_sum = 0.0
        height_sum = 0.0
      }
    }
    row.push(item)
    center_sum += center
    height_sum += height
  }
  append_row(row, ordered)
  ordered
}

///|
/// Order items according to the reading order of their bounds.
/// If supplied, the first anchor_count items guide partitioning before the
/// remaining items are assigned to those columns or sections.
pub fn[T] reading_order_by(
  items : Array[T],
  bounds : (T) -> @ocr.Box,
  anchor_count? : Int32,
) -> Array[T] {
  let count = anchor_count.unwrap_or(items.length()).max(0).min(items.length())
  let boxes = Array::makei(items.length(), index => {
    let value = items[index]
    { value, bounds: bounds(value), anchor: index < count, }
  })
  let height_boxes = if count >= 4 { boxes[:count] } else { boxes[:] }
  let heights = height_boxes.map(box => box.bounds.bottom - box.bounds.top)
  heights.sort()
  let typical_height = heights.get(heights.length() / 2).unwrap_or(1)
  let ordered = []
  append_order(boxes, typical_height, ordered, 0, count < items.length())
  ordered
}

///|
/// Separate horizontal sections using the whitespace between recognized
/// regions, then apply the usual column and row order within each section.
/// When text is available, read aligned labels and numeric values by row.
/// When long text baselines agree on a tilt, compare rows in deskewed space.
pub fn[T] sectioned_order_by(
  items : Array[T],
  bounds : (T) -> @ocr.Box,
  text? : (T) -> String,
  baseline_slope? : (T) -> Float,
) -> Array[T] {
  let skew = match baseline_slope {
    Some(slope) => dominant_skew(items, bounds, slope)
    None => 0.0F
  }
  let positions = items.map(value => (value, deskew_bounds(bounds(value), skew)))
  guard positions.get(0) is Some(_) else { return [] }
  positions.sort_by((a, b) => {
    let first = a.1
    let second = b.1
    (first.top, first.left, first.bottom, first.right).compare(
      (second.top, second.left, second.bottom, second.right),
    )
  })
  let heights = positions.map(position => position.1.bottom - position.1.top)
  heights.sort()
  let height = heights[heights.length() / 2]
  let result = []
  fn append_section(start : Int32, end : Int32) -> Unit {
    let group = positions[start:end]
    let section = if text is Some(read_text) && has_value_rows(group, read_text) {
      let rows = group.map(position => {
        value: position,
        bounds: position.1,
        anchor: false,
      })
      let ordered = []
      append_rows(rows, ordered, value_rows=true)
      ordered
    } else {
      reading_order_by(group.to_owned(), position => position.1)
    }
    for item in section {
      result.push(item.0)
    }
  }
  let cuts = [0]
  let mut bottom = positions[0].1.bottom
  for index in 1..<positions.length() {
    let box = positions[index].1
    if box.top - bottom > height * 3 / 2 {
      cuts.push(index)
    }
    bottom = bottom.max(box.bottom)
  }
  cuts.push(positions.length())
  let mut section = 0
  while section + 1 < cuts.length() {
    let start = cuts[section]
    let mut end = section + 1
    if end + 1 < cuts.length() &&
      headings_for_columns(
        positions[start:cuts[end]],
        positions[cuts[end]:cuts[end + 1]],
        height,
      ) {
      end += 1
    }
    append_section(start, cuts[end])
    section = end
  }
  result
}

///|
fn deskew_bounds(box : @ocr.Box, skew : Float) -> @ocr.Box {
  if skew == 0.0F {
    return box
  }
  let center = @float.Float::from_int(box.left + box.right) * 0.5F
  let offset = (center * skew).to_int()
  @ocr.Box::new(box.left, box.top - offset, box.right, box.bottom - offset)
}

///|
/// Keep a row of aligned column headings with the vertically separated body.
fn[T] headings_for_columns(
  headings : ArrayView[(T, @ocr.Box)],
  body : ArrayView[(T, @ocr.Box)],
  height : Int32,
) -> Bool {
  let count = headings.length()
  guard count >= 2 && count <= 6 && body.length() >= 3 * count && height > 0 else {
    return false
  }
  let boxes = headings.map(heading => heading.1)
  boxes.sort_by((a, b) => a.left.compare(b.left))
  let mut common_top = boxes[0].top
  let mut common_bottom = boxes[0].bottom
  for index, box in boxes {
    if (box.bottom - box.top) * 4 < height * 5 ||
      (index > 0 && box.left - boxes[index - 1].right < height) {
      return false
    }
    common_top = common_top.max(box.top)
    common_bottom = common_bottom.min(box.bottom)
  }
  if common_bottom - common_top < height / 2 {
    return false
  }
  let aligned = Array::make(count, 0)
  let mut contained = 0
  for line in body {
    let box = line.1
    for index in 0..<count {
      let heading = boxes[index]
      if box.left >= heading.left - height &&
        (index + 1 == count || box.right <= boxes[index + 1].left + height / 2) {
        contained += 1
        if (box.left - heading.left).abs() <= height {
          aligned[index] += 1
        }
        break
      }
    }
  }
  contained * 5 >= body.length() * 4 && aligned.all(lines => lines >= 2)
}

///|
fn[T] dominant_skew(
  items : Array[T],
  bounds : (T) -> @ocr.Box,
  slope : (T) -> Float,
) -> Float {
  let samples = []
  for item in items {
    let box = bounds(item)
    let width = box.right - box.left
    let height = box.bottom - box.top
    if width >= 48 && width >= 2 * height {
      let value = slope(item)
      if value.abs() <= 0.3F {
        samples.push(value)
      }
    }
  }
  guard samples.length() >= 3 else { return 0.0F }
  samples.sort_by((a, b) => a.compare(b))
  let median = samples[samples.length() / 2]
  guard median.abs() >= 0.025F else { return 0.0F }
  let tolerance = (median.abs() / 3.0F).max(0.02F)
  let agreeing = samples.fold(init=0, (count, sample) => {
    if (sample - median).abs() <= tolerance {
      count + 1
    } else {
      count
    }
  })
  if agreeing >= 3 && agreeing * 3 >= samples.length() * 2 {
    median
  } else {
    0.0F
  }
}

///|
fn is_numeric_value(text : String) -> Bool {
  let mut has_digit = false
  for character in text {
    match character {
      '0'..<='9' => has_digit = true
      ' '
      | '.'
      | ','
      | ':'
      | '-'
      | '+'
      | '/'
      | '%'
      | '$'
      | '€'
      | '£'
      | '¥'
      | '−'
      | '('
      | ')' => ()
      _ => return false
    }
  }
  has_digit
}

///|
fn[T] has_value_rows(
  group : ArrayView[(T, @ocr.Box)],
  text : (T) -> String,
) -> Bool {
  if group.length() < 6 {
    return false
  }
  let values = []
  let labels = []
  for position in group {
    if is_numeric_value(text(position.0)) {
      values.push(position.1)
    } else {
      labels.push(position.1)
    }
  }
  if values.length() < 3 || labels.length() < 3 {
    return false
  }
  let paired = Array::make(labels.length(), false)
  let mut matched_labels = 0
  let mut matched_values = 0
  for value in values {
    let mut best = -1
    let mut best_overlap = 0
    for index, label in labels {
      if label.top >= value.bottom {
        break
      }
      if label.right > value.left {
        continue
      }
      let overlap = label.bottom.min(value.bottom) - label.top.max(value.top)
      let height = (label.bottom - label.top).min(value.bottom - value.top)
      if overlap * 2 >= height && overlap > best_overlap {
        best = index
        best_overlap = overlap
      }
    }
    if best >= 0 {
      matched_values += 1
      if !paired[best] {
        paired[best] = true
        matched_labels += 1
      }
    }
  }
  matched_labels >= 3 &&
  matched_labels * 2 >= labels.length() &&
  matched_values * 2 >= values.length()
}

///|
fn[T] append_order(
  boxes : Array[Placed[T]],
  height : Int32,
  ordered : Array[T],
  depth : Int32,
  anchored : Bool,
) -> Unit {
  if depth < 16 && boxes.length() >= 4 {
    let anchors = if anchored {
      boxes.filter(item => item.anchor)
    } else {
      boxes
    }
    let use_anchors = anchored &&
      anchors.length() >= 4 &&
      anchors.length() < boxes.length()
    let evidence = if use_anchors { anchors } else { boxes }
    let columns = evidence.copy()
    columns.sort_by((a, b) => a.bounds.left.compare(b.bounds.left))
    if column_cut(columns, height, tolerate_overlap=!use_anchors) is Some(cut) {
      if use_anchors {
        let mut right = columns[0].bounds.right
        for index in 1..<cut {
          right = right.max(columns[index].bounds.right)
        }
        split_at(
          boxes,
          horizontal=true,
          boundary2=right + columns[cut].bounds.left,
          height,
          ordered,
          depth,
        )
      } else {
        append_order(
          columns[:cut].to_owned(),
          height,
          ordered,
          depth + 1,
          anchored,
        )
        append_order(
          columns[cut:].to_owned(),
          height,
          ordered,
          depth + 1,
          anchored,
        )
      }
      return
    }
    let rows = evidence.copy()
    rows.sort_by((a, b) => a.bounds.top.compare(b.bounds.top))
    let mut bottom = rows[0].bounds.bottom
    let mut threshold = height * 3 / 2
    let mut cut = 0
    let mut cut_bottom = bottom
    for index in 1..<rows.length() {
      let gap = rows[index].bounds.top - bottom
      if gap > threshold {
        threshold = gap
        cut = index
        cut_bottom = bottom
      }
      bottom = bottom.max(rows[index].bounds.bottom)
    }
    if cut != 0 {
      if use_anchors {
        split_at(
          boxes,
          horizontal=false,
          boundary2=cut_bottom + rows[cut].bounds.top,
          height,
          ordered,
          depth,
        )
      } else {
        append_order(
          rows[:cut].to_owned(),
          height,
          ordered,
          depth + 1,
          anchored,
        )
        append_order(
          rows[cut:].to_owned(),
          height,
          ordered,
          depth + 1,
          anchored,
        )
      }
      return
    }
    if use_anchors {
      append_order(boxes, height, ordered, depth, false)
      return
    }
  }
  append_rows(boxes, ordered)
}

///|
fn[T] split_at(
  boxes : Array[Placed[T]],
  horizontal~ : Bool,
  boundary2~ : Int32,
  height : Int32,
  ordered : Array[T],
  depth : Int32,
) -> Unit {
  let first = []
  let second = []
  for item in boxes {
    let bounds = item.bounds
    let center2 = if horizontal {
      bounds.left + bounds.right
    } else {
      bounds.top + bounds.bottom
    }
    if center2 < boundary2 {
      first.push(item)
    } else {
      second.push(item)
    }
  }
  append_order(first, height, ordered, depth + 1, true)
  append_order(second, height, ordered, depth + 1, true)
}

///|
fn[T] column_cut(
  boxes : Array[Placed[T]],
  height : Int32,
  tolerate_overlap~ : Bool,
) -> Int32? {
  let size = boxes.length()
  let suffix_top = Array::make(size, boxes[size - 1].bounds.top)
  let suffix_bottom = Array::make(size, boxes[size - 1].bounds.bottom)
  for offset in 2..<=size {
    let index = size - offset
    suffix_top[index] = suffix_top[index + 1].min(boxes[index].bounds.top)
    suffix_bottom[index] = suffix_bottom[index + 1].max(
      boxes[index].bounds.bottom,
    )
  }
  let mut top = boxes[0].bounds.top
  let mut bottom = boxes[0].bounds.bottom
  let mut right = boxes[0].bounds.right
  let mut best_gap = (height / 2).max(8)
  let mut cut = None
  for index in 1..<(size - 1) {
    let overlap = bottom.min(suffix_bottom[index]) - top.max(suffix_top[index])
    let bounds = boxes[index].bounds
    let gap = bounds.left - right
    if index >= 2 &&
      gap >= best_gap &&
      overlap > height &&
      bottom - top >= height * 2 &&
      suffix_bottom[index] - suffix_top[index] >= height * 2 {
      best_gap = gap
      cut = Some(index)
    }
    top = top.min(bounds.top)
    bottom = bottom.max(bounds.bottom)
    right = right.max(bounds.right)
  }
  // Assigning non-anchor items by center needs a real gutter.
  if cut is Some(_) || !tolerate_overlap {
    cut
  } else {
    dense_column_cut(boxes, height, suffix_top, suffix_bottom)
  }
}

///|
/// A repeated text edge can mark a column even when perspective or a heading
/// closes the continuous gutter. Require dense, overlapping blocks on both sides.
fn[T] dense_column_cut(
  boxes : Array[Placed[T]],
  height : Int32,
  suffix_top : Array[Int32],
  suffix_bottom : Array[Int32],
) -> Int32? {
  guard height > 0 && boxes.length() >= 12 else { return None }
  let mut top = boxes[0].bounds.top
  let mut bottom = boxes[0].bounds.bottom
  let mut best_gap = height
  let mut cut = None
  let last_candidate = boxes.length() - 6
  for index in 1..<=last_candidate {
    let bounds = boxes[index].bounds
    let gap = bounds.left - boxes[index - 1].bounds.left
    let overlap = bottom.min(suffix_bottom[index]) - top.max(suffix_top[index])
    if index >= 6 &&
      gap >= best_gap &&
      overlap >= 5 * height &&
      dense_column_edges(boxes[:index], boxes[index:], bounds.left, height) {
      best_gap = gap
      cut = Some(index)
    }
    top = top.min(bounds.top)
    bottom = bottom.max(bounds.bottom)
  }
  cut
}

///|
fn[T] dense_column_edges(
  first : ArrayView[Placed[T]],
  second : ArrayView[Placed[T]],
  boundary : Int32,
  height : Int32,
) -> Bool {
  let mut first_lines = 0
  let mut first_edges = 0
  for item in first {
    let { left, right, .. } = item.bounds
    if right - left >= 3 * height {
      first_lines += 1
    }
    if right <= boundary + height / 2 {
      first_edges += 1
    }
  }
  guard first_lines >= 6 && first_edges * 5 >= first.length() * 4 else {
    return false
  }
  let mut second_lines = 0
  let mut second_edges = 0
  for item in second {
    let { left, right, .. } = item.bounds
    if right - left >= 3 * height {
      second_lines += 1
    }
    if left <= boundary + 2 * height {
      second_edges += 1
    }
  }
  second_lines >= 6 && second_edges * 2 >= second.length()
}

///|
fn[T] append_rows(
  boxes : Array[Placed[T]],
  ordered : Array[T],
  value_rows~ : Bool = false,
) -> Unit {
  let boxes = boxes.copy()
  boxes.sort_by((a, b) => {
    (a.bounds.top + a.bounds.bottom).compare(b.bounds.top + b.bounds.bottom)
  })
  let row : Array[Placed[T]] = []
  for item in boxes {
    let box = item.bounds
    if row.get(0) is Some(anchor) {
      let anchor = anchor.bounds
      let overlap = anchor.bottom.min(box.bottom) - anchor.top.max(box.top)
      let shorter = (anchor.bottom - anchor.top).min(box.bottom - box.top)
      let x_overlap = anchor.right.min(box.right) - anchor.left.max(box.left)
      let shorter_width = (anchor.right - anchor.left).min(box.right - box.left)
      let different_row = if value_rows {
        overlap * 2 < shorter
      } else {
        overlap * 3 < shorter * 2
      }
      if different_row || x_overlap * 2 > shorter_width {
        append_row(row, ordered)
        row.clear()
      }
    }
    row.push(item)
  }
  append_row(row, ordered)
}

///|
fn[T] append_row(row : Array[Placed[T]], ordered : Array[T]) -> Unit {
  row.sort_by((a, b) => a.bounds.left.compare(b.bounds.left))
  for item in row {
    ordered.push(item.value)
  }
}
