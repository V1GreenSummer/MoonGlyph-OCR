///|
/// Find up to three horizontal gaps near the middle of a truncated table.
pub fn table_recovery_splits(image : @image.ImageData) -> Array[Int] {
  let { width, height, data } = image
  let start = height * 3 / 8
  let end = height * 5 / 8
  if end - start < 8 || width < 16 {
    return []
  }
  let margin = width / 16
  let step = (width / 512).max(1)
  let counts = Array::makei(end - start, row => {
    let offset = (start + row) * width * 4
    let mut dark = 0
    for x = margin; x < width - margin; x = x + step {
      let at = offset + x * 4
      let red = data[at].to_int()
      let green = data[at + 1].to_int()
      let blue = data[at + 2].to_int()
      let alpha = data[at + 3].to_int()
      if (765 - red - green - blue) * alpha > 145 * 255 {
        dark += 1
      }
    }
    dark
  })
  let columns = (width - 2 * margin) / step
  let low = counts.fold(init=columns, (minimum, count) => minimum.min(count))
  if low > columns / 5 {
    return []
  }
  let threshold = low + (columns / 128).max(1)
  let mut gap_start = 0
  let gaps = []
  for row in 0..=counts.length() {
    if row == counts.length() || counts[row] > threshold {
      if row - gap_start >= (height / 512).max(2) {
        gaps.push(start + (gap_start + row) / 2)
      }
      gap_start = row + 1
    }
  }
  gaps.sort_by((a, b) => (height / 2 - a).abs().compare((height / 2 - b).abs()))
  gaps[:gaps.length().min(3)].to_owned()
}

///|
pub fn crop_table_segments(
  image : @image.ImageData,
  split : Int,
) -> (@image.ImageData, @image.ImageData) raise TableDecodeError {
  (
    crop_table_region(image, @ocr.Box::new(0, 0, image.width, split)),
    crop_table_region(image, @ocr.Box::new(0, split, image.width, image.height)),
  )
}

///|
fn seam_cells(layout : TableLayout, row : Int) -> Array[TableCell] {
  layout.cells.filter(cell => cell.row <= row && cell.row + cell.rowspan > row)
}

///|
fn seam_column_boxes(layout : TableLayout, start : Int, end : Int) -> Array[@ocr.Box?] {
  let columns : Array[Array[@ocr.Box]] = Array::makei(layout.columns, _ => [])
  for cell in layout.cells {
    if cell.row >= start && cell.row < end &&
      cell.colspan == 1 && cell.bounds is Some(bounds) {
      columns[cell.column].push(bounds)
    }
  }
  columns.map(boxes => {
    boxes.sort_by((a, b) => (a.left + a.right).compare(b.left + b.right))
    boxes.get(boxes.length() / 2)
  })
}

///|
fn seam_columns_agree(upper : TableLayout, lower : TableLayout) -> Bool {
  let last = seam_cells(upper, upper.rows - 1)
  let first = seam_cells(lower, 0)
  if last.any(cell => cell.rowspan != 1) || first.any(cell => cell.rowspan != 1) {
    return false
  }
  let upper_boxes = seam_column_boxes(upper, (upper.rows - 3).max(0), upper.rows)
  let lower_boxes = seam_column_boxes(lower, 0, 3)
  let mut observed = 0
  let mut aligned = 0
  for column, box in upper_boxes {
    if box is Some(a) && lower_boxes[column] is Some(b) {
      let center_distance_twice = (a.left + a.right - b.left - b.right).abs()
      if center_distance_twice <= (a.right - a.left).max(b.right - b.left) {
        aligned += 1
      }
      observed += 1
    }
  }
  aligned * 2 >= upper.columns && aligned * 4 >= observed * 3
}

///|
/// Join segments only when the two sides support a common grid at the cut.
pub fn join_table_segments(
  upper : TableLayout,
  lower : TableLayout,
  split : Int,
) -> TableLayout raise TableDecodeError {
  guard upper.columns == lower.columns &&
    upper.columns > 0 && upper.rows > 0 && lower.rows > 0 &&
    seam_columns_agree(upper, lower) else {
    raise InvalidTable("table sections disagree at the recovery boundary")
  }
  let cells = upper.cells.copy()
  for cell in lower.translate(0, split).cells {
    // SLANet labels the first row of a standalone crop as a new header.
    cells.push({ ..cell, row: cell.row + upper.rows, header: false, })
  }
  { rows: upper.rows + lower.rows, columns: upper.columns, cells, }
}

///|
/// Expand the vertical direction of a wide table for one final structure pass.
pub fn stretch_table_for_recovery(image : @image.ImageData) -> @image.ImageData? {
  let height = image.height * 9 / 5
  if image.width < image.height * 2 || height <= image.height {
    return None
  }
  check_raster_size(image.width.to_int64(), height.to_int64()) catch {
    _ => return None
  }
  Some(resize_table_rgba(image, image.width, height))
}

///|
/// Accept a dense recovery candidate and map its bounds to the source image.
pub fn TableLayout::restore_stretched_table(
  self : TableLayout,
  source_height : Int,
  stretch_height : Int,
) -> TableLayout raise TableDecodeError {
  // The previous pass filled 1,024 positions. A tiny grid after stretching is
  // unreliable evidence that the original dense table was recovered.
  guard self.cells.length() >= 256 && source_height > 0 && stretch_height > source_height else {
    raise InvalidTable("insufficient structure in the stretched table")
  }
  let source = source_height.to_int64()
  let stretched = stretch_height.to_int64()
  {
    ..self,
    cells: self.cells.map(cell => {
      ..cell,
      bounds: cell.bounds.map(bounds => @ocr.Box::new(
        bounds.left,
        (bounds.top.to_int64() * source / stretched).to_int(),
        bounds.right,
        ((bounds.bottom.to_int64() * source + stretched - 1L) / stretched).to_int(),
      )),
    }),
  }
}
