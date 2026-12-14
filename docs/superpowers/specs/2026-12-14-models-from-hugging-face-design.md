# Models from a Hugging Face link: design

Status: approved approach (catalog service); design for review, 2026-12-14.

## Why

Others should be able to train their own gin models, put them on Hugging Face and play them in
this app: against people, against the bots, or against other models. Today the app plays only
the five models fixed in `app/lib/src/models/model_catalog.dart`. Comparing models happens on
one phone; nothing is shared between phones.

## Goals

- A user pastes a Hugging Face link, sees what will be downloaded and how big it is, and
  downloads it with one tap.
- A model plays with the prompt settings it was trained for. The model's author states them once
  in a `gin-rummy.json` in the model's repo; without that file, the user chooses them.
- Once added, a model is everywhere a built-in one is: opponent picker, Watch a match, Results,
  Replay. It survives a restart.
- Our own trained model is published with a `gin-rummy.json`, which is also the template for
  anyone training their own.

## Non-goals

- No sharing between phones: no server, no leaderboard.
- No private or gated Hugging Face repos (no login in the app).
- No branches other than `main`, no files in subfolders of a repo.
- No change to the built-in models or the bots.

## Anti-goals

- A model that silently plays with the wrong prompt settings, so it plays badly and nobody knows
  why.
- A download of several gigabytes that the user did not see coming.

## Constraints

- No new package: Hugging Face is read with `dart:io` `HttpClient`; the list of added models is
  a JSON file in the app's documents folder (`path_provider`, already a dependency).
- Downloads keep going through the existing `ModelStore` / `ModelDownloads` and llamadart's
  `hf://owner/repo/file` addresses.
- No backward compatibility: nobody plays yet.

## Approaches

| Approach | Trade-off |
|---|---|
| A. A second, global list beside the fixed `modelCatalog` | fewest edits; hidden global state that tests must reset |
| **B. A `ModelCatalog` service** (built-in + added), passed into the app like `ModelDownloads` | more edits; the app's existing service pattern, testable without a network |
| C. Settings saved next to each downloaded file; no list | least code; a failed download loses the entry |

**Chosen: B** (owner's choice), because it follows the app's service pattern and can be tested
with fakes like `FakeModelStore`.

## The file `gin-rummy.json`

Lives at the top of the model's Hugging Face repo, branch `main`:

```json
{
  "name": "Gin 0.8B",
  "file": "gin-0.8b-Q4_K_M.gguf",
  "answer": "score",
  "rules": false,
  "prompt": "v2"
}
```

| Field | Required | Meaning |
|---|---|---|
| `name` | no | the label in the app; default: the file name without `.gguf` |
| `file` | yes | the `.gguf` file in the same repo |
| `answer` | no | an `AnswerMode` wire name: `score`, `json_action` or `json_reason`; absent: the app's "Model answers" setting decides (as `ModelInfo.mode == null`) |
| `rules` | no | whether the prompt carries the rules (`ModelInfo.withRules`); default `true` |
| `prompt` | no | the prompt version the model was trained on (`promptVersion`); when it differs from the app's, the add dialog shows a warning, and adding is still allowed |

A file that is not valid JSON, names no `file`, names a file the repo does not have, or has an
unknown `answer` is an error shown in the dialog; the user can then choose by hand (fallback).

## What the user sees

Models screen, below the list: **+ Add from Hugging Face**. It opens a dialog:

```
┌ Add a model ─────────────────────────────┐
│ Link: huggingface.co/someone/gin-0.8b     │
│                                          │
│ ✓ gin-rummy.json found                   │
│ Gin 0.8B   ~530 MB                       │
│ Answers: picks a letter · rules: no      │
│                   [Cancel]  [Download]   │
└──────────────────────────────────────────┘
```

Without `gin-rummy.json` (or when it is broken), the same dialog asks:

- **File**: a choice of the repo's `.gguf` files with their sizes, when there is more than one.
- **How it answers**: "App setting", "Picks a letter" (`score`), "Writes the move"
  (`json_action`), "Writes the move and a reason" (`json_reason`).
- **Rules in the prompt**: yes / no (default yes).

The links it accepts:

- `https://huggingface.co/<owner>/<repo>` (with or without a trailing part such as `/tree/main`);
- a file link `https://huggingface.co/<owner>/<repo>/blob/main/<file>.gguf` or `/resolve/main/…`:
  that file is preselected; `gin-rummy.json` still supplies the settings when present;
- `hf://<owner>/<repo>/<file>.gguf`;
- the same with `huggingface.co/…` without `https://`.

Anything else: "Not a Hugging Face model link". A model already in the list: "Already in your
models".

**Download** saves the entry and starts the download through `ModelDownloads`; the dialog closes
and the row shows progress like a built-in model. The added model appears after the built-in ones.

**Delete** on an added model removes its file and its entry. Saved games that named it keep its
id; `playerLabel` shows the id for an id no longer in the catalog.

## How it works

### ModelCatalog (`app/lib/src/models/model_catalog.dart`)

A `ChangeNotifier`, created once in `GinApp` beside `ModelDownloads` and handed to the screens
that today read `modelCatalog` or `modelById` (the 11 files found by
`grep -rn "modelCatalog\|modelById\|playerLabel(" app/lib`).

- `List<ModelInfo> get models`: the built-in models, then the added ones in the order added.
- `ModelInfo? byId(String id)`.
- `String playerLabel(String name)`: as today's top-level function, with added models.
- `Future<void> load()`: reads the saved list at start.
- `Future<void> add(ModelInfo m)` and `Future<void> remove(ModelInfo m)`: change the list and
  save it.
- Saving goes through a small interface (`AddedModelsFile` with `read()` / `write(String json)`)
  so tests use an in-memory fake; on the phone it is `added_models.json` in the documents folder.

The built-in models stay a `const` list. An added `ModelInfo` has `id` = its `uri`
(`hf://owner/repo/file`), so it never clashes with a built-in id and two models with the same name
stay apart in the results.

`ModelStore.installed()` today checks the fixed list; it takes the models to check instead:
`installed(Iterable<ModelInfo> models)`. `ModelDownloads.refresh()` passes `catalog.models`.

### Reading Hugging Face (`app/lib/src/models/hugging_face.dart`)

An interface with a `dart:io` implementation and a fake for tests:

- `parseModelLink(String text)`: owner, repo and an optional file, or null.
- `Future<List<RepoFile>> files(owner, repo)`: the `.gguf` files at the top of the repo with
  their sizes: `GET https://huggingface.co/api/models/<owner>/<repo>/tree/main`.
- `Future<String?> ginRummyJson(owner, repo)`:
  `GET https://huggingface.co/<owner>/<repo>/resolve/main/gin-rummy.json`; null on 404.
- Errors in plain words: no network, repo not found or private (401/404), no `.gguf` file.

`parseModelLink` and the reading of `gin-rummy.json` are plain functions with unit tests; the
HTTP part is thin.

## Tests

- `parseModelLink`: every accepted form above, and a non-Hugging-Face link.
- `gin-rummy.json`: all fields; only `file`; each broken case falls back to the choice.
- The add dialog with a fake Hugging Face: with the file (one tap to download); without it
  (choices shown, one `.gguf` preselected when there is only one); the prompt-version warning;
  "Already in your models".
- `ModelCatalog`: add, remove, survives a reload from the fake file; `byId` and `playerLabel`
  find added models.
- An added model can be picked as an opponent and in Watch a match (as the existing tests do
  for built-in models).

## After this ships

- Publish our trained model with its `gin-rummy.json` (`answer: score`, `rules: false`,
  `prompt: v2`) and mention the file in the README's section for model authors.
- Play Store (paused): a model someone adds can write anything in its reasons, so the "report
  this answer" button matters more.

## Left to the builder

- Widget layout of the dialog within the app's existing style.
- How the dialog shows loading while Hugging Face is read.
- Timeouts of the HTTP calls (short: the dialog waits on them).
