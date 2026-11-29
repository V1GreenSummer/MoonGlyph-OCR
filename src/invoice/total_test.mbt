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
