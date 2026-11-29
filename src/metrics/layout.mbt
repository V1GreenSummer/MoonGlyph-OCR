///|
/// Sufficient counts for line precision, recall, and pairwise reading order.
pub struct LayoutScore {
  references : Int32
  predictions : Int32
  matches : Int32
  ordered_pairs : Int64
  matched_pairs : Int64
}

///|
/// Scores for both predictions and the reading order of jointly matched lines.
pub struct LayoutComparison {
  first : LayoutScore
  second : LayoutScore
  shared_pairs : Int64
  first_shared_ordered : Int64
  second_shared_ordered : Int64
}

///|
/// Match axis-aligned envelopes one-to-one at IoU >= 0.5. Within each
/// prediction, try higher-IoU references first before reassigning a match.
/// `compatible` can reject a pair by its reference and prediction indices.
pub fn score_layout(
  references : ArrayView[@ocr.Box],
  predictions : ArrayView[@ocr.Box],
  compatible~ : (Int32, Int32) -> Bool = (_, _) => true,
) -> LayoutScore {
  let (owner, matches) = match_layout(references, predictions, compatible~)
  layout_score(owner, matches, predictions.length())
}

///|
pub fn compare_layout_order(
  references : ArrayView[@ocr.Box],
  first : ArrayView[@ocr.Box],
  second : ArrayView[@ocr.Box],
  first_compatible~ : (Int32, Int32) -> Bool = (_, _) => true,
  second_compatible~ : (Int32, Int32) -> Bool = (_, _) => true,
) -> LayoutComparison {
  let (first_owner, first_matches) = match_layout(
    references,
    first,
    compatible=first_compatible,
  )
  let (second_owner, second_matches) = match_layout(
    references,
    second,
    compatible=second_compatible,
  )
  let mut shared_pairs = 0L
  let mut first_shared_ordered = 0L
  let mut second_shared_ordered = 0L
  let shared = []
  for index in 0..<references.length() {
    if first_owner[index] >= 0 && second_owner[index] >= 0 {
      for previous in shared {
        shared_pairs += 1L
        if first_owner[previous] < first_owner[index] {
          first_shared_ordered += 1L
        }
        if second_owner[previous] < second_owner[index] {
          second_shared_ordered += 1L
        }
      }
      shared.push(index)
    }
  }
  {
    first: layout_score(first_owner, first_matches, first.length()),
    second: layout_score(second_owner, second_matches, second.length()),
    shared_pairs,
    first_shared_ordered,
    second_shared_ordered,
  }
}

///|
fn match_layout(
  references : ArrayView[@ocr.Box],
  predictions : ArrayView[@ocr.Box],
  compatible~ : (Int32, Int32) -> Bool = (_, _) => true,
) -> (Array[Int32], Int32) {
  let adjacency = Array::makei(predictions.length(), prediction_index => {
    let prediction = predictions[prediction_index]
    let candidates : Array[(Int32, Double)] = []
    for index, reference in references {
      let overlap = iou(reference, prediction)
      if overlap >= 0.5 && compatible(index, prediction_index) {
        candidates.push((index, overlap))
      }
    }
    candidates.sort_by((a, b) => b.1.compare(a.1))
    candidates.map(candidate => candidate.0)
  })
  let owner = Array::make(references.length(), -1)
  let seen = Array::make(references.length(), -1)
  let mut matches = 0
  for index in 0..<predictions.length() {
    if augment(index, index, adjacency, owner, seen) {
      matches += 1
    }
  }
  (owner, matches)
}

///|
fn layout_score(
  owner : Array[Int32],
  matches : Int32,
  predictions : Int32,
) -> LayoutScore {
  let mut ordered_pairs = 0L
  for right in 0..<owner.length() {
    if owner[right] >= 0 {
      for left in 0..<right {
        if owner[left] >= 0 && owner[left] < owner[right] {
          ordered_pairs += 1L
        }
      }
    }
  }
  {
    references: owner.length(),
    predictions,
    matches,
    ordered_pairs,
    matched_pairs: matches.to_int64() * (matches - 1).to_int64() / 2L,
  }
}

///|
fn augment(
  prediction : Int32,
  stamp : Int32,
  adjacency : Array[Array[Int32]],
  owner : Array[Int32],
  seen : Array[Int32],
) -> Bool {
  for reference in adjacency[prediction] {
    if seen[reference] == stamp {
      continue
    }
    seen[reference] = stamp
    if owner[reference] < 0 ||
      augment(owner[reference], stamp, adjacency, owner, seen) {
      owner[reference] = prediction
      return true
    }
  }
  false
}

///|
fn iou(a : @ocr.Box, b : @ocr.Box) -> Double {
  let overlap_x = a.right.min(b.right).to_double() -
    a.left.max(b.left).to_double()
  let overlap_y = a.bottom.min(b.bottom).to_double() -
    a.top.max(b.top).to_double()
  if overlap_x <= 0.0 || overlap_y <= 0.0 {
    return 0.0
  }
  let intersection = overlap_x * overlap_y
  let area_a = (a.right.to_double() - a.left.to_double()) *
    (a.bottom.to_double() - a.top.to_double())
  let area_b = (b.right.to_double() - b.left.to_double()) *
    (b.bottom.to_double() - b.top.to_double())
  intersection / (area_a + area_b - intersection)
}
