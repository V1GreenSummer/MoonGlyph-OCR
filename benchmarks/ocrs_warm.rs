use std::error::Error;
use std::io::{self, Write};
use std::time::Instant;

use ocrs::{DecodeMethod, ImageSource, OcrEngine, OcrEngineParams, TextItem, TextLine};
use rten::Model;
use serde_json::{json, Value};

fn recognize(engine: &OcrEngine, encoded: &[u8]) -> Result<Vec<Option<TextLine>>, Box<dyn Error>> {
    let image = image::load_from_memory(encoded)?.into_rgb8();
    let source = ImageSource::from_bytes(image.as_raw(), image.dimensions())?;
    let input = engine.prepare_input(source)?;
    let boxes = engine.detect_words(&input)?;
    let lines = engine.find_text_lines(&input, &boxes);
    Ok(engine.recognize_text(&input, &lines)?)
}

fn main() -> Result<(), Box<dyn Error>> {
    let args: Vec<_> = std::env::args().collect();
    let [_, det, rec, manifest, repeats] = args.as_slice() else {
        return Err("Usage: ocrs_warm DETECTOR RECOGNIZER CASES.json REPEATS".into());
    };
    let count = repeats.parse::<usize>()?;
    if !(1..=100).contains(&count) {
        return Err("expected 1–100 trials per image".into());
    }
    let cases: Vec<Value> = serde_json::from_slice(&std::fs::read(manifest)?)?;
    if cases.is_empty() {
        return Err("expected a nonempty manifest".into());
    }
    let engine = OcrEngine::new(OcrEngineParams {
        detection_model: Some(Model::load_file(det)?),
        recognition_model: Some(Model::load_file(rec)?),
        allowed_chars: std::env::var("OCR_BENCH_ALLOWED_CHARS").ok(),
        decode_method: if std::env::var("OCR_BENCH_CTC_BEAM").as_deref() == Ok("1") {
            DecodeMethod::BeamSearch { width: 100 }
        } else {
            DecodeMethod::Greedy
        },
        ..Default::default()
    })?;
    let mut output = io::stdout().lock();
    let record_layout = std::env::var("OCR_BENCH_LAYOUT").as_deref() == Ok("1");
    let record_words = std::env::var("OCR_BENCH_WORDS").as_deref() == Ok("1");
    for (index, case) in cases.iter().enumerate() {
        let image = case["image"].as_str().ok_or("expected an image path")?;
        let bytes = std::fs::read(image)?;
        if index == 0 {
            recognize(&engine, &bytes)?;
        }
        let mut elapsed = Vec::with_capacity(count);
        let mut text = String::new();
        let mut layout = None;
        let mut word_regions = None;
        for trial in 0..count {
            let start = Instant::now();
            let lines = recognize(&engine, &bytes)?;
            let transcript = lines
                .iter()
                .flatten()
                .map(ToString::to_string)
                .collect::<Vec<_>>()
                .join("\n");
            let words = record_words.then(|| {
                lines
                    .iter()
                    .flatten()
                    .flat_map(|line| line.words())
                    .map(|word| {
                        let vertices = word
                            .rotated_rect()
                            .corners()
                            .map(|point| [point.x.round() as i32, point.y.round() as i32]);
                        (word.to_string(), vertices)
                    })
                    .collect::<Vec<_>>()
            });
            elapsed.push(start.elapsed().as_millis());
            if trial == 0 {
                text = transcript;
                word_regions = words;
                if record_layout {
                    let regions = lines
                        .iter()
                        .flatten()
                        .map(|line| {
                            let vertices = line
                                .rotated_rect()
                                .corners()
                                .map(|point| [point.x.round() as i32, point.y.round() as i32]);
                            json!({ "vertices": vertices })
                        })
                        .collect::<Vec<_>>();
                    layout = Some(regions);
                }
            }
        }
        let mut record = json!({ "image": image, "elapsed_ms": elapsed, "text": text });
        if let Some(regions) = layout {
            record["regions"] = json!(regions);
        }
        if let Some(words) = word_regions {
            let words = words
                .into_iter()
                .map(|(text, vertices)| json!({ "text": text, "vertices": vertices }))
                .collect::<Vec<_>>();
            record["word_regions"] = json!(words);
        }
        writeln!(output, "{record}")?;
    }
    Ok(())
}
