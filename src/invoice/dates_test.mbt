///|
fn date_line(text : String) -> @invoice.Line {
  { text, bounds: None }
}

///|
test "labelled dates keep their purpose and printed precision" {
  let dates = @invoice.extract_dates([
    date_line("发票日期：２０２４年２月２９日"),
    date_line("收费时间：2025/1/2 14:36:08"),
    date_line("就诊日期：2025-01-01"),
  ])
  assert_eq(dates.get(@invoice.IssueDate), Some("2024-02-29"))
  assert_eq(dates.get(@invoice.ChargeDate), Some("2025-01-02"))
  for text in ["开票时间：2025-4", "开票日期：2025年4月"] {
    assert_eq(@invoice.extract_dates([date_line(text)]).get(@invoice.IssueDate), Some("2025-04"))
  }
  let compact = @invoice.extract_dates([date_line("开票日期：20250407T17:00")])
  assert_eq(compact.get(@invoice.IssueDate), Some("2025-04-07"))
}

///|
test "invalid or unrelated dates are omitted" {
  let dates = @invoice.extract_dates([
    date_line("开票日期：2025年2月29日"),
    date_line("开票日期：2024-03-00"),
    date_line("开票日期：2025年4月31日"),
    date_line("收费时间：2025-01-03T25:18"),
    date_line("收费日期：2025-4/16"),
    date_line("收费日期：14:37"),
    date_line("日期：2025-01-01"),
    date_line("原开票日期：2020-02-29"),
  ])
  assert_true(dates.is_empty())
}

///|
test "date association follows the nearest region and avoids conflicts" {
  let label : @invoice.Line = {
    text: "开具日期：", bounds: Some(@ocr.Box::new(5, 10, 65, 23)),
  }
  let value : @invoice.Line = {
    text: "2025-07-22", bounds: Some(@ocr.Box::new(100, 11, 180, 24)),
  }
  let blocker : @invoice.Line = {
    text: "就诊日期", bounds: Some(@ocr.Box::new(70, 10, 96, 23)),
  }
  assert_eq(
    @invoice.extract_dates([label, value]).get(@invoice.IssueDate),
    Some("2025-07-22"),
  )
  assert_true(@invoice.extract_dates([label, blocker, value]).is_empty())
  assert_true(@invoice.extract_dates([label, value, date_line("发票日期：2025.07.23")]).is_empty())
}

///|
test "charge date after an invoice number requires an explicit label" {
  let receipt = "发票号码：0012345678 收费时间：2025-01-02 14:36"
  assert_eq(
    @invoice.extract_dates([date_line(receipt)]).get(@invoice.ChargeDate),
    Some("2025-01-02"),
  )
  assert_true(@invoice.extract_dates([date_line("原" + receipt)]).is_empty())
  assert_true(@invoice.extract_dates([date_line("发票号码：123 收费时间：2025-01-02")]).is_empty())
}
