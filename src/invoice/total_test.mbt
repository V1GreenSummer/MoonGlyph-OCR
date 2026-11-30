///|
test "Chinese invoice total preserves decimal precision and label priority" {
  assert_eq(
    @invoice.extract_total([
      { text: "个人支付金额：12.00", bounds: None, },
      { text: "合计：18.00", bounds: None, },
      {
        text: "价税合计（小写）：￥１，２３４．５元",
        bounds: None,
      },
    ]),
    Some("1234.50"),
  )
  assert_eq(
    @invoice.extract_total([{ text: "总金额：¥−08.50", bounds: None, }]),
    Some("-8.50"),
  )
  assert_eq(
    @invoice.extract_total([{ text: "合计金额：0012元", bounds: None, }]),
    Some("12.00"),
  )
  assert_eq(
    @invoice.extract_total([{ text: "总金额（123.45元）", bounds: None, }]),
    Some("123.45"),
  )
  assert_eq(
    @invoice.extract_total([{ text: "总金额：¥：123.45", bounds: None, }]),
    Some("123.45"),
  )
}

///|
test "Chinese invoice totals skip subtotals, malformed amounts and conflicts" {
  assert_eq(
    @invoice.extract_total([
      { text: "金额：12.00", bounds: None, },
      { text: "税额合计：13.00", bounds: None, },
      { text: "合计（大写）：壹拾贰元整", bounds: None, },
      { text: "总金额：10,00.00", bounds: None, },
      { text: "合计金额：12345678", bounds: None, },
      { text: "合计金额：(12.00)", bounds: None, },
    ]),
    None,
  )
  assert_eq(
    @invoice.extract_total([
      { text: "总金额：25.00", bounds: None, },
      { text: "费用合计：30.00", bounds: None, },
    ]),
    None,
  )
}

///|
test "Chinese invoice total follows neighboring region on the same row" {
  let label : @invoice.Line = {
    text: "合计金额（元）：",
    bounds: Some(@ocr.Box::new(0, 0, 100, 20)),
  }
  let amount : @invoice.Line = {
    text: "12.00",
    bounds: Some(@ocr.Box::new(140, 5, 245, 25)),
  }
  let blocker : @invoice.Line = {
    text: "自费金额",
    bounds: Some(@ocr.Box::new(104, 0, 130, 20)),
  }
  assert_eq(@invoice.extract_total([label, amount]), Some("12.00"))
  assert_eq(@invoice.extract_total([label, blocker, amount]), None)
}

///|
test "invoice total recovery uses explicit amount and secondary field labels" {
  assert_eq(
    @invoice.extract_total([{ text: "¥：总金额：21元", bounds: None, }]),
    Some("21.00"),
  )
  assert_eq(
    @invoice.extract_total([
      { text: "总金额：140.50 医保余额：10.00", bounds: None, },
    ]),
    Some("140.50"),
  )
  assert_eq(
    @invoice.extract_total([
      { text: "合计金额：（元）36.00", bounds: None, },
    ]),
    Some("36.00"),
  )
  assert_eq(
    @invoice.extract_total([
      { text: "¥：税额合计：30元", bounds: None, },
      { text: "合计金额：30.00 12.00", bounds: None, },
    ]),
    None,
  )
  assert_eq(
    @invoice.extract_total([
      { text: "合计：14.00", bounds: None, },
      { text: "总金额：140.50 医保余额：10.00", bounds: None, },
    ]),
    Some("14.00"),
  )
}

///|
test "invoice total recovery bounds distant amount matching to the same row" {
  let label : @invoice.Line = {
    text: "合计金额",
    bounds: Some(@ocr.Box::new(0, 0, 100, 20)),
  }
  let amount : @invoice.Line = {
    text: "98.00",
    bounds: Some(@ocr.Box::new(280, 0, 330, 20)),
  }
  let blocker : @invoice.Line = {
    text: "个人支付金额",
    bounds: Some(@ocr.Box::new(160, 0, 220, 20)),
  }
  assert_eq(@invoice.extract_total([label, amount]), Some("98.00"))
  assert_eq(@invoice.extract_total([label, blocker, amount]), None)
  assert_eq(
    @invoice.extract_total([{ ..label, text: "合计", }, amount]),
    None,
  )
  assert_eq(
    @invoice.extract_total([
      label,
      { ..amount, bounds: Some(@ocr.Box::new(280, 30, 330, 50)), },
    ]),
    None,
  )
}

///|
test "invoice total joins adjacent integer and cents boxes" {
  let label : @invoice.Line = {
    text: "合计",
    bounds: Some(@ocr.Box::new(10, 20, 46, 40)),
  }
  let integer : @invoice.Line = {
    text: "¥12.",
    bounds: Some(@ocr.Box::new(205, 22, 243, 40)),
  }
  let cents : @invoice.Line = {
    text: "50元",
    bounds: Some(@ocr.Box::new(248, 23, 275, 40)),
  }
  let separated = { ..cents, bounds: Some(@ocr.Box::new(257, 23, 284, 40)), }
  let other_row = { ..cents, bounds: Some(@ocr.Box::new(248, 32, 275, 50)), }
  let conflicting = { ..cents, text: "75元", }
  assert_eq(@invoice.extract_total([cents, label, integer]), Some("12.50"))
  assert_eq(@invoice.extract_total([label, integer, separated]), None)
  assert_eq(@invoice.extract_total([label, integer, other_row]), None)
  assert_eq(@invoice.extract_total([label, integer, cents, conflicting]), None)
}

///|
test "invoice total accepts a staggered immediately adjacent amount" {
  let label : @invoice.Line = {
    text: "合计",
    bounds: Some(@ocr.Box::new(10, 20, 46, 40)),
  }
  let amount : @invoice.Line = {
    text: "67.30",
    bounds: Some(@ocr.Box::new(42, 5, 98, 25)),
  }
  let distant = { ..amount, bounds: Some(@ocr.Box::new(69, 5, 125, 25)), }
  let other_row = { ..amount, bounds: Some(@ocr.Box::new(42, 2, 98, 22)), }
  let blocker : @invoice.Line = {
    text: "自费金额",
    bounds: Some(@ocr.Box::new(41, 19, 78, 40)),
  }
  assert_eq(@invoice.extract_total([label, amount]), Some("67.30"))
  assert_eq(@invoice.extract_total([label, distant]), None)
  assert_eq(@invoice.extract_total([label, other_row]), None)
  assert_eq(@invoice.extract_total([label, blocker, amount]), None)
}

///|
test "distant total requires a unique decimal confirmed below in the same column" {
  let label : @invoice.Line = {
    text: "合计金额(元):",
    bounds: Some(@ocr.Box::new(0, 10, 80, 30)),
  }
  let amount : @invoice.Line = {
    text: "1,200.50",
    bounds: Some(@ocr.Box::new(310, 12, 380, 32)),
  }
  let confirmation : @invoice.Line = {
    text: "1200.50",
    bounds: Some(@ocr.Box::new(310, 102, 382, 122)),
  }
  let other_column = {
    ..confirmation,
    bounds: Some(@ocr.Box::new(330, 102, 405, 122)),
  }
  let other_amount = { ..confirmation, text: "1200.51", }
  let intervening : @invoice.Line = {
    text: "已付金额",
    bounds: Some(@ocr.Box::new(180, 10, 260, 30)),
  }
  let weak = { ..label, text: "合计", }
  assert_eq(
    @invoice.extract_total([confirmation, label, amount]),
    Some("1200.50"),
  )
  assert_eq(@invoice.extract_total([label, amount]), None)
  assert_eq(@invoice.extract_total([label, amount, other_column]), None)
  assert_eq(@invoice.extract_total([label, amount, other_amount]), None)
  assert_eq(@invoice.extract_total([weak, amount, confirmation]), None)
  assert_eq(
    @invoice.extract_total([label, intervening, amount, confirmation]),
    None,
  )
}
