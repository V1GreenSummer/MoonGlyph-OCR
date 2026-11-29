"""Remove incorrect scalar shape declarations from the pinned SLANet Plus export."""

import argparse
from hashlib import sha256
from pathlib import Path

import onnx


SOURCE_SHA256 = "d57a942af6a2f57d6a4a0372573c696a2379bf5857c45e2ac69993f3b334514b"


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
    if sha256(data).hexdigest() != SOURCE_SHA256:
        raise ValueError("expected the pinned RapidTable v2.0.0 SLANet Plus ONNX file")
    model = onnx.load_model_from_string(data)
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
