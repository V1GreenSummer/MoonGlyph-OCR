///|
test "sequence budget exhaustion is distinct from an ordinary incomplete table" {
  let scores = Array::make(501 * 5, 0.0F)
  for step in 0..<501 {
    scores[step * 5 + 2] = 1.0F
  }
  let coordinates = Array::make(501 * 8, 0.0F)
  let result = try {
    ignore(decode_table(scores[:], coordinates[:], ["<tr>", "<td></td>", "</tr>"], width=40, height=40))
    ""
  } catch {
    InvalidTable(message) => message
  }
  assert_eq(result, table_sequence_limit_error)
}

///|
test "an extended table can end after the legacy output budget" {
  let labels = ["<tr>", "<td></td>", "</tr>"]
  let steps = 541
  let scores = Array::make(steps * 5, 0.0F)
  let coordinates = Array::make(steps * 8, 0.0F)
  for step in 0..<steps {
    let token = if step == steps - 1 { 4 } else { step % 3 + 1 }
    scores[step * 5 + token] = 1.0F
  }
  let layout = decode_table(
    scores[:], coordinates[:], labels, width=40, height=40, sequence_limit=1024,
  )
  assert_eq((layout.rows, layout.columns, layout.cells.length()), (180, 1, 180))
  let rejected = try {
    ignore(decode_table(scores[:], coordinates[:], labels, width=40, height=40))
    false
  } catch {
    InvalidTable(message) => message == "invalid table predictions"
  }
  assert_true(rejected)
}

///|
fn recovery_test_row(first : @ocr.Box, second : @ocr.Box) -> TableLayout {
  {
    rows: 1,
    columns: 2,
    cells: [first, second].mapi((column, bounds) => {
      row: 0, column, rowspan: 1, colspan: 1, header: true,
      bounds: Some(bounds), text: "",
    }),
  }
}

///|
test "table recovery keeps coordinates and rejects contradictory column positions" {
  let upper = recovery_test_row(@ocr.Box::new(0, 8, 10, 16), @ocr.Box::new(15, 8, 26, 16))
  let lower = recovery_test_row(@ocr.Box::new(1, 0, 11, 8), @ocr.Box::new(14, 0, 24, 8))
  let layout = join_table_segments(upper, lower, 20)
  assert_eq((layout.rows, layout.columns), (2, 2))
  assert_true(layout.cells[0].header)
  assert_false(layout.cells[2].header)
  assert_eq(layout.cells[2].row, 1)
  guard layout.cells[2].bounds is Some(bounds) else { fail("expected a cell box") }
  assert_eq((bounds.left, bounds.top, bounds.bottom), (1, 20, 28))
  let mismatched = recovery_test_row(@ocr.Box::new(1, 0, 11, 8), @ocr.Box::new(26, 0, 36, 8))
  let rejected = try {
    ignore(join_table_segments(upper, mismatched, 20))
    false
  } catch {
    InvalidTable(_) => true
  }
  assert_true(rejected)
}

///|
test "wide table recovery restores cell bounds in source coordinates" {
  let image : @image.ImageData = {
    width: 20,
    height: 8,
    data: Bytes::make(20 * 8 * 4, b'\xff'),
  }
  guard stretch_table_for_recovery(image) is Some(stretched) else {
    fail("expected a wide table")
  }
  assert_eq((stretched.width, stretched.height), (20, 14))
  let layout = recovery_test_row(@ocr.Box::new(0, 1, 10, 6), @ocr.Box::new(10, 6, 20, 14))
  let dense = { rows: 128, columns: layout.columns, cells: [] }
  for row in 0..<128 {
    for cell in layout.cells {
      dense.cells.push({ ..cell, row, })
    }
  }
  let result = dense.restore_stretched_table(image.height, stretched.height)
  assert_eq((result.rows, result.columns, result.cells.length()), (128, 2, 256))
  let boxes = result.cells[:2].map(cell => cell.bounds.map(box => (box.left, box.top, box.right, box.bottom)))
  assert_eq(boxes, [Some((0, 0, 10, 4)), Some((10, 3, 20, 8))])
  let rejected = try {
    ignore(layout.restore_stretched_table(image.height, stretched.height))
    false
  } catch {
    InvalidTable(_) => true
  }
  assert_true(rejected)
  assert_true(stretch_table_for_recovery({ ..image, width: 8, }) is None)
  assert_true(stretch_table_for_recovery({ ..image, width: 8000, height: 1800, }) is None)
}
