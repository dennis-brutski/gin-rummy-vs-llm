"""Sums up engine/bin/score_cases.dart: per score, how often today's Teacher and
teacher-win pick differently and how much win chance the difference is worth by
teacher-win's own values (percentage points)."""
import collections, json, sys
rows = [json.loads(l) for l in open(sys.argv[1])]
kind = lambda a: a.split()[0] if not a.startswith('take') else 'take'
by = collections.defaultdict(list)
for r in rows: by[r['score']].append(r)
print(f"{'score':8}{'knock pos':>18}{'other pos':>18}{'gain pp':>9}   differences (Teacher -> teacher-win)")
order = list(dict.fromkeys(r['score'] for r in rows))
for s in order:
    rs = by[s]; out = []
    for k in ('knock', 'other'):
        ks = [r for r in rs if r['kind'] == k]
        d = [r for r in ks if r['teacher'] != r['win']]
        out.append(f"{len(d):3}/{len(ks)} ({100 * len(d) / len(ks):3.0f}%)")
    gain = sum(r['win_values'][r['win']] - r['win_values'][r['teacher']] for r in rs) / len(rs)
    pairs = collections.Counter(f"{kind(r['teacher'])}->{kind(r['win'])}" for r in rs if r['teacher'] != r['win'])
    print(f"{s:8}{out[0]:>18}{out[1]:>18}{gain:9.2f}   " + ', '.join(f'{p} {c}' for p, c in pairs.most_common(4)))
d = [r for r in rows if r['teacher'] != r['win']]
print(f"all: {len(d)} of {len(rows)} differ; mean gain over all {sum(r['win_values'][r['win']] - r['win_values'][r['teacher']] for r in rows) / len(rows):.2f} pp,"
      f" over differing ones {sum(r['win_values'][r['win']] - r['win_values'][r['teacher']] for r in d) / max(len(d), 1):.2f} pp")
