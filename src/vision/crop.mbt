///|
/// A text region with an axis-aligned sampling envelope and a deskewed window.
pub struct TextCrop {
  bounds : @ocr.Box
  priv text_bounds : @ocr.Box
  priv top : Float
  priv bottom : Float
  priv slope : Float
}

///|
/// Text bounds with less background than the sampling envelope.
pub fn TextCrop::text_bounds(self : TextCrop) -> @ocr.Box {
  self.text_bounds
}

///|
pub fn TextCrop::height(self : TextCrop) -> Float {
  self.bottom - self.top
}

///|
pub fn TextCrop::baseline_slope(self : TextCrop) -> Float {
  self.slope
}

///|
fn axis_crop(bounds : @ocr.Box) -> TextCrop {
  {
    bounds,
    text_bounds: bounds,
    top: @float.Float::from_int(bounds.top),
    bottom: @float.Float::from_int(bounds.bottom),
    slope: 0.0F,
  }
}

///|
/// Use the full source image when the caller already provided a single text line.
pub fn whole_line_crop(
  image : @image.ImageData,
  rotation~ : PageRotation = Unrotated,
) -> TextCrop {
  let (width, height) = rotation.oriented_size(image)
  axis_crop(@ocr.Box::new(0, 0, width, height))
}

///|
fn fit_crop(
  bounds : @ocr.Box,
  points : Array[Int32],
  map_width : Int32,
  map_height : Int32,
  image_width : Int32,
  image_height : Int32,
  component_width : Int32,
  component_height : Int32,
) -> TextCrop {
  // A tilted line occupies a taller axis-aligned box before deskewing.
  if component_width < 20 || component_width < component_height * 3 / 2 {
    return axis_crop(bounds)
  }
  let first = points[0]
  let x0 = first % map_width
  let y0 = first / map_width
  let mut sum_x = 0.0F
  let mut sum_y = 0.0F
  let mut sum_xx = 0.0F
  let mut sum_xy = 0.0F
  for point in points {
    let x = @float.Float::from_int(point % map_width - x0)
    let y = @float.Float::from_int(point / map_width - y0)
    sum_x += x
    sum_y += y
    sum_xx += x * x
    sum_xy += x * y
  }
  let count = @float.Float::from_int(points.length())
  let variance = sum_xx - sum_x * sum_x / count
  if variance <= 0.0F {
    return axis_crop(bounds)
  }
  let slope = (sum_xy - sum_x * sum_y / count) / variance
  if slope.abs() < 0.016F || slope.abs() > 0.68F {
    return axis_crop(bounds)
  }
  let scale_x = @float.Float::from_int(image_width) /
    @float.Float::from_int(map_width)
  let scale_y = @float.Float::from_int(image_height) /
    @float.Float::from_int(map_height)
  let center_x = @float.Float::from_int(bounds.left + bounds.right - 1) /
    (2.0F * scale_x)
  let mut top = @float.Float::from_int(map_height)
  let mut bottom = 0.0F
  for point in points {
    let x = @float.Float::from_int(point % map_width)
    let y = @float.Float::from_int(point / map_width) - (x - center_x) * slope
    top = top.min(y)
    bottom = bottom.max(y)
  }
  let height = bottom - top + 1.0F
  let width = @float.Float::from_int(component_width)
  let padding = (0.75F * width * height / (width + height)).max(1.0F)
  {
    bounds,
    text_bounds: bounds,
    top: (top - padding) * scale_y,
    bottom: (bottom + 1.0F + padding) * scale_y,
    slope: slope * scale_y / scale_x,
  }
}
