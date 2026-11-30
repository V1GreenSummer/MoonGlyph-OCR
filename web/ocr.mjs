import { embeddedAlphabet, embeddedMetadata } from "./onnx-metadata.mjs";

const maxEncodedImageBytes = 64 * 1024 * 1024;

function checkByteLength(length, limit) {
  if (length > limit) throw new RangeError("Encoded image exceeds 64 MiB");
}

async function bytes(source, limit = Infinity, signal) {
  signal?.throwIfAborted();
  if (source instanceof Uint8Array || source instanceof ArrayBuffer) {
    checkByteLength(source.byteLength, limit);
    return source instanceof Uint8Array ? source : new Uint8Array(source);
  }
  if (source instanceof Blob) {
    checkByteLength(source.size, limit);
    return new Uint8Array(await source.arrayBuffer());
  }
  if (typeof source !== "string" && !(source instanceof URL)) {
    throw new TypeError("Expected typed bytes, a Blob, or a URL");
  }
  const response = await fetch(source, { signal });
  if (!response.ok) throw new Error("OCR asset download failed (" + response.status + ")");
  if (limit === Infinity || response.body === null) {
    checkByteLength(Number(response.headers.get("content-length")), limit);
    const encoded = new Uint8Array(await response.arrayBuffer());
    checkByteLength(encoded.byteLength, limit);
    return encoded;
  }
  const reader = response.body.getReader();
  const chunks = [];
  let size = 0;
  try {
    checkByteLength(Number(response.headers.get("content-length")), limit);
    for (;;) {
      const { done, value } = await reader.read();
      if (done) break;
      size += value.byteLength;
      checkByteLength(size, limit);
      chunks.push(value);
    }
  } catch (error) {
    await reader.cancel().catch(() => {});
    throw error;
  } finally {
    reader.releaseLock();
  }
  const encoded = new Uint8Array(size);
  let offset = 0;
  for (const chunk of chunks) {
    encoded.set(chunk, offset);
    offset += chunk.byteLength;
  }
  return encoded;
}

export function readOcrInput(source, signal) {
  return bytes(source, maxEncodedImageBytes, signal);
}

async function openModel(runtime, model, options, outputCount = 1, inputCount = 1) {
  const session = await runtime.InferenceSession.create(model, options);
  if (session.inputNames.length !== inputCount || session.outputNames.length !== outputCount) {
    await session.release();
    throw new Error(`Expected an OCR model with ${inputCount} input(s) and ${outputCount} output(s)`);
  }
  return session;
}

async function runModel(runtime, session, input, decode) {
  const tensor = new runtime.Tensor("float32", input.data, input.dims);
  let output;
  try {
    const results = await session.run({ [session.inputNames[0]]: tensor });
    output = results[session.outputNames[0]];
    if (!output || output.type !== "float32") throw new Error("Expected a float32 model output");
    return decode(output.dims, output.data);
  } finally {
    try {
      output?.dispose();
    } finally {
      tensor.dispose();
    }
  }
}

/** Create an offline OCR engine once its models and the WASM runtime have loaded. */
export async function createOcr({
  core, runtime, detector, recognizer, alphabet, centeredDetector = true, preset = "fast",
  detectorLimit = preset === "fast" ? 768 : 1792,
  tileSize = 0, anchorLayout = false, sessionOptions = {},
  allowedChars, beamSearch = false, sectionLayout = preset === "document",
  rotation = 0, orientationModel, tableModel, tableDetectorModel, words = false,
  recoverEmpty = false, recoverSideways = false,
  recognizerLimit = preset === "fast" ? 768 : 1280,
  stripHeight = preset !== "fast" && tileSize === 0 && detectorLimit >= 320 ? 320 : 0,
}) {
  if (!["fast", "document", "form", "line"].includes(preset)) {
    throw new RangeError("OCR preset must be fast, document, form, or line");
  }
  if (!Number.isInteger(detectorLimit) || detectorLimit < 32 || detectorLimit > 2048) {
    throw new RangeError("Detector limit must be an integer from 32 to 2048");
  }
  if (!Number.isInteger(recognizerLimit) || recognizerLimit < 32 || recognizerLimit > 2048) {
    throw new RangeError("Recognizer limit must be an integer from 32 to 2048");
  }
  if (!Number.isInteger(tileSize) || (tileSize !== 0 && (tileSize < 256 || tileSize > 2048))) {
    throw new RangeError("Tile size must be zero or an integer from 256 to 2048");
  }
  if (!Number.isInteger(stripHeight) ||
      (stripHeight !== 0 && (stripHeight < 256 || stripHeight > detectorLimit))) {
    throw new RangeError("Strip height must be zero or an integer from 256 through the detector limit");
  }
  if (stripHeight !== 0 && tileSize !== 0) {
    throw new RangeError("Choose either strip detection or tiles");
  }
  if (allowedChars !== undefined && typeof allowedChars !== "string") {
    throw new TypeError("Allowed characters must be a string");
  }
  if (typeof beamSearch !== "boolean") throw new TypeError("Beam search must be a boolean");
  if (typeof words !== "boolean") throw new TypeError("Words must be a boolean");
  if (typeof recoverEmpty !== "boolean") throw new TypeError("recoverEmpty must be a boolean");
  if (typeof recoverSideways !== "boolean") throw new TypeError("recoverSideways must be a boolean");
  const retryEmpty = recoverEmpty || recoverSideways;
  if (![0, 90, 180, 270].includes(rotation)) {
    throw new RangeError("Page rotation must be 0, 90, 180, or 270");
  }
  if (orientationModel !== undefined && rotation !== 0) {
    throw new RangeError("Use either a manual rotation or an orientation model");
  }
  if (tableDetectorModel !== undefined && tableModel === undefined) {
    throw new Error("Automatic table recognition requires a SLANet table model");
  }
  const [detectorBytes, recognizerBytes, orientationBytes, tableBytes, tableDetectorBytes] = await Promise.all([
    bytes(detector), bytes(recognizer), orientationModel === undefined ? undefined : bytes(orientationModel),
    tableModel === undefined ? undefined : bytes(tableModel),
    tableDetectorModel === undefined ? undefined : bytes(tableDetectorModel),
  ]);
  const labels = core.parseAlphabet(alphabet ?? embeddedAlphabet(recognizerBytes));
  if (core.alphabetSize(labels) === 0) throw new Error("Empty recognition alphabet");
  const tableLabels = tableBytes === undefined ? undefined : core.parseAlphabet(embeddedAlphabet(tableBytes));
  if (tableLabels !== undefined && !core.isTableAlphabet(tableLabels)) {
    throw new Error("Expected the SLANet table vocabulary");
  }
  const tableCoordinates = tableBytes === undefined ? undefined : embeddedMetadata(tableBytes, "table_box_coordinates");
  if (tableCoordinates !== undefined && !["square", "image"].includes(tableCoordinates)) {
    throw new Error("Invalid table coordinate metadata");
  }
  const tableSequenceLimit = tableBytes === undefined ? 0 :
    core.tableSequenceLimit(embeddedMetadata(tableBytes, "table_sequence_limit") ?? "");
  const legacyTableSequence = tableBytes === undefined ? 0 : core.tableSequenceLimit("");
  const adjustableTableSequence = tableSequenceLimit > legacyTableSequence;
  if (tableBytes !== undefined && tableSequenceLimit === 0) {
    throw new Error("Invalid table sequence limit metadata");
  }
  const decoder = allowedChars === undefined && !beamSearch && !words && preset !== "form" && tableLabels === undefined
    ? undefined
    : core.makeDecoder(labels, allowedChars ?? "", allowedChars === undefined, beamSearch);
  const options = { executionProviders: ["wasm"], ...sessionOptions };
  const det = await openModel(runtime, detectorBytes, options);
  let rec;
  let orientation;
  let table;
  let tableDetector;
  let tableDetectorProfile;
  try {
    rec = await openModel(runtime, recognizerBytes, options);
    if (orientationBytes !== undefined) orientation = await openModel(runtime, orientationBytes, options);
    if (tableBytes !== undefined) {
      table = await openModel(runtime, tableBytes, { logSeverityLevel: 3, ...options }, 2,
        adjustableTableSequence ? 2 : 1);
      if (adjustableTableSequence && table.inputNames[1] !== "table_sequence_positions") {
        throw new Error("Missing adjustable SLANet sequence input");
      }
    }
    if (tableDetectorBytes !== undefined) {
      tableDetector = await runtime.InferenceSession.create(tableDetectorBytes, { logSeverityLevel: 3, ...options });
      if (tableDetector.inputNames.join(",") !== "image,scale_factor" ||
          tableDetector.outputNames.join(",") !== "fetch_name_0,fetch_name_1") {
        throw new Error("Expected a compatible GFL table detector");
      }
      const shape = tableDetector.inputMetadata[0]?.shape;
      if (shape?.length !== 4 || shape[1] !== 3 ||
          !Number.isInteger(shape[2]) || !Number.isInteger(shape[3])) {
        throw new Error("Invalid table detector input shape");
      }
      tableDetectorProfile = core.tableDetectorProfile(shape[2], shape[3]);
    }
  } catch (error) {
    for (const model of [tableDetector, table, orientation, rec, det]) await model?.release().catch(() => {});
    throw error;
  }

  async function detectTables(page) {
    const input = core.tableDetectorInput(page, tableDetectorProfile);
    const image = new runtime.Tensor("float32", input.data, input.dims);
    let scale;
    let data;
    try {
      const scaleFactors = Float32Array.from(core.tableDetectorScale(page, tableDetectorProfile));
      scale = new runtime.Tensor("float32", scaleFactors, [1, 2]);
      ({ fetch_name_0: data } = await tableDetector.run({ image, scale_factor: scale }, ["fetch_name_0"]));
      if (data?.type !== "float32" || data.dims.length !== 2 || data.dims[1] !== 6 || data.dims[0] > 100) {
        throw new Error("Invalid table detector output shape");
      }
      return JSON.parse(core.decodeTableDetections(page, data.data, tableDetectorProfile));
    } finally {
      data?.dispose();
      scale?.dispose();
      image.dispose();
    }
  }

  async function recognizeAutomaticTables(source) {
    const results = [];
    for (const { bounds, confidence, crop } of await detectTables(source)) {
      const { left, top, right, bottom } = crop;
      const page = core.cropTableRegion(source, left, top, right, bottom);
      try {
        results.push({ bounds, confidence, table: await recognizeTablePage(page, [left, top]), error: null });
      } catch (error) {
        if (error.name !== "TableDecodeError") throw error;
        results.push({ bounds, confidence, table: null, error: error.message });
      }
    }
    return results;
  }

  async function recognizeTablePage(page, [left, top] = [0, 0]) {
    let layout;
    try {
      layout = await tableLayoutOnce(page);
    } catch (error) {
      if (error.name !== "TableDecodeError" || error.message !== core.tableSequenceLimitError()) throw error;
      for (const split of core.tableRecoverySplits(page)) {
        const [upper, lower] = core.cropTableSegments(page, split);
        try {
          layout = core.joinTableSegments(await tableLayoutOnce(upper), await tableLayoutOnce(lower), split);
          break;
        } catch (failure) {
          if (failure.name !== "TableDecodeError") throw failure;
        }
      }
      if (layout === undefined) {
        if (!adjustableTableSequence) throw error;
        try {
          layout = await tableLayoutOnce(page, tableSequenceLimit);
        } catch (failure) {
          if (failure.name !== "TableDecodeError" ||
              failure.message !== core.tableSequenceLimitError()) throw failure;
          const stretched = core.stretchTableForRecovery(page);
          if (stretched === page) throw failure;
          try {
            layout = core.restoreStretchedTable(await tableLayoutOnce(stretched, tableSequenceLimit), page, stretched);
          } catch (retryFailure) {
            if (retryFailure.name === "TableDecodeError") throw failure;
            throw retryFailure;
          }
        }
      }
    }
    const { page: textPage, scale } = core.prepareTableTextImage(layout, page);
    const regions = await recognizePageWithRetry(textPage, true);
    const parts = regions.flatMap(region => region.words?.length ? region.words : [region]);
    return JSON.parse(core.serializeTable(layout, parts.map(part => part.text),
      parts.map(({ bounds }) => [bounds.left, bounds.top, bounds.right, bounds.bottom]), left, top, scale));
  }

  async function tableLayoutOnce(page, sequenceLimit = legacyTableSequence) {
    const input = core.tableInput(page);
    const tensor = new runtime.Tensor("float32", input.data, input.dims);
    let budget;
    let outputs;
    try {
      const feeds = { [table.inputNames[0]]: tensor };
      if (adjustableTableSequence) {
        budget = new runtime.Tensor("int64", BigInt64Array.of(BigInt(sequenceLimit)), [1]);
        feeds.table_sequence_positions = budget;
      }
      outputs = await table.run(feeds);
      const findOutput = size => Object.values(outputs).find(({ dims }) =>
        dims.length === 3 && dims[0] === 1 && dims[2] === size);
      const scores = findOutput(50);
      const points = findOutput(8);
      if (scores?.type !== "float32" || points?.type !== "float32" ||
          scores.dims[1] !== points.dims[1] || scores.dims[1] < 1 ||
          scores.dims[1] > Math.max(512, sequenceLimit)) {
        throw new Error("Invalid SLANet output shapes");
      }
      return core.decodeTableLayout(page, scores.data, points.data, tableLabels,
        tableCoordinates === "image", sequenceLimit);
    } finally {
      try {
        for (const output of Object.values(outputs ?? {})) output.dispose();
      } finally {
        try {
          budget?.dispose();
        } finally {
          tensor.dispose();
        }
      }
    }
  }

  async function classifyPage(page) {
    for (const wholePage of [false, true]) {
      const sums = new Float32Array(4);
      for (let turns = 0; turns < 4; turns++) {
        const input = core.orientationInput(page, turns, wholePage);
        await runModel(runtime, orientation, input, (dims, data) => {
          if (dims.length !== 2 || dims[0] !== 1 || dims[1] !== 4 ||
              !core.addOrientationScores(sums, data, turns)) {
            throw new Error("Expected orientation probabilities with shape [1, 4]");
          }
        });
      }
      const correction = core.orientationCorrection(sums);
      if (correction >= 0) return correction;
    }
    return 0;
  }

  function detectMap(page, area, limit, useMap, rotation = 0) {
    const input = core.detectorInput(page, area, limit, centeredDetector, rotation);
    return runModel(runtime, det, input, ([batch, channels, height, width, ...extra], data) => {
      if (batch !== 1 || channels !== 1 || extra.length ||
          !Number.isInteger(width) || !Number.isInteger(height) ||
          width <= 0 || height <= 0 || width > 2048 || height > 2048 ||
          width * height !== data.length) {
        throw new Error("Expected a DB detector output with shape [1, 1, H, W]");
      }
      return useMap(width, height, data);
    });
  }

  function detect(page, area, limit, rotation = 0) {
    return detectMap(page, area, limit,
      (width, height, data) => core.detectorCrops(area, width, height, data), rotation);
  }

  async function detectPage(page, limit, stripSize, rotation) {
    const strips = stripSize === 0 ? [] : core.pageStrips(page, stripSize, rotation);
    if (!strips.length) return detect(page, core.pageBounds(page, rotation), limit, rotation);
    let mosaic;
    for (const strip of strips) {
      await detectMap(page, core.tileBounds(strip), limit, (width, height, data) => {
        mosaic ??= core.newDetectionMosaic(page, width, rotation);
        if (!core.addDetectionStrip(mosaic, strip, width, height, data)) {
          throw new Error("Inconsistent strip detector output");
        }
      }, rotation);
    }
    return core.detectionMosaicCrops(mosaic);
  }

  const rectangle = ({ bounds: { left, top, right, bottom } }) => [left, top, right, bottom];

  async function readCrop(page, crop, tableRequest, splitFields = false, rotation = 0, probe = false) {
    const limit = probe ? Math.min(recognizerLimit, core.sidewaysProbeRecognizerLimit()) : recognizerLimit;
    const input = core.rotatedRecognizerInput(page, crop, limit, rotation);
    const region = await runModel(runtime, rec, input,
      ([batch, time, classes, ...extra], data) => {
        if (batch !== 1 || extra.length || !Number.isInteger(time) ||
            !Number.isInteger(classes) || time <= 0 || classes <= 0 ||
            time * classes !== data.length) {
          throw new Error("Expected a CTC recognizer output with shape [1, time, classes]");
        }
        const decoded = splitFields
          ? core.decodeFormFields(page, crop, data, classes, decoder, recognizerLimit, words, rotation)
          : !probe && (words || tableRequest)
          ? core.decodeRegionWordsWithLimit(page, crop, data, classes, decoder, recognizerLimit, rotation)
          : decoder === undefined
          ? core.decodeRegion(crop, data, classes, labels)
          : core.decodeRegionWith(crop, data, classes, decoder);
        if (!decoded) throw new Error("Recognizer classes do not match the alphabet");
        return JSON.parse(decoded);
      });
    if (region && !splitFields && !probe) {
      const bounds = core.textBounds?.(crop);
      if (bounds) {
        const [left, top, right, bottom] = bounds;
        region.bounds = { left, top, right, bottom };
      }
    }
    return region;
  }

  async function recognizePage(page, tableRequest, limit, stripSize, recovering, rotation) {
    const crops = await detectPage(page, limit, stripSize, rotation);
    const anchorCount = anchorLayout ? core.cropCount(crops) : -1;
    for (const tile of core.pageTiles(page, tileSize, rotation)) {
      core.mergeCrops(crops, tile, await detect(page, core.tileBounds(tile), limit, rotation));
    }
    const regions = [];
    const slopes = [];
    for (const crop of core.orderCrops(crops, anchorCount)) {
      const splitFields = preset === "form" && !tableRequest && !recovering && core.canSplitFormFields(crop);
      const result = await readCrop(page, crop, tableRequest, splitFields, rotation);
      for (const region of splitFields ? result : [result]) {
        if (region && (!recovering || core.keepRecoveredRegion(region.text, region.confidence))) {
          regions.push(region);
          if (sectionLayout || preset === "form") slopes.push(core.baselineSlope?.(crop) ?? 0);
        }
      }
    }
    let ordered = regions;
    if (preset === "line") {
      ordered = core.lineOrder(regions.map(rectangle)).map(index => regions[index]);
    } else if (preset === "form") {
      const boxes = regions.map(rectangle);
      const order = core.rowOrderWithSlope?.(boxes, slopes) ?? core.rowOrder(boxes);
      ordered = order.map(index => regions[index]);
    } else if (sectionLayout) {
      const boxes = regions.map(rectangle);
      const texts = regions.map(({ text }) => text);
      const order = core.sectionOrderWithSlope?.(boxes, texts, slopes) ?? core.sectionOrder(boxes, texts);
      ordered = order.map((index) => regions[index]);
    }
    return ordered;
  }

  let pending = Promise.resolve();
  let closing;
  async function recognizePageWithRetry(page, tableRequest, rotation = 0) {
    let regions = await recognizePage(page, tableRequest, detectorLimit, stripHeight, false, rotation);
    if (!retryEmpty || regions.length) return regions;
    const [limit, strip] = core.emptyDetectionRetry(page, detectorLimit, stripHeight, tileSize, rotation);
    if (limit !== undefined) {
      regions = await recognizePage(page, tableRequest, limit, strip, true, rotation);
    }
    if (preset === "line" && !regions.length) {
      const region = await readCrop(page, core.wholeLineCrop(page, rotation), false, false, rotation);
      if (region && core.keepRecoveredRegion(region.text, region.confidence)) return [region];
    }
    return regions;
  }

  async function recognizeRotatedPage(source, correction) {
    const regions = await recognizePageWithRetry(source, false, correction);
    if (correction === 0) return regions;
    const restore = (region) => {
      const [left, top, right, bottom] = core.sourceBounds(source, correction, ...rectangle(region));
      region.bounds = { left, top, right, bottom };
    };
    for (const region of regions) {
      restore(region);
      if (region.words) for (const word of region.words) restore(word);
    }
    return regions;
  }

  function rotationEvidence(regions) {
    return regions.reduce((score, region) =>
      score + core.recoveryEvidence(region.text, region.confidence), 0);
  }

  async function scoreSidewaysProbe(page, crops, angle) {
    let score = 0;
    let lines = 0;
    for (const crop of crops) {
      const region = await readCrop(page, crop, false, false, angle, true);
      if (region && core.keepRecoveredRegion(region.text, region.confidence)) {
        score += core.recoveryEvidence(region.text, region.confidence);
        lines++;
      }
    }
    return [score, lines];
  }

  async function probeSideways(source) {
    const sample = core.sidewaysProbeCrops(
      await detect(source, core.pageBounds(source, 90), core.sidewaysProbeDetectorLimit(), 90));
    if (sample.length < 3) return [0, 0];
    const clockwise = await scoreSidewaysProbe(source, sample, 90);
    const counterclockwise = await scoreSidewaysProbe(
      source, core.oppositeRotatedProbeCrops(source, sample), 270);
    return [
      core.sidewaysProbeRotation(...clockwise, ...counterclockwise),
      Math.max(clockwise[0], counterclockwise[0]),
    ];
  }

  async function recognizeSideways(source, original, regions) {
    let hint = 0;
    let probe = 0;
    if (recoverSideways && core.useSidewaysProbe(source, detectorLimit)) {
      try {
        [hint, probe] = await probeSideways(source);
      } catch {
        // Custom models can require different input shapes. Use their regular inference path.
      }
    }
    const first = hint || 90;
    const primary = await recognizeRotatedPage(source, first);
    if (hint && core.confirmsSidewaysProbe(rotationEvidence(primary), probe, original)) return primary;
    const secondary = await recognizeRotatedPage(source, 360 - first);
    const [clockwise, counterclockwise] = first === 90 ? [primary, secondary] : [secondary, primary];
    const winner = core.sidewaysRecoveryRotation(
      rotationEvidence(clockwise), rotationEvidence(counterclockwise), original);
    if (winner === 90) return clockwise;
    if (winner === 270) return counterclockwise;
    return regions;
  }

  function enqueue(preparePage, { tableRequest = false, tableRegion, tableOrigin, automatic = false } = {}) {
    if (closing) return Promise.reject(new Error("OCR engine is closed"));
    const task = pending.then(async () => {
      if (tableRequest && preset === "line") {
        throw new Error("The line preset expects an image cropped to one text line");
      }
      if (tableRequest && (table === undefined || orientation !== undefined || rotation !== 0)) {
        throw new Error("Table recognition requires a SLANet model and an upright table image");
      }
      if (automatic && tableDetector === undefined) {
        throw new Error("Automatic table recognition requires a table detector");
      }
      let source = await preparePage();
      if (automatic) return recognizeAutomaticTables(source);
      let coordinates = tableOrigin;
      if (tableRegion !== undefined) {
        coordinates = [tableRegion?.left, tableRegion?.top, tableRegion?.right, tableRegion?.bottom];
        if (!coordinates.every(value => Number.isInteger(value) && value >= 0 && value <= 32768)) {
          throw new RangeError("table region requires four nonnegative integer pixel coordinates");
        }
        source = core.cropTableRegion(source, ...coordinates);
      }
      if (tableRequest) return recognizeTablePage(source, coordinates);
      if (core.isUniformPage(source)) return [];
      const correction = orientation === undefined ? rotation : await classifyPage(source);
      const regions = await recognizeRotatedPage(source, correction);
      if (!retryEmpty || (regions.length && !recoverSideways) || orientation !== undefined ||
          correction !== 0 || tileSize !== 0 || preset === "line" || (!sectionLayout && preset !== "form")) {
        return regions;
      }
      const original = rotationEvidence(regions);
      if (!core.needsSidewaysRetry(original)) return regions;
      const recovered = await recognizeSideways(source, original, regions);
      if (recovered.length) return recovered;
      const enlarged = core.enlargeEmptyPage(source, detectorLimit);
      if (enlarged === source) return recovered;
      const retried = await recognizePage(enlarged, false, detectorLimit, 0, true, 0);
      const restore = (region) => {
        const [left, top, right, bottom] = rectangle(region);
        region.bounds = {
          left: Math.floor(left / 2), top: Math.floor(top / 2),
          right: Math.ceil(right / 2), bottom: Math.ceil(bottom / 2),
        };
      };
      for (const region of retried) {
        restore(region);
        if (region.words) for (const word of region.words) restore(word);
      }
      return retried;
    });
    pending = task.catch(() => {});
    return task;
  }

  function prepareImageData({ width, height, data }) {
    if (!Number.isInteger(width) || !Number.isInteger(height) ||
        width < 1 || height < 1 || Math.max(width, height) > 32768 ||
        width * height > 16000000 ||
        !(data instanceof Uint8Array || data instanceof Uint8ClampedArray) ||
        data.byteLength !== width * height * 4) {
      throw new RangeError("Invalid RGBA image size");
    }
    const rgba = new Uint8Array(data.buffer, data.byteOffset, data.byteLength);
    return core.rgbaPage(rgba, width, height);
  }

  return {
    recognize(encoded) {
      return enqueue(async () => core.decodePage(await readOcrInput(encoded)));
    },
    recognizeTable(encoded, { region } = {}) {
      return enqueue(async () => core.decodePage(await readOcrInput(encoded)), { tableRequest: true, tableRegion: region });
    },
    recognizeTables(encoded) {
      return enqueue(async () => core.decodePage(await readOcrInput(encoded)), { tableRequest: true, automatic: true });
    },
    recognizeImageData(image) {
      return enqueue(() => prepareImageData(image));
    },
    recognizeTableImageData(image, { region, origin } = {}) {
      return enqueue(() => prepareImageData(image), {
        tableRequest: true, tableRegion: region, tableOrigin: origin,
      });
    },
    recognizeTablesImageData(image) {
      return enqueue(() => prepareImageData(image), { tableRequest: true, automatic: true });
    },
    close() {
      closing ??= pending.then(async () => {
        let failure;
        for (const model of [tableDetector, table, orientation, rec, det]) {
          try {
            await model?.release();
          } catch (error) {
            failure ??= error;
          }
        }
        if (failure) throw failure;
      });
      return closing;
    },
  };
}
