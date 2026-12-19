import os
import pathlib
import shutil
import subprocess
import tempfile
import unittest

SCRIPT = pathlib.Path(__file__).resolve().parents[2] / 'tool' / 'pull-phone-games.sh'
LOGS = '/sdcard/Android/data/dev.ginrummy.gin_app/files/logs'

# Stands in for adb: $PHONE is the phone's file system, or unset for none.
ADB = '''#!/usr/bin/env bash
if [ -z "${PHONE:-}" ]; then
  echo "* daemon started successfully" >&2
  echo "${ADB_ERROR:-error: no devices/emulators found}" >&2
  exit 1
fi
case "$1" in
  get-state) echo device ;;
  shell) shift; cmd="$*"; bash -c "${cmd//\\/sdcard/$PHONE/sdcard}" ;;
  pull)
    if [ -n "${PULL_FAILS:-}" ]; then
      echo half > "$3/decisions.jsonl"
      echo "adb: error: device offline" >&2
      exit 1
    fi
    cp -R "$PHONE$2" "$3"
    echo "$2: 2 files pulled, 0 skipped." ;;
  *) echo "adb stub: unexpected $*" >&2; exit 64 ;;
esac
'''


class PullPhoneGamesTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.tmp = pathlib.Path(tmp.name)
        self.script = self.tmp / 'repo' / 'tool' / SCRIPT.name
        self.script.parent.mkdir(parents=True)
        shutil.copy(SCRIPT, self.script)
        self.games = self.tmp / 'repo' / 'train' / 'phone'
        self.bin = self.tmp / 'bin'
        self.bin.mkdir()
        adb = self.bin / 'adb'
        adb.write_text(ADB, encoding='utf-8')
        adb.chmod(0o755)
        self.phone = self.tmp / 'phone'
        self.phone.mkdir()

    def write_logs(self, **files):
        logs = pathlib.Path(f'{self.phone}{LOGS}')
        logs.mkdir(parents=True, exist_ok=True)
        for name, text in files.items():
            (logs / f'{name}.jsonl').write_text(text, encoding='utf-8')

    def run_script(self, **env):
        env = {
            'PATH': f'{self.bin}{os.pathsep}{os.environ["PATH"]}',
            'PHONE': str(self.phone),
            'TMPDIR': str(self.tmp),
            **env,
        }
        return subprocess.run(
            [shutil.which('bash'), str(self.script)],
            cwd=self.tmp,
            env=env,
            capture_output=True,
            text=True,
            encoding='utf-8',
        )

    def assert_fails_with(self, result, reason):
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(result.stdout, '')
        self.assertEqual(len(result.stderr.splitlines()), 1, result.stderr)
        self.assertIn(reason, result.stderr)

    def test_fetches_the_files_and_says_their_names_and_sizes(self):
        self.write_logs(decisions='12345\n', finished_games='123\n')
        result = self.run_script()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual((self.games / 'decisions.jsonl').read_text(encoding='utf-8'), '12345\n')
        self.assertEqual((self.games / 'finished_games.jsonl').read_text(encoding='utf-8'), '123\n')
        self.assertEqual(
            result.stdout,
            'Fetched into train/phone/: decisions.jsonl (6 bytes), finished_games.jsonl (4 bytes)\n',
        )

    def test_a_second_run_replaces_the_files(self):
        self.write_logs(decisions='old\n')
        self.assertEqual(self.run_script().returncode, 0)
        self.write_logs(decisions='old\nnew\n')
        self.assertEqual(self.run_script().returncode, 0)
        self.assertEqual([f.name for f in self.games.iterdir()], ['decisions.jsonl'])
        self.assertEqual((self.games / 'decisions.jsonl').read_text(encoding='utf-8'), 'old\nnew\n')

    def test_without_adb_says_so(self):
        self.assert_fails_with(self.run_script(PATH=str(self.phone)), 'adb is not installed')

    def test_without_a_phone_says_so(self):
        self.assert_fails_with(self.run_script(PHONE=''), 'no phone connected')

    def test_a_phone_that_is_not_ready_gives_the_reason_of_adb(self):
        result = self.run_script(PHONE='', ADB_ERROR='error: device unauthorized.')
        self.assert_fails_with(result, 'device unauthorized')

    def test_without_a_logs_folder_says_so(self):
        self.assert_fails_with(self.run_script(), 'no logs folder on the phone yet')

    def test_an_empty_logs_folder_is_not_a_fetch(self):
        self.write_logs()
        self.assert_fails_with(self.run_script(), 'no games in the logs folder yet')

    def test_a_broken_pull_keeps_the_files_fetched_before(self):
        self.write_logs(decisions='whole\n')
        self.assertEqual(self.run_script().returncode, 0)
        self.assert_fails_with(self.run_script(PULL_FAILS='1'), 'device offline')
        self.assertEqual((self.games / 'decisions.jsonl').read_text(encoding='utf-8'), 'whole\n')


if __name__ == '__main__':
    unittest.main()
