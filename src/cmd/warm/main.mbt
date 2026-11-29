///|
priv suberror WarmError {
  InvalidArguments(String)
}

///|
extern "C" fn monotonic_ns() -> Int64 = "moonbit_ocr_monotonic_ns"

///|
fn main raise {
  guard @env.args() is [_, runtime, det, rec, manifest, repeats] else {
    raise InvalidArguments(
      "Usage: warm RUNTIME DETECTOR RECOGNIZER CASES.json REPEATS",
    )
  }
  let count = @string.parse_int(repeats)
  guard count >= 1 && count <= 100 else {
    raise InvalidArguments("expected 1–100 trials per image")
  }
  guard @json.parse(@fs.read_file_to_string(manifest)) is Array(cases) &&
    !cases.is_empty() else {
    raise InvalidArguments("expected a nonempty manifest")
  }
  let detector_limit = match @env.get_env_var("MOONBIT_OCR_DETECTOR_LIMIT") {
    Some(value) => @string.parse_int(value)
    None => 960
  }
  let recognizer_limit = match
    @env.get_env_var("MOONBIT_OCR_RECOGNIZER_LIMIT") {
    Some(value) => Some(@string.parse_int(value))
    None => None
  }
  let tile_size = match @env.get_env_var("MOONBIT_OCR_TILE_SIZE") {
    Some(value) => Some(@string.parse_int(value))
    None => None
  }
  let strip_height = @env.get_env_var("MOONBIT_OCR_STRIP_HEIGHT").map(value => {
    @string.parse_int(value)
  })
  let record_layout = @env.get_env_var("OCR_BENCH_LAYOUT") == Some("1")
  let allowed_chars = @env.get_env_var("OCR_BENCH_ALLOWED_CHARS")
  let orientation_path = @env.get_env_var("OCR_BENCH_ORIENTATION_MODEL")
  let degrees = @string.parse_int(
    @env.get_env_var("OCR_BENCH_ROTATION").unwrap_or("0"),
  )
  guard @vision.PageRotation::from_degrees(degrees) is Some(rotation) else {
    raise InvalidArguments("OCR_BENCH_ROTATION must be 0, 90, 180, or 270")
  }
  let engine = @neural.Engine::open(
    runtime_path=runtime,
    detector_path=det,
    recognizer_path=rec,
    allowed_chars?,
    beam_search=@env.get_env_var("OCR_BENCH_CTC_BEAM") == Some("1"),
    centered_detector=@env.get_env_var("MOONBIT_OCR_DETECTOR_CENTERED") ==
      Some("1"),
    anchor_layout=@env.get_env_var("MOONBIT_OCR_TILE_LAYOUT") ==
      Some("anchored"),
    section_layout=@env.get_env_var("MOONBIT_OCR_SECTION_LAYOUT") == Some("1"),
    rotation~,
    orientation_path?,
    words=@env.get_env_var("OCR_BENCH_WORDS") == Some("1"),
    recognizer_limit?,
    strip_height?,
  )
  defer (engine.close() catch { _ => () })
  for index, sample in cases {
    guard sample is { "image": String(image), .. } else {
      raise InvalidArguments("each case requires an image path")
    }
    let bytes = @fs.read_file_to_bytes(image)
    if index == 0 {
      ignore(engine.recognize(bytes, detector_limit~, tile_size?))
    }
    let timings : Array[Json] = []
    let mut transcript = ""
    let mut layout = None
    for trial in 0..<count {
      let start = monotonic_ns()
      let regions = engine.recognize(bytes, detector_limit~, tile_size?)
      let text = regions.map(region => region.text).join("\n")
      let end = monotonic_ns()
      guard start >= 0L && end >= start else {
        raise InvalidArguments("monotonic clock unavailable")
      }
      timings.push(ToJson::to_json(((end - start) / 1_000_000L).to_double()))
      if trial == 0 {
        transcript = text
        if record_layout {
          layout = Some(Json::array(regions.map(region => region.to_json())))
        }
      }
    }
    let record = {
      "image": ToJson::to_json(image),
      "elapsed_ms": Json::array(timings),
      "text": ToJson::to_json(transcript),
    }
    if layout is Some(regions) {
      record["regions"] = regions
    }
    println(Json::object(record).stringify())
  }
}
