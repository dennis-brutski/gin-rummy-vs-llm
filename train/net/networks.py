"""Networks of layers with ReLU between them, in PyTorch, and their files: JSON as train_net.py writes it, and the
binary GNN1 of export_bin.py."""
import json
import os
import struct

import numpy as np
import torch


def network(sizes):
    mods = []
    for i in range(len(sizes) - 1):
        mods.append(torch.nn.Linear(sizes[i], sizes[i + 1]))
        if i < len(sizes) - 2:
            mods.append(torch.nn.ReLU())
    return torch.nn.Sequential(*mods)


def linears(net):
    return [m for m in net if isinstance(m, torch.nn.Linear)]


def _layers(path):
    """Per layer its weights, a row per output, and its biases, from a file in either format."""
    raw = path.read_bytes()
    if raw[:4] != b'GNN1':
        return [(np.array(l['w'], np.float32), np.array(l['b'], np.float32)) for l in json.loads(raw)['layers']]
    layers, at = [], 8
    for _ in range(struct.unpack_from('<I', raw, 4)[0]):
        outs, ins = struct.unpack_from('<II', raw, at)
        numbers = np.frombuffer(raw, '<f4', outs * (ins + 1), at + 8)
        layers.append((numbers[:outs * ins].reshape(outs, ins).copy(), numbers[outs * ins:].copy()))
        at += 8 + 4 * outs * (ins + 1)
    if at != len(raw):
        raise ValueError(f'{path} has the wrong length')
    return layers


def load_actor(path):
    layers = _layers(path)
    net = network([layers[0][0].shape[1]] + [len(b) for _, b in layers])
    with torch.no_grad():
        for m, (w, b) in zip(linears(net), layers):
            m.weight.copy_(torch.from_numpy(w))
            m.bias.copy_(torch.from_numpy(b))
    return net


def replace(path, write):
    """Writes a file whole or not at all, so that a stop leaves the old one."""
    part = path.with_name(path.name + '.part')
    write(part)
    os.replace(part, path)


def save_json(net, path):
    layers = [{'w': m.weight.tolist(), 'b': m.bias.tolist()} for m in linears(net)]
    replace(path, lambda p: p.write_text(json.dumps({'layers': layers}), encoding='utf-8'))


def save_gnn(net, path):
    layers = linears(net)
    out = [b'GNN1', struct.pack('<I', len(layers))]
    for m in layers:
        out += [struct.pack('<II', *m.weight.shape)]
        out += [t.detach().cpu().numpy().astype('<f4').tobytes() for t in (m.weight, m.bias)]
    replace(path, lambda p: p.write_bytes(b''.join(out)))
