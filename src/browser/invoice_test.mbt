///|
test "invoice extraction accepts browser regions from one PDF page" {
  let page : @browser.PdfPage = {
    page: 2,
    width: 500,
    height: 600,
    regions: [
      {
        text: "发票号码：",
        bounds: { left: 50, top: 60, right: 150, bottom: 80, },
        confidence: 0.99,
        words: [],
      },
      {
        text: "00123456",
        bounds: { left: 175, top: 62, right: 260, bottom: 82, },
        confidence: 0.99,
        words: [],
      },
      {
        text: "合计金额：¥123.45",
        bounds: { left: 50, top: 90, right: 170, bottom: 110 },
        confidence: 0.99,
        words: [],
      },
      {
        text: "开票日期：2025年7月22日",
        bounds: { left: 50, top: 120, right: 230, bottom: 140 },
        confidence: 0.99,
        words: [],
      },
    ],
  }
  let fields = @browser.extract_invoice_identifiers(page.regions)
  assert_eq(fields.get(@invoice.InvoiceNumber), Some("00123456"))
  assert_eq(fields.get(@invoice.InvoiceCode), None)
  assert_eq(@browser.extract_invoice_total(page.regions), Some("123.45"))
  assert_eq(@browser.extract_invoice_dates(page.regions).get(@invoice.IssueDate), Some("2025-07-22"))
  let combined = @browser.extract_invoice_fields(page.regions)
  assert_eq(combined.length(), 3)
  assert_eq(combined.get("发票号码"), Some("00123456"))
  assert_eq(combined.get("合计金额"), Some("123.45"))
  assert_eq(combined.get("开票日期"), Some("2025-07-22"))
}
