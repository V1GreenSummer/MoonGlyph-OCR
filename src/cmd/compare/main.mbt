///|
priv suberror BenchmarkError {
  BadArguments(String)
  ChildFailed(String)
}

///|
extern "C" fn exit_process(code : Int32) -> Unit = "exit"

///|
priv struct Observation {
  elapsed_ms : Int64
  peak_rss_kib : Int32
  transcript : String
}

///|
priv struct Summary {
  elapsed_p50_ms : Int64
  elapsed_p95_ms : Int64
  peak_rss_kib : Int32
  character_edits : Int32
  reference_characters : Int32
  word_bag_edits : Int32
  reference_words : Int32
}

///|
priv struct BenchmarkCase {
  image : String
  reference : String
}

///|
priv struct CaseResult {
  moonbit : Summary
  ocrs : Summary
}

///|
priv struct CorpusSummary {
  mut total_median_ms : Int64
  mut peak_rss_kib : Int32
  mut character_edits : Int64
  mut reference_characters : Int64
  mut word_bag_edits : Int64
  mut reference_words : Int64
}

///|
fn CorpusSummary::new(peak_rss_kib~ : Int32 = 0) -> Self {
  {
    total_median_ms: 0L,
    peak_rss_kib,
    character_edits: 0L,
    reference_characters: 0L,
    word_bag_edits: 0L,
    reference_words: 0L,
  }
}

///|
fn CorpusSummary::add(self : Self, summary : Summary) -> Unit {
  self.total_median_ms += summary.elapsed_p50_ms
  self.peak_rss_kib = self.peak_rss_kib.max(summary.peak_rss_kib)
  self.character_edits += summary.character_edits.to_int64()
  self.reference_characters += summary.reference_characters.to_int64()
  self.word_bag_edits += summary.word_bag_edits.to_int64()
  self.reference_words += summary.reference_words.to_int64()
}

///|
fn CorpusSummary::as_json(self : Self, memory~ : Bool = true) -> Json {
  {
    "sum_image_median_ms": ToJson::to_json(self.total_median_ms.to_double()),
    "peak_rss_kib": if memory {
      ToJson::to_json(self.peak_rss_kib)
    } else {
      Json::null()
    },
    "character_edits": ToJson::to_json(self.character_edits.to_double()),
    "reference_characters": ToJson::to_json(
      self.reference_characters.to_double(),
    ),
    "word_bag_edits": ToJson::to_json(self.word_bag_edits.to_double()),
    "reference_words": ToJson::to_json(self.reference_words.to_double()),
  }
}

///|
fn Summary::as_json(self : Summary, memory~ : Bool) -> Json {
  {
    "elapsed_p50_ms": ToJson::to_json(self.elapsed_p50_ms.to_double()),
    "elapsed_p95_ms": ToJson::to_json(self.elapsed_p95_ms.to_double()),
    "peak_rss_kib": if memory {
      ToJson::to_json(self.peak_rss_kib)
    } else {
      Json::null()
    },
    "character_edits": ToJson::to_json(self.character_edits),
    "reference_characters": ToJson::to_json(self.reference_characters),
    "word_bag_edits": ToJson::to_json(self.word_bag_edits),
    "reference_words": ToJson::to_json(self.reference_words),
  }
}

///|
async fn measure(command : Array[String]) -> Observation {
  let args = ["-f", "MOONBIT_OCR_RSS %M", "--"] + command
  let env : Map[String, String] = {
    "RTEN_NUM_THREADS": "1",
    "RAYON_NUM_THREADS": "1",
  }
  let start = @async.now()
  let output = @async.with_timeout(60_000, () => {
    @process.Cmd("/usr/bin/time", args[:], extra_env=env, accepted_exit_code=_ => {
      true
    }).run(stdout=Collect, stderr=Collect)
  })
  let elapsed_ms = @async.now() - start
  let stderr = output.stderr_text()
  if output.exit_code != 0 {
    raise ChildFailed(stderr)
  }
  for line in stderr.split("\n") {
    if line.strip_prefix("MOONBIT_OCR_RSS ") is Some(value) {
      return {
        elapsed_ms,
        peak_rss_kib: @string.parse_int(value),
        transcript: output.stdout_text(),
      }
    }
  }
  raise ChildFailed("missing GNU time peak RSS")
}

///|
fn normalized(text : String) -> String {
  let result = StringBuilder()
  let mut pending_space = false
  let mut started = false
  for ch in text {
    if ch == ' ' || ch == '\n' || ch == '\r' || ch == '\t' {
      pending_space = started
    } else {
      if pending_space {
        result.write_char(' ')
        pending_space = false
      }
      result.write_char(ch)
      started = true
    }
  }
  result.to_string()
}

///|
fn words(normalized : String) -> Array[String] {
  let result : Array[String] = []
  for word in normalized.split(" ") {
    if word != "" {
      result.push(word.to_owned())
    }
  }
  result
}

///|
fn summarize(samples : Array[Observation], reference : String) -> Summary {
  let timings = samples.map(sample => sample.elapsed_ms)
  timings.sort()
  let size = timings.length()
  let mut peak_rss_kib = 0
  for sample in samples {
    peak_rss_kib = peak_rss_kib.max(sample.peak_rss_kib)
  }
  let hypothesis = normalized(samples[0].transcript)
  let reference_words = words(reference)
  let hypothesis_words = words(hypothesis)
  {
    elapsed_p50_ms: timings[(size * 50 + 99) / 100 - 1],
    elapsed_p95_ms: timings[(size * 95 + 99) / 100 - 1],
    peak_rss_kib,
    character_edits: @metrics.character_edits(reference, hypothesis),
    reference_characters: reference.to_array().length(),
    word_bag_edits: @metrics.word_bag_edits(
      reference_words[:],
      hypothesis_words[:],
    ),
    reference_words: reference_words.length(),
  }
}

///|
async fn compare_case(
  moon_prefix : Array[String],
  ocrs_prefix : Array[String],
  sample : BenchmarkCase,
  count : Int32,
) -> CaseResult {
  let moon_command = moon_prefix + [sample.image]
  let ocrs_command = ocrs_prefix + [sample.image]
  ignore(measure(moon_command))
  ignore(measure(ocrs_command))
  let moon_samples = []
  let ocrs_samples = []
  for trial in 0..<count {
    if trial % 2 == 0 {
      moon_samples.push(measure(moon_command))
      ocrs_samples.push(measure(ocrs_command))
    } else {
      ocrs_samples.push(measure(ocrs_command))
      moon_samples.push(measure(moon_command))
    }
  }
  {
    moonbit: summarize(moon_samples, sample.reference),
    ocrs: summarize(ocrs_samples, sample.reference),
  }
}

///|
fn case_json(
  sample : BenchmarkCase,
  result : CaseResult,
  count : Int32,
  memory~ : Bool = true,
) -> Json {
  {
    "image": ToJson::to_json(sample.image),
    "trials": ToJson::to_json(count),
    "moonbit": result.moonbit.as_json(memory~),
    "ocrs": result.ocrs.as_json(memory~),
  }
}

///|
fn benchmark_case(
  image : String,
  reference : String,
) -> BenchmarkCase raise BenchmarkError {
  let reference = normalized(reference)
  if image == "" || reference == "" {
    raise BadArguments(
      "expected a nonempty image path and reference transcript",
    )
  }
  { image, reference, }
}

///|
fn load_manifest(path : String) -> Array[BenchmarkCase] raise {
  let samples : Array[BenchmarkCase] = []
  guard @json.parse(@fs.read_file_to_string(path)) is Array(entries) else {
    raise BadArguments("manifest must be a JSON array")
  }
  for entry in entries {
    guard entry
      is { "image": String(image), "reference": String(reference), .. } else {
      raise BadArguments(
        "each manifest entry requires image and reference strings",
      )
    }
    samples.push(benchmark_case(image, reference))
  }
  if samples.is_empty() {
    raise BadArguments("manifest must contain at least one image")
  }
  samples
}

///|
let usage = "Usage: compare MOONBIT_OCR RUNTIME DET REC OCRS OCRS_DET OCRS_REC IMAGE REFERENCE REPEATS\n       compare MOONBIT_OCR RUNTIME DET REC OCRS OCRS_DET OCRS_REC --manifest CASES.json REPEATS\n       compare --resident CASES.json MOON.ndjson MOON_RSS.txt OCRS.ndjson OCRS_RSS.txt\n       compare --layout MOONBIT_OCR RUNTIME DET REC OCRS OCRS_DET OCRS_REC CASES.json\n       compare --layout-resident CASES.json MOON.ndjson OCRS.ndjson [--exact-text]\n       compare --reorder-layout MOON.ndjson [--sections|--values]"

///|
async fn main {
  run() catch {
    BadArguments(message) | ChildFailed(message) => {
      eprintln(message)
      exit_process(1)
    }
    error => {
      eprintln("Benchmark failed: \{error}")
      exit_process(1)
    }
  }
}

///|
async fn run() -> Unit {
  let args = @env.args()
  if args is [_, "--help"] {
    println(usage)
    return
  }
  if args is [_, "--resident", manifest, moon_log, moon_rss, ocrs_log, ocrs_rss] {
    compare_resident(manifest, moon_log, moon_rss, ocrs_log, ocrs_rss)
    return
  }
  if args is [_, "--layout-resident", manifest, moon_log, ocrs_log] {
    compare_resident_layout(manifest, moon_log, ocrs_log)
    return
  }
  if args
    is [_, "--layout-resident", manifest, moon_log, ocrs_log, "--exact-text"] {
    compare_resident_layout(manifest, moon_log, ocrs_log, exact_text=true)
    return
  }
  if args is [_, "--reorder-layout", moon_log] {
    reorder_resident_layout(moon_log, false, false)
    return
  }
  if args is [_, "--reorder-layout", moon_log, "--sections"] {
    reorder_resident_layout(moon_log, true, false)
    return
  }
  if args is [_, "--reorder-layout", moon_log, "--values"] {
    reorder_resident_layout(moon_log, true, true)
    return
  }
  if args
    is [
      _,
      "--layout",
      moon,
      runtime,
      det,
      rec,
      baseline,
      base_det,
      base_rec,
      manifest,
    ] {
    compare_layout(
      [moon, "--model", runtime, det, rec],
      [baseline, "--detect-model", base_det, "--rec-model", base_rec],
      manifest,
    )
    return
  }
  guard args
    is [
      _,
      moonocr,
      runtime,
      det,
      rec,
      ocrs,
      ocrs_det,
      ocrs_rec,
      image,
      transcript,
      repeats,
    ] else {
    raise BadArguments(usage)
  }
  let count = @string.parse_int(repeats)
  if count < 1 || count > 100 {
    raise BadArguments("expected 1–100 trials per image")
  }
  let moon_command = [moonocr, "--model", runtime, det, rec]
  let ocrs_command = [ocrs, "--detect-model", ocrs_det, "--rec-model", ocrs_rec]
  if image != "--manifest" {
    let sample = benchmark_case(image, @fs.read_file_to_string(transcript))
    println(
      case_json(
        sample,
        compare_case(moon_command, ocrs_command, sample, count),
        count,
      ).stringify(),
    )
    return
  }
  let items = []
  let moonbit = CorpusSummary::new()
  let baseline = CorpusSummary::new()
  let samples = load_manifest(transcript)
  for index, sample in samples {
    eprintln("[\{index + 1}/\{samples.length()}] \{sample.image}")
    let result = compare_case(moon_command, ocrs_command, sample, count)
    moonbit.add(result.moonbit)
    baseline.add(result.ocrs)
    items.push(case_json(sample, result, count))
  }
  let result : Json = {
    "cases": Json::array(items),
    "moonbit": moonbit.as_json(),
    "ocrs": baseline.as_json(),
  }
  println(result.stringify())
}
