"""Halves the standard errors of network data lines (engine/bin/net_data.dart).

E2 learned from 160-deal labels mixed with 640-deal ones; the 160-deal errors
are about twice as large, which makes the target (value - 2 * error) more
cautious, so they were halved first. See "Rebuilding the Neural bot's
network (E2)" in train/README.md.

    python net/halve_errors.py net-train-200k-meld.jsonl net-train-200k-meld-halved.jsonl
"""
import json
import sys


def halve_errors(line):
    return {**line, 'se': [e / 2 for e in line['se']]}


if __name__ == '__main__':
    with open(sys.argv[1], encoding='utf-8') as src, open(sys.argv[2], 'w', encoding='utf-8') as out:
        for text in src:
            out.write(json.dumps(halve_errors(json.loads(text))) + '\n')
