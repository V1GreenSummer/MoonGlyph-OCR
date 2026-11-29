///|
#export_name("openOcr")
pub fn open_ocr(bundle_url : String) -> @js_async.Promise[@browser.Engine] {
  @js_async.Promise::from_async(() => {
    @browser.Engine::open(bundle_url, preset=Document, words=true)
  })
}

///|
#export_name("readFile")
pub fn read_file(
  engine : @browser.Engine,
  file : @browser.ImageSource,
) -> @js_async.Promise[String] {
  @js_async.Promise::from_async(() => {
    ToJson::to_json(engine.recognize(file)).stringify()
  })
}

///|
#export_name("readBytes")
pub fn read_bytes(
  engine : @browser.Engine,
  data : Bytes,
) -> @js_async.Promise[String] {
  read_file(engine, @browser.ImageSource::from_bytes(data))
}

///|
#export_name("readUrl")
pub fn read_url(
  engine : @browser.Engine,
  url : String,
) -> @js_async.Promise[String] {
  read_file(engine, @browser.ImageSource::from_url(url))
}

///|
#export_name("closeOcr")
pub fn close_ocr(engine : @browser.Engine) -> @js_async.Promise[Unit] {
  @js_async.Promise::from_async(() => engine.close())
}
