import 'dart:io';

import 'package:gin_app/src/app_session.dart';
import 'package:gin_app/src/device/added_models_file.dart';
import 'package:gin_app/src/game/game_store.dart';
import 'package:gin_app/src/game/hand_reviewer.dart';
import 'package:gin_app/src/game/pacing.dart';
import 'package:gin_app/src/models/hugging_face.dart';
import 'package:gin_app/src/models/model_catalog.dart';
import 'package:gin_app/src/settings.dart';

import 'fake_device_services.dart';
import 'fake_model_store.dart';
import 'fake_review_run.dart';
import 'memory_added_models_file.dart';
import 'memory_decision_log.dart';

/// An [AppSession] over fakes. The added models and, unless [settings] is
/// given, the settings are files in [device]'s documents folder; [seed] fixes
/// the deal of every new game.
///
/// Without a [reviewer], its reviews never end.
AppSession fakeSession({
  required FakeDeviceServices device,
  FakeModelStore? models,
  GameStore? games,
  MemoryDecisionLog? log,
  Settings? settings,
  List<ModelInfo> builtInModels = testModels,
  int? seed,
  Pacing pacing = const TimedPacing(),
  HandReviewer? reviewer,
}) => AppSession(
  models: models ?? FakeModelStore(),
  games: games ?? MemoryGameStore(),
  log: log ?? MemoryDecisionLog(),
  addedModels: DocumentsAddedModelsFile(device),
  builtInModels: builtInModels,
  localModels: MemoryLocalModels(),
  hf: HttpHuggingFace(),
  wakelock: device,
  settings:
      settings ?? Settings.load(File('${device.dir.path}/settings.json')),
  newSeed: seed == null ? null : () => seed,
  pacing: pacing,
  reviewer: reviewer ?? fakeReviewer(),
);
