# Models from a Hugging Face link: implementation plan

> **For agentic workers:** each task below becomes one factory issue; tasks 1 and 2 are independent, task 3 depends on both. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A user pastes a Hugging Face link on the Models screen, sees the model and its size, downloads it, and plays it everywhere a built-in model plays.

**Architecture:** A `ModelCatalog` service (built-in models plus added ones, saved as JSON in the documents folder) replaces the top-level lookups `modelById` and `playerLabel`. A small Hugging Face reader parses links and `gin-rummy.json` and lists a repo's `.gguf` files over `dart:io` `HttpClient`. The Models screen gets an add dialog on top of both.

**Tech Stack:** Flutter, Dart, `dart:io` `HttpClient`, `path_provider` (already a dependency).

**Spec:** `docs/superpowers/specs/2026-12-14-models-from-hugging-face-design.md`

## Global Constraints

- No new package.
- Only public repos, branch `main`, `.gguf` files at the top of the repo.
- An added model's `id` is its `uri`, `hf://<owner>/<repo>/<file>`.
- The built-in models stay the `const List<ModelInfo> modelCatalog`, unchanged; added models come after them.
- No backward compatibility (nobody plays yet).
- `bash tool/check.sh` passes at the end of every task.

## Review Focus

1. A link pasted with spaces, a trailing slash, `?download=true` or `#…`: still parsed (task 2 test).
2. `added_models.json` missing, empty or not valid JSON at start: the app starts with the built-in models only (task 1 test).
3. Hugging Face unreachable or slow while the dialog is open: an error in the dialog after the timeout, never a hang (task 3 test with a fake that throws `TimeoutException`).
4. Delete on an added model while it is downloading or after a failed download: the entry is removed and no download keeps running for it (task 3 test).
5. A saved game or result that names an added model that was deleted later: screens show its id, nothing crashes (task 1 test).

---

### Task 1: The ModelCatalog service

**Files:**
- Modify: `app/lib/src/models/model_catalog.dart` (add `ModelCatalog`, `AddedModelsFile`, `ModelInfo.toJson` / `ModelInfo.fromJson`; remove top-level `modelById` and `playerLabel`)
- Modify: `app/lib/src/models/model_store.dart`, `app/lib/src/device/llamadart_models.dart`, `app/lib/src/models/model_downloads.dart`
- Modify: every caller of `modelCatalog`, `modelById` or `playerLabel` in `app/lib` (`grep -rn "modelCatalog\|modelById\|playerLabel(" app/lib`): `main.dart`, `game/game_starter.dart`, `results/results_model.dart`, `ui/home_screen.dart`, `ui/match_setup.dart`, `ui/models_screen.dart`, `ui/table_screen.dart`, `ui/hand_result_screen.dart`, `ui/replay_screen.dart`, `ui/results_screen.dart`, `ui/spectator_screen.dart`
- Test: `app/test/model_catalog_test.dart` (new), plus the tests listed under "Tests that change"

**Interfaces:**
- Produces:
  - `abstract interface class AddedModelsFile { Future<String?> read(); Future<void> write(String json); }`; on the phone, `added_models.json` in `DeviceServices.documents()`.
  - `class ModelCatalog extends ChangeNotifier`, `ModelCatalog({required AddedModelsFile file})`:
    - `List<ModelInfo> get models`: `modelCatalog`, then the added models in the order added;
    - `bool isAdded(ModelInfo m)`;
    - `ModelInfo? byId(String id)`;
    - `String label(String name)`: what `playerLabel` returns today, with added models;
    - `Future<void> load()`, `Future<void> add(ModelInfo m)`, `Future<void> remove(ModelInfo m)`.
  - `Map<String, Object?> ModelInfo.toJson()` and `factory ModelInfo.fromJson(Map<String, Object?>)`: `id`, `label`, `uri`, `approxMb`, `mode` (the `AnswerMode.wire`, or null), `withRules`.
  - `ModelStore.installed(Iterable<ModelInfo> models)`: ids of those of `models` whose download completed.

- [ ] **Step 1: Write the failing tests** in `app/test/model_catalog_test.dart`, with an in-memory `AddedModelsFile`:
  - `models` is `modelCatalog` when nothing was added;
  - after `add(m)`, `models.last == m`, `byId(m.id) == m`, `label(m.id) == m.label`, `isAdded(m)`; a new `ModelCatalog` on the same file finds `m` after `load()`;
  - `remove(m)` removes it and saves; `label(m.id) == m.id` afterwards;
  - `load()` with `null`, `''` or `'not json'` in the file: `models == modelCatalog`;
  - `ModelInfo.fromJson(m.toJson()) == m`'s fields for a model with `mode: AnswerMode.score, withRules: false` and one with `mode: null`.
- [ ] **Step 2: Run them:** `bash tool/check.sh test app/test/model_catalog_test.dart`; expected: fail, `ModelCatalog` not defined.
- [ ] **Step 3: Implement** the interfaces above. `GinApp` creates the catalog, calls `load()` before `ModelDownloads.refresh()`, and passes it where `ModelDownloads` is passed today, plus to `GameStarter` and the screens that called `playerLabel`. `ModelDownloads.refresh()` calls `store.installed(catalog.models)`.
- [ ] **Step 4: Run all checks:** `bash tool/check.sh`; expected: all pass.
- [ ] **Step 5: Commit.**

**Tests that change:** `app/test/game_starter_test.dart`, `app/test/spectator_test.dart` and `app/test/screenshots_test.dart` use `modelById` (switch to `modelCatalog.firstWhere`); `app/test/home_test.dart`, `app/test/models_screen_test.dart` and the fakes' `installed` follow the new `installed(models)` signature and pass a catalog where they build screens.

---

### Task 2: Reading Hugging Face

**Files:**
- Create: `app/lib/src/models/hugging_face.dart`
- Test: `app/test/hugging_face_test.dart`

**Interfaces:**
- Produces:
  - `typedef ModelLink = ({String owner, String repo, String? file});`
  - `ModelLink? parseModelLink(String text)`.
  - `class GinRummyJson { final String? name; final String file; final AnswerMode? answer; final bool rules; final String? prompt; }` and `GinRummyJson parseGinRummyJson(String text)`, which throws `FormatException` with a plain-words message when the text is not JSON, has no `file`, or has an unknown `answer`.
  - `typedef RepoFile = ({String path, int bytes});`
  - `abstract interface class HuggingFace { Future<List<RepoFile>> ggufFiles(String owner, String repo); Future<String?> ginRummyJson(String owner, String repo); }`; `HttpHuggingFace implements HuggingFace` over `HttpClient`, 10 s timeout per call.
  - `class HuggingFaceException implements Exception { final String message; }`: "No connection to Hugging Face", "Repo not found or private", "No .gguf file in this repo".

- [ ] **Step 1: Write the failing tests:**
  - `parseModelLink` returns `(owner: 'someone', repo: 'gin-0.8b', file: null)` for `https://huggingface.co/someone/gin-0.8b`, the same with `/`, `/tree/main`, without `https://`, and with leading or trailing spaces; `file: 'gin.gguf'` for `…/blob/main/gin.gguf`, `…/resolve/main/gin.gguf?download=true` and `hf://someone/gin-0.8b/gin.gguf`; null for `https://example.com/a/b`, `huggingface.co/someone` and `''`.
  - `parseGinRummyJson` reads every field of the spec's example (`answer` → `AnswerMode.score`, `rules` false, `prompt` `'v2'`); with only `file`: `name` null, `answer` null, `rules` true; throws `FormatException` for `'{'`, `'{}'` and `{"file":"a.gguf","answer":"letter"}`.
  - `HttpHuggingFace` against a local `HttpServer` (bound in the test): the tree response `[{"type":"file","path":"a.gguf","size":5},{"type":"file","path":"README.md","size":1},{"type":"directory","path":"sub"}]` gives `[(path: 'a.gguf', bytes: 5)]`; 404 on `gin-rummy.json` gives null; 401 on the tree throws "Repo not found or private".
- [ ] **Step 2: Run them:** `bash tool/check.sh test app/test/hugging_face_test.dart`; expected: fail.
- [ ] **Step 3: Implement.** Tree: `GET https://huggingface.co/api/models/<owner>/<repo>/tree/main`, keep `type == "file"` entries ending in `.gguf`; for LFS files take `lfs.size` when present, else `size`. JSON: `GET https://huggingface.co/<owner>/<repo>/resolve/main/gin-rummy.json`. The base URL is a constructor parameter so the test can point it at its server. Check both addresses once by hand against a real public repo and note the result in the PR.
- [ ] **Step 4: Run all checks:** `bash tool/check.sh`; expected: all pass.
- [ ] **Step 5: Commit.**

---

### Task 3: The add dialog

**Files:**
- Create: `app/lib/src/ui/add_model_dialog.dart`
- Modify: `app/lib/src/ui/models_screen.dart`, `app/lib/main.dart` (passes an `HttpHuggingFace` and the catalog), `app/lib/src/models/model_downloads.dart` (delete of an added model)
- Test: `app/test/add_model_dialog_test.dart`, `app/test/models_screen_test.dart`

**Interfaces:**
- Consumes: task 1's `ModelCatalog` (`add`, `remove`, `isAdded`, `byId`), task 2's `parseModelLink`, `parseGinRummyJson`, `HuggingFace`, `HuggingFaceException`, and `promptVersion` from `gin_llm`.
- Produces: `Future<ModelInfo?> showAddModelDialog(BuildContext context, {required HuggingFace hf, required ModelCatalog catalog})`.

The dialog's texts are the spec's: the button **+ Add from Hugging Face** under the list; "✓ gin-rummy.json found"; the answer choices "App setting", "Picks a letter", "Writes the move", "Writes the move and a reason"; "Rules in the prompt"; "Not a Hugging Face model link"; "Already in your models". The prompt-version warning reads "Trained on prompt <prompt>; this app uses <promptVersion>". `approxMb` is `bytes / 1e6` rounded. The new `ModelInfo` has `id` and `uri` `hf://<owner>/<repo>/<file>`, `label` from `name` or the file name without `.gguf`.

- [ ] **Step 1: Write the failing tests** with a fake `HuggingFace`:
  - with a valid `gin-rummy.json`: the dialog shows its name and the size ("~530 MB" for 530,000,000 bytes); **Download** adds the model to the catalog with the file's `answer` and `rules` and starts its download;
  - without it, one `.gguf`: the file is preselected; the answer defaults to "App setting" and rules to yes; **Download** adds a model with `mode: null, withRules: true`;
  - without it, two `.gguf` files: Download is disabled until one is picked; a file link preselects its file;
  - a broken `gin-rummy.json`: its error is shown and the choices appear;
  - `prompt: "v1"`: the warning is shown and Download still works;
  - "Not a Hugging Face model link" for `https://example.com/x`; "Already in your models" for a link to an added model; the fake throwing `HuggingFaceException('No connection to Hugging Face')` or `TimeoutException`: the message is shown and the dialog stays open;
  - on the Models screen, an added model has a delete button; delete removes its file and its catalog entry, also while it downloads or after a failed download.
- [ ] **Step 2: Run them:** `bash tool/check.sh test app/test/add_model_dialog_test.dart`; expected: fail.
- [ ] **Step 3: Implement** `showAddModelDialog` and the button. `ModelDownloads.delete(m)` cancels a running download of `m` and, when `catalog.isAdded(m)`, also calls `catalog.remove(m)`.
- [ ] **Step 4: Run all checks** and regenerate the screenshots if the Models screen changed: `bash tool/check.sh` and `SCREENSHOTS=1 bash tool/check.sh test app/test/screenshots_test.dart`; expected: all pass.
- [ ] **Step 5: Commit.**

---

## After the three tasks (by hand)

- Add a model by link on the S24 Ultra once and play it.
- When the trained model is on Hugging Face: its `gin-rummy.json` (`answer: score`, `rules: false`, `prompt: v2`) and a README section for model authors.
