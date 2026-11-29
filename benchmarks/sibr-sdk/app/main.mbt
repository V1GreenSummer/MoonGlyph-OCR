///|
#derive(@json.FromJson)
struct OcrLine {
  text : String
  bounds : @browser.Bounds
  confidence : Double
}

///|
fn main raise {
  guard @env.args() is [_, _, path] else {
    abort("expected path to OCR NDJSON")
  }
  for row in @fs.read_file_to_string(path).split("\n") {
    guard !row.is_empty() else { continue }
    let doc = @json.parse(row)
    guard doc is { "image": String(image), .. } else {
      abort("expected image path")
    }
    let values : Map[String, String] = Map([])
    if doc is { "regions": Array(records), .. } {
      let lines : Array[OcrLine] = @json.from_json(Json::array(records))
      let regions : Array[@browser.Region] = lines.map(line => {
        text: line.text,
        bounds: line.bounds,
        confidence: line.confidence,
        words: [],
      })
      for field, value in @browser.extract_invoice_identifiers(regions) {
        values[field.label()] = value
      }
      if @browser.extract_invoice_total(regions) is Some(amount) {
        values["合计金额"] = amount
      }
      for field, value in @browser.extract_invoice_dates(regions) {
        values[field.label()] = value
      }
    }
    let result : Json = {
      "image": ToJson::to_json(image),
      "fields": ToJson::to_json(values),
    }
    println(result.stringify())
  }
}
