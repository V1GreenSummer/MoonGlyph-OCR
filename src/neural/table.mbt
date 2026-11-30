///|
/// A reusable SLANet-family session for images that contain one table.
pub struct TableEngine {
  priv runtime : @raw.Runtime
  priv session : @session.Session
  priv input : String
  priv outputs : Array[String]
  priv alphabet : Array[String]
  priv image_coordinates : Bool
  priv sequence_limit : Int
}

///|
pub fn TableEngine::open(
  runtime_path~ : String,
  model_path~ : String,
) -> TableEngine raise {
  let runtime = @raw.Runtime::load(runtime_path)
  errdefer (runtime.close() catch { _ => () })
  let options = @session.SessionOptions::create(runtime)
  defer (options.close() catch { _ => () })
  options.set_intra_op_threads(1)
  options.set_inter_op_threads(1)
  options.set_graph_optimization_level(@session.All)
  let session = @session.Session::create(runtime, options, model_path)
  errdefer (session.close() catch { _ => () })
  let alphabet = @vision.parse_alphabet(session.custom_metadata("character"))
  guard @vision.is_table_alphabet(alphabet) else {
    raise InvalidModel("expected the SLANet table vocabulary")
  }
  let metadata = session.custom_metadata_keys()
  let image_coordinates = if metadata.contains("table_box_coordinates") {
    match session.custom_metadata("table_box_coordinates") {
      "image" => true
      "square" => false
      _ => raise InvalidModel("invalid table coordinate metadata")
    }
  } else {
    false
  }
  let sequence_limit = @vision.table_sequence_limit(
    if metadata.contains("table_sequence_limit") {
      session.custom_metadata("table_sequence_limit")
    } else {
      ""
    },
  )
  guard sequence_limit > 0 else {
    raise InvalidModel("invalid table sequence limit metadata")
  }
  let adjustable = sequence_limit > @vision.legacy_table_sequence_limit
  guard session.input_count() == (if adjustable { 2 } else { 1 }) &&
    session.output_count() == 2 &&
    (!adjustable || session.input_name(1) == "table_sequence_positions") else {
    raise InvalidModel("unexpected SLANet input or output contract")
  }
  {
    runtime,
    session,
    input: session.input_name(0),
    outputs: [session.output_name(0), session.output_name(1)],
    alphabet,
    image_coordinates,
    sequence_limit,
  }
}

///|
pub fn TableEngine::close(self : TableEngine) -> Unit raise {
  defer (self.runtime.close() catch { _ => () })
  self.session.close()
}

///|
/// Return the grid of a cropped table image using upright image coordinates.
pub fn TableEngine::recognize(
  self : TableEngine,
  encoded : Bytes,
) -> @vision.TableLayout raise {
  let image = @vision.decode_page(encoded)
  self.recognize_page(image)
}

///|
fn TableEngine::recognize_page(
  self : TableEngine,
  image : @image.ImageData,
) -> @vision.TableLayout raise {
  self.recognize_page_once(image) catch {
    @vision.InvalidTable(message) as error if message == @vision.table_sequence_limit_error => {
      for split in @vision.table_recovery_splits(image) {
        let (upper, lower) = @vision.crop_table_segments(image, split)
        let layout = @vision.join_table_segments(
          self.recognize_page_once(upper), self.recognize_page_once(lower), split,
        ) catch {
          @vision.InvalidTable(_) => continue
          failure => raise failure
        }
        return layout
      }
      if self.sequence_limit > @vision.legacy_table_sequence_limit {
        return self.recognize_page_once(image, sequence_limit=self.sequence_limit) catch {
          @vision.InvalidTable(message) as failure if message == @vision.table_sequence_limit_error => {
            guard @vision.stretch_table_for_recovery(image) is Some(stretched) else {
              raise failure
            }
            try {
              self
              .recognize_page_once(stretched, sequence_limit=self.sequence_limit)
              .restore_stretched_table(image.height, stretched.height)
            } catch {
              @vision.InvalidTable(_) => raise failure
              other => raise other
            }
          }
          other => raise other
        }
      }
      raise error
    }
    error => raise error
  }
}

///|
fn TableEngine::recognize_page_once(
  self : TableEngine,
  image : @image.ImageData,
  sequence_limit~ : Int = @vision.legacy_table_sequence_limit,
) -> @vision.TableLayout raise {
  let size = @vision.table_input_size.to_int64()
  let input = @tensor.Tensor::from_f32(
    self.runtime,
    [1L, 3L, size, size],
    @vision.table_input(image),
  )
  defer (input.close() catch { _ => () })
  let outputs = if self.sequence_limit > @vision.legacy_table_sequence_limit {
    let budget = @tensor.Tensor::from_i64(self.runtime, [1L], [sequence_limit.to_int64()])
    defer (budget.close() catch { _ => () })
    self.session.run([self.input, "table_sequence_positions"], [input, budget], self.outputs)
  } else {
    self.session.run([self.input], [input], self.outputs)
  }
  defer (for output in outputs {
    output.close() catch {
      _ => ()
    }
  })
  let first = outputs[0]
  let second = outputs[1]
  let step_limit = sequence_limit.max(512).to_int64()
  let (coordinates, scores) = match (first.shape(), second.shape()) {
    ([1L, steps, 8L], [1L, same, 50L]) if steps == same &&
      steps > 0L &&
      steps <= step_limit => (first, second)
    ([1L, steps, 50L], [1L, same, 8L]) if steps == same &&
      steps > 0L &&
      steps <= step_limit => (second, first)
    _ => raise InvalidModel("invalid SLANet output shapes")
  }
  let probabilities = scores.read_f32()
  let points = coordinates.read_f32()
  @vision.decode_table(
    probabilities[:],
    points[:],
    self.alphabet,
    width=image.width,
    height=image.height,
    image_coordinates=self.image_coordinates,
    sequence_limit~,
  )
}

///|
/// Combine the table layout with OCR text on the same upright image.
/// Open the OCR engine with `words=true` to assign split lines to adjacent cells.
/// A region selects a table in a full image. Cell bounds use source pixels.
pub fn Engine::recognize_table(
  self : Engine,
  table : TableEngine,
  encoded : Bytes,
  region? : @ocr.Box,
  detector_limit~ : Int32 = 960,
  tile_size? : Int32,
  stage~ : (String) -> Unit = _ => (),
) -> @vision.TableLayout raise {
  self.check_table_options()
  let source = self.decode_input(encoded, detector_limit, tile_size, stage)
  let image = match region {
    Some(bounds) => @vision.crop_table_region(source, bounds)
    None => source
  }
  let layout = self.recognize_table_crop(table, image, detector_limit, tile_size, stage)
  match region {
    Some(bounds) => layout.translate(bounds.left, bounds.top)
    None => layout
  }
}

///|
fn Engine::check_table_options(self : Engine) -> Unit raise {
  if self.line_layout {
    raise InvalidModel("the line preset expects an image cropped to one text line")
  }
  if self.rotation.degrees() != 0 || self.orientation is Some(_) {
    raise InvalidModel("table recognition expects an upright table image")
  }
}

///|
fn Engine::recognize_table_crop(
  self : Engine,
  table : TableEngine,
  image : @image.ImageData,
  detector_limit : Int,
  tile_size : Int?,
  stage : (String) -> Unit,
) -> @vision.TableLayout raise {
  let layout = table.recognize_page(image)
  stage("table structure")
  let (text_image, scale) = layout.prepare_text_image(image)
  let regions = self.recognize_source(text_image, detector_limit, tile_size, stage, split_form_fields=false)
  let words = []
  for region in regions {
    if region.words is Some(located) && !located.is_empty() {
      for word in located {
        words.push((word.text, @vision.table_text_source_bounds(word.bounds, scale)))
      }
    } else {
      words.push((region.text, @vision.table_text_source_bounds(region.bounds, scale)))
    }
  }
  layout.with_text(words)
}
