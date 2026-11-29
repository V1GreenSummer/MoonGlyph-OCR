///|
/// A detected table in source page pixels.
#derive(ToJson)
pub struct TableDetection {
  bounds : @ocr.Box
  confidence : Float
}

///|
pub extend TableDetection with ToJson::{to_json}

///|
pub let table_detector_size : Int = 480

///|
pub fn table_detection_input(
  image : @image.ImageData,
  output : MutArrayView[Float],
) -> Unit {
  let size = table_detector_size
  sample_bgr_into(
    image,
    axis_crop(@ocr.Box::new(0, 0, image.width, image.height)),
    size, size, size, true, output, rgb=true,
  )
}

///|
pub fn table_detection_scale(width : Int, height : Int) -> Array[Float] {
  let size = @float.Float::from_int(table_detector_size)
  [size / @float.Float::from_int(height), size / @float.Float::from_int(width)]
}

///|
/// Interpret PP-DocLayout-S detection rows. The exported count equals the
/// result's row dimension. Low-confidence NMS candidates remain in the graph.
pub fn decode_table_detections(
  values : ArrayView[Float],
  width : Int,
  height : Int,
) -> Array[TableDetection] {
  let result = []
  let limit_x = @float.Float::from_int(width)
  let limit_y = @float.Float::from_int(height)
  for offset in 0..<(values.length() / 6) {
    let row = values[offset * 6:offset * 6 + 6]
    let confidence = row[1]
    if row[0] != 8.0F || !(confidence >= 0.3F && confidence <= 1.0F) {
      continue
    }
    let left = row[2]
    let top = row[3]
    let right = row[4]
    let bottom = row[5]
    if !(left < right && top < bottom) {
      continue
    }
    let left = left.max(0.0F).min(limit_x).to_int()
    let top = top.max(0.0F).min(limit_y).to_int()
    let right = right.max(0.0F).min(limit_x).ceil().to_int()
    let bottom = bottom.max(0.0F).min(limit_y).ceil().to_int()
    if left < right && top < bottom {
      result.push({ bounds: @ocr.Box::new(left, top, right, bottom), confidence })
    }
  }
  result.sort_by((a, b) => {
    if a.bounds.top == b.bounds.top {
      a.bounds.left.compare(b.bounds.left)
    } else {
      a.bounds.top.compare(b.bounds.top)
    }
  })
  result
}

///|
/// Leave a small margin for outer grid lines and words near the detected edge.
pub fn TableDetection::recognition_bounds(
  self : TableDetection,
  width : Int,
  height : Int,
) -> @ocr.Box {
  let { left, top, right, bottom } = self.bounds
  let x = ((right - left) / 50).max(2)
  let y = ((bottom - top) / 50).max(2)
  @ocr.Box::new(
    (left - x).max(0), (top - y).max(0), (right + x).min(width), (bottom + y).min(height),
  )
}
