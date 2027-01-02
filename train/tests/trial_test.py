import contextlib
import io
import json
import os
import tempfile
import unittest
from unittest import mock

import trial


class TrialTest(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.addCleanup(os.chdir, os.getcwd())
        os.chdir(folder.name)
        for path in trial.FILES:
            open(path, 'w').close()
        self.started = []

    def fake(self, command, lost=lambda folder: 2.0):
        folder = command[-1]
        self.started.append(folder)
        os.makedirs(folder, exist_ok=True)
        with open(f'{folder}/judged-choose.jsonl', 'w') as f:
            for seed in range(3):
                f.write(json.dumps({'run': 'x', 'run_seed': 1, 'seed': seed, 'hand': 0, 'seat': 0, 'step': 0,
                                    'kind': 'draw', 'lost': lost(folder) + seed}) + '\n')
        with open(f'{folder}/run.json', 'w') as f:
            json.dump({'judged': {'lost_choose': lost(folder)}}, f)
        return mock.Mock(returncode=0)

    def run_trial(self, run):
        with mock.patch('subprocess.run', run), contextlib.redirect_stdout(io.StringIO()):
            trial.main()

    def test_best_settings_are_used_and_finished_runs_stay(self):
        lost = {'runs/ws/move-own-3e-5-1': 1.0, 'runs/ws/worksheet-own-1e-4-1': 1.0}
        run = lambda command: self.fake(command, lambda folder: lost.get(folder, 2.0))
        self.run_trial(run)
        self.assertEqual(len(self.started), 3 + 3 + 1 + 15 - 2)  # seed 1 of move and worksheet came from the settings
        self.assertEqual(len(set(self.started)), len(self.started))
        for folder in ('move-own-3e-5-3', 'worksheet-own-1e-4-2', 'values-own-1e-4-1', 'worksheet-hide-own-1e-4-3', 'today-2'):
            self.assertIn(f'runs/ws/{folder}', self.started)
        self.started.clear()
        self.run_trial(run)
        self.assertEqual(self.started, [])

    def test_letters_when_own_words_clearly_lose_more(self):
        self.run_trial(lambda command: self.fake(command, lambda folder: 1.0 if 'letters' in folder else 2.0))
        self.assertIn('runs/ws/worksheet-letters-1e-5-1', self.started)

    def test_a_failed_run_ends_the_trial(self):
        with self.assertRaisesRegex(SystemExit, 'move-own-1e-5-1 failed'):
            self.run_trial(lambda command: mock.Mock(returncode=1))

    def test_missing_files_are_named(self):
        os.remove('today-train.jsonl')
        with self.assertRaisesRegex(SystemExit, 'today-train.jsonl'):
            self.run_trial(self.fake)


if __name__ == '__main__':
    unittest.main()
