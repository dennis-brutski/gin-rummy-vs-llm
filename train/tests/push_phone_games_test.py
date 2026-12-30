import os
import pathlib
import shutil
import subprocess
import tempfile
import unittest

SCRIPT = pathlib.Path(__file__).resolve().parents[2] / 'tool' / 'push-phone-games.sh'
APP = 'dev.ginrummy.gin_app'
FILES = {'decisions.jsonl': '12345\n', 'finished_games.jsonl': '123\n', 'current_game.json': '{}'}

# Stands in for adb: $PHONE is the phone's file system, or unset for none. Every call goes to $RECORD.
ADB = '''#!/usr/bin/env bash
if [ -z "${PHONE:-}" ]; then
  echo "* daemon started successfully" >&2
  echo "error: no devices/emulators found" >&2
  exit 1
fi
echo "$*" >> "$RECORD"
case "$1" in
  get-state) echo device ;;
  shell) shift; cmd="$*"
    case "$cmd" in
      "am force-stop "*) ;;
      *) bash -c "${cmd//\\/sdcard/$PHONE/sdcard}" ;;
    esac ;;
  push)
    if [ -n "${PUSH_CUTS:-}" ]; then printf 1 > "$PHONE$3"; else cp "$2" "$PHONE$3"; fi
    echo "1 file pushed" ;;
  *) echo "adb stub: unexpected $*" >&2; exit 64 ;;
esac
'''


class PushPhoneGamesTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.tmp = pathlib.Path(tmp.name)
        self.bin = self.tmp / 'bin'
        self.bin.mkdir()
        adb = self.bin / 'adb'
        adb.write_text(ADB, encoding='utf-8')
        adb.chmod(0o755)
        self.phone = self.tmp / 'phone'
        self.record = self.tmp / 'record'
        self.record.touch()
        self.games = self.tmp / 'my games'
        self.games.mkdir()
        for name, text in FILES.items():
            (self.games / name).write_text(text, encoding='utf-8')

    def logs(self, app=APP):
        return pathlib.Path(f'{self.phone}/sdcard/Android/data/{app}/files/logs')

    def run_script(self, *args, **env):
        env = {
            'PATH': f'{self.bin}{os.pathsep}{os.environ["PATH"]}',
            'PHONE': str(self.phone),
            'RECORD': str(self.record),
            **env,
        }
        return subprocess.run(
            [shutil.which('bash'), str(SCRIPT), *(args or [str(self.games)])],
            cwd=self.tmp, env=env, capture_output=True, text=True, encoding='utf-8',
        )

    def calls(self):
        return self.record.read_text(encoding='utf-8').splitlines()

    def assert_fails_with(self, result, reason):
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(result.stdout, '')
        self.assertEqual(len(result.stderr.splitlines()), 1, result.stderr)
        self.assertIn(reason, result.stderr)

    def assert_nothing_pushed(self):
        self.assertEqual([c for c in self.calls() if c.startswith('push')], [])

    def test_puts_the_files_into_the_apps_logs_folder(self):
        self.logs().mkdir(parents=True)
        (self.games / 'notes.txt').write_text('mine', encoding='utf-8')
        result = self.run_script()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual({f.name: f.read_text(encoding='utf-8') for f in self.logs().iterdir()}, FILES)
        self.assertEqual(
            result.stdout,
            'Put back: decisions.jsonl (6 bytes), finished_games.jsonl (4 bytes), current_game.json (2 bytes)\n',
        )

    def test_stops_the_app_first(self):
        self.logs().mkdir(parents=True)
        self.run_script()
        calls = self.calls()
        stop = calls.index(f'shell am force-stop {APP}')
        self.assertLess(stop, min(i for i, c in enumerate(calls) if c.startswith('push')))

    def test_refuses_when_the_app_has_games(self):
        for name in FILES:
            with self.subTest(name):
                shutil.rmtree(self.phone, ignore_errors=True)
                self.logs().mkdir(parents=True)
                (self.logs() / name).write_text('new', encoding='utf-8')
                self.assert_fails_with(self.run_script(), 'the app already has games')
                self.assert_nothing_pushed()
                self.assertEqual([f.name for f in self.logs().iterdir()], [name])

    def test_empty_files_on_the_phone_are_no_games(self):
        self.logs().mkdir(parents=True)
        (self.logs() / 'decisions.jsonl').touch()
        self.assertEqual(self.run_script().returncode, 0)

    def test_an_app_never_started_says_so(self):
        self.phone.mkdir()
        self.assert_fails_with(self.run_script(), 'start the app once, then try again')
        self.assertEqual(list(self.phone.iterdir()), [])

    def test_another_app_id(self):
        trial = f'{APP}.trial'
        self.logs(trial).mkdir(parents=True)
        result = self.run_script(str(self.games), '--app', trial)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(len(list(self.logs(trial).iterdir())), 3)
        self.assertIn(f'shell am force-stop {trial}', self.calls())

    def test_a_cut_off_file_is_named(self):
        self.logs().mkdir(parents=True)
        self.assert_fails_with(self.run_script(PUSH_CUTS='1'), 'decisions.jsonl did not arrive whole')
        # Nothing the app would read, so a second try works.
        self.assertEqual([f.name for f in self.logs().iterdir() if f.name in FILES], [])
        self.assertEqual(self.run_script().returncode, 0)
        self.assertEqual({f.name for f in self.logs().iterdir()}, set(FILES))

    def test_a_folder_without_games_says_so(self):
        self.logs().mkdir(parents=True)
        empty = self.tmp / 'empty'
        empty.mkdir()
        self.assert_fails_with(self.run_script(str(empty)), 'no games in')

    def test_wrong_arguments_show_the_usage(self):
        for args in [['--app', APP], [str(self.games), '--app'], [str(self.games), '--app', 'a; reboot']]:
            with self.subTest(args):
                self.assert_fails_with(self.run_script(*args), 'usage: ')

    def test_without_a_phone_says_so(self):
        self.assert_fails_with(self.run_script(PHONE=''), 'no phone connected')


if __name__ == '__main__':
    unittest.main()
