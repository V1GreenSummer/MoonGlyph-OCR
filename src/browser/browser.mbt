///|
pub(all) enum Preset {
  Fast
  Document
}

///|
#derive(@json.FromJson, @json.ToJson)
pub(all) struct Bounds {
  left : Int32
  top : Int32
  right : Int32
  bottom : Int32
}

///|
#derive(@json.FromJson, @json.ToJson)
pub(all) struct Word {
  text : String
  bounds : Bounds
  confidence : Double
}

///|
#derive(@json.FromJson, @json.ToJson)
pub(all) struct Region {
  text : String
  bounds : Bounds
  confidence : Double
  words : Array[Word]
}

///|
#external
pub type ImageSource

///|
pub extern "js" fn ImageSource::from_bytes(data : Bytes) -> ImageSource =
  #| data => data

///|
pub extern "js" fn ImageSource::from_url(url : String) -> ImageSource =
  #| url => url

///|
#external
pub type Engine

///|
extern "js" fn open_browser(
  module_url : String,
  preset : String,
  words : Bool,
  detector_url : String,
  recognizer_url : String,
) -> @js_async.Promise[Engine] =
  #| async (moduleUrl, preset, words, detectorUrl, recognizerUrl) => {
  #|   const { createBrowserOcr } = await import(new URL(moduleUrl, document.baseURI).href);
  #|   const options = { preset, words };
  #|   if (detectorUrl) options.detector = detectorUrl;
  #|   if (recognizerUrl) options.recognizer = recognizerUrl;
  #|   return createBrowserOcr(options);
  #| }

///|
/// Load the browser bundle and keep the model sessions for subsequent calls.
pub async fn Engine::open(
  module_url : String,
  preset~ : Preset = Fast,
  words~ : Bool = false,
  detector_url? : String,
  recognizer_url? : String,
) -> Engine {
  let name = match preset {
    Fast => "fast"
    Document => "document"
  }
  open_browser(
    module_url,
    name,
    words,
    detector_url.unwrap_or(""),
    recognizer_url.unwrap_or(""),
  ).wait()
}

///|
extern "js" fn recognize_json(
  engine : Engine,
  image : ImageSource,
) -> @js_async.Promise[String] =
  #| async (engine, image) => JSON.stringify(
  #|   (await engine.recognize(image)).map(region => ({ ...region, words: region.words ?? [] }))
  #| )

///|
/// Return recognized lines in reading order with bounds in source pixels.
/// When word boxes are disabled, each region has an empty words array.
pub async fn Engine::recognize(
  self : Engine,
  image : ImageSource,
) -> Array[Region] {
  @json.from_json(@json.parse(recognize_json(self, image).wait()))
}

///|
extern "js" fn close_browser(engine : Engine) -> @js_async.Promise[Unit] =
  #| engine => engine.close()

///|
/// Finish queued requests and release both model sessions.
pub async fn Engine::close(self : Engine) -> Unit {
  close_browser(self).wait()
}
