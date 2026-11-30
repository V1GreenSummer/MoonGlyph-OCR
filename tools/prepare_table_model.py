"""Prepare pinned SLANet-family ONNX exports for MoonGlyph OCR."""

import argparse
from hashlib import sha256
from pathlib import Path

import onnx
from onnx import numpy_helper


SOURCE_SHA256 = "d57a942af6a2f57d6a4a0372573c696a2379bf5857c45e2ac69993f3b334514b"
OFFICIAL_SOURCES = {
    "5947d77711173bb782817fcc77fcb88f445f483a8bbcbbfd1924cf799d39ef70": "image",
    "7790c0c13ce064782c9d22ebeb16b4da8216f83d3ba576da962c106ef58386da": "square",
}
LONG_SEQUENCE_POSITIONS = 1024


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


def extend_slanet_plus_sequence(model):
    # In this pinned graph, the first three constants size the sequence
    # buffers. The last one bounds the recurrent loop's stop condition.
    limits = {
        "fill_constant_11.tmp_0": 501,
        "fill_constant_17.tmp_0": 501,
        "fill_constant_23.tmp_0": 501,
        "assign_0.tmp_0.0": 500,
    }
    graph = model.graph
    helper = onnx.helper
    int64 = onnx.TensorProto.INT64
    graph.input.append(helper.make_tensor_value_info("table_sequence_positions", int64, [1]))
    graph.initializer.extend([
        helper.make_tensor("table_positions_axis", int64, [1], [0]),
        helper.make_tensor("table_positions_one", int64, [], [1]),
    ])
    for node in graph.node:
        if node.op_type != "Constant" or len(node.output) != 1 or node.output[0] not in limits:
            continue
        old = limits.pop(node.output[0])
        tensor = next(attribute.t for attribute in node.attribute if attribute.name == "value")
        value = numpy_helper.to_array(tensor)
        if value.size != 1 or value.item() != old:
            raise ValueError(f"unexpected sequence constant {node.output[0]}")
        outputs = list(node.output)
        if old == 501:
            node.CopyFrom(helper.make_node(
                "Cast", ["table_sequence_positions"], outputs, to=onnx.TensorProto.INT32,
            ))
        else:
            node.CopyFrom(helper.make_node(
                "Sub", ["table_positions_scalar", "table_positions_one"], outputs,
            ))
    if limits:
        raise ValueError("missing pinned SLANet Plus sequence constants")
    graph.node.insert(0, helper.make_node(
        "Squeeze", ["table_sequence_positions", "table_positions_axis"], ["table_positions_scalar"],
    ))
    loop = next(node for node in graph.node if node.op_type == "Loop" and node.name == "Loop.0")
    body = next(attribute.g for attribute in loop.attribute if attribute.name == "body")
    annotations = 0
    for value in (*body.input, *body.output):
        dimensions = value.type.tensor_type.shape.dim
        if len(dimensions) >= 2 and dimensions[1].dim_value == 501:
            dimensions[1].dim_param = "table_positions_capacity"
            annotations += 1
    if annotations != 12:
        raise ValueError("unexpected SLANet Plus loop buffer annotations")
    metadata = {entry.key: entry.value for entry in model.metadata_props}
    metadata["table_sequence_limit"] = str(LONG_SEQUENCE_POSITIONS)
    onnx.helper.set_model_props(model, metadata)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path)
    parser.add_argument("destination", type=Path)
    parser.add_argument("--long-sequence", action="store_true",
                        help="extend the pinned RapidTable SLANet Plus export to 1,024 positions")
    args = parser.parse_args()
    data = args.source.read_bytes()
    digest = sha256(data).hexdigest()
    if digest != SOURCE_SHA256 and digest not in OFFICIAL_SOURCES:
        raise ValueError("expected a pinned SLANet or SLANet Plus ONNX file")
    if args.long_sequence and digest != SOURCE_SHA256:
        raise ValueError("--long-sequence requires the pinned RapidTable SLANet Plus export")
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
    if args.long_sequence:
        extend_slanet_plus_sequence(model)
    onnx.checker.check_model(model)
    with args.destination.open("xb") as file:
        file.write(model.SerializeToString(deterministic=True))


if __name__ == "__main__":
    main()
