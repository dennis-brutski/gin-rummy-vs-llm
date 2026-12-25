"""Reads the lines of `engine/bin/net_data.dart` into flat columns, from which train_net.py makes its tensors.

Apart from train_net.py because this part needs no torch, so the repo's checks can test it.
"""
import json
from array import array
from typing import NamedTuple


class Columns(NamedTuple):
    rows: int
    # One entry per input that is not 0.
    input_row: array
    input: array
    input_value: array
    # One entry per legal move.
    move_row: array
    move: array
    value: array
    std_error: array


def read_columns(path):
    """The columns of the file at `path`: 64-bit integers and doubles. A blank line is no row."""
    rows = 0
    input_row, inputs, move_row, moves = (array('q') for _ in range(4))
    input_value, value, std_error = (array('d') for _ in range(3))
    with open(path, encoding='utf-8') as lines:
        for number, line in enumerate(lines, 1):
            if not line.strip():
                continue
            p = json.loads(line)
            if len(p['f']) != len(p['i']) or not len(p['a']) == len(p['v']) == len(p['se']):
                raise ValueError(f'{path} line {number}: lists of different lengths')
            input_row.extend([rows] * len(p['i']))
            inputs.extend(p['i'])
            input_value.extend(p['f'])
            move_row.extend([rows] * len(p['a']))
            moves.extend(p['a'])
            value.extend(p['v'])
            std_error.extend(p['se'])
            rows += 1
    return Columns(rows, input_row, inputs, input_value, move_row, moves, value, std_error)
