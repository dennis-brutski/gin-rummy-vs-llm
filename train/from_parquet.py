"""Writes the published dataset back as the engine's label files, for the E2 recipe.

    python from_parquet.py <dataset folder> <out folder>

teacher-160/train.parquet becomes train-200k-meld.jsonl; teacher-640/train.parquet
(parts 0-5 in order, 50,000 rows each) becomes train-500k-part0..5.jsonl; test.parquet
becomes choose-meld.jsonl. Needs pyarrow.
"""
import json
import pathlib
import sys

import pyarrow.parquet as pq

from dataset_rows import label_line


def rows(path):
    for batch in pq.ParquetFile(path).iter_batches(batch_size=20000):
        yield from batch.to_pylist()


def write(lines, dest):
    with open(dest, 'w', encoding='utf-8') as f:
        for n, r in enumerate(lines, 1):
            f.write(json.dumps(label_line(r), ensure_ascii=False) + '\n')
    print(f'{dest.name}: {n} lines')
    return n


if __name__ == '__main__':
    src, out = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2])
    out.mkdir(parents=True, exist_ok=True)
    assert write(rows(src / 'teacher-160' / 'train.parquet'), out / 'train-200k-meld.jsonl') == 200000
    assert write(rows(src / 'test.parquet'), out / 'choose-meld.jsonl') == 2000
    part = None
    for n, r in enumerate(rows(src / 'teacher-640' / 'train.parquet')):
        if n % 50000 == 0:
            if part:
                part.close()
            part = open(out / f'train-500k-part{n // 50000}.jsonl', 'w', encoding='utf-8')
        part.write(json.dumps(label_line(r), ensure_ascii=False) + '\n')
    part.close()
    assert n == 299999, n
    print('train-500k-part0..5.jsonl: 300000 lines')
