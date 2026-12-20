"""Writes network weights JSON (train_net.py) as the app's binary format (#223).

GNN1, uint32 layer count, then per layer uint32 outs, uint32 ins, outs*ins float32
weights row by row, outs float32 biases; all little-endian.
"""
import json
import struct
import sys

import numpy as np


def export(src, dst):
    layers = json.load(open(src))["layers"]
    with open(dst, "wb") as f:
        f.write(b"GNN1" + struct.pack("<I", len(layers)))
        for layer in layers:
            w = np.asarray(layer["w"], dtype="<f4")
            b = np.asarray(layer["b"], dtype="<f4")
            assert w.ndim == 2 and w.shape[0] == b.shape[0]
            f.write(struct.pack("<II", *w.shape))
            f.write(w.tobytes())
            f.write(b.tobytes())


if __name__ == "__main__":
    export(sys.argv[1], sys.argv[2])
    # self-check: read it back and compare with the JSON
    raw = open(sys.argv[2], "rb").read()
    assert raw[:4] == b"GNN1"
    n, pos = struct.unpack_from("<I", raw, 4)[0], 8
    for layer in json.load(open(sys.argv[1]))["layers"]:
        outs, ins = struct.unpack_from("<II", raw, pos)
        pos += 8
        w = np.frombuffer(raw, "<f4", outs * ins, pos).reshape(outs, ins)
        pos += 4 * outs * ins
        b = np.frombuffer(raw, "<f4", outs, pos)
        pos += 4 * outs
        assert np.allclose(w, layer["w"], atol=1e-6) and np.allclose(b, layer["b"], atol=1e-6)
    assert pos == len(raw)
    print(f"{n} layers, {len(raw)} bytes, matches the JSON")
