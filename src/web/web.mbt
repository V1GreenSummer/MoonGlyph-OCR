///|
#external
pub type FloatBuffer

///|
#external
pub type JsInput

///|
extern "js" fn make_input(
  size : Int32,
  width : Int32,
  height : Int32,
) -> JsInput =
  #| (size, width, height) => ({ data: new Float32Array(size), dims: [1, 3, height, width] })

///|
extern "js" fn input_values(input : JsInput) -> FixedArray[Float] =
  #| input => input.data

///|
// On JS, FixedArray indexing and slicing also work with a Float32Array.
extern "js" fn borrow_floats(data : FloatBuffer) -> FixedArray[Float] =
  #| data => data

///|
fn allocate_input(
  width : Int32,
  height : Int32,
) -> (JsInput, MutArrayView[Float]) {
  let result = make_input(width * height * 3, width, height)
  (result, input_values(result).mut_view())
}

///|
#export_name("tableInput")
pub fn table_input(page : @image.ImageData) -> JsInput {
  let size = @vision.table_input_size
  let (input, destination) = allocate_input(size, size)
  let values = @vision.table_input(page)
  for i, value in values {
    destination[i] = value
  }
  input
}

///|
extern "js" fn invalid_table(message : String) -> @vision.TableLayout =
  #| message => { throw Object.assign(new Error(message), { name: "TableDecodeError" }); }

///|
#export_name("tableSequenceLimitError")
pub fn table_sequence_limit_error() -> String {
  @vision.table_sequence_limit_error
}

///|
#export_name("tableSequenceLimit")
pub fn table_sequence_limit(metadata : String) -> Int {
  @vision.table_sequence_limit(metadata)
}

///|
#export_name("tableRecoverySplits")
pub fn table_recovery_splits(page : @image.ImageData) -> FixedArray[Int] {
  FixedArray::from_array(@vision.table_recovery_splits(page))
}

///|
extern "js" fn invalid_table_split(message : String) -> FixedArray[@image.ImageData] =
  #| message => { throw Object.assign(new Error(message), { name: "TableDecodeError" }); }

///|
#export_name("cropTableSegments")
pub fn crop_table_segments(page : @image.ImageData, split : Int) -> FixedArray[@image.ImageData] {
  let (upper, lower) = @vision.crop_table_segments(page, split) catch {
    @vision.InvalidTable(message) => return invalid_table_split(message)
  }
  [upper, lower]
}

///|
#export_name("stretchTableForRecovery")
pub fn stretch_table_for_recovery(page : @image.ImageData) -> @image.ImageData {
  @vision.stretch_table_for_recovery(page).unwrap_or(page)
}

///|
#export_name("restoreStretchedTable")
pub fn restore_stretched_table(
  layout : @vision.TableLayout,
  page : @image.ImageData,
  stretched : @image.ImageData,
) -> @vision.TableLayout {
  layout.restore_stretched_table(page.height, stretched.height) catch {
    @vision.InvalidTable(message) => invalid_table(message)
  }
}

///|
#export_name("joinTableSegments")
pub fn join_table_segments(
  upper : @vision.TableLayout,
  lower : @vision.TableLayout,
  split : Int,
) -> @vision.TableLayout {
  @vision.join_table_segments(upper, lower, split) catch {
    @vision.InvalidTable(message) => invalid_table(message)
  }
}

///|
#export_name("tableDetectorInput")
pub fn table_detector_input(page : @image.ImageData, profile : @vision.TableDetectorProfile) -> JsInput {
  let (width, height) = profile.size()
  let (input, destination) = allocate_input(width, height)
  @vision.table_detection_input(page, destination, profile~)
  input
}

///|
extern "js" fn invalid_table_detector() -> @vision.TableDetectorProfile =
  #| () => { throw new Error("Expected PP-DocLayout-S or PicoDet_layout_1x_table"); }

///|
#export_name("tableDetectorProfile")
pub fn table_detector_profile(height : Int, width : Int) -> @vision.TableDetectorProfile {
  match @vision.table_detector_profile(height, width) {
    Some(profile) => profile
    None => invalid_table_detector()
  }
}

///|
#export_name("tableDetectorScale")
pub fn table_detector_scale(page : @image.ImageData, profile : @vision.TableDetectorProfile) -> FixedArray[Float] {
  FixedArray::from_array(@vision.table_detection_scale(page.width, page.height, profile~))
}

///|
#export_name("decodeTableDetections")
pub fn decode_table_detections(page : @image.ImageData, data : FloatBuffer, profile : @vision.TableDetectorProfile) -> String {
  let detections = @vision.decode_table_detections(
    borrow_floats(data)[:], page.width, page.height, profile~,
  )
  Json::array(detections.map(detection => Json::object({
    "bounds": detection.bounds.to_json(),
    "confidence": ToJson::to_json(detection.confidence),
    "crop": detection.recognition_bounds(page.width, page.height).to_json(),
  }))).stringify()
}

///|
#export_name("isTableAlphabet")
pub fn is_table_alphabet(labels : Array[String]) -> Bool {
  @vision.is_table_alphabet(labels)
}

///|
#export_name("decodeTable")
pub fn decode_table(
  page : @image.ImageData,
  probabilities : FloatBuffer,
  coordinates : FloatBuffer,
  labels : Array[String],
  texts : FixedArray[String],
  boxes : FixedArray[FixedArray[Int]],
  image_coordinates : Bool,
  left : Int32,
  top : Int32,
) -> String {
  serialize_table(
    decode_table_layout(
      page, probabilities, coordinates, labels, image_coordinates,
      @vision.legacy_table_sequence_limit,
    ),
    texts, boxes, left, top, 1,
  )
}

///|
#export_name("decodeTableLayout")
pub fn decode_table_layout(
  page : @image.ImageData,
  probabilities : FloatBuffer,
  coordinates : FloatBuffer,
  labels : Array[String],
  image_coordinates : Bool,
  sequence_limit : Int,
) -> @vision.TableLayout {
  @vision.decode_table(
    borrow_floats(probabilities)[:],
    borrow_floats(coordinates)[:],
    labels,
    width=page.width,
    height=page.height,
    image_coordinates~,
    sequence_limit~,
  ) catch {
    @vision.InvalidTable(message) => invalid_table(message)
  }
}

///|
#external
pub type TableTextImage

///|
extern "js" fn make_table_text_image(
  page : @image.ImageData,
  scale : Int,
) -> TableTextImage =
  #| (page, scale) => ({ page, scale })

///|
#export_name("prepareTableTextImage")
pub fn prepare_table_text_image(
  layout : @vision.TableLayout,
  page : @image.ImageData,
) -> TableTextImage {
  let (text_page, scale) = layout.prepare_text_image(page)
  make_table_text_image(text_page, scale)
}

///|
#export_name("serializeTable")
pub fn serialize_table(
  layout : @vision.TableLayout,
  texts : FixedArray[String],
  boxes : FixedArray[FixedArray[Int]],
  left : Int,
  top : Int,
  scale : Int,
) -> String {
  let words = []
  for index, text in texts {
    let rectangle = boxes[index]
    let bounds = @ocr.Box::new(rectangle[0], rectangle[1], rectangle[2], rectangle[3])
    words.push((text, @vision.table_text_source_bounds(bounds, scale)))
  }
  layout.with_text(words).translate(left, top).to_json().stringify()
}

///|
#export_name("decodePage")
pub fn decode_page(encoded : Bytes) -> @image.ImageData {
  @vision.decode_page(encoded) catch {
    error => invalid_page(error.to_string())
  }
}

///|
extern "js" fn invalid_page(message : String) -> @image.ImageData =
  #| message => { throw new Error(message); }

///|
extern "js" fn invalid_table_region(message : String) -> @image.ImageData =
  #| message => { throw new RangeError(message); }

///|
#export_name("cropTableRegion")
pub fn crop_table_region(
  page : @image.ImageData,
  left : Int32,
  top : Int32,
  right : Int32,
  bottom : Int32,
) -> @image.ImageData {
  @vision.crop_table_region(page, @ocr.Box::new(left, top, right, bottom)) catch {
    @vision.InvalidTable(message) => invalid_table_region(message)
  }
}

///|
#export_name("rgbaPage")
pub fn rgba_page(
  data : Bytes,
  width : Int32,
  height : Int32,
) -> @image.ImageData {
  { data, width, height, }
}

///|
extern "js" fn invalid_rotation() -> @vision.PageRotation =
  #| () => { throw new RangeError("Page rotation must be 0, 90, 180, or 270"); }

///|
#export_name("rotatePage")
pub fn rotate_page(
  page : @image.ImageData,
  degrees : Int32,
) -> @image.ImageData {
  let rotation = @vision.PageRotation::from_degrees(degrees).unwrap_or_else(
    invalid_rotation,
  )
  rotation.apply(page)
}

///|
#export_name("sourceBounds")
pub fn source_bounds(
  page : @image.ImageData,
  degrees : Int32,
  left : Int32,
  top : Int32,
  right : Int32,
  bottom : Int32,
) -> FixedArray[Int32] {
  let rotation = @vision.PageRotation::from_degrees(degrees).unwrap_or_else(
    invalid_rotation,
  )
  let box = rotation.source_bounds(
    page,
    @ocr.Box::new(left, top, right, bottom),
  )
  [box.left, box.top, box.right, box.bottom]
}

///|
#export_name("orientationInput")
pub fn orientation_input(
  page : @image.ImageData,
  turns : Int32,
  whole_page : Bool,
) -> JsInput {
  @vision.build_orientation_input(page, turns, whole_page, allocate_input)
}

///|
#export_name("addOrientationScores")
pub fn add_orientation_scores(
  sums : FloatBuffer,
  probabilities : FloatBuffer,
  turns : Int32,
) -> Bool {
  @vision.add_orientation_scores(
    borrow_floats(sums).mut_view(),
    borrow_floats(probabilities)[:],
    turns,
  )
}

///|
#export_name("orientationCorrection")
pub fn orientation_correction(sums : FloatBuffer) -> Int32 {
  match @vision.orientation_correction(borrow_floats(sums)[:]) {
    Some(rotation) => rotation.degrees()
    None => -1
  }
}

///|
fn sampling_rotation(degrees : Int32) -> @vision.PageRotation {
  @vision.PageRotation::from_degrees(degrees).unwrap_or(Unrotated)
}

///|
#export_name("wholeLineCrop")
pub fn whole_line_crop(page : @image.ImageData, degrees : Int32) -> @vision.TextCrop {
  @vision.whole_line_crop(page, rotation=sampling_rotation(degrees))
}

///|
#export_name("pageBounds")
pub fn page_bounds(page : @image.ImageData, degrees : Int32) -> @ocr.Box {
  let (width, height) = sampling_rotation(degrees).oriented_size(page)
  @ocr.Box::new(0, 0, width, height)
}

///|
#export_name("emptyDetectionRetry")
pub fn empty_detection_retry(
  page : @image.ImageData,
  limit : Int32,
  strip : Int32,
  tile : Int32,
  degrees : Int32,
) -> FixedArray[Int32] {
  let (_, height) = sampling_rotation(degrees).oriented_size(page)
  match @vision.empty_detection_retry(limit, strip, height, tile) {
    Some((next_limit, next_strip)) => [next_limit, next_strip]
    None => []
  }
}

///|
#export_name("isUniformPage")
pub fn is_uniform_page(page : @image.ImageData) -> Bool {
  @vision.is_uniform_page(page)
}

///|
#export_name("enlargeEmptyPage")
pub fn enlarge_empty_page(page : @image.ImageData, limit : Int32) -> @image.ImageData {
  @vision.enlarge_empty_page(page, limit).unwrap_or(page)
}

///|
#export_name("keepRecoveredRegion")
pub fn keep_recovered_region(text : String, confidence : Float) -> Bool {
  @vision.keep_recovered_region(text, confidence)
}

///|
#export_name("recoveryEvidence")
pub fn recovery_evidence(text : String, confidence : Float) -> Double {
  @vision.recovery_evidence(text, confidence)
}

///|
#export_name("sidewaysRecoveryRotation")
pub fn sideways_recovery_rotation(
  clockwise : Double,
  counterclockwise : Double,
  original : Double,
) -> Int32 {
  @vision.sideways_recovery_rotation(clockwise, counterclockwise, original~).degrees()
}

///|
#export_name("needsSidewaysRetry")
pub fn needs_sideways_retry(evidence : Double) -> Bool {
  @vision.needs_sideways_retry(evidence)
}

///|
#export_name("useSidewaysProbe")
pub fn use_sideways_probe(page : @image.ImageData, detector_limit : Int32) -> Bool {
  @vision.use_sideways_probe(page.width, page.height, detector_limit)
}

///|
#export_name("sidewaysProbeDetectorLimit")
pub fn sideways_probe_detector_limit() -> Int32 {
  @vision.sideways_probe_detector_limit
}

///|
#export_name("sidewaysProbeRecognizerLimit")
pub fn sideways_probe_recognizer_limit() -> Int32 {
  @vision.sideways_probe_recognizer_limit
}

///|
#export_name("sidewaysProbeCrops")
pub fn sideways_probe_crops(crops : Array[@vision.TextCrop]) -> FixedArray[@vision.TextCrop] {
  let sample = @vision.sideways_probe_crops(crops)
  FixedArray::makei(sample.length(), index => sample[index])
}

///|
#export_name("oppositeSidewaysProbeCrops")
pub fn opposite_sideways_probe_crops(
  page : @image.ImageData,
  crops : FixedArray[@vision.TextCrop],
) -> FixedArray[@vision.TextCrop] {
  let mapped = @vision.opposite_sideways_probe_crops(page, Array::makei(crops.length(), index => crops[index]))
  FixedArray::makei(mapped.length(), index => mapped[index])
}

///|
#export_name("oppositeRotatedProbeCrops")
pub fn opposite_rotated_probe_crops(
  page : @image.ImageData,
  crops : FixedArray[@vision.TextCrop],
) -> FixedArray[@vision.TextCrop] {
  let sample = Array::makei(crops.length(), index => crops[index])
  let mapped = @vision.opposite_sideways_probe_crops(page, sample, frame=Clockwise)
  FixedArray::makei(mapped.length(), index => mapped[index])
}

///|
#export_name("clockwisePageBounds")
pub fn clockwise_page_bounds(page : @image.ImageData) -> @ocr.Box {
  @ocr.Box::new(0, 0, page.height, page.width)
}

///|
#export_name("sidewaysProbeRotation")
pub fn sideways_probe_rotation(a : Double, a_lines : Int32, b : Double, b_lines : Int32) -> Int32 {
  @vision.sideways_probe_rotation(a, a_lines, b, b_lines).degrees()
}

///|
#export_name("confirmsSidewaysProbe")
pub fn confirms_sideways_probe(full : Double, probe : Double, original : Double) -> Bool {
  @vision.confirms_sideways_probe(full, probe, original)
}

///|
#export_name("pageTiles")
pub fn page_tiles(
  page : @image.ImageData,
  size : Int32,
  degrees : Int32,
) -> FixedArray[@vision.DetectionTile] {
  let (width, height) = sampling_rotation(degrees).oriented_size(page)
  if size <= 0 || width.max(height) <= size {
    []
  } else {
    let tiles = @vision.detection_tiles(width, height, size)
    FixedArray::makei(tiles.length(), index => tiles[index])
  }
}

///|
#export_name("tileBounds")
pub fn tile_bounds(tile : @vision.DetectionTile) -> @ocr.Box {
  tile.window
}

///|
#export_name("pageStrips")
pub fn page_strips(
  page : @image.ImageData,
  height : Int32,
  degrees : Int32,
) -> FixedArray[@vision.DetectionTile] {
  let (page_width, page_height) = sampling_rotation(degrees).oriented_size(page)
  let strips = @vision.detection_strips(page_width, page_height, height)
  FixedArray::makei(strips.length(), index => strips[index])
}

///|
extern "js" fn allocate_probabilities(size : Int32) -> FixedArray[Float] =
  #| size => new Float32Array(size)

///|
#export_name("newDetectionMosaic")
pub fn new_detection_mosaic(
  page : @image.ImageData,
  width : Int32,
  degrees : Int32,
) -> @vision.DetectionMosaic {
  let (page_width, page_height) = sampling_rotation(degrees).oriented_size(page)
  @vision.DetectionMosaic::new(
    page_width,
    page_height,
    width,
    allocate=allocate_probabilities,
  )
}

///|
#export_name("addDetectionStrip")
pub fn add_detection_strip(
  mosaic : @vision.DetectionMosaic,
  strip : @vision.DetectionTile,
  width : Int32,
  height : Int32,
  data : FloatBuffer,
) -> Bool {
  mosaic.add(strip, width, height, borrow_floats(data)[:])
}

///|
#export_name("detectionMosaicCrops")
pub fn detection_mosaic_crops(
  mosaic : @vision.DetectionMosaic,
) -> Array[@vision.TextCrop] {
  mosaic.crops()
}

///|
#export_name("detectorInput")
pub fn detector_input(
  page : @image.ImageData,
  area : @ocr.Box,
  limit : Int32,
  centered : Bool,
  degrees : Int32,
) -> JsInput {
  @vision.build_detector_input(
    page, area, limit, centered, allocate_input, rotation=sampling_rotation(degrees),
  )
}

///|
#export_name("clockwiseDetectorInput")
pub fn clockwise_detector_input(
  page : @image.ImageData,
  area : @ocr.Box,
  limit : Int32,
  centered : Bool,
) -> JsInput {
  @vision.build_detector_input(page, area, limit, centered, allocate_input, rotation=Clockwise)
}

///|
#export_name("detectorCrops")
pub fn detector_crops(
  area : @ocr.Box,
  width : Int32,
  height : Int32,
  data : FloatBuffer,
) -> Array[@vision.TextCrop] {
  @vision.text_crops_view(
    borrow_floats(data)[:],
    width~,
    height~,
    image_width=area.right - area.left,
    image_height=area.bottom - area.top,
  )
}

///|
#export_name("mergeCrops")
pub fn merge_crops(
  crops : Array[@vision.TextCrop],
  tile : @vision.DetectionTile,
  extra : Array[@vision.TextCrop],
) -> Unit {
  @vision.merge_tile_crops(crops, tile, extra)
}

///|
#export_name("cropCount")
pub fn crop_count(crops : Array[@vision.TextCrop]) -> Int32 {
  crops.length()
}

///|
#export_name("orderCrops")
pub fn order_crops(
  crops : Array[@vision.TextCrop],
  anchor_count : Int32,
) -> FixedArray[@vision.TextCrop] {
  let anchor_count = if anchor_count >= 0 { Some(anchor_count) } else { None }
  let sorted = @vision.reading_order_by(
    crops,
    crop => crop.bounds,
    anchor_count?,
  )
  FixedArray::makei(sorted.length(), index => sorted[index])
}

///|
#export_name("sectionOrder")
pub fn section_order(
  boxes : FixedArray[FixedArray[Int32]],
  texts : FixedArray[String],
) -> FixedArray[Int32] {
  section_order_with_slope(boxes, texts, [])
}

///|
#export_name("rowOrder")
pub fn row_order(boxes : FixedArray[FixedArray[Int32]]) -> FixedArray[Int32] {
  row_order_with_slope(boxes, [])
}

///|
#export_name("rowOrderWithSlope")
pub fn row_order_with_slope(
  boxes : FixedArray[FixedArray[Int32]],
  slopes : FixedArray[Float],
) -> FixedArray[Int32] {
  let sorted = @vision.row_order_with_slope_by(
    Array::makei(boxes.length(), index => index),
    index => {
      let box = boxes[index]
      @ocr.Box::new(box[0], box[1], box[2], box[3])
    },
    index => slopes.get(index).unwrap_or(0.0F),
  )
  FixedArray::makei(sorted.length(), index => sorted[index])
}

///|
#export_name("lineOrder")
pub fn line_order(boxes : FixedArray[FixedArray[Int32]]) -> FixedArray[Int32] {
  let sorted = @vision.line_order_by(
    Array::makei(boxes.length(), index => index),
    index => {
      let box = boxes[index]
      @ocr.Box::new(box[0], box[1], box[2], box[3])
    },
  )
  FixedArray::makei(sorted.length(), index => sorted[index])
}

///|
#export_name("isProgressiveJpeg")
pub fn is_progressive_jpeg(encoded : Bytes) -> Bool {
  @vision.is_progressive_jpeg(encoded)
}

///|
#export_name("allowJpegRetry")
pub fn allow_jpeg_retry(encoded : Bytes) -> Bool {
  @vision.allow_jpeg_retry(encoded) catch {
    _ => false
  }
}

///|
#export_name("sectionOrderWithSlope")
pub fn section_order_with_slope(
  boxes : FixedArray[FixedArray[Int32]],
  texts : FixedArray[String],
  slopes : FixedArray[Float],
) -> FixedArray[Int32] {
  let bounds = Array::makei(boxes.length(), i => {
    let box = boxes[i]
    @ocr.Box::new(box[0], box[1], box[2], box[3])
  })
  let sorted = @vision.sectioned_order_by(
    Array::makei(bounds.length(), index => index),
    index => bounds[index],
    text=index => texts[index],
    baseline_slope=index => {
      if index < slopes.length() {
        slopes[index]
      } else {
        0.0F
      }
    },
  )
  FixedArray::makei(sorted.length(), index => sorted[index])
}

///|
#export_name("recognizerInput")
pub fn recognizer_input(
  page : @image.ImageData,
  crop : @vision.TextCrop,
) -> JsInput {
  @vision.build_recognizer_input(page, crop, allocate_input)
}

///|
#export_name("recognizerInputWithLimit")
pub fn recognizer_input_with_limit(
  page : @image.ImageData,
  crop : @vision.TextCrop,
  width_limit : Int32,
) -> JsInput {
  @vision.build_recognizer_input(page, crop, allocate_input, width_limit~)
}

///|
#export_name("rotatedRecognizerInput")
pub fn rotated_recognizer_input(
  page : @image.ImageData,
  crop : @vision.TextCrop,
  width_limit : Int32,
  degrees : Int32,
) -> JsInput {
  let rotation = sampling_rotation(degrees)
  @vision.build_recognizer_input(page, crop, allocate_input, width_limit~, rotation~)
}

///|
#export_name("textBounds")
pub fn text_bounds(crop : @vision.TextCrop) -> FixedArray[Int32] {
  let bounds = crop.text_bounds()
  [bounds.left, bounds.top, bounds.right, bounds.bottom]
}

///|
#export_name("baselineSlope")
pub fn baseline_slope(crop : @vision.TextCrop) -> Float {
  crop.baseline_slope()
}

///|
#export_name("parseAlphabet")
pub fn parse_alphabet(alphabet : String) -> Array[String] {
  @vision.parse_alphabet(alphabet)
}

///|
#export_name("alphabetSize")
pub fn alphabet_size(labels : Array[String]) -> Int32 {
  labels.length()
}

///|
#export_name("decodeRegion")
pub fn decode_region(
  crop : @vision.TextCrop,
  data : FloatBuffer,
  classes : Int32,
  labels : Array[String],
) -> String {
  encode_region(
    crop,
    @vision.decode_model_text_view(borrow_floats(data)[:], classes, labels),
  )
}

///|
#export_name("makeDecoder")
pub fn make_decoder(
  labels : Array[String],
  allowed_chars : String,
  omit_filter : Bool,
  beam_search : Bool,
) -> @vision.CtcDecoder {
  let filter = if omit_filter { None } else { Some(allowed_chars) }
  @vision.CtcDecoder::new(labels, allowed_chars?=filter, beam_search~)
}

///|
#export_name("decodeRegionWith")
pub fn decode_region_with(
  crop : @vision.TextCrop,
  data : FloatBuffer,
  classes : Int32,
  decoder : @vision.CtcDecoder,
) -> String {
  encode_region(crop, decoder.decode(borrow_floats(data)[:], classes))
}

///|
#export_name("decodeRegionWords")
pub fn decode_region_words(
  crop : @vision.TextCrop,
  data : FloatBuffer,
  classes : Int32,
  decoder : @vision.CtcDecoder,
) -> String {
  encode_word_region(crop, data, classes, decoder)
}

///|
#export_name("decodeRegionWordsOnPage")
pub fn decode_region_words_on_page(
  page : @image.ImageData,
  crop : @vision.TextCrop,
  data : FloatBuffer,
  classes : Int32,
  decoder : @vision.CtcDecoder,
) -> String {
  encode_word_region(crop, data, classes, decoder, image=page)
}

///|
#export_name("decodeRegionWordsWithLimit")
pub fn decode_region_words_with_limit(
  page : @image.ImageData,
  crop : @vision.TextCrop,
  data : FloatBuffer,
  classes : Int32,
  decoder : @vision.CtcDecoder,
  width_limit : Int32,
  degrees : Int32,
) -> String {
  encode_word_region(
    crop, data, classes, decoder, image=page, width_limit~, rotation=sampling_rotation(degrees),
  )
}

///|
#export_name("canSplitFormFields")
pub fn can_split_form_fields(crop : @vision.TextCrop) -> Bool {
  crop.can_split_form_fields()
}

///|
#export_name("decodeFormFields")
pub fn decode_form_fields(
  page : @image.ImageData,
  crop : @vision.TextCrop,
  data : FloatBuffer,
  classes : Int32,
  decoder : @vision.CtcDecoder,
  width_limit : Int32,
  include_words : Bool,
  degrees : Int32,
) -> String {
  guard decoder.decode_words(
      borrow_floats(data)[:], classes, crop, image=page, width_limit~, rotation=sampling_rotation(degrees),
    ) is Some((text, confidence, words)) else {
    return ""
  }
  if text == "" || confidence < 0.45F {
    return "[]"
  }
  let fields = crop.split_form_fields(text, words)
  if fields.is_empty() {
    fields.push((text, crop.text_bounds(), words))
  }
  Json::array(fields.map(pair => {
    let (value, bounds, located) = pair
    let words = if include_words { Some(located) } else { None }
    region_json(value, bounds, confidence, words?)
  })).stringify()
}

///|
fn encode_word_region(
  crop : @vision.TextCrop,
  data : FloatBuffer,
  classes : Int32,
  decoder : @vision.CtcDecoder,
  image? : @image.ImageData,
  width_limit~ : Int32 = @vision.default_recognizer_limit,
  rotation~ : @vision.PageRotation = Unrotated,
) -> String {
  guard decoder.decode_words(
      borrow_floats(data)[:],
      classes,
      crop,
      image?,
      width_limit~,
      rotation~,
    )
    is Some((text, confidence, words)) else {
    return ""
  }
  encode_region(crop, Some((text, confidence)), words~)
}

///|
fn encode_region(
  crop : @vision.TextCrop,
  decoded : (String, Float)?,
  words? : Array[@vision.LocatedWord],
) -> String {
  guard decoded is Some((text, confidence)) else { return "" }
  if text == "" || confidence < 0.45F {
    "null"
  } else {
    region_json(text, crop.bounds, confidence, words?).stringify()
  }
}

///|
fn region_json(
  text : String,
  bounds : @ocr.Box,
  confidence : Float,
  words? : Array[@vision.LocatedWord],
) -> Json {
  let fields : Map[String, Json] = {
    "text": ToJson::to_json(text),
    "bounds": bounds.to_json(),
    "confidence": ToJson::to_json(confidence),
  }
  if words is Some(words) {
    fields["words"] = ToJson::to_json(words)
  }
  Json::object(fields)
}
