"""Prepare pinned SLANet-family ONNX exports for MoonGlyph OCR."""

import argparse
from hashlib import sha256
from pathlib import Path

import onnx


SOURCE_SHA256 = "d57a942af6a2f57d6a4a0372573c696a2379bf5857c45e2ac69993f3b334514b"
OFFICIAL_SOURCES = {
    "5947d77711173bb782817fcc77fcb88f445f483a8bbcbbfd1924cf799d39ef70": "image",
    "7790c0c13ce064782c9d22ebeb16b4da8216f83d3ba576da962c106ef58386da": "square",
}


def table_alphabet():
    tokens = ["<thead>", "</thead>", "<tbody>", "</tbody>", "<tr>", "</tr>", "<td", ">", "</td>"]
    tokens.extend(f' {axis}="{size}"' for axis in ("colspan", "rowspan") for size in range(2, 21))
    tokens.append("<td></td>")
    return "\n".join(tokens)


def clear_nested_scalar_shapes(graph):
    for value in [*graph.input, *graph.output]:
        tensor = value.type.tensor_type
        if tensor.HasField("shape") and not tensor.shape.dim:
            tensor.ClearField("shape")
    for node in graph.node:
        for attribute in node.attribute:
            if attribute.type == onnx.AttributeProto.GRAPH:
                clear_nested_scalar_shapes(attribute.g)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path)
    parser.add_argument("destination", type=Path)
    args = parser.parse_args()
    data = args.source.read_bytes()
    digest = sha256(data).hexdigest()
    if digest != SOURCE_SHA256 and digest not in OFFICIAL_SOURCES:
        raise ValueError("expected a pinned SLANet or SLANet Plus ONNX file")
    model = onnx.load_model_from_string(data)
    if digest in OFFICIAL_SOURCES:
        onnx.helper.set_model_props(model, {
            "character": table_alphabet(),
            "table_box_coordinates": OFFICIAL_SOURCES[digest],
        })
    # Only subgraph shape annotations change. Web rejects the mismatched ranks
    # in the nested Loop and If graphs. The public inputs and outputs keep their shapes.
    for node in model.graph.node:
        for attribute in node.attribute:
            if attribute.type == onnx.AttributeProto.GRAPH:
                clear_nested_scalar_shapes(attribute.g)
    onnx.checker.check_model(model)
    with args.destination.open("xb") as file:
        file.write(model.SerializeToString(deterministic=True))


if __name__ == "__main__":
    main()
