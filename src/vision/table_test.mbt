///|
test "table placement accounts for existing row spans and places text by overlap" {
  let labels = [
    "<thead>", "</thead>", "<tbody>", "</tbody>", "<tr>", "</tr>", "<td", ">", "</td>",
    " rowspan=\"2\"", " colspan=\"2\"", "<td></td>",
  ]
  let tokens = [0, 1, 5, 7, 10, 8, 9, 7, 11, 8, 9, 6, 5, 12, 12, 6, 2, 13]
  let scores = Array::make(tokens.length() * 14, 0.0F)
  for index, token in tokens {
    scores[index * 14 + token] = 1.0F
  }
  let coordinates = Array::make(tokens.length() * 8, 0.0F)
  let first_box = [0.0F, 0.0F, 0.3F, 0.0F, 0.3F, 1.0F, 0.0F, 1.0F]
  for index, point in first_box {
    coordinates[3 * 8 + index] = point
  }
  let table = @vision.decode_table(
    scores[:],
    coordinates[:],
    labels,
    width=100,
    height=100,
  )
  assert_eq((table.rows, table.columns), (2, 3))
  assert_eq(
    table.cells.map(cell => (cell.row, cell.column, cell.rowspan, cell.colspan)),
    [(0, 0, 2, 1), (0, 1, 1, 2), (1, 1, 1, 1), (1, 2, 1, 1)],
  )
  assert_true(table.cells[0].header)
  assert_true(table.cells[2].bounds is None)
  let with_text = table.with_text([
    ("North", @ocr.Box::new(4, 4, 25, 12)),
    ("office", @ocr.Box::new(4, 20, 29, 32)),
    ("boundary", @ocr.Box::new(27, 40, 34, 52)),
    ("Edge only", @ocr.Box::new(24, 56, 47, 68)),
    ("Zero width", @ocr.Box::new(10, 50, 10, 60)),
    ("Outside", @ocr.Box::new(40, 1, 99, 12)),
  ])
  assert_eq(with_text.cells[0].text, "North office boundary")
  assert_eq(with_text.cells[1].text, "")
}

///|
test "table decoding rejects a row truncated before its end token" {
  let probabilities = [0.0F, 1.0F, 0.0F, 0.0F]
  let points = Array::make(8, 0.0F)
  let failure = try {
    ignore(
      @vision.decode_table(
        probabilities[:],
        points[:],
        ["<tr>", "</tr>"],
        width=100,
        height=100,
      ),
    )
    false
  } catch {
    @vision.InvalidTable(_) => true
  }
  assert_true(failure)
}
