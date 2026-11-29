// ModelProto metadata_props is field 14. Each entry contains a key and value.
const textDecoder = new TextDecoder("utf-8", { fatal: true });

function* fields(bytes) {
  let offset = 0;

  function readVarint() {
    let value = 0n;
    for (let shift = 0n; shift <= 63n && offset < bytes.length; shift += 7n) {
      const byte = bytes[offset++];
      if (shift === 63n && byte > 1) break;
      value |= BigInt(byte & 127) << shift;
      if (byte < 128) return value;
    }
    throw new Error("Invalid ONNX protobuf varint");
  }

  while (offset < bytes.length) {
    const tag = readVarint();
    const field = Number(tag >> 3n);
    const wire = Number(tag & 7n);
    if (field === 0 || field > 0x1fffffff) throw new Error("Invalid ONNX protobuf tag");
    if (wire === 0) {
      readVarint();
      continue;
    }
    const length = wire === 2 ? Number(readVarint()) : wire === 1 ? 8 : wire === 5 ? 4 : -1;
    if (length < 0 || length > bytes.length - offset) {
      throw new Error("Invalid ONNX protobuf field length");
    }
    const start = offset;
    offset += length;
    if (wire === 2) yield [field, bytes.subarray(start, offset)];
  }
}

function onnxMetadata(model, name) {
  for (const [field, entry] of fields(model)) {
    if (field !== 14) continue;
    let key;
    let value;
    for (const [part, data] of fields(entry)) {
      if (part === 1) key = data;
      if (part === 2) value = data;
    }
    if (key && value && textDecoder.decode(key) === name) {
      return textDecoder.decode(value);
    }
  }
}

// ORT FlatBuffer fields from onnxruntime/core/flatbuffers/schema/ort.fbs.
function ortMetadata(model, name) {
  const view = new DataView(model.buffer, model.byteOffset, model.byteLength);
  const uint32 = (offset) => view.getUint32(offset, true);
  function invalid() {
    throw new Error("Invalid ORT model metadata");
  }
  function pointer(offset) {
    if (offset === undefined) return undefined;
    const relative = uint32(offset);
    if (relative < 4 || offset + relative > view.byteLength - 4) invalid();
    return offset + relative;
  }
  function field(table, index) {
    if (table === undefined) return undefined;
    const vtable = table - view.getInt32(table, true);
    const length = view.getUint16(vtable, true);
    const objectSize = view.getUint16(vtable + 2, true);
    if (length < 4 || length % 2 !== 0 || length > view.byteLength - vtable ||
        objectSize < 4 || objectSize > view.byteLength - table) invalid();
    const slot = 4 + index * 2;
    if (slot >= length) return undefined;
    const relative = view.getUint16(vtable + slot, true);
    if (relative === 0) return undefined;
    if (relative < 4 || relative > objectSize - 4) invalid();
    return table + relative;
  }
  function string(offset) {
    const start = pointer(offset);
    if (start === undefined) return undefined;
    const length = uint32(start);
    const end = start + 4 + length;
    if (end >= view.byteLength || model[end] !== 0) invalid();
    return textDecoder.decode(model.subarray(start + 4, end));
  }
  try {
    const session = pointer(0);
    const modelTable = pointer(field(session, 1));
    const metadata = pointer(field(modelTable, 9));
    if (metadata === undefined) return undefined;
    const size = uint32(metadata);
    if (size > (view.byteLength - metadata - 4) / 4) invalid();
    for (let index = 0; index < size; index++) {
      const entry = pointer(metadata + 4 + index * 4);
      if (string(field(entry, 0)) === name) {
        return string(field(entry, 1));
      }
    }
  } catch (error) {
    if (error instanceof RangeError || error instanceof TypeError) invalid();
    throw error;
  }
}

export function embeddedMetadata(model, name) {
  const isOrt = String.fromCharCode(model[4], model[5], model[6], model[7]) === "ORTM";
  return isOrt ? ortMetadata(model, name) : onnxMetadata(model, name);
}

export function embeddedAlphabet(model) {
  const alphabet = embeddedMetadata(model, "character");
  if (alphabet !== undefined) return alphabet;
  throw new Error("Recognizer has no character metadata. Supply an alphabet explicitly.");
}
