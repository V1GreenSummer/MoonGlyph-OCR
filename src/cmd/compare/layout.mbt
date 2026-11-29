///|
priv struct LayoutTotals {
  mut references : Int64
  mut predictions : Int64
  mut matches : Int64
  mut ordered_pairs : Int64
  mut matched_pairs : Int64
}

///|
fn LayoutTotals::new() -> Self {
  {
    references: 0L,
    predictions: 0L,
    matches: 0L,
    ordered_pairs: 0L,
    matched_pairs: 0L,
  }
}

///|
fn LayoutTotals::add(self : Self, score : @metrics.LayoutScore) -> Unit {
  self.references += score.references.to_int64()
  self.predictions += score.predictions.to_int64()
  self.matches += score.matches.to_int64()
  self.ordered_pairs += score.ordered_pairs
  self.matched_pairs += score.matched_pairs
}

///|
fn LayoutTotals::as_json(self : Self) -> Json {
  {
    "references": ToJson::to_json(self.references.to_double()),
    "predictions": ToJson::to_json(self.predictions.to_double()),
    "matches": ToJson::to_json(self.matches.to_double()),
    "ordered_pairs": ToJson::to_json(self.ordered_pairs.to_double()),
    "matched_pairs": ToJson::to_json(self.matched_pairs.to_double()),
  }
}

///|
fn vertex_bounds(line : Json) -> @ocr.Box raise BenchmarkError {
  guard line is { "vertices": Array(vertices), .. } && vertices.length() >= 3 else {
    raise BadArguments("each layout line requires at least three vertices")
  }
  let mut left = 1_000_000
  let mut top = 1_000_000
  let mut right = -1_000_000
  let mut bottom = -1_000_000
  for vertex in vertices {
    guard vertex is [Number(x, ..), Number(y, ..)] &&
      x.abs() <= 1_000_000.0 &&
      y.abs() <= 1_000_000.0 else {
      raise BadArguments("invalid polygon coordinates")
    }
    left = left.min(x.floor().to_int())
    right = right.max(x.ceil().to_int())
    top = top.min(y.floor().to_int())
    bottom = bottom.max(y.ceil().to_int())
  }
  @ocr.Box::new(left, top, right, bottom)
}

///|
fn moon_boxes(lines : Array[Json]) -> Array[@ocr.Box] raise BenchmarkError {
  let boxes : Array[@ocr.Box] = []
  for line in lines {
    guard line
      is {
        "bounds": {
          "left": Number(left, ..),
          "top": Number(top, ..),
          "right": Number(right, ..),
          "bottom": Number(bottom, ..),
          ..
        },
        ..
      } else {
      raise BadArguments("expected a MoonGlyph OCR region with bounds")
    }
    boxes.push(
      @ocr.Box::new(
        left.to_int(),
        top.to_int(),
        right.to_int(),
        bottom.to_int(),
      ),
    )
  }
  boxes
}

///|
fn reorder_resident_layout(
  moon_log : String,
  sections : Bool,
  values : Bool,
) -> Unit raise {
  for record in load_resident_log(moon_log) {
    guard record.regions is Some(regions) else {
      raise BadArguments("missing resident layout regions for \{record.image}")
    }
    let boxes = moon_boxes(regions)
    let texts = regions.map(region => {
      guard region is { "text": String(line), .. } else {
        raise BadArguments("missing text in region for \{record.image}")
      }
      line
    })
    let items = Array::makei(boxes.length(), index => index)
    let indices = if values {
      @vision.sectioned_order_by(items, index => boxes[index], text=index => {
        texts[index]
      })
    } else if sections {
      @vision.sectioned_order_by(items, index => boxes[index])
    } else {
      @vision.reading_order_by(items, index => boxes[index])
    }
    let result : Json = {
      "image": ToJson::to_json(record.image),
      "text": ToJson::to_json(indices.map(index => texts[index]).join("\n")),
      "regions": Json::array(indices.map(index => regions[index])),
      "elapsed_ms": Json::array(record.elapsed_ms.map(_ => ToJson::to_json(0))),
    }
    println(result.stringify())
  }
}

///|
fn ocrs_boxes(text : String) -> Array[@ocr.Box] raise {
  guard @json.parse(text) is { "paragraphs": Array(paragraphs), .. } else {
    raise BadArguments("expected Ocrs layout JSON")
  }
  let boxes : Array[@ocr.Box] = []
  for paragraph in paragraphs {
    guard paragraph is { "lines": Array(lines), .. } else {
      raise BadArguments("invalid Ocrs paragraph")
    }
    for line in lines {
      boxes.push(vertex_bounds(line))
    }
  }
  boxes
}

///|
fn load_layout_cases(manifest : String) -> Array[(String, Array[Json])] raise {
  guard @json.parse(@fs.read_file_to_string(manifest)) is Array(entries) &&
    !entries.is_empty() else {
    raise BadArguments("expected layout manifest array")
  }
  let cases = []
  for entry in entries {
    guard entry is { "image": String(image), "lines": Array(lines), .. } else {
      raise BadArguments("layout case requires image and lines")
    }
    cases.push((image, lines))
  }
  cases
}

///|
priv struct LayoutComparison {
  moonbit : LayoutTotals
  ocrs : LayoutTotals
  mut shared_pairs : Int64
  mut moon_shared_ordered : Int64
  mut ocrs_shared_ordered : Int64
}

///|
fn LayoutComparison::new() -> Self {
  {
    moonbit: LayoutTotals::new(),
    ocrs: LayoutTotals::new(),
    shared_pairs: 0L,
    moon_shared_ordered: 0L,
    ocrs_shared_ordered: 0L,
  }
}

///|
fn LayoutComparison::add(
  self : Self,
  references : Array[@ocr.Box],
  moon : Array[@ocr.Box],
  ocrs : Array[@ocr.Box],
  moon_compatible? : (Int32, Int32) -> Bool,
  ocrs_compatible? : (Int32, Int32) -> Bool,
) -> Unit {
  let scores = @metrics.compare_layout_order(
    references[:],
    moon[:],
    ocrs[:],
    first_compatible?=moon_compatible,
    second_compatible?=ocrs_compatible,
  )
  self.moonbit.add(scores.first)
  self.ocrs.add(scores.second)
  self.shared_pairs += scores.shared_pairs
  self.moon_shared_ordered += scores.first_shared_ordered
  self.ocrs_shared_ordered += scores.second_shared_ordered
}

///|
fn LayoutComparison::fields(self : Self) -> Map[String, Json] {
  {
    "moonbit": self.moonbit.as_json(),
    "ocrs": self.ocrs.as_json(),
    "shared_order": {
      "pairs": ToJson::to_json(self.shared_pairs.to_double()),
      "moonbit_ordered": ToJson::to_json(self.moon_shared_ordered.to_double()),
      "ocrs_ordered": ToJson::to_json(self.ocrs_shared_ordered.to_double()),
    },
  }
}

///|
fn LayoutComparison::print(
  self : Self,
  images : Int32,
  exact? : LayoutComparison,
) -> Unit {
  let result = self.fields()
  result["images"] = ToJson::to_json(images)
  if exact is Some(scores) {
    result["exact_text"] = Json::object(scores.fields())
  }
  println(Json::object(result).stringify())
}

///|
async fn compare_layout(
  moon : Array[String],
  ocrs : Array[String],
  manifest : String,
) -> Unit {
  let cases = load_layout_cases(manifest)
  let comparison = LayoutComparison::new()
  for sample in cases {
    let (image, references) = sample
    guard @json.parse(measure(moon + [image, "--json"]).transcript)
      is Array(regions) else {
      raise BadArguments("expected MoonGlyph OCR layout JSON")
    }
    comparison.add(
      references.map(vertex_bounds),
      moon_boxes(regions),
      ocrs_boxes(measure(ocrs + [image, "--json"]).transcript),
    )
  }
  comparison.print(cases.length())
}

///|
fn compare_resident_layout(
  manifest : String,
  moon_log : String,
  ocrs_log : String,
  exact_text~ : Bool = false,
) -> Unit raise {
  let cases = load_layout_cases(manifest)
  let moon = load_resident_log(moon_log)
  let ocrs = load_resident_log(ocrs_log)
  guard moon.length() == cases.length() && ocrs.length() == cases.length() else {
    raise BadArguments("resident layout logs must cover all manifest cases")
  }
  let comparison = LayoutComparison::new()
  let exact = LayoutComparison::new()
  for index, sample in cases {
    let (image, references) = sample
    guard moon[index].image == image && ocrs[index].image == image else {
      raise BadArguments("resident layout case mismatch for \{image}")
    }
    guard moon[index].regions is Some(moon_regions) &&
      ocrs[index].regions is Some(ocrs_regions) else {
      raise BadArguments(
        "missing resident layout regions for \{image}; set OCR_BENCH_LAYOUT=1",
      )
    }
    let reference_boxes = references.map(vertex_bounds)
    let moon_bounds = moon_boxes(moon_regions)
    let ocrs_bounds = ocrs_regions.map(vertex_bounds)
    comparison.add(reference_boxes, moon_bounds, ocrs_bounds)
    if exact_text {
      let truth = region_texts(references, image)
      let moon_words = region_texts(moon_regions, image)
      let ocrs_words = region_texts(ocrs_regions, image)
      exact.add(
        reference_boxes,
        moon_bounds,
        ocrs_bounds,
        moon_compatible=(i, j) => truth[i] == moon_words[j],
        ocrs_compatible=(i, j) => truth[i] == ocrs_words[j],
      )
    }
  }
  comparison.print(
    cases.length(),
    exact?=if exact_text { Some(exact) } else { None },
  )
}

///|
fn region_texts(
  regions : Array[Json],
  image : String,
) -> Array[String] raise BenchmarkError {
  regions.map(region => {
    guard region is { "text": String(text), .. } else {
      raise BadArguments("missing word text for \{image}")
    }
    text.trim().to_owned()
  })
}
