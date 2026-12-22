"""Where knowing the opponent's hand pays: reads the output of engine/bin/cheat_values.dart.

For each position, the loss of the Teacher's move is the cheating Teacher's
value of its own pick minus its value of the Teacher's pick (points of the
hand, measured with the real hand). Sums them by kind of decision.

    python net/cheat_sums.py cheat-part5.jsonl
"""
import json
import sys
from collections import defaultdict


def kind(d):
    legal, phase = d["legal"], d["phase"]
    if phase == "upcard":
        return "upcard: take or pass"
    if phase == "draw":
        return "draw: stock or pile"
    t, c = d["teacher"], d["cheat"]
    ends = lambda a: a.startswith("knock") or "gin" in a
    if any(ends(a) for a in legal):
        if ends(t) != ends(c):
            return "knock offered: knock or not"
        return "knock offered: which card"
    return "discard: which card"


def stage(d):
    left = len(d["stock"])
    return "early (stock > 20)" if left > 20 else "middle (11-20)" if left > 10 else "late (stock <= 10)"


def main(path):
    rows = [json.loads(l) for l in open(path)]
    by = defaultdict(lambda: [0, 0, 0.0])  # positions, differ, loss
    st = defaultdict(lambda: [0, 0, 0.0])
    total = 0.0
    for d in rows:
        cv = d["cheat_values"]
        loss = cv[d["cheat"]] - cv[d["teacher"]]
        differ = d["teacher"] != d["cheat"]
        k = kind(d)
        if k.startswith("knock offered") and not differ:
            k = "knock offered: same move"
        for table, key in ((by, k), (st, stage(d))):
            table[key][0] += 1
            table[key][1] += differ
            table[key][2] += loss
        total += loss
    n = len(rows)
    print(f"{n} positions; the Teacher's moves lose {total / n:.2f} points per decision on average,")
    print(f"{total:.0f} points in all, against the move it would make seeing the real hand\n")
    for title, table in (("kind of decision", by), ("stage of the hand", st)):
        print(f"{title:32} positions  differ  loss/pos  share of loss")
        for key, (p, df, loss) in sorted(table.items(), key=lambda kv: -kv[1][2]):
            print(f"{key:32} {p:9} {100 * df / p:6.1f}% {loss / p:9.2f} {100 * loss / total:9.1f}%")
        print()


if __name__ == "__main__":
    main(sys.argv[1])
