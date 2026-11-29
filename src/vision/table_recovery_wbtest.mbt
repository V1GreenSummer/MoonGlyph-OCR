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
