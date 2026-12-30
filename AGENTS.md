# AGENTS.md

A mobile gin rummy game where you play against neural networks or small LLMs running on the phone, and a test bed for how well LLMs play gin.

## Read first

- Design: `docs/superpowers/specs/2026-12-10-gin-rummy-vs-llm-design.md` (rules, architecture, decisions).
- Plans: `docs/superpowers/plans/`. An issue that names a plan task is built exactly as that task says: its Interfaces block (names, signatures), its tests and the plan's Global Constraints.

## Layout

- `engine/`: pure Dart package `gin_engine`: cards, melds, scoring, game flow, bots, simulator CLI in `engine/bin/`. Tests in `engine/test/`.
- `llm/`: package `gin_llm`: prompts, reply parsing, `LlmPlayer`, decision log. Talks to models only through `LlmClient`; tests use the fake in `llm/test/support/`.
- `llm_llamadart/`: llamadart adapter and the PC match command. Needs native runtimes and model downloads: analyzed in checks, run by hand.
- `tool/check.sh`: the repo's checks (`bash tool/check.sh`), and `bash tool/check.sh get` to fetch packages.
- `docs/`: spec, plans, spike data. `/spike/` is a throwaway experiment and is git-ignored.
- `app/`: the Flutter app `gin_app`, depending on the packages above by path. Tests in `app/test/`.
- `train/`: Python that trains the networks and the LLM. Tests in `train/tests/`; the torch files are only checked for syntax.

## Commands

```sh
bash tool/check.sh                                   # analyze and test every package
bash tool/check.sh test engine/test/melds_test.dart  # one test file, path from the repo root
cd engine && dart run bin/simulate.dart --p0 greedy --p1 random --games 1000 --seed 1
cd engine && dart run bin/evaluate.dart --players greedy,careful,patient,random --games 1000 --seed 1
cd engine && dart run bin/positions.dart --count 2000 --seed 9000000 --out positions.jsonl
```

Run analysis and tests only through `tool/check.sh`, never with bare `dart` or `flutter`: in the factory's sandbox the Flutter SDK is read-only, and those wrappers stop before running anything.

## Rules

- Test first: write the failing test, see it fail, then the code.
- `engine/lib/src/` has no Flutter import, no `dart:io`, no clock (`DateTime.now()`); randomness only from `Random(seed)` with an explicit seed.
- No new dependencies beyond `test` and `lints` without the issue saying so.
- Card text is rank + suit symbol (`A♠`, `10♦`, `K♥`); action ids are fixed strings listed in the engine plan's Global Constraints. Do not change them: LLM prompts and logs depend on them.
- Keep files small and focused, one responsibility each, as laid out in the plan.
