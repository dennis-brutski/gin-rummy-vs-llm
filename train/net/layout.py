"""Where each number of the small network's inputs and outputs stands.

Read from layout.json, which `engine/bin/net_layout.dart` writes from the engine's layout; an engine test compares
the two. Needs no torch.
"""
import itertools
import json
import pathlib

_layout = json.loads(pathlib.Path(__file__).with_name('layout.json').read_text(encoding='utf-8'))


def _size(blocks):
    return blocks[-1]['start'] + blocks[-1]['length']


def _block(blocks, name):
    return next(b for b in blocks if b['name'] == name)


INPUTS = _size(_layout['inputs'])
OUTPUTS = _size(_layout['outputs'])

# The outputs from the first knock on: every knock, gin and big gin.
KNOCK_OR_GIN = slice(_block(_layout['outputs'], 'knock')['start'], OUTPUTS)

# The inputs with Careful's move, laid out as the outputs.
_careful = _block(_layout['inputs'], 'careful_move')
CAREFUL_MOVE = slice(_careful['start'], _careful['start'] + _careful['length'])


def _swap(blocks, order):
    """Where each number of `blocks` comes from when suit i gets the numbers of suit order[i]."""
    swap = list(range(_size(blocks)))
    for block in blocks:
        if block['per_card']:
            ranks = block['length'] // len(order)
            swap[block['start']:block['start'] + block['length']] = [
                block['start'] + ranks * suit + rank for suit in order for rank in range(ranks)]
    return swap


def suit_swaps():
    """For each of the 24 orders of the suits, where each input and each output comes from, as two lists of 24
    lists: `[x[i] for i in inputs[n]]` is the position x with its suits swapped. The first order changes nothing."""
    inputs, outputs = [], []
    for order in itertools.permutations(range(4)):
        out = _swap(_layout['outputs'], order)
        ins = _swap(_layout['inputs'], order)
        ins[CAREFUL_MOVE] = [CAREFUL_MOVE.start + o for o in out]
        inputs.append(ins)
        outputs.append(out)
    return inputs, outputs
