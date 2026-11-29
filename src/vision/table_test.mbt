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

///|
test "table coordinates use either both image axes or the padded long edge" {
  let labels = ["<tr>", "<td></td>", "</tr>"]
  let scores = Array::make(20, 0.0F)
  for step, token in [1, 2, 3, 4] {
    scores[step * 5 + token] = 1.0F
  }
  let points = Array::make(32, 0.0F)
  for
    index, value in [0.25F, 0.125F, 0.75F, 0.125F, 0.75F, 0.375F, 0.25F, 0.375F] {
    points[8 + index] = value
  }
  let square = @vision.decode_table(
    scores[:],
    points[:],
    labels,
    width=240,
    height=80,
  )
  let image = @vision.decode_table(
    scores[:],
    points[:],
    labels,
    width=240,
    height=80,
    image_coordinates=true,
  )
  let portrait = @vision.decode_table(
    scores[:],
    points[:],
    labels,
    width=80,
    height=240,
    image_coordinates=true,
  )
  guard square.cells[0].bounds is Some(a) &&
    image.cells[0].bounds is Some(b) &&
    portrait.cells[0].bounds is Some(c) else {
    fail("expected cell bounds")
  }
  assert_eq((a.left, a.top, a.right, a.bottom), (60, 30, 180, 80))
  assert_eq((b.left, b.top, b.right, b.bottom), (60, 10, 180, 30))
  assert_eq((c.left, c.top, c.right, c.bottom), (20, 30, 60, 90))
}

///|
test "table decoding uses a credible row span within the final row count" {
  let labels = [
    "<tr>", "</tr>", "<td", ">", "</td>", " rowspan=\"2\"", " rowspan=\"3\"", "<td></td>",
  ]
  let tokens = [1, 3, 7, 4, 5, 8, 2, 1, 8, 2, 9]
  let scores = Array::make(tokens.length() * 10, 0.0F)
  for step, token in tokens {
    scores[step * 10 + token] = 1.0F
  }
  scores[27] = 0.75F
  scores[26] = 0.20F
  let coordinates = Array::make(tokens.length() * 8, 0.0F)
  let table = @vision.decode_table(
    scores[:],
    coordinates[:],
    labels,
    width=80,
    height=80,
  )
  assert_eq((table.rows, table.columns), (2, 2))
  assert_eq(table.cells[0].rowspan, 2)
  assert_eq(table.cells[2].column, 1)

  scores[26] = 0.03F
  let rejected = try {
    ignore(
      @vision.decode_table(
        scores[:],
        coordinates[:],
        labels,
        width=80,
        height=80,
      ),
    )
    false
  } catch {
    @vision.InvalidTable(message) => message == "cell spans beyond the last row"
  }
  assert_true(rejected)
}
