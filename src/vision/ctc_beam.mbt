///|
let ctc_beam_width = 8

///|
priv struct BeamPath {
  mut mass : Double
  mut best : Double
  mut confidence_sum : Float
}

///|
fn BeamPath::empty() -> Self {
  { mass: 0.0, best: 0.0, confidence_sum: 0.0F, }
}

///|
fn BeamPath::merge_transition(
  self : Self,
  source : Self,
  score : Float,
  emits~ : Bool = false,
) -> Unit {
  if score > 0.0F {
    let probability = score.to_double()
    self.mass += source.mass * probability
    let best = source.best * probability
    if best > self.best {
      self.best = best
      self.confidence_sum = source.confidence_sum +
        (if emits { score } else { 0.0F })
    }
  }
}

///|
priv struct BeamEntry {
  prefix : Int32
  blank : BeamPath
  nonblank : BeamPath
}

///|
fn BeamEntry::mass(self : Self) -> Double {
  self.blank.mass + self.nonblank.mass
}

///|
fn BeamEntry::combined(self : Self) -> BeamPath {
  let best = if self.blank.best >= self.nonblank.best {
    self.blank
  } else {
    self.nonblank
  }
  { mass: self.mass(), best: best.best, confidence_sum: best.confidence_sum, }
}

///|
fn beam_entry(entries : Map[Int32, BeamEntry], id : Int32) -> BeamEntry {
  match entries.get(id) {
    Some(entry) => entry
    None => {
      let entry : BeamEntry = {
        prefix: id,
        blank: BeamPath::empty(),
        nonblank: BeamPath::empty(),
      }
      entries[id] = entry
      entry
    }
  }
}

///|
fn add_candidate(
  top : Array[(Int32, Float)],
  index : Int32,
  score : Float,
) -> Unit {
  if score > 0.0F &&
    (top.length() < ctc_beam_width || score > top[top.length() - 1].1) {
    top.push((index, score))
    top.sort_by((a, b) => {
      let order = b.1.compare(a.1)
      if order != 0 {
        order
      } else {
        a.0.compare(b.0)
      }
    })
    top.truncate(top.length().min(ctc_beam_width))
  }
}

///|
fn ctc_beam(
  probabilities : ArrayView[Float],
  classes : Int32,
  labels : Array[String],
  allowed : ArrayView[Int32]?,
  output? : Array[Int32],
) -> (String, Float) {
  // Merge alignments at the same prefix while preserving model-class identity.
  let prefixes = [(-1, 0)]
  let ids : Map[(Int32, Int32), Int32] = Map([])
  let mut entries : Array[BeamEntry] = [
    {
      prefix: 0,
      blank: { mass: 1.0, best: 1.0, confidence_sum: 0.0F, },
      nonblank: BeamPath::empty(),
    },
  ]
  let top = []
  for step in 0..<(probabilities.length() / classes) {
    let offset = step * classes
    top.clear()
    match allowed {
      Some(indices) =>
        for c in indices {
          add_candidate(top, c, probabilities[offset + c])
        }
      None =>
        for c in 1..<classes {
          add_candidate(top, c, probabilities[offset + c])
        }
    }
    let next : Map[Int32, BeamEntry] = Map([])
    for entry in entries {
      let combined = entry.combined()
      let last = prefixes[entry.prefix].1
      let same = beam_entry(next, entry.prefix)
      same.blank.merge_transition(combined, probabilities[offset])
      // Repeating a nonblank emission without a blank keeps the same prefix.
      if last != 0 {
        same.nonblank.merge_transition(
          entry.nonblank,
          probabilities[offset + last],
        )
      }
      for candidate in top {
        let (c, score) = candidate
        let source = if c == last { entry.blank } else { combined }
        if source.mass > 0.0 {
          let key = (entry.prefix, c)
          let id = match ids.get(key) {
            Some(id) => id
            None => {
              let id = prefixes.length()
              prefixes.push(key)
              ids[key] = id
              id
            }
          }
          beam_entry(next, id).nonblank.merge_transition(
            source,
            score,
            emits=true,
          )
        }
      }
    }
    entries = next.values().collect()
    entries.sort_by((a, b) => {
      let order = b.mass().compare(a.mass())
      if order != 0 {
        order
      } else {
        a.prefix.compare(b.prefix)
      }
    })
    entries.truncate(entries.length().min(ctc_beam_width))
    guard entries.get(0) is Some(leader) && leader.mass() > 0.0 else {
      return ("", 0.0F)
    }
    // Scale both sets of scores uniformly to avoid vanishing products.
    let mass_scale = leader.mass()
    let mut best_scale = 0.0
    for entry in entries {
      best_scale = best_scale.max(entry.blank.best).max(entry.nonblank.best)
    }
    for entry in entries {
      entry.blank.mass /= mass_scale
      entry.nonblank.mass /= mass_scale
      if best_scale > 0.0 {
        entry.blank.best /= best_scale
        entry.nonblank.best /= best_scale
      }
    }
  }
  let winner = entries[0]
  if winner.prefix == 0 {
    return ("", 0.0F)
  }
  let symbols = []
  let mut id = winner.prefix
  while id != 0 {
    let (parent, label) = prefixes[id]
    symbols.push(label)
    id = parent
  }
  let text = StringBuilder()
  for index in 0..<symbols.length() {
    let label = symbols[symbols.length() - index - 1]
    write_ctc_label(text, labels, label)
    if output is Some(sequence) {
      sequence.push(label)
    }
  }
  (
    text.to_string(),
    winner.combined().confidence_sum / @float.Float::from_int(symbols.length()),
  )
}
