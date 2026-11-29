///|
priv struct ResidentResult {
  image : String
  text : String
  elapsed_ms : Array[Int64]
  regions : Array[Json]?
}

///|
fn load_resident_log(path : String) -> Array[ResidentResult] raise {
  let results : Array[ResidentResult] = []
  for line in @fs.read_file_to_string(path).split("\n") {
    let line = line.trim()
    if line == "" {
      continue
    }
    let record = @json.parse(line)
    guard record
      is {
        "image": String(image),
        "elapsed_ms": Array(timings),
        "text": String(text),
        ..
      } &&
      timings.length() >= 1 &&
      timings.length() <= 100 else {
      raise BadArguments("invalid resident benchmark record in \{path}")
    }
    let elapsed_ms : Array[Int64] = []
    for value in timings {
      guard value is Number(ms, ..) &&
        ms >= 0.0 &&
        ms < 86_400_000.0 &&
        ms == ms.floor() else {
        raise BadArguments("invalid elapsed milliseconds in \{path}")
      }
      elapsed_ms.push(ms.to_int64())
    }
    let regions = if record is { "regions": Array(regions), .. } {
      Some(regions)
    } else {
      None
    }
    results.push({ image, text, elapsed_ms, regions, })
  }
  results
}

///|
fn ResidentResult::summary(self : Self, reference : String) -> Summary {
  summarize(
    self.elapsed_ms.map(elapsed_ms => {
      elapsed_ms,
      peak_rss_kib: 0,
      transcript: self.text,
    }),
    reference,
  )
}

///|
fn read_peak_rss(path : String) -> Int32 raise {
  if path == "-" {
    return 0
  }
  let value = @string.parse_int(@fs.read_file_to_string(path).trim())
  guard value > 0 else {
    raise BadArguments("invalid GNU time peak RSS in \{path}")
  }
  value
}

///|
fn compare_resident(
  manifest : String,
  moon_log : String,
  moon_rss : String,
  ocrs_log : String,
  ocrs_rss : String,
) -> Unit raise {
  let samples = load_manifest(manifest)
  let moon_results = load_resident_log(moon_log)
  let ocrs_results = load_resident_log(ocrs_log)
  if moon_results.length() != samples.length() ||
    ocrs_results.length() != samples.length() {
    raise BadArguments("resident benchmark logs must cover all manifest cases")
  }
  let trials = moon_results[0].elapsed_ms.length()
  let moonbit = CorpusSummary::new(peak_rss_kib=read_peak_rss(moon_rss))
  let baseline = CorpusSummary::new(peak_rss_kib=read_peak_rss(ocrs_rss))
  let items = []
  for index, sample in samples {
    let moon = moon_results[index]
    let ocrs = ocrs_results[index]
    if moon.image != sample.image ||
      ocrs.image != sample.image ||
      moon.elapsed_ms.length() != trials ||
      ocrs.elapsed_ms.length() != trials {
      raise BadArguments(
        "resident benchmark case or trial mismatch for \{sample.image}",
      )
    }
    let result : CaseResult = {
      moonbit: moon.summary(sample.reference),
      ocrs: ocrs.summary(sample.reference),
    }
    moonbit.add(result.moonbit)
    baseline.add(result.ocrs)
    items.push(case_json(sample, result, trials, memory=false))
  }
  println(
    Json::object({
      "cases": Json::array(items),
      "moonbit": moonbit.as_json(memory=moon_rss != "-"),
      "ocrs": baseline.as_json(memory=ocrs_rss != "-"),
    }).stringify(),
  )
}
