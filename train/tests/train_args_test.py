import hashlib
import json
import os
import pathlib
import shutil
import subprocess
import sys
import tempfile
import unittest

SCRIPT = pathlib.Path(__file__).resolve().parent.parent / 'train.py'

OPTIONS = (
    '--train', '--choose', '--out', '--base', '--lr', '--temperature', '--target', '--values',
    '--rules', '--batch', '--micro-batch', '--rank', '--alpha', '--epochs', '--warmup', '--limit', '--seed',
    '--save-every', '--resume',
)


class TrainArgsTest(unittest.TestCase):
    """train.py checks its arguments and reads both files before it imports torch."""

    def run_script(self, *args):
        return subprocess.run(
            [sys.executable, '-B', str(SCRIPT), *args],
            capture_output=True,
            text=True,
            encoding='utf-8',
        )

    def positions(self, *seeds):
        fd, path = tempfile.mkstemp(suffix='.jsonl')
        with os.fdopen(fd, 'w', encoding='utf-8') as f:
            for seed in seeds:
                line = {
                    'seed': seed,
                    'phase': 'discard',
                    'legal': ['discard 5♣', 'discard 6♣'],
                    'letters': ['discard 5♣', 'discard 6♣'],
                    'values': {'discard 5♣': 1.0, 'discard 6♣': -1.0},
                    'std_errors': {'discard 5♣': 0.0, 'discard 6♣': 0.5},
                    'system': 'rules',
                    'user': 'hand',
                }
                f.write(json.dumps(line, ensure_ascii=False) + '\n')
        self.addCleanup(os.remove, path)
        return path

    def out_dir(self):
        path = tempfile.mkdtemp()
        self.addCleanup(os.rmdir, path)
        return path

    def fusion_after_import(self, value):
        """TRITON_DEFAULT_FP_FUSION after `import train`, started with it at `value` (None: unset)."""
        env = {k: v for k, v in os.environ.items() if k != 'TRITON_DEFAULT_FP_FUSION'}
        if value is not None:
            env['TRITON_DEFAULT_FP_FUSION'] = value
        result = subprocess.run(
            [sys.executable, '-B', '-c', "import os, train; print(os.environ.get('TRITON_DEFAULT_FP_FUSION'))"],
            cwd=SCRIPT.parent,
            env=env,
            capture_output=True,
            text=True,
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        return result.stdout.strip()

    def test_importing_train_turns_triton_fp_fusion_on(self):
        self.assertEqual(self.fusion_after_import(None), '1')

    def test_importing_train_keeps_the_users_triton_fp_fusion(self):
        self.assertEqual(self.fusion_after_import('0'), '0')

    def test_help_names_every_option(self):
        result = self.run_script('--help')
        self.assertEqual(result.returncode, 0, result.stderr)
        for option in OPTIONS:
            self.assertIn(option, result.stdout)

    def test_a_train_file_with_a_choosing_seed_is_refused_with_its_line(self):
        train = self.positions(1, 9_000_000)
        choose = self.positions(9_000_001)
        result = self.run_script('--train', train, '--choose', choose, '--out', self.out_dir())
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('line 2', result.stderr)

    def test_a_choosing_seed_in_the_second_train_file_is_refused_with_its_name_and_line(self):
        first = self.positions(1)
        second = self.positions(9_000_000)
        choose = self.positions(9_000_001)
        result = self.run_script('--train', first, second, '--choose', choose, '--out', self.out_dir())
        self.assertNotEqual(result.returncode, 0)
        self.assertIn(second, result.stderr)
        self.assertIn('line 1', result.stderr)

    def test_an_empty_second_train_file_is_refused_with_its_name(self):
        first = self.positions(1)
        second = self.positions()
        choose = self.positions(9_000_001)
        result = self.run_script('--train', first, second, '--choose', choose, '--out', self.out_dir())
        self.assertEqual(result.returncode, 2)
        self.assertIn(f'{second}: no positions', result.stderr)

    def test_resume_compares_the_sha256_of_each_train_file_in_order(self):
        first = self.positions(1)
        second = self.positions(2)
        choose = self.positions(9_000_001)
        out = self.out_with_checkpoint()
        digests = []
        for path in (first, second, choose):
            with open(path, 'rb') as f:
                digests.append(hashlib.sha256(f.read()).hexdigest())
        with open(os.path.join(out, 'checkpoint', 'state.json'), 'w', encoding='utf-8') as f:
            json.dump({'sha256': {'train': digests[:2], 'choose': digests[2]}}, f)
        args = ('--train', first, second, '--choose', choose, '--out', out, '--resume')
        # state.json holds no arguments, so the call stops and lists what differs.
        result = self.run_script(*args)
        self.assertEqual(result.returncode, 2)
        self.assertNotIn('SHA-256', result.stderr)
        with open(second, 'a', encoding='utf-8') as f:
            f.write('\n')
        result = self.run_script(*args)
        self.assertEqual(result.returncode, 2)
        self.assertIn('--train: the file differs', result.stderr)

    def test_a_choose_file_with_a_training_seed_is_refused_with_its_line(self):
        train = self.positions(1)
        choose = self.positions(5)
        result = self.run_script('--train', train, '--choose', choose, '--out', self.out_dir())
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('line 1', result.stderr)

    def test_a_wrong_target_exits_2(self):
        train = self.positions(1)
        choose = self.positions(9_000_001)
        result = self.run_script(
            '--train', train, '--choose', choose, '--out', self.out_dir(), '--target', 'nope'
        )
        self.assertEqual(result.returncode, 2)
        self.assertIn("--target: invalid choice: 'nope'", result.stderr)

    def test_a_batch_not_a_multiple_of_the_micro_batch_exits_2(self):
        train = self.positions(1)
        choose = self.positions(9_000_001)
        result = self.run_script(
            '--train', train, '--choose', choose, '--out', self.out_dir(),
            '--batch', '32', '--micro-batch', '12',
        )
        self.assertEqual(result.returncode, 2)
        self.assertIn('--batch must be a multiple of --micro-batch', result.stderr)

    def test_the_micro_batch_defaults_to_8(self):
        result = subprocess.run(
            [
                sys.executable, '-B', '-c',
                "import train; print(train.parse(['--train', 't', '--choose', 'c', '--out', 'o']).micro_batch)",
            ],
            cwd=SCRIPT.parent,
            capture_output=True,
            text=True,
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout.strip(), '8')

    def test_a_micro_batch_of_0_exits_2(self):
        train = self.positions(1)
        choose = self.positions(9_000_001)
        result = self.run_script(
            '--train', train, '--choose', choose, '--out', self.out_dir(), '--micro-batch', '0'
        )
        self.assertEqual(result.returncode, 2)
        self.assertIn('--micro-batch must be at least 1', result.stderr)

    def out_with_checkpoint(self):
        path = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, path)
        os.makedirs(os.path.join(path, 'checkpoint'))
        return path

    def test_a_save_every_of_0_exits_2(self):
        train = self.positions(1)
        choose = self.positions(9_000_001)
        result = self.run_script(
            '--train', train, '--choose', choose, '--out', self.out_dir(), '--save-every', '0'
        )
        self.assertEqual(result.returncode, 2)
        self.assertIn('--save-every must be at least 1', result.stderr)

    def test_resume_without_a_checkpoint_exits_2_naming_it(self):
        train = self.positions(1)
        choose = self.positions(9_000_001)
        out = self.out_dir()
        result = self.run_script('--train', train, '--choose', choose, '--out', out, '--resume')
        self.assertEqual(result.returncode, 2)
        self.assertIn(os.path.join(out, 'checkpoint', 'state.json'), result.stderr)

    def test_resume_with_a_different_lr_exits_2_naming_it(self):
        train = self.positions(1)
        choose = self.positions(9_000_001)
        out = self.out_with_checkpoint()
        arguments = {
            'train': [train], 'choose': choose, 'out': out, 'base': 'Qwen/Qwen3.5-0.8B',
            'lr': 1e-3, 'temperature': 2.0, 'target': 'values', 'values': 'cautious',
            'rules': 'no', 'batch': 32, 'micro_batch': 8, 'rank': 32, 'alpha': 32,
            'epochs': 1, 'warmup': 0.03, 'limit': None, 'seed': 1,
            'save_every': 200, 'resume': False,
        }
        digests = {}
        for name, path in (('train', train), ('choose', choose)):
            with open(path, 'rb') as f:
                digests[name] = hashlib.sha256(f.read()).hexdigest()
        digests['train'] = [digests['train']]
        with open(os.path.join(out, 'checkpoint', 'state.json'), 'w', encoding='utf-8') as f:
            json.dump({'arguments': arguments, 'sha256': digests}, f)
        result = self.run_script(
            '--train', train, '--choose', choose, '--out', out, '--resume', '--save-every', '50'
        )
        self.assertEqual(result.returncode, 2)
        self.assertIn('--lr', result.stderr)
        self.assertNotIn('--save-every', result.stderr)
        self.assertNotIn('sha256', result.stderr.lower())

    def test_an_out_holding_a_checkpoint_without_resume_exits_2_naming_resume(self):
        train = self.positions(1)
        choose = self.positions(9_000_001)
        result = self.run_script(
            '--train', train, '--choose', choose, '--out', self.out_with_checkpoint()
        )
        self.assertEqual(result.returncode, 2)
        self.assertIn('--resume', result.stderr)


if __name__ == '__main__':
    unittest.main()
