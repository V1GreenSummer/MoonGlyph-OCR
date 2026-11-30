///|
/// Clockwise correction applied after reading the image's EXIF orientation.
pub(all) enum PageRotation {
  Unrotated
  Clockwise
  HalfTurn
  Counterclockwise
}

///|
pub fn PageRotation::from_degrees(degrees : Int32) -> PageRotation? {
  match degrees {
    0 => Some(Unrotated)
    90 => Some(Clockwise)
    180 => Some(HalfTurn)
    270 => Some(Counterclockwise)
    _ => None
  }
}

///|
pub fn PageRotation::degrees(self : PageRotation) -> Int32 {
  match self {
    Unrotated => 0
    Clockwise => 90
    HalfTurn => 180
    Counterclockwise => 270
  }
}

///|
pub fn PageRotation::apply(
  self : PageRotation,
  page : @image.ImageData,
) -> @image.ImageData {
  match self {
    Unrotated => page
    Clockwise => @image.apply_orientation(page, 6)
    HalfTurn => @image.apply_orientation(page, 3)
    Counterclockwise => @image.apply_orientation(page, 8)
  }
}

///|
/// Size of a page in the requested direction without copying its pixels.
pub fn PageRotation::oriented_size(
  self : PageRotation,
  page : @image.ImageData,
) -> (Int32, Int32) {
  match self {
    Clockwise | Counterclockwise => (page.height, page.width)
    _ => (page.width, page.height)
  }
}

///|
fn PageRotation::rgba_strides(
  self : PageRotation,
  page : @image.ImageData,
) -> (Int32, Int32, Int32) {
  let row = page.width * 4
  match self {
    Unrotated => (0, 4, row)
    Clockwise => ((page.height - 1) * row, -row, 4)
    HalfTurn => ((page.width * page.height - 1) * 4, -4, -row)
    Counterclockwise => ((page.width - 1) * 4, row, -4)
  }
}

///|
/// Map half-open bounds from the corrected page back to the decoded image.
pub fn PageRotation::source_bounds(
  self : PageRotation,
  page : @image.ImageData,
  bounds : @ocr.Box,
) -> @ocr.Box {
  let { left, top, right, bottom, } = bounds
  match self {
    Unrotated => bounds
    Clockwise =>
      @ocr.Box::new(top, page.height - right, bottom, page.height - left)
    HalfTurn => half_turn_bounds(page.width, page.height, bounds)
    Counterclockwise =>
      @ocr.Box::new(page.width - bottom, left, page.width - top, right)
  }
}


///|
fn half_turn_bounds(width : Int32, height : Int32, bounds : @ocr.Box) -> @ocr.Box {
  @ocr.Box::new(
    width - bounds.right, height - bounds.bottom,
    width - bounds.left, height - bounds.top,
  )
}
