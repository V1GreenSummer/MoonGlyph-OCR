///|
pub struct TableDetector {
  priv runtime : @raw.Runtime
  priv session : @session.Session
  priv profile : @vision.TableDetectorProfile
}

///|
pub fn TableDetector::open(
  runtime_path~ : String,
  model_path~ : String,
) -> TableDetector raise {
  let runtime = @raw.Runtime::load(runtime_path)
  errdefer (runtime.close() catch { _ => () })
  let options = @session.SessionOptions::create(runtime)
  defer (options.close() catch { _ => () })
  options.set_intra_op_threads(1)
  options.set_inter_op_threads(1)
  options.set_graph_optimization_level(@session.All)
  let session = @session.Session::create(runtime, options, model_path)
  errdefer (session.close() catch { _ => () })
  guard session.input_count() == 2 &&
    session.input_name(0) == "image" && session.input_name(1) == "scale_factor" &&
    session.output_count() == 2 && session.output_name(0) == "fetch_name_0" else {
    raise InvalidModel("expected a compatible GFL table detector")
  }
  guard session.input_dimensions(0) is [_, @session.Fixed(3L), @session.Fixed(height), @session.Fixed(width)] &&
    @vision.table_detector_profile(height.to_int(), width.to_int()) is Some(profile) else {
    raise InvalidModel("expected PP-DocLayout-S or PicoDet_layout_1x_table")
  }
  { runtime, session, profile }
}

///|
pub fn TableDetector::close(self : TableDetector) -> Unit raise {
  defer (self.runtime.close() catch { _ => () })
  self.session.close()
}

///|
pub fn TableDetector::detect(
  self : TableDetector,
  encoded : Bytes,
) -> Array[@vision.TableDetection] raise {
  self.detect_page(@vision.decode_page(encoded))
}

///|
fn TableDetector::detect_page(
  self : TableDetector,
  image : @image.ImageData,
) -> Array[@vision.TableDetection] raise {
  let profile = self.profile
  let (width, height) = profile.size()
  let values = Array::make(3 * width * height, 0.0F)
  @vision.table_detection_input(image, values.mut_view(), profile~)
  let pixels = @tensor.Tensor::from_f32(
    self.runtime, [1L, 3L, height.to_int64(), width.to_int64()], values,
  )
  defer (pixels.close() catch { _ => () })
  let scale = @tensor.Tensor::from_f32(
    self.runtime, [1L, 2L], @vision.table_detection_scale(image.width, image.height, profile~),
  )
  defer (scale.close() catch { _ => () })
  let outputs = self.session.run(["image", "scale_factor"], [pixels, scale], ["fetch_name_0"])
  let detections = outputs[0]
  defer (detections.close() catch { _ => () })
  guard detections.shape() is [rows, 6L] && rows >= 0L && rows <= 100L else {
    raise InvalidModel("invalid table detector output shape")
  }
  @vision.decode_table_detections(detections.read_f32()[:], image.width, image.height, profile~)
}

///|
pub struct DetectedTable {
  bounds : @ocr.Box
  confidence : Float
  table : @vision.TableLayout?
  error : String?
}

///|
pub impl ToJson for DetectedTable with fn to_json(self) {
  Json::object({
    "bounds": self.bounds.to_json(),
    "confidence": ToJson::to_json(self.confidence),
    "table": self.table.map(table => table.to_json()).unwrap_or(Json::null()),
    "error": self.error.map(Json::string).unwrap_or(Json::null()),
  })
}

///|
pub extend DetectedTable with ToJson::{to_json}

///|
/// Locate and recognize tables, returning every table in source page pixels.
pub fn Engine::recognize_tables(
  self : Engine,
  detector : TableDetector,
  table : TableEngine,
  encoded : Bytes,
  detector_limit~ : Int = 960,
  tile_size? : Int,
  stage~ : (String) -> Unit = _ => (),
) -> Array[DetectedTable] raise {
  self.check_table_options()
  let source = self.decode_input(encoded, detector_limit, tile_size, stage)
  let detections = detector.detect_page(source)
  stage("table detection")
  detections.map(detection => {
    let bounds = detection.recognition_bounds(source.width, source.height)
    let crop = @vision.crop_table_region(source, bounds)
    let (layout, error) = (
      Some(self.recognize_table_crop(table, crop, detector_limit, tile_size, stage)
        .translate(bounds.left, bounds.top)),
      None,
    ) catch {
      @vision.InvalidTable(message) => (None, Some(message))
      error => raise error
    }
    { bounds: detection.bounds, confidence: detection.confidence, table: layout, error }
  })
}
