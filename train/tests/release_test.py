import hashlib
import os
import pathlib
import re
import shutil
import signal
import subprocess
import tempfile
import time
import unittest

SCRIPT = pathlib.Path(__file__).resolve().parents[2] / 'tool' / 'release.sh'
KEY = 'ab' * 32

FLUTTER = '''#!/usr/bin/env python3
import gzip, os, subprocess, sys, time, zipfile
if sys.argv[1] == 'pub':
    sys.exit()
with open(os.environ['RECORD'], 'a') as record:
    print('flutter', *sys.argv[1:], f"key={os.path.islink('android/key.properties')}", file=record)
if os.environ.get('BUILD') == 'fails':
    sys.exit('Gradle task assembleRelease failed')
if os.environ.get('BUILD') == 'waits':
    # Like Gradle's daemon: not stopped by Ctrl+C, and for some seconds it makes the removed folder again.
    subprocess.Popen(['bash', '-c', 'for i in 1 2 3 4; do sleep 1; mkdir -p "$0/build"; done; touch "$RECORD.ends"', os.getcwd()],
                     start_new_session=True)
    open(os.environ['RECORD'] + '.waits', 'w').close()
    time.sleep(30)
folder = 'build/app/outputs/flutter-apk'
os.makedirs(folder)
with zipfile.ZipFile(f'{folder}/app-release.apk', 'w') as apk:
    for lib in os.environ['LIBS'].split():
        apk.writestr(f'lib/{lib}', 'x')
    apk.writestr('assets/flutter_assets/NOTICES.Z', gzip.compress(os.environ['NOTICES'].encode()))
'''
AAPT2 = '''#!/usr/bin/env bash
echo "package: name='dev.ginrummy.gin_app' versionCode='$CODE' versionName='$NAME' compileSdkVersion='36'"
'''
APKSIGNER = '''#!/usr/bin/env bash
echo "Signer #1 certificate SHA-256 digest: $SIGNED"
'''
GH = '''#!/usr/bin/env bash
echo "gh $*" >> "$RECORD"
case "$1 $2" in
  "release list") printf '%s' "$RELEASES" ;;
  "release create") echo https://github.com/x/y/releases/tag/untagged-1 ;;
  api*) printf '%s' "$CHECKS" ;;
esac
'''


class ReleaseTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.tmp = pathlib.Path(tmp.name)
        self.record = self.tmp / 'record'
        self.record.touch()
        self.temp = self.tmp / 'temp'
        self.temp.mkdir()
        self.bin = self.tmp / 'bin'
        tools = self.tmp / 'sdk' / 'build-tools'
        for path, text in {
            self.bin / 'flutter': FLUTTER,
            self.bin / 'gh': GH,
            tools / '36.1.0' / 'aapt2': AAPT2,
            tools / '36.1.0' / 'apksigner': APKSIGNER,
            tools / '9.0.0' / 'aapt2': 'exit 1',
        }.items():
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(text, encoding='utf-8')
            path.chmod(0o755)
        self.env = {
            **{k: v for k, v in os.environ.items() if not k.startswith('GIT_')},
            'PATH': f'{self.bin}{os.pathsep}{os.environ["PATH"]}',
            'HOME': str(self.tmp),
            'TMPDIR': str(self.temp),
            'ANDROID_HOME': str(self.tmp / 'sdk'),
            'RECORD': str(self.record),
            'GIT_AUTHOR_NAME': 'a', 'GIT_AUTHOR_EMAIL': 'a@example.invalid',
            'GIT_COMMITTER_NAME': 'a', 'GIT_COMMITTER_EMAIL': 'a@example.invalid',
            'LIBS': 'arm64-v8a/libllama.so arm64-v8a/libapp.so',
            'NOTICES': 'llama.cpp\n\nSIL OPEN FONT LICENSE',
            'CODE': '1', 'NAME': '0.1.0', 'SIGNED': KEY, 'RELEASES': '', 'CHECKS': 'completed success\n',
        }
        self.repo = self.tmp / 'my repo'
        self.git('init', '-q', '--bare', '-b', 'master', str(self.tmp / 'origin.git'), cwd=self.tmp)
        self.git('init', '-q', '-b', 'master', str(self.repo), cwd=self.tmp)
        self.git('remote', 'add', 'origin', str(self.tmp / 'origin.git'))
        (self.repo / 'tool').mkdir()
        (self.repo / 'app' / 'android').mkdir(parents=True)
        # Something Git keeps, so that the folder is there in the script's copy.
        (self.repo / 'app' / 'android' / 'build.gradle.kts').touch()
        self.key = self.repo / 'app' / 'android' / 'key.properties'
        self.key.write_text('storePassword=secret\n', encoding='utf-8')
        (self.repo / '.gitignore').write_text('key.properties\n/app/build\n', encoding='utf-8')
        self.write_script(KEY)
        self.commit('0.1.0+1')
        self.tag('v0.1.0')

    def git(self, *args, cwd=None):
        return subprocess.run(['git', *args], cwd=cwd or self.repo, env=self.env, check=True,
                              capture_output=True, text=True).stdout

    def write_script(self, fingerprint):
        text, count = re.subn(r'(?m)^KEY_FINGERPRINT=.*$', f'KEY_FINGERPRINT={fingerprint}',
                              SCRIPT.read_text(encoding='utf-8'))
        self.assertEqual(count, 1)
        (self.repo / 'tool' / 'release.sh').write_text(text, encoding='utf-8')

    def commit(self, version, push=True):
        (self.repo / 'app' / 'pubspec.yaml').write_text(f'name: gin_app\nversion: {version}\n', encoding='utf-8')
        self.git('add', '-A')
        self.git('commit', '-q', '-m', version)
        if push:
            self.git('push', '-q', 'origin', 'master')

    def tag(self, name, push=True):
        self.git('tag', '-a', name, '-m', name)
        if push:
            self.git('push', '-q', 'origin', name)

    def command(self):
        return [shutil.which('bash'), str(self.repo / 'tool' / 'release.sh')]

    def run_script(self, *args, **env):
        return subprocess.run([*self.command(), *args], cwd=self.tmp, env={**self.env, **env},
                              capture_output=True, text=True, encoding='utf-8')

    def calls(self, start):
        return [c for c in self.record.read_text(encoding='utf-8').splitlines() if c.startswith(start)]

    def assert_clean(self):
        self.assertEqual(self.calls('gh release create'), [])
        self.assertEqual(list(self.temp.iterdir()), [])

    def assert_refuses(self, result, reason, built=False):
        self.assertNotEqual(result.returncode, 0, result.stdout)
        self.assertIn(reason, result.stderr.splitlines()[-1])
        self.assertEqual(bool(self.calls('flutter build')), built)
        self.assert_clean()
        self.record.write_text('', encoding='utf-8')

    def test_a_good_tag_makes_a_draft(self):
        result = self.run_script()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.calls('flutter build'),
                         ['flutter build apk --release --no-pub --target-platform android-arm64 key=True'])
        [created] = self.calls('gh release create')
        apk = self.repo / 'app' / 'build' / 'release' / 'gin-rummy-vs-local-ai-0.1.0.apk'
        for part in ['create v0.1.0 ', '--draft', '--generate-notes', '--verify-tag', f'{apk} ', f'{apk}.sha256']:
            self.assertIn(part, created)
        digest = hashlib.sha256(apk.read_bytes()).hexdigest()
        self.assertEqual((apk.parent / f'{apk.name}.sha256').read_text(encoding='utf-8'), f'{digest}  {apk.name}\n')
        self.assertIn('Rewrite the notes, then publish.', result.stdout)
        self.assertNotIn('secret', result.stdout + result.stderr)
        self.assertEqual(self.key.read_text(encoding='utf-8'), 'storePassword=secret\n')
        self.assertEqual(list(self.temp.iterdir()), [])

    def test_a_later_version_needs_a_higher_build_number(self):
        self.commit('0.2.0+1')
        self.tag('v0.2.0')
        self.assert_refuses(self.run_script(NAME='0.2.0'), 'raise the number after the +')
        self.commit('0.2.1+2')
        self.tag('v0.2.1')
        result = self.run_script(NAME='0.2.1', CODE='2')
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_refuses_a_version_it_cannot_read(self):
        self.commit('0.2.0')
        self.assert_refuses(self.run_script(), 'like 0.1.0+1')

    def test_refuses_uncommitted_changes(self):
        (self.repo / 'app' / 'pubspec.yaml').write_text('version: 0.1.0+1\n', encoding='utf-8')
        self.assert_refuses(self.run_script(), 'commit or undo your changes first')

    def test_refuses_a_commit_without_the_tag(self):
        (self.repo / 'new').touch()
        self.commit('0.1.0+1')
        self.assert_refuses(self.run_script(), 'v0.1.0 is not on this commit')
        self.commit('0.2.0+2')
        self.assert_refuses(self.run_script(), 'v0.2.0 is not on this commit')

    def test_refuses_a_tag_that_is_not_on_github(self):
        self.commit('0.2.0+2')
        self.tag('v0.2.0', push=False)
        self.assert_refuses(self.run_script(), 'push the tag first')

    def test_refuses_a_commit_outside_master(self):
        self.commit('0.2.0+2', push=False)
        self.tag('v0.2.0')
        self.assert_refuses(self.run_script(), 'is not in master')

    def test_refuses_without_passed_checks(self):
        good = 'completed success\n'
        for checks, reason in [
            (f'{good}completed failure\n', 'checks failed'),
            (f'{good}in_progress null\n', 'still running'),
            ('', 'no checks ran'),
        ]:
            with self.subTest(reason):
                self.assert_refuses(self.run_script(CHECKS=checks), reason)

    def test_refuses_a_version_that_has_a_release(self):
        self.assert_refuses(self.run_script(RELEASES='v0.1.0\n'), 'already has a release')

    def test_refuses_without_the_key(self):
        self.key.unlink()
        self.assert_refuses(self.run_script(), 'key.properties is missing')

    def test_refuses_while_the_script_does_not_know_the_key(self):
        self.write_script('')
        self.commit('0.2.0+2')
        self.tag('v0.2.0')
        self.assert_refuses(self.run_script(), 'KEY_FINGERPRINT')

    def test_refuses_a_wrong_apk(self):
        for env, reason in [
            ({'SIGNED': 'cd' * 32}, 'not signed with the release key'),
            ({'SIGNED': ''}, 'not signed with the release key'),
            ({'CODE': '7'}, 'not version 0.1.0+1'),
            ({'LIBS': 'arm64-v8a/libllama.so x86_64/libllama.so'}, 'x86_64'),
            ({'LIBS': 'arm64-v8a/libllama.so arm64-v8a/libggml-vulkan.so'}, 'libggml-vulkan.so'),
            ({'LIBS': 'arm64-v8a/libapp.so'}, 'libllama.so is missing'),
            ({'NOTICES': 'llama.cpp'}, 'licence'),
        ]:
            with self.subTest(env):
                self.assert_refuses(self.run_script(**env), reason, built=True)

    def test_dry_run_creates_nothing_and_needs_no_tag_and_no_key(self):
        self.key.unlink()
        self.write_script('')
        self.commit('0.2.0+2', push=False)
        env = {'NAME': '0.2.0', 'CODE': '2', 'SIGNED': 'cd' * 32}
        result = self.run_script('--dry-run', **env)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.calls('gh'), [])
        self.assertIn('nothing was put on GitHub', result.stdout)
        self.assertTrue((self.repo / 'app/build/release/gin-rummy-vs-local-ai-0.2.0.apk').exists())
        self.assert_clean()
        self.assertNotEqual(self.run_script('--dry-run', **env, NOTICES='').returncode, 0)

    def test_dry_run_works_between_releases(self):
        (self.repo / 'new').touch()
        self.commit('0.1.0+1')
        result = self.run_script('--dry-run')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn('raise the number after the +', result.stdout)

    def test_an_unknown_option_shows_the_usage(self):
        self.assert_refuses(self.run_script('--dry'), 'usage: ')

    def test_a_failed_build_leaves_no_folder(self):
        self.assert_refuses(self.run_script(BUILD='fails'), 'the build failed', built=True)

    def test_ctrl_c_leaves_no_folder(self):
        process = subprocess.Popen(self.command(), env={**self.env, 'BUILD': 'waits'}, start_new_session=True,
                                   stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        waits = pathlib.Path(f'{self.record}.waits')
        for _ in range(200):
            if waits.exists():
                break
            time.sleep(0.05)
        self.assertTrue(waits.exists())
        os.killpg(process.pid, signal.SIGINT)
        self.assertNotEqual(process.wait(timeout=20), 0)
        ends = pathlib.Path(f'{self.record}.ends')
        for _ in range(200):
            if ends.exists():
                break
            time.sleep(0.05)
        self.assertTrue(ends.exists())
        self.assert_clean()
        self.assertTrue(self.key.exists())


if __name__ == '__main__':
    unittest.main()
