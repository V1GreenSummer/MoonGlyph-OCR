///|
test "bilinear sampling composites translucent pixels before resizing" {
  let image : @image.ImageData = {
    width: 2,
    height: 2,
    data: b"\xff\x00\x00\xff\x00\x00\xff\x80\x00\xff\x00\x00\x00\x00\x00\xff",
  }
  let tensor = @vision.planar_bgr(
    image,
    left=0,
    top=0,
    right=2,
    bottom=2,
    width=1,
    height=1,
    padded_width=2,
    detection=false,
  )
  let alpha = 128.0F / 255.0F
  assert_eq(tensor.length(), 6)
  assert_true(tensor[0].abs() < 0.000001F)
  assert_true((tensor[2] + 0.5F * alpha).abs() < 0.000001F)
  assert_true((tensor[4] - 0.5F * (1.0F - alpha)).abs() < 0.000001F)
  assert_eq((tensor[1], tensor[3], tensor[5]), (0.0F, 0.0F, 0.0F))
}

///|
test "orientation scores compensate for each sampled turn and reject ambiguous views" {
  let sums = Array::make(4, 0.0F)
  for turns in 0..<4 {
    let scores = Array::make(4, 0.025F)
    scores[(1 + turns) % 4] = 0.925F
    assert_true(
      @vision.add_orientation_scores(sums.mut_view(), scores[:], turns),
    )
  }
  assert_true(@vision.orientation_correction(sums[:]) is Some(Counterclockwise))
  assert_true(
    @vision.orientation_correction([0.1F, 1.9F, 0.1F, 1.9F][:]) is None,
  )
  assert_false(
    @vision.add_orientation_scores(
      sums.mut_view(),
      [0.2F, 0.2F, 0.2F, 0.2F][:],
      0,
    ),
  )
}

///|
test "page rotation restores half-open bounds for a non-square image" {
  let page : @image.ImageData = {
    width: 3,
    height: 2,
    data: b"\xff\x00\x00\xff\x00\x00\x00\xff\x00\x00\x00\xff\x00\x00\x00\xff\x00\x00\x00\xff\x00\x00\x00\xff",
  }
  let variants : Array[(@vision.PageRotation, Int32, Int32, Int32)] = [
    (Unrotated, 3, 0, 0),
    (Clockwise, 2, 1, 0),
    (HalfTurn, 3, 2, 1),
    (Counterclockwise, 2, 0, 2),
  ]
  for variant in variants {
    let (rotation, width, x, y) = variant
    let corrected = rotation.apply(page)
    assert_eq((corrected.width, corrected.height), (width, 6 / width))
    let pixel = (y * width + x) * 4
    assert_true(corrected.data[pixel:pixel + 4] == page.data[:4])
    let box = rotation.source_bounds(page, @ocr.Box::new(x, y, x + 1, y + 1))
    assert_eq((box.left, box.top, box.right, box.bottom), (0, 0, 1, 1))
  }
}

///|
test "annotated PNG clips outlines and preserves uncovered pixels" {
  let image : @image.ImageData = {
    width: 7,
    height: 7,
    data: Bytes::make(7 * 7 * 4, b'\xff'),
  }
  let png = @vision.annotated_png(image, [@ocr.Box::new(-2, 0, 6, 6)])
  let decoded = @image.decode_png(png)
  assert_eq((decoded.width, decoded.height), (7, 7))
  assert_true(decoded.data[:4] == b"\xff\x35\x13\xff"[:])
  let center = (3 * 7 + 3) * 4
  assert_true(decoded.data[center:center + 4] == b"\xff\xff\xff\xff"[:])
  assert_true(image.data[:4] == b"\xff\xff\xff\xff"[:])
}

///|
test "CTC collapses repeats and repeats after blank" {
  let (text, confidence) = @vision.ctc(
    [0.0F, 1.0F, 0.0F, 0.8F, 1.0F, 0.0F, 0.2F, 0.8F],
    ["a"],
  )
  assert_eq(text, "aa")
  assert_true(confidence > 0.89F && confidence < 0.91F)
}

///|
test "CTC beam merges alignments with a shared label prefix" {
  let scores = [0.6F, 0.4F, 0.6F, 0.4F]
  assert_eq(@vision.ctc(scores, ["A"]), ("", 0.0F))
  let decoder = @vision.CtcDecoder::new(["A"], beam_search=true)
  assert_eq(decoder.decode(scores[:], 2), Some(("A", 0.4F)))
}

///|
test "CTC beam respects blanks, repeated labels, and the allowed character set" {
  let decoder = @vision.CtcDecoder::new(
    ["中", "A"],
    allowed_chars="中",
    beam_search=true,
  )
  let scores = [0.01F, 0.48F, 0.51F, 0.98F, 0.01F, 0.01F, 0.01F, 0.48F, 0.51F]
  assert_eq(decoder.decode(scores[:], 3), Some(("中中", 0.48F)))
}

///|
test "allowed CTC characters constrain paths before decoding" {
  let decoder = @vision.CtcDecoder::new(
    ["A", "中", "AB"],
    allowed_chars="中B ",
  )
  let scores = [
    0.1F, 0.95F, 0.7F, 0.9F, 0.0F, 0.1F, 0.95F, 0.7F, 0.9F, 0.0F, 0.4F, 0.8F, 0.2F,
    0.9F, 0.1F, 0.1F, 0.2F, 0.8F, 0.3F, 0.0F, 0.1F, 0.9F, 0.2F, 0.3F, 0.75F,
  ]
  guard decoder.decode(scores[:], 5) is Some((text, confidence)) else {
    fail("expected decoded CTC output")
  }
  assert_eq(text, "中中 ")
  assert_true(confidence > 0.74F && confidence < 0.76F)
  let simple = [0.1F, 0.2F, 0.8F, 0.3F]
  guard decoder.decode(simple[:], 4) is Some((text, _)) else {
    fail("expected a model without an implicit space class")
  }
  assert_eq(text, "中")
  let blank = @vision.CtcDecoder::new(["A"], allowed_chars="")
  assert_eq(blank.decode([0.0F, 1.0F], 2), Some(("", 0.0F)))
}

///|
test "building a recognizer tensor resets padding in reused storage" {
  let scores = Array::make(10 * 12, 0.0F)
  for y in 2..<10 {
    for x in 4..<7 {
      scores[y * 10 + x] = 0.9F
    }
  }
  let crops = @vision.text_crops(
    scores,
    width=10,
    height=12,
    image_width=10,
    image_height=12,
  )
  let image : @image.ImageData = {
    width: 10,
    height: 12,
    data: Bytes::make(10 * 12 * 4, b'\xff'),
  }
  let input = @vision.build_recognizer_input(image, crops[0], (width, height) => {
    let data = Array::make(width * height * 3, -1.0F)
    (data, data.mut_view())
  })
  assert_eq(input[23], 1.0F)
  assert_eq(input[24], 0.0F)
  assert_eq(input, @vision.recognizer_input(image, crops[0]).values)
}

///|
test "recognizer width preserves long line detail with a configurable cap" {
  let map = Array::make(240 * 20, 0.0F)
  for y in 8..<13 {
    for x in 20..<220 {
      map[y * 240 + x] = 0.9F
    }
  }
  let crop = @vision.text_crops(
      map,
      width=240,
      height=20,
      image_width=240,
      image_height=20,
    )[0]
  let image : @image.ImageData = {
    width: 240,
    height: 20,
    data: Bytes::make(240 * 20 * 4, b'\xff'),
  }
  let wide = @vision.recognizer_input(image, crop)
  let compatibility = @vision.recognizer_input(image, crop, width_limit=480)
  assert_eq((wide.width, wide.height), (768, 48))
  assert_eq((compatibility.width, compatibility.height), (480, 48))
}

///|
test "PP-OCR alphabets preserve a literal space and reject incomplete model output" {
  assert_eq(@vision.parse_alphabet("A\r\n \r\n"), ["A", " "])
  guard @vision.decode_model_text([0.0F, 0.0F, 1.0F], 3, ["A"])
    is Some((text, _)) else {
    fail("expected the final space class")
  }
  assert_eq(text, " ")
  assert_true(@vision.decode_model_text([0.0F, 1.0F], 3, ["A"]) is None)
}

///|
test "word alignment preserves greedy and beam transcripts across repeated labels" {
  let map = Array::make(120 * 30, 0.0F)
  for y in 10..<20 {
    for x in 10..<110 {
      map[y * 120 + x] = 0.9F
    }
  }
  let crop = @vision.text_crops(
      map,
      width=120,
      height=30,
      image_width=120,
      image_height=30,
    )[0]
  // CTC emits A twice across a blank, then an explicit space and B.
  let probabilities = [
    0.01F, 0.98F, 0.0F, 0.01F, 0.98F, 0.01F, 0.0F, 0.01F, 0.01F, 0.98F, 0.0F, 0.01F,
    0.01F, 0.0F, 0.0F, 0.99F, 0.0F, 0.01F, 0.98F, 0.01F,
  ]
  for beam in [false, true] {
    let decoder = @vision.CtcDecoder::new(["A", "B"], beam_search=beam)
    guard decoder.decode_words(probabilities[:], 4, crop)
      is Some((text, confidence, words)) else {
      fail("expected aligned CTC words")
    }
    assert_eq(Some((text, confidence)), decoder.decode(probabilities[:], 4))
    assert_eq(text, "AA B")
    assert_eq(words.map(word => word.text), ["AA", "B"])
    assert_eq((words[0].bounds.right, words[1].bounds.left), (72, 72))
    assert_true(words[0].bounds.left >= crop.text_bounds().left)
    assert_true(words[1].bounds.right <= crop.text_bounds().right)
  }
  let multilingual = @vision.CtcDecoder::new(["你好 世界"])
  guard multilingual.decode_words([0.0F, 1.0F][:], 2, crop)
    is Some((text, _, words)) else {
    fail("expected Unicode words")
  }
  assert_eq(text, "你好 世界")
  assert_eq(words.map(word => word.text), ["你好", "世界"])
}

///|
test "word boxes trim vertical padding for bright and dark strokes" {
  let map = Array::make(80 * 40, 0.0F)
  for y in 9..<30 {
    for x in 10..<70 {
      map[y * 80 + x] = 0.9F
    }
  }
  let crop = @vision.text_crops(
      map,
      width=80,
      height=40,
      image_width=80,
      image_height=40,
    )[0]
  fn get_box(
    image : @image.ImageData,
    text : String,
    rotation : @vision.PageRotation,
  ) -> @ocr.Box raise {
    let decoder = @vision.CtcDecoder::new([text])
    guard decoder.decode_words([0.0F, 1.0F][:], 2, crop, image~, rotation~)
      is Some((_, _, [word])) else {
      fail("expected a located word")
    }
    word.bounds
  }
  fn raster(inverted : Bool, strokes : Bool) -> @image.ImageData {
    let data = FixedArray::makei(80 * 40 * 4, i => {
      let x = i / 4 % 80
      let y = i / 4 / 80
      let ink = strokes && y >= 14 && y < 26 && x >= 12 && x < 68 && x % 6 < 3
      if i % 4 == 3 || ink == inverted {
        b'\xff'
      } else {
        b'\x00'
      }
    })
    { width: 80, height: 40, data: Bytes::from_array(data[:]), }
  }
  let dark = get_box(raster(false, true), "COLUMN", Unrotated)
  let light = get_box(raster(true, true), "COLUMN", Unrotated)
  let flat = get_box(raster(false, false), "COLUMN", Unrotated)
  let compact = get_box(raster(false, true), "A", Unrotated)
  let outline = crop.text_bounds()
  assert_eq((dark.left, dark.right), (outline.left, outline.right))
  assert_true(dark.top > outline.top && dark.bottom < outline.bottom)
  assert_eq((dark.top, dark.bottom), (light.top, light.bottom))
  assert_eq((flat.top, flat.bottom), (outline.top, outline.bottom))
  assert_eq((compact.top, compact.bottom), (outline.top, outline.bottom))
  let raster = raster(false, true)
  let turns : Array[(@vision.PageRotation, @vision.PageRotation)] = [
    (Clockwise, Counterclockwise),
    (Counterclockwise, Clockwise),
    (HalfTurn, HalfTurn),
  ]
  for pair in turns {
    let (inverse, rotation) = pair
    let transformed = inverse.apply(raster)
    let bounds = get_box(transformed, "COLUMN", rotation)
    assert_eq(
      (bounds.left, bounds.top, bounds.right, bounds.bottom),
      (dark.left, dark.top, dark.right, dark.bottom),
    )
  }
}

///|
test "reads each column before moving right" {
  let boxes = [
    @ocr.Box::new(60, 22, 90, 32),
    @ocr.Box::new(0, 0, 30, 10),
    @ocr.Box::new(60, 0, 90, 10),
    @ocr.Box::new(0, 22, 30, 32),
  ]
  let order = @vision.reading_order(boxes)
  assert_eq(order.map(box => (box.left, box.top)), [
    (0, 0),
    (0, 22),
    (60, 0),
    (60, 22),
  ])
}

///|
test "whole-page detections preserve a column split through tile overlaps" {
  let boxes = [
    @ocr.Box::new(0, 0, 30, 10),
    @ocr.Box::new(60, 22, 90, 32),
    @ocr.Box::new(60, 0, 90, 10),
    @ocr.Box::new(0, 22, 30, 32),
    @ocr.Box::new(25, 12, 65, 19),
  ]
  let order = @vision.reading_order_by(boxes, box => box, anchor_count=4)
  assert_eq(order.map(box => (box.left, box.top)), [
    (0, 0),
    (0, 22),
    (60, 0),
    (25, 12),
    (60, 22),
  ])
}

///|
test "recognized sections read successive sets of columns independently" {
  let boxes = [
    @ocr.Box::new(0, 0, 30, 10),
    @ocr.Box::new(60, 0, 90, 10),
    @ocr.Box::new(0, 14, 30, 24),
    @ocr.Box::new(60, 14, 90, 24),
    @ocr.Box::new(0, 68, 30, 78),
    @ocr.Box::new(60, 68, 90, 78),
    @ocr.Box::new(0, 82, 30, 92),
    @ocr.Box::new(60, 82, 90, 92),
  ]
  let indices = Array::makei(boxes.length(), i => i)
  assert_eq(@vision.sectioned_order_by(indices, i => boxes[i]), [
    0, 2, 1, 3, 4, 6, 5, 7,
  ])
  assert_eq(
    @vision.sectioned_order_by([7, 5, 2, 0, 3, 1, 6, 4], i => boxes[i]),
    [0, 2, 1, 3, 4, 6, 5, 7],
  )
}

///|
test "aligned numeric values follow their labels across rows" {
  let boxes = [
    @ocr.Box::new(0, 0, 30, 10),
    @ocr.Box::new(60, 0, 90, 10),
    @ocr.Box::new(0, 14, 30, 24),
    @ocr.Box::new(60, 14, 90, 24),
    @ocr.Box::new(0, 28, 30, 38),
    @ocr.Box::new(60, 28, 90, 38),
  ]
  let labels = ["Soup", "$12.00", "Salad", "8.20", "Pasta", "14.50"]
  let indices = Array::makei(boxes.length(), i => i)
  assert_eq(@vision.sectioned_order_by(indices, i => boxes[i]), [
    0, 2, 4, 1, 3, 5,
  ])
  assert_eq(
    @vision.sectioned_order_by(indices, i => boxes[i], text=i => labels[i]),
    [0, 1, 2, 3, 4, 5],
  )
}

///|
test "receipt rows keep raised amounts with their labels" {
  let boxes = [
    @ocr.Box::new(2, 0, 30, 10),
    @ocr.Box::new(0, 15, 30, 25),
    @ocr.Box::new(60, 11, 90, 21),
    @ocr.Box::new(0, 31, 30, 41),
    @ocr.Box::new(60, 27, 90, 37),
    @ocr.Box::new(0, 47, 30, 57),
    @ocr.Box::new(60, 43, 90, 53),
    @ocr.Box::new(2, 62, 30, 72),
  ]
  let labels = [
    "Menu", "Soup", "12.00", "Salad", "8.20", "Pasta", "14.50", "Thank you",
  ]
  let indices = Array::makei(boxes.length(), i => i)
  assert_eq(
    @vision.sectioned_order_by(indices, i => boxes[i], text=i => labels[i]),
    indices,
  )
}

///|
test "consistent baseline tilt keeps slanted row fragments together" {
  let boxes = [
    @ocr.Box::new(0, 20, 60, 30),
    @ocr.Box::new(66, 8, 126, 18),
    @ocr.Box::new(0, 43, 60, 53),
    @ocr.Box::new(66, 31, 126, 41),
    @ocr.Box::new(0, 66, 60, 76),
    @ocr.Box::new(66, 54, 126, 64),
  ]
  let indices = Array::makei(boxes.length(), i => i)
  let normal = @vision.sectioned_order_by(indices, i => boxes[i])
  assert_eq(normal, [1, 0, 3, 2, 5, 4])
  assert_eq(
    @vision.sectioned_order_by(indices, i => boxes[i], baseline_slope=_ => {
      -0.18F
    }),
    indices,
  )
  assert_eq(
    @vision.sectioned_order_by(indices, i => boxes[i], baseline_slope=i => {
      if i % 2 == 0 {
        -0.18F
      } else {
        0.18F
      }
    }),
    normal,
  )
}

///|
test "estimates a shorter sampling window for a tilted line" {
  let scores = Array::make(40 * 20, 0.0F)
  for x in 4..<36 {
    let top = 4 + x / 5
    for y in top..<(top + 4) {
      scores[y * 40 + x] = 0.9F
    }
  }
  let crops = @vision.text_crops(
    scores,
    width=40,
    height=20,
    image_width=80,
    image_height=40,
  )
  assert_eq(crops.length(), 1)
  assert_true(
    crops[0].height() <
    @float.Float::from_int(crops[0].bounds.bottom - crops[0].bounds.top),
  )
}

///|
test "deskews moderately tilted lines in both directions" {
  for direction in [-1, 1] {
    let scores = Array::make(64 * 48, 0.0F)
    for x in 4..<60 {
      let top = 22 + direction * ((x - 32) * 3 / 5)
      for y in top..<(top + 4) {
        scores[y * 64 + x] = 0.9F
      }
    }
    let crops = @vision.text_crops(
      scores,
      width=64,
      height=48,
      image_width=128,
      image_height=96,
    )
    assert_eq(crops.length(), 1)
    let crop = crops[0]
    let slope = crop.baseline_slope() * @float.Float::from_int(direction)
    assert_true(slope > 0.55F && slope < 0.65F)
    let envelope = crop.bounds.bottom - crop.bounds.top
    assert_true(crop.height() * 2.0F < @float.Float::from_int(envelope))
  }
}

///|
test "orders overlapping skewed lines from top to bottom" {
  let upper = @ocr.Box::new(30, 0, 90, 45)
  let lower = @ocr.Box::new(10, 14, 92, 55)
  let sorted = @vision.reading_order([lower, upper])
  assert_eq(sorted.map(box => box.top), [0, 14])
}

///|
test "recovers dense columns under a heading when the gutter closes" {
  let boxes = [@ocr.Box::new(10, 0, 150, 10)]
  for i in 0..<8 {
    let top = 14 + 12 * i
    boxes.push(@ocr.Box::new(10, top, 104, top + 10))
    boxes.push(@ocr.Box::new(102, top, 196, top + 10))
  }
  let indices = Array::makei(boxes.length(), index => index)
  let ordered = @vision.sectioned_order_by(indices, index => boxes[index])
  assert_eq(ordered, [0, 1, 3, 5, 7, 9, 11, 13, 15, 2, 4, 6, 8, 10, 12, 14, 16])
}

///|
test "keeps headings with their columns across a wide vertical gap" {
  let boxes = [
    @ocr.Box::new(10, 10, 110, 30),
    @ocr.Box::new(10, 75, 95, 95),
    @ocr.Box::new(150, 75, 230, 95),
    @ocr.Box::new(10, 134, 125, 146),
    @ocr.Box::new(150, 134, 270, 146),
    @ocr.Box::new(10, 151, 123, 163),
    @ocr.Box::new(150, 151, 265, 163),
    @ocr.Box::new(10, 168, 120, 180),
    @ocr.Box::new(150, 168, 268, 180),
    @ocr.Box::new(10, 185, 121, 197),
    @ocr.Box::new(150, 185, 264, 197),
  ]
  let indices = Array::makei(boxes.length(), index => index)
  assert_eq(@vision.sectioned_order_by(indices, index => boxes[index]), [
    0, 1, 3, 5, 7, 9, 2, 4, 6, 8, 10,
  ])
}

///|
test "tiles own each pixel exactly once with bounded overlapping windows" {
  let tiles = @vision.detection_tiles(100, 110, 64)
  assert_eq(tiles.length(), 4)
  assert_true(tiles[0].window.right > tiles[1].window.left)
  for y in 0..<110 {
    for x in 0..<100 {
      let mut owners = 0
      for tile in tiles {
        let core = tile.core
        if x >= core.left && x < core.right && y >= core.top && y < core.bottom {
          owners += 1
        }
        assert_true(tile.window.right - tile.window.left <= 64)
        assert_true(tile.window.bottom - tile.window.top <= 64)
      }
      assert_eq(owners, 1)
    }
  }
}

///|
test "tile grid absorbs page-edge pixels before adding a new window" {
  for extent in 60..<=210 {
    let tiles = @vision.detection_tiles(extent, 24, 64)
    let expected = if extent <= 64 { 1 } else { 2 + (extent - 65) / 48 }
    assert_eq(tiles.length(), expected)
    let mut seam = 0
    let mut previous_right = 0
    for index, tile in tiles {
      assert_eq(tile.core.left, seam)
      assert_true(tile.core.right > seam)
      assert_true(tile.window.left <= tile.core.left)
      assert_true(tile.core.right <= tile.window.right)
      assert_true(tile.window.right - tile.window.left <= 64)
      if index > 0 {
        assert_true(previous_right - tile.window.left >= 16)
      }
      seam = tile.core.right
      previous_right = tile.window.right
    }
    assert_eq(seam, extent)
  }
}

///|
test "strip mosaic joins a component crossing a core seam" {
  let strips = @vision.detection_strips(64, 80, 48)
  assert_eq(strips.length(), 2)
  let seam = strips[0].core.bottom
  let mosaic = @vision.DetectionMosaic::new(64, 80, 64)
  for index, strip in strips {
    let height = strip.window.bottom - strip.window.top
    let scores = Array::makei(64 * height, i => {
      let x = i % 64
      let y = i / 64 + strip.window.top
      if x >= 10 && x < 54 && y >= seam - 3 && y < seam + 3 {
        0.9F
      } else {
        0.0F
      }
    })
    if index == 1 {
      assert_eq(mosaic.crops().length(), 0)
      assert_false(mosaic.add(strip, 63, height, scores[:]))
    }
    assert_true(mosaic.add(strip, 64, height, scores[:]))
    assert_false(mosaic.add(strip, 64, height, scores[:]))
  }
  let page = Array::makei(64 * 80, i => {
    let x = i % 64
    let y = i / 64
    if x >= 10 && x < 54 && y >= seam - 3 && y < seam + 3 {
      0.9F
    } else {
      0.0F
    }
  })
  let expected = @vision.text_regions(
    page,
    width=64,
    height=80,
    image_width=64,
    image_height=80,
  )
  fn coordinates(box : @ocr.Box) -> (Int32, Int32, Int32, Int32) {
    (box.left, box.top, box.right, box.bottom)
  }
  assert_eq(
    mosaic.crops().map(crop => coordinates(crop.text_bounds())),
    expected.map(coordinates),
  )
}

///|
test "tile halos do not emit foreign centers or duplicate global crops" {
  let tile = @vision.detection_tiles(96, 48, 64)[1]
  let scores = Array::make(56 * 48, 0.0F)
  for y in 12..<18 {
    for x in 0..<4 {
      scores[y * 56 + x] = 0.9F
      scores[y * 56 + x + 20] = 0.9F
    }
  }
  let candidates = @vision.text_crops(
    scores,
    width=56,
    height=48,
    image_width=56,
    image_height=48,
  )
  assert_eq(candidates.length(), 2)
  let crops = []
  @vision.merge_tile_crops(crops, tile, candidates)
  @vision.merge_tile_crops(crops, tile, candidates)
  assert_eq(crops.length(), 1)
  assert_true(crops[0].bounds.left >= tile.core.left)
}

///|
test "DB rejects small components and maps a larger region into source pixels" {
  let scores = Array::make(100, 0.0F)
  scores[0] = 0.9F
  for y in 4..<7 {
    for x in 4..<8 {
      scores[y * 10 + x] = 0.9F
    }
  }
  let boxes = @vision.text_regions(
    scores,
    width=10,
    height=10,
    image_width=20,
    image_height=30,
  )
  assert_eq(boxes.length(), 1)
  assert_eq([boxes[0].left, boxes[0].top, boxes[0].right, boxes[0].bottom], [
    6, 9, 18, 24,
  ])
}

///|
test "DB localization keeps smaller margins than the recognizer crop at the page edge" {
  let scores = Array::make(100 * 60, 0.0F)
  for y in 20..<30 {
    for x in 0..<50 {
      scores[y * 100 + x] = 0.9F
    }
  }
  let crops = @vision.text_crops(
    scores,
    width=100,
    height=60,
    image_width=100,
    image_height=60,
  )
  assert_eq(crops.length(), 1)
  let sample = crops[0].bounds
  let text = crops[0].text_bounds()
  assert_eq(
    (sample.left, sample.top, sample.right, sample.bottom),
    (0, 14, 56, 36),
  )
  assert_eq((text.left, text.top, text.right, text.bottom), (0, 17, 53, 33))
}
///|
test "form layout keeps slightly misaligned field values on their rows" {
  let boxes = [
    @ocr.Box::new(110, 6, 170, 26),
    @ocr.Box::new(12, 15, 65, 35),
    @ocr.Box::new(100, 60, 161, 82),
    @ocr.Box::new(9, 57, 59, 77),
  ]
  let order = @vision.row_order_by([0, 1, 2, 3], index => boxes[index])
  assert_eq(order, [1, 0, 3, 2])
}

///|
test "form layout aligns rows across a tilted page" {
  let boxes = [
    @ocr.Box::new(10, 14, 70, 34),
    @ocr.Box::new(210, 34, 270, 54),
    @ocr.Box::new(10, 39, 70, 59),
    @ocr.Box::new(210, 59, 270, 79),
  ]
  let items = [0, 1, 2, 3]
  let bounds = index => boxes[index]
  assert_eq(@vision.row_order_by(items, bounds), [0, 2, 1, 3])
  assert_eq(
    @vision.row_order_with_slope_by(items, bounds, _ => 0.1F),
    [0, 1, 2, 3],
  )
}

///|
test "rotation samples detector and recognizer tensors from the source pixels" {
  let image : @image.ImageData = {
    width: 61,
    height: 39,
    data: Bytes::from_array(
      FixedArray::makei(61 * 39 * 4, i => ((i * 71 + i / 61) % 256).to_byte()),
    ),
  }
  let rotations : Array[@vision.PageRotation] = [Unrotated, Clockwise, HalfTurn, Counterclockwise]
  for rotation in rotations {
    let actual_page = rotation.apply(image)
    let (width, height) = rotation.oriented_size(image)
    assert_eq((width, height), (actual_page.width, actual_page.height))
    let area = @ocr.Box::new(3, 2, width - 4, height - 3)
    let detector = @vision.detector_input(actual_page, area, 48, false)
    let sampled = @vision.detector_input(image, area, 48, false, rotation~)
    assert_eq((sampled.width, sampled.height), (detector.width, detector.height))
    assert_eq(sampled.values, detector.values)

    let map = Array::make(width * height, 0.0F)
    for x in 4..<(width - 4) {
      for y in (5 + x / 4)..<(10 + x / 4) {
        map[y * width + x] = 0.96F
      }
    }
    let crops = @vision.text_crops(
      map, width~, height~, image_width=width, image_height=height,
    )
    assert_eq(crops.length(), 1)
    assert_true(crops[0].baseline_slope() > 0.0F)
    let recognizer = @vision.recognizer_input(actual_page, crops[0])
    let sampled = @vision.recognizer_input(image, crops[0], rotation~)
    assert_eq((sampled.width, sampled.height), (recognizer.width, recognizer.height))
    assert_eq(sampled.values, recognizer.values)
  }
}
