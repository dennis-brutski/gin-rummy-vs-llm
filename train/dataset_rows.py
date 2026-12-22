"""Rows of the published dataset (standard library only; to_parquet.py writes them).

A row is a position line as the engine writes it, with the per-move maps
(`values`, `std_errors`) turned into lists in the order of `legal`, since
Parquet has no free-form maps. The teacher-640 rows also get each move's
value with the opponent's real hand known (engine/bin/cheat_values.dart).
"""


def _aligned(line, field):
    m = line[field]
    if set(m) != set(line['legal']):
        raise ValueError(f"seed {line['seed']}, hand {line['hand_no']}: {field} are not for exactly the legal moves")
    return [m[a] for a in line['legal']]


def row(line):
    return {**line, 'values': _aligned(line, 'values'), 'std_errors': _aligned(line, 'std_errors')}


def _key(line):
    return (line['seed'], line['hand_no'], len(line['history']))


def join_real_hand(lines, real):
    """Rows of `lines` with real_hand_values, real_hand_std_errors (aligned with
    legal) and real_hand_best from the `real` lines, matched on (seed, hand_no,
    number of history moves): the real-hand files were written in shards, so
    their order differs. ValueError on a missing, extra or duplicate key."""
    found = {}
    for r in real:
        k = _key(r)
        if k in found:
            raise ValueError(f'two real-hand rows for {k}')
        found[k] = (_aligned(r, 'cheat_values'), _aligned(r, 'cheat_std_errors'), r['cheat'])
    for line in lines:
        k = _key(line)
        if k not in found:
            raise ValueError(f'no real-hand row for {k}')
        values, errors, best = found.pop(k)
        yield {**row(line), 'real_hand_values': values, 'real_hand_std_errors': errors, 'real_hand_best': best}
    if found:
        raise ValueError(f'real-hand rows without a position, e.g. {next(iter(found))}')
