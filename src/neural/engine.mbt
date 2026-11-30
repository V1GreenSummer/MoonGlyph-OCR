///|
pub suberror ModelError {
  InvalidModel(String)
}

///|
pub impl Show for ModelError with fn output(self, logger) {
  let InvalidModel(message) = self
  logger.write_string(message)
}

///|
struct Model {
  handle : @session.Session
  input : String
  output : String
}

///|
pub struct Engine {
  priv runtime : @raw.Runtime
  priv detector : Model
  priv recognizer : Model
  priv decoder : @vision.CtcDecoder
  priv centered_detector : Bool
  priv anchor_layout : Bool
  priv section_layout : Bool
  priv row_layout : Bool
  priv line_layout : Bool
  priv rotation : @vision.PageRotation
  priv orientation : Model?
  priv words : Bool
  priv recognizer_limit : Int32
  priv strip_height : Int32?
  priv recover_empty : Bool
  priv recover_sideways : Bool
}

///|
pub struct TextRegion {
  text : String
  bounds : @ocr.Box
  confidence : Float
  words : Array[@vision.LocatedWord]?
}

///|
pub fn TextRegion::new(
  text : String,
  bounds : @ocr.Box,
  confidence : Float,
  words? : Array[@vision.LocatedWord],
) -> TextRegion {
  { text, bounds, confidence, words }
}

///|
pub impl ToJson for TextRegion with fn to_json(self) {
  let fields : Map[String, Json] = {
    "text": ToJson::to_json(self.text),
    "bounds": self.bounds.to_json(),
    "confidence": ToJson::to_json(self.confidence),
  }
  if self.words is Some(words) {
    fields["words"] = ToJson::to_json(words)
  }
  Json::object(fields)
}

///|
pub extend TextRegion with ToJson::{to_json}

///|
fn model(handle : @session.Session) -> Model raise {
  if handle.input_count() != 1 || handle.output_count() != 1 {
    raise InvalidModel("expected a single input and output")
  }
  { handle, input: handle.input_name(0), output: handle.output_name(0), }
}

///|
/// Load a PP-OCR DB detector and a CTC recognizer. Enable centered detector
/// normalization for models trained with mean and standard deviation 0.5.
pub fn Engine::open(
  runtime_path~ : String,
  detector_path~ : String,
  recognizer_path~ : String,
  alphabet? : String,
  allowed_chars? : String,
  beam_search~ : Bool = false,
  threads~ : Int32 = 1,
  centered_detector~ : Bool = false,
  anchor_layout~ : Bool = false,
  section_layout~ : Bool = false,
  row_layout~ : Bool = false,
  line_layout~ : Bool = false,
  rotation~ : @vision.PageRotation = Unrotated,
  orientation_path? : String,
  words~ : Bool = false,
  recognizer_limit~ : Int32 = @vision.default_recognizer_limit,
  strip_height? : Int32,
  recover_empty~ : Bool = false,
  recover_sideways~ : Bool = false,
) -> Engine raise {
  if threads < 1 {
    raise InvalidModel("threads must be at least one")
  }
  if recognizer_limit < 32 || recognizer_limit > 2048 {
    raise InvalidModel("recognizer limit must be between 32 and 2048")
  }
  if strip_height is Some(height) && (height < 256 || height > 2048) {
    raise InvalidModel("strip height must be between 256 and 2048")
  }
  if orientation_path is Some(_) && rotation.degrees() != 0 {
    raise InvalidModel("use either a manual rotation or an orientation model")
  }
  let runtime = @raw.Runtime::load(runtime_path)
  errdefer (runtime.close() catch { _ => () })
  let options = @session.SessionOptions::create(runtime)
  defer (options.close() catch { _ => () })
  options.set_intra_op_threads(threads)
  options.set_inter_op_threads(1)
  options.set_graph_optimization_level(@session.All)
  let det = @session.Session::create(runtime, options, detector_path)
  errdefer (det.close() catch { _ => () })
  let rec = @session.Session::create(runtime, options, recognizer_path)
  errdefer (rec.close() catch { _ => () })
  let detector = model(det)
  let recognizer = model(rec)
  let alphabet = match alphabet {
    Some(value) => value
    None => rec.custom_metadata("character")
  }
  let labels = @vision.parse_alphabet(alphabet)
  if labels.is_empty() {
    raise InvalidModel("empty recognition alphabet")
  }
  let decoder = @vision.CtcDecoder::new(labels, allowed_chars?, beam_search~)
  let orientation = if orientation_path is Some(path) {
    let classifier = @session.Session::create(runtime, options, path)
    errdefer (classifier.close() catch { _ => () })
    Some(model(classifier))
  } else {
    None
  }
  {
    runtime,
    detector,
    recognizer,
    decoder,
    centered_detector,
    anchor_layout,
    section_layout,
    row_layout,
    line_layout,
    rotation,
    orientation,
    words,
    recognizer_limit,
    strip_height,
    recover_empty: recover_empty || recover_sideways,
    recover_sideways,
  }
}

///|
pub fn Engine::close(self : Engine) -> Unit raise {
  defer (self.runtime.close() catch { _ => () })
  defer (self.detector.handle.close() catch { _ => () })
  if self.orientation is Some(classifier) {
    defer (self.recognizer.handle.close() catch { _ => () })
    classifier.handle.close()
  } else {
    self.recognizer.handle.close()
  }
}

///|
fn infer(
  runtime : @raw.Runtime,
  model : Model,
  values : Array[Float],
  width : Int32,
  height : Int32,
) -> (Array[Int64], Array[Float]) raise {
  let input = @tensor.Tensor::from_f32(
    runtime,
    [1L, 3L, height.to_int64(), width.to_int64()],
    values,
  )
  defer (input.close() catch { _ => () })
  let outputs = model.handle.run([model.input], [input], [model.output])
  let result = outputs[0]
  defer (result.close() catch { _ => () })
  (result.shape(), result.read_f32())
}

///|
/// Decode the image, then return recognized regions in approximate reading order.
/// Optional tiles add a second detection pass for small text in large images.
/// The optional stage callback runs after decode, detector input, detector
/// inference, layout, and recognition.
pub fn Engine::recognize(
  self : Engine,
  encoded : Bytes,
  detector_limit~ : Int32 = 960,
  tile_size? : Int32,
  stage~ : (String) -> Unit = _ => (),
) -> Array[TextRegion] raise {
  let image = self.decode_input(encoded, detector_limit, tile_size, stage)
  self.recognize_source(image, detector_limit, tile_size, stage)
}

///|
/// Return an upright PNG with the boundaries of recognized regions drawn on it.
pub fn Engine::recognize_annotated(
  self : Engine,
  encoded : Bytes,
  detector_limit~ : Int32 = 960,
  tile_size? : Int32,
  stage~ : (String) -> Unit = _ => (),
) -> Bytes raise {
  let image = self.decode_input(encoded, detector_limit, tile_size, stage)
  let regions = self.recognize_source(image, detector_limit, tile_size, stage)
  let boxes = []
  for region in regions {
    match region.words {
      Some(words) =>
        for word in words {
          boxes.push(word.bounds)
        }
      None => boxes.push(region.bounds)
    }
  }
  let png = @vision.annotated_png(image, boxes)
  stage("PNG encode")
  png
}

///|
fn Engine::classify_orientation(
  self : Engine,
  classifier : Model,
  image : @image.ImageData,
) -> @vision.PageRotation raise {
  for whole_page in [false, true] {
    let sums = Array::make(4, 0.0F)
    for turns in 0..<4 {
      let input = @vision.orientation_input(image, turns, whole_page)
      let (shape, probabilities) = infer(
        self.runtime,
        classifier,
        input.values,
        input.width,
        input.height,
      )
      guard shape is [1L, 4L] &&
        @vision.add_orientation_scores(sums.mut_view(), probabilities[:], turns) else {
        raise InvalidModel(
          "expected orientation probabilities with shape [1, 4]",
        )
      }
    }
    if @vision.orientation_correction(sums[:]) is Some(correction) {
      return correction
    }
  }
  Unrotated
}

///|
fn Engine::recognize_source(
  self : Engine,
  image : @image.ImageData,
  detector_limit : Int32,
  tile_size : Int32?,
  stage : (String) -> Unit,
  table_request~ : Bool = false,
) -> Array[TextRegion] raise {
  if !table_request && @vision.is_uniform_page(image) { return [] }
  let split_form_fields = !table_request
  let correction = if self.orientation is Some(classifier) {
    let correction = self.classify_orientation(classifier, image)
    stage("page orientation (\{correction.degrees()} degrees clockwise)")
    correction
  } else {
    self.rotation
  }
  let regions = self.recognize_rotated_page(
    image, correction, detector_limit, tile_size, split_form_fields, stage,
  )
  guard self.recover_empty &&
    (regions.is_empty() || self.recover_sideways) &&
    !table_request &&
    !self.line_layout &&
    (self.section_layout || self.row_layout) &&
    correction is Unrotated &&
    self.orientation is None &&
    tile_size is None else {
    return regions
  }
  let original = rotation_evidence(regions)
  guard @vision.needs_sideways_retry(original) else { return regions }
  stage("sideways page retry")
  let (hint, probe_evidence) = if self.recover_sideways &&
    @vision.use_sideways_probe(image.width, image.height, detector_limit) {
    self.probe_sideways_direction(image, stage) catch {
      _ => {
        stage("sideways probe unavailable")
        (Unrotated, 0.0)
      }
    }
  } else {
    (Unrotated, 0.0)
  }
  let (first, second) : (@vision.PageRotation, @vision.PageRotation) = if hint is Counterclockwise {
    (Counterclockwise, Clockwise)
  } else {
    (Clockwise, Counterclockwise)
  }
  let primary = self.recognize_rotated_page(
    image, first, detector_limit, None, split_form_fields, stage,
  )
  if !(hint is Unrotated) &&
    @vision.confirms_sideways_probe(rotation_evidence(primary), probe_evidence, original) {
    stage("sideways probe confirmed")
    return primary
  }
  let secondary = self.recognize_rotated_page(
    image, second, detector_limit, None, split_form_fields, stage,
  )
  let (clockwise, counterclockwise) = if first is Clockwise {
    (primary, secondary)
  } else {
    (secondary, primary)
  }
  let recovered = match @vision.sideways_recovery_rotation(
    rotation_evidence(clockwise),
    rotation_evidence(counterclockwise),
    original~,
  ) {
    Clockwise => clockwise
    Counterclockwise => counterclockwise
    _ => regions
  }
  guard recovered.is_empty() &&
    @vision.enlarge_empty_page(image, detector_limit) is Some(enlarged) else {
    return recovered
  }
  stage("enlarged page detection retry")
  self.recognize_detection(
    enlarged, detector_limit, None, None, true, split_form_fields, stage, Unrotated,
  ).map(region => {
    ..region,
    bounds: @vision.halve_bounds(region.bounds),
    words: region.words.map(words => words.map(word => {
      word.with_bounds(@vision.halve_bounds(word.bounds))
    })),
  })
}

///|
fn Engine::probe_sideways_direction(
  self : Engine,
  image : @image.ImageData,
  stage : (String) -> Unit,
) -> (@vision.PageRotation, Double) raise {
  let bounds = @ocr.Box::new(0, 0, image.height, image.width)
  let crops = @vision.sideways_probe_crops(
    self.detect(image, bounds, @vision.sideways_probe_detector_limit, stage, rotation=Clockwise),
  )
  guard crops.length() >= 3 else { return (Unrotated, 0.0) }
  let (clockwise, clockwise_lines) = self.probe_sideways(image, crops, Clockwise)
  let (counterclockwise, counterclockwise_lines) = self.probe_sideways(
    image, @vision.opposite_sideways_probe_crops(image, crops, frame=Clockwise), Counterclockwise,
  )
  stage("sideways direction probe")
  let hint = @vision.sideways_probe_rotation(
    clockwise, clockwise_lines, counterclockwise, counterclockwise_lines,
  )
  (hint, clockwise.max(counterclockwise))
}

///|
fn Engine::probe_sideways(
  self : Engine,
  page : @image.ImageData,
  crops : Array[@vision.TextCrop],
  rotation : @vision.PageRotation,
) -> (Double, Int32) raise {
  let mut score = 0.0
  let mut lines = 0
  for crop in crops {
    let (text, confidence, _) = self.read_region(page, crop, probe=true, rotation~)
    if @vision.keep_recovered_region(text, confidence) {
      score += @vision.recovery_evidence(text, confidence)
      lines += 1
    }
  }
  (score, lines)
}

///|
fn rotation_evidence(regions : Array[TextRegion]) -> Double {
  regions.iter().fold(init=0.0, (score, region) => {
    score + @vision.recovery_evidence(region.text, region.confidence)
  })
}

///|
fn Engine::recognize_rotated_page(
  self : Engine,
  image : @image.ImageData,
  rotation : @vision.PageRotation,
  detector_limit : Int32,
  tile_size : Int32?,
  split_form_fields : Bool,
  stage : (String) -> Unit,
) -> Array[TextRegion] raise {
  if !(rotation is Unrotated) {
    stage("page rotation")
  }
  let regions = self.recognize_page(
    image, detector_limit, tile_size, split_form_fields, stage, rotation,
  )
  if rotation is Unrotated {
    return regions
  }
  regions.map(region => {
    ..region,
    bounds: rotation.source_bounds(image, region.bounds),
    words: region.words.map(words => {
      words.map(word => {
        word.with_bounds(rotation.source_bounds(image, word.bounds))
      })
    }),
  })
}

///|
fn Engine::decode_input(
  self : Engine,
  encoded : Bytes,
  detector_limit : Int32,
  tile_size : Int32?,
  stage : (String) -> Unit,
) -> @image.ImageData raise {
  if detector_limit < 32 || detector_limit > 2048 {
    raise InvalidModel("detector limit must be between 32 and 2048")
  }
  if tile_size is Some(size) && (size < 256 || size > 2048) {
    raise InvalidModel("tile size must be between 256 and 2048")
  }
  if self.strip_height is Some(height) {
    if height > detector_limit {
      raise InvalidModel("strip height must not exceed the detector limit")
    }
    if tile_size is Some(_) {
      raise InvalidModel("choose either strip detection or tiles")
    }
  }
  let image = @vision.decode_page(encoded)
  stage("decode")
  image
}

///|
fn Engine::recognize_page(
  self : Engine,
  image : @image.ImageData,
  detector_limit : Int32,
  tile_size : Int32?,
  split_form_fields : Bool,
  stage : (String) -> Unit,
  rotation : @vision.PageRotation,
) -> Array[TextRegion] raise {
  let regions = self.recognize_detection(
    image, detector_limit, tile_size, self.strip_height, false, split_form_fields, stage, rotation,
  )
  if !self.recover_empty || !regions.is_empty() {
    return regions
  }
  let (_, height) = rotation.oriented_size(image)
  let retried = if @vision.empty_detection_retry(
      detector_limit, self.strip_height.unwrap_or(0), height, tile_size.unwrap_or(0),
    ) is Some((limit, strip)) {
    stage("empty detection retry")
    self.recognize_detection(
      image, limit, None, if strip == 0 { None } else { Some(strip) }, true, split_form_fields, stage, rotation,
    )
  } else {
    regions
  }
  if self.line_layout && retried.is_empty() {
    stage("line recognition retry")
    let crop = @vision.whole_line_crop(image, rotation~)
    let (text, confidence, words) = self.read_region(image, crop, rotation~)
    if @vision.keep_recovered_region(text, confidence) {
      return [{ text, bounds: crop.text_bounds(), confidence, words, }]
    }
  }
  retried
}

///|
fn Engine::recognize_detection(
  self : Engine,
  image : @image.ImageData,
  detector_limit : Int32,
  tile_size : Int32?,
  strip_height : Int32?,
  recovering : Bool,
  split_form_fields : Bool,
  stage : (String) -> Unit,
  rotation : @vision.PageRotation,
) -> Array[TextRegion] raise {
  let (width, height) = rotation.oriented_size(image)
  let page = @ocr.Box::new(0, 0, width, height)
  let crops = match strip_height {
    Some(strip) if strip < height =>
      self.detect_strips(image, strip, detector_limit, stage, rotation)
    _ => self.detect(image, page, detector_limit, stage, rotation~)
  }
  let anchor_count = if self.anchor_layout {
    Some(crops.length())
  } else {
    None
  }
  if tile_size is Some(size) && size < width.max(height) {
    for tile in @vision.detection_tiles(width, height, size) {
      let candidates = self.detect(image, tile.window, detector_limit, stage, rotation~)
      @vision.merge_tile_crops(crops, tile, candidates)
    }
  }
  let ordered = @vision.reading_order_by(
    crops,
    crop => crop.bounds,
    anchor_count?,
  )
  stage("layout")
  let regions : Array[TextRegion] = []
  let slopes = []
  for crop in ordered {
    let locate_fields = split_form_fields && !recovering && self.row_layout &&
      crop.can_split_form_fields()
    let (text, confidence, words) = self.read_region(image, crop, locate_words=locate_fields, rotation~)
    if text == "" || confidence < 0.45F ||
      (recovering && !@vision.keep_recovered_region(text, confidence)) {
      continue
    }
    let fragments = if locate_fields && words is Some(words) {
      crop.split_form_fields(text, words)
    } else {
      []
    }
    let previous = regions.length()
    if fragments.is_empty() {
      regions.push({
        text,
        bounds: crop.text_bounds(),
        confidence,
        words: if self.words { words } else { None },
      })
    } else {
      for (text, bounds, located) in fragments {
        regions.push({
          text,
          bounds,
          confidence,
          words: if self.words { Some(located) } else { None },
        })
      }
    }
    if (self.section_layout || self.row_layout) && !self.line_layout {
      for _ in previous..<regions.length() {
        slopes.push(crop.baseline_slope())
      }
    }
  }
  stage("recognition")
  if self.line_layout {
    @vision.line_order_by(regions, region => region.bounds)
  } else if self.row_layout {
    @vision.row_order_with_slope_by(
      Array::makei(regions.length(), index => index),
      index => regions[index].bounds,
      index => slopes[index],
    ).map(index => regions[index])
  } else if self.section_layout {
    let ordered = @vision.sectioned_order_by(
      Array::makei(regions.length(), index => index),
      index => regions[index].bounds,
      text=index => regions[index].text,
      baseline_slope=index => slopes[index],
    ).map(index => regions[index])
    stage("section layout")
    ordered
  } else {
    regions
  }
}

///|
fn Engine::detect(
  self : Engine,
  image : @image.ImageData,
  area : @ocr.Box,
  detector_limit : Int32,
  stage : (String) -> Unit,
  rotation~ : @vision.PageRotation = Unrotated,
) -> Array[@vision.TextCrop] raise {
  let (width, height, probabilities) = self.detect_map(
    image, area, detector_limit, stage, rotation~,
  )
  @vision.text_crops_view(
    probabilities[:],
    width~,
    height~,
    image_width=area.right - area.left,
    image_height=area.bottom - area.top,
  )
}

///|
fn Engine::detect_map(
  self : Engine,
  image : @image.ImageData,
  area : @ocr.Box,
  detector_limit : Int32,
  stage : (String) -> Unit,
  rotation~ : @vision.PageRotation = Unrotated,
) -> (Int32, Int32, Array[Float]) raise {
  let input = @vision.detector_input(
    image,
    area,
    detector_limit,
    self.centered_detector,
    rotation~,
  )
  stage("detector input")
  let (shape, probabilities) = infer(
    self.runtime,
    self.detector,
    input.values,
    input.width,
    input.height,
  )
  stage("detector inference")
  match shape {
    [1L, 1L, map_height, map_width] if map_width > 0L &&
      map_width <= 2048L &&
      map_height > 0L &&
      map_height <= 2048L &&
      map_width * map_height == probabilities.length().to_int64() =>
      (map_width.to_int(), map_height.to_int(), probabilities)
    _ => raise InvalidModel("expected a DB detector output [1, 1, H, W]")
  }
}

///|
fn Engine::detect_strips(
  self : Engine,
  image : @image.ImageData,
  strip_height : Int32,
  detector_limit : Int32,
  stage : (String) -> Unit,
  rotation : @vision.PageRotation,
) -> Array[@vision.TextCrop] raise {
  let (page_width, page_height) = rotation.oriented_size(image)
  let mut mosaic = None
  for strip in @vision.detection_strips(page_width, page_height, strip_height) {
    let (width, height, probabilities) = self.detect_map(
      image,
      strip.window,
      detector_limit,
      stage,
      rotation~,
    )
    let page = mosaic.unwrap_or_else(() => {
      @vision.DetectionMosaic::new(page_width, page_height, width)
    })
    if !page.add(strip, width, height, probabilities[:]) {
      raise InvalidModel("inconsistent strip detector output")
    }
    mosaic = Some(page)
  }
  if mosaic is Some(page) {
    page.crops()
  } else {
    []
  }
}

///|
fn Engine::read_region(
  self : Engine,
  image : @image.ImageData,
  crop : @vision.TextCrop,
  locate_words~ : Bool = false,
  probe~ : Bool = false,
  rotation~ : @vision.PageRotation = Unrotated,
) -> (String, Float, Array[@vision.LocatedWord]?) raise {
  let width_limit = if probe {
    self.recognizer_limit.min(@vision.sideways_probe_recognizer_limit)
  } else {
    self.recognizer_limit
  }
  let input = @vision.recognizer_input(
    image,
    crop,
    width_limit~,
    rotation~,
  )
  let (shape, probabilities) = infer(
    self.runtime,
    self.recognizer,
    input.values,
    input.width,
    input.height,
  )
  match shape {
    [1L, _, classes] if classes > 0L && classes <= 2_147_483_647L => {
      if !probe && (self.words || locate_words) {
        if self.decoder.decode_words(
            probabilities[:],
            classes.to_int(),
            crop,
            image~,
            width_limit~,
            rotation~,
          )
          is Some((text, confidence, words)) {
          return (text, confidence, Some(words))
        }
      } else if self.decoder.decode(probabilities[:], classes.to_int())
        is Some((text, confidence)) {
        return (text, confidence, None)
      }
      raise InvalidModel(
        "recognizer has \{classes} classes for \{self.decoder.label_count()} labels",
      )
    }
    _ =>
      raise InvalidModel("expected a CTC recognizer output [1, time, classes]")
  }
}
