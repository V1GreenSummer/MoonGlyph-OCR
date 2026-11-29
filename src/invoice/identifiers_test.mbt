///|
fn line(text : String) -> @invoice.Line {
  { text, bounds: None, }
}

///|
test "leading zeroes and separate electronic ticket fields" {
  let fields = @invoice.extract([
    line(
      "发票代码：０１２３４５６７８９　发票号码：００１２３４５６",
    ),
    line("电子票据代码：012345678"),
    line("电子票据号码：0123456789"),
    line("电子客票号码：012-0012345678"),
    line("票据号：00123456"),
    line("原电子票据号码：2123456789"),
  ])
  assert_eq(fields.length(), 6)
  assert_eq(fields.get(InvoiceCode), Some("0123456789"))
  assert_eq(fields.get(InvoiceNumber), Some("00123456"))
  assert_eq(fields.get(ElectronicReceiptCode), Some("012345678"))
  assert_eq(fields.get(ElectronicReceiptNumber), Some("0123456789"))
  assert_eq(fields.get(AirTicketNumber), Some("0120012345678"))
  assert_eq(fields.get(ReceiptNumber), Some("00123456"))
}

///|
test "printed number to the right and unrelated label blocks a candidate" {
  let anchor : @invoice.Line = {
    text: "印刷序号：",
    bounds: Some(@ocr.Box::new(0, 0, 100, 20)),
  }
  let value : @invoice.Line = {
    text: "01234 56789",
    bounds: Some(@ocr.Box::new(140, 11, 245, 31)),
  }
  let blocker : @invoice.Line = {
    text: "订单号",
    bounds: Some(@ocr.Box::new(102, 0, 130, 20)),
  }
  assert_eq(
    @invoice.extract([anchor, value]).get(PrintSerial),
    Some("0123456789"),
  )
  assert_true(@invoice.extract([anchor, blocker, value]).is_empty())
}

///|
test "conflicting values and rail context" {
  assert_eq(
    @invoice.extract([
      line("发票号：0012345678 收费时间：2025-01-02 14:36"),
    ]).get(InvoiceNumber),
    Some("0012345678"),
  )
  assert_true(
    @invoice.extract([
      line("发票号：0012345678 收费时间：2025-01-02 14:36"),
      line("发票号码：98765432"),
      line("发票号码：0012345678"),
      line("校对票据号：76123456"),
    ]).is_empty(),
  )
  let rail = [
    line("G1234"),
    line("北京站"),
    line("上海站"),
    line("001H012345"),
  ]
  assert_true(@invoice.extract(rail).is_empty())
  rail.push(line("02车012A号"))
  assert_eq(@invoice.extract(rail).get(RailTicketNumber), Some("001H012345"))
  rail.push(line("002H012345"))
  assert_true(@invoice.extract(rail).is_empty())
}
