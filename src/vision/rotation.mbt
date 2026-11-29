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
    HalfTurn =>
      @ocr.Box::new(
        page.width - right,
        page.height - bottom,
        page.width - left,
        page.height - top,
      )
    Counterclockwise =>
      @ocr.Box::new(page.width - bottom, left, page.width - top, right)
  }
}
