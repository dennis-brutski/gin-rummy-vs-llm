"""Writes the published dataset (gin-rummy-teacher-positions) as Parquet.

Reads the label files in train/ and writes train/hf/gin-rummy-teacher-positions/:
teacher-160/train.parquet (train-200k-meld.jsonl), teacher-640/train.parquet
(train-500k-part0..5.jsonl with the real-hand columns of cheat-part0..5.jsonl)
and test.parquet (choose-meld.jsonl). Needs pyarrow.

    python to_parquet.py
"""
import itertools
import json
import pathlib

import pyarrow as pa
import pyarrow.parquet as pq

from dataset_rows import join_real_hand, row

HERE = pathlib.Path(__file__).resolve().parent
OUT = HERE / 'hf' / 'gin-rummy-teacher-positions'
CARDS = pa.list_(pa.string())
FIELDS = [
    ('seed', pa.int64()), ('hand_no', pa.int32()), ('dealer', pa.int8()), ('turn', pa.int8()),
    ('phase', pa.string()), ('hands', pa.list_(CARDS)), ('stock', CARDS), ('discard_pile', CARDS),
    ('scores', pa.list_(pa.int32())), ('hands_won', pa.list_(pa.int32())),
    ('history', pa.list_(pa.struct([('seat', pa.int8()), ('action', pa.string())]))),
    ('taken_this_turn', pa.string()), ('legal', CARDS), ('teacher', pa.string()), ('greedy', pa.string()),
    ('values', pa.list_(pa.float64())), ('std_errors', pa.list_(pa.float64())),
]
REAL = [('real_hand_values', pa.list_(pa.float64())), ('real_hand_std_errors', pa.list_(pa.float64())),
        ('real_hand_best', pa.string())]


def lines(*paths):
    for path in paths:
        with open(HERE / path, encoding='utf-8') as f:
            for text in f:
                yield json.loads(text)


def write(rows, dest, schema, base=HERE):
    """Writes to a temporary file and renames it only when every row is in: a
    run that stops on bad data leaves no half dataset to upload."""
    dest.parent.mkdir(parents=True, exist_ok=True)
    part = dest.with_name(dest.name + '.partial')
    count = 0
    try:
        with pq.ParquetWriter(part, schema, compression='zstd') as w:
            while batch := list(itertools.islice(rows, 20000)):
                w.write_table(pa.Table.from_pylist(batch, schema=schema))
                count += len(batch)
    except BaseException:
        part.unlink(missing_ok=True)
        raise
    part.replace(dest)
    print(f'{dest.relative_to(base)}: {count} rows')
    return count


if __name__ == '__main__':
    plain = pa.schema(FIELDS)
    parts = [f'train-500k-part{p}.jsonl' for p in range(6)]
    cheats = [f'cheat-part{p}.jsonl' for p in range(6)]
    counts = (
        write(map(row, lines('train-200k-meld.jsonl')), OUT / 'teacher-160' / 'train.parquet', plain),
        write(join_real_hand(lines(*parts), lines(*cheats)), OUT / 'teacher-640' / 'train.parquet',
              pa.schema(FIELDS + REAL)),
        write(map(row, lines('choose-meld.jsonl')), OUT / 'test.parquet', plain),
    )
    assert counts == (200000, 300000, 2000), counts
