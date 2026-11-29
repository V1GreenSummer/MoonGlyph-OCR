///|
test "count character edits including Unicode and missing text" {
  assert_eq(@metrics.character_edits("你好🙂", "你！"), 2)
  assert_eq(@metrics.character_edits("", "AB"), 2)
  assert_eq(@metrics.character_edits("A B", "AB"), 1)
  assert_eq(@metrics.character_edits("2026", "2026"), 0)
}

///|
test "word bag distance preserves multiplicity and ignores order" {
  assert_eq(
    @metrics.word_bag_edits(["one", "two", "one"], ["two", "one", "one"]),
    0,
  )
  assert_eq(@metrics.word_bag_edits(["one", "two", "one"], ["two", "two"]), 2)
  assert_eq(@metrics.word_bag_edits([], ["one"]), 1)
}

///|
test "layout scoring assigns each reference once and counts reversed order" {
  let first = @ocr.Box::new(0, 0, 10, 10)
  let second = @ocr.Box::new(0, 20, 10, 30)
  let score = @metrics.score_layout([first, second], [second, second, first])
  assert_eq(score.references, 2)
  assert_eq(score.predictions, 3)
  assert_eq(score.matches, 2)
  assert_eq(score.matched_pairs, 1L)
  assert_eq(score.ordered_pairs, 0L)
}

///|
test "layout scoring reassigns ambiguous matches when needed" {
  let left = @ocr.Box::new(0, 0, 10, 10)
  let right = @ocr.Box::new(5, 0, 15, 10)
  let covering = @ocr.Box::new(0, 0, 15, 10)
  let score = @metrics.score_layout([left, right], [covering, left])
  assert_eq(score.matches, 2)
}

///|
test "layout matching can require the transcribed word for each pair" {
  let box = @ocr.Box::new(0, 0, 10, 10)
  let truth = ["Right", "Left"]
  let found = ["Wrong", "Left", "Right"]
  let score = @metrics.score_layout([box, box], [box, box, box], compatible=(
    reference,
    prediction,
  ) => truth[reference] == found[prediction])
  assert_eq(score.matches, 2)
  assert_eq(score.ordered_pairs, 0L)
}

///|
test "shared reading order counts only lines recovered by both sides" {
  let first = @ocr.Box::new(0, 0, 10, 10)
  let second = @ocr.Box::new(0, 20, 10, 30)
  let third = @ocr.Box::new(0, 40, 10, 50)
  let score = @metrics.compare_layout_order(
    [first, second, third],
    [first, second, third],
    [third, first],
  )
  assert_eq(score.first.matched_pairs, 3L)
  assert_eq(score.second.matched_pairs, 1L)
  assert_eq(score.shared_pairs, 1L)
  assert_eq(score.first_shared_ordered, 1L)
  assert_eq(score.second_shared_ordered, 0L)
}
