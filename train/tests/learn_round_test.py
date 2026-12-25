import contextlib
import io
import json
import pathlib
import subprocess
import tempfile
import unittest
import unittest.mock

import learn_round


class Programs:
    """Stands in for subprocess.run: writes the files the compiler, the recorder and the training would."""

    def __init__(self, stop_at=None):
        self.stop_at = stop_at
        self.recorded = []
        self.environments = []
        self.trainings = []

    def __call__(self, command, check, env=None, **_):
        command = [str(c) for c in command]
        if 'compile' in command:
            pathlib.Path(command[command.index('-o') + 1]).write_text('program')
        elif command[0].endswith('search_games'):
            _, _, _, games, first, _, prefix = command
            self.recorded.append((int(first), int(games)))
            self.environments.append(env)
            pathlib.Path(prefix + '-0.bin').write_bytes(b'half')
            if len(self.recorded) == self.stop_at:
                raise KeyboardInterrupt
            pathlib.Path(prefix + '-0.bin').write_bytes(b'whole')
        else:
            self.trainings.append(command)
            out = command[command.index('--out') + 1]
            for ending in '.json', '.gnn':
                pathlib.Path(out + ending).write_text('learned')


class LearnRoundTest(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.folder = pathlib.Path(folder.name)
        for name in 'plays', 'learns', 'guesser', 'table':
            (self.folder / name).write_text(name)
        self.out = self.folder / 'round'

    def run_round(self, programs, *more, first=5000, games=3000, **files):
        args = ['--first-seed', first, '--games', games, '--out', self.out, '--jobs', 2]
        for option, name in (('--plays', 'plays'), ('--learns', 'learns'), ('--guesser', 'guesser'),
                             ('--win-table', 'table')):
            args += [option, self.folder / files.get(name, name)]
        with contextlib.redirect_stdout(io.StringIO()):
            learn_round.main([str(a) for a in [*args, *more]], run=programs)

    def assert_refuses(self, text, *more, **changes):
        programs = Programs()
        with self.assertRaises(SystemExit) as stop:
            self.run_round(programs, *more, **changes)
        self.assertIn(text, str(stop.exception))
        self.assertEqual((programs.recorded, programs.trainings), ([], []))

    def parts(self):
        return {p.name: (p / 'games-0.bin').read_bytes() for p in self.out.glob('part-*')}

    def test_records_in_parts_and_trains_on_them(self):
        programs = Programs()
        self.run_round(programs, '--device', 'cuda')
        self.assertEqual(programs.recorded, [(5000, 1000), (6000, 1000), (7000, 1000)])
        self.assertEqual(self.parts(), {'part-000': b'whole', 'part-001': b'whole', 'part-002': b'whole'})
        for env in programs.environments:
            self.assertEqual((env['NET_DEVICE'], env['WIN_TABLE']), ('cuda', str(self.folder / 'table')))
            self.assertTrue(env['FASTNET'].endswith('libfastnet.so') and env['CARDNET'].endswith('libcardnet.so'))
        [training] = programs.trainings
        at = training.index('--data')
        self.assertEqual(training[at + 1:at + 4], [str(self.out / f'part-00{n}' / 'games') for n in range(3)])
        for option, value in (('--start', str(self.folder / 'learns')), ('--choose-from', '7000'), ('--stay', '0.001'),
                              ('--epochs', '20'), ('--device', 'cuda')):
            self.assertEqual(training[training.index(option) + 1], value)
        self.assertIn('--half', training)

    def test_without_a_device_the_processor_plays_the_old_way(self):
        programs = Programs()
        with unittest.mock.patch.dict('os.environ', {'NET_DEVICE': 'cuda'}):
            self.run_round(programs)
        self.assertNotIn('NET_DEVICE', programs.environments[0])
        [training] = programs.trainings
        self.assertEqual(training[training.index('--device') + 1], 'cpu')

    def test_goes_on_after_a_stop(self):
        stopped = Programs(stop_at=2)
        with self.assertRaises(KeyboardInterrupt):
            self.run_round(stopped)
        self.assertEqual(self.parts().get('part-000'), b'whole')
        self.assertFalse((self.out / 'part-001').exists())
        self.assertEqual(stopped.trainings, [])
        again = Programs()
        self.run_round(again)
        self.assertEqual(again.recorded, [(6000, 1000), (7000, 1000)])
        self.assertEqual(set(self.parts().values()), {b'whole'})
        self.assertEqual(len(again.trainings), 1)

    def test_a_stop_leaves_no_files_of_the_half_part(self):
        with self.assertRaises(KeyboardInterrupt):
            self.run_round(Programs(stop_at=1))
        # As left by a run with more jobs.
        (self.out / 'half' / 'games-9.bin').write_bytes(b'half')
        self.run_round(Programs())
        self.assertEqual([p.name for p in (self.out / 'part-000').iterdir()], ['games-0.bin'])

    def test_a_finished_round_does_nothing(self):
        self.run_round(Programs())
        again = Programs()
        self.run_round(again)
        self.assertEqual((again.recorded, again.trainings), ([], []))

    def test_a_failed_program_stops_the_round(self):
        def fails(command, **_):
            raise subprocess.CalledProcessError(3, [str(c) for c in command])
        with self.assertRaises(SystemExit) as stop:
            self.run_round(fails)
        self.assertIn('exit code 3', str(stop.exception))

    def test_refuses_other_networks_and_seeds_in_the_same_folder(self):
        self.run_round(Programs())
        (self.folder / 'other').write_text('other')
        for name, option in ('plays', '--plays'), ('learns', '--learns'), ('guesser', '--guesser'), ('table', '--win-table'):
            self.assert_refuses(option, **{name: 'other'})
        self.assert_refuses('--first-seed', first=6000)
        self.assert_refuses('--games', games=4000)

    def test_the_same_networks_under_other_names_are_the_same(self):
        self.run_round(Programs())
        (self.folder / 'copy').write_text('plays')
        self.run_round(Programs(), plays='copy')

    def test_refuses_seeds_from_2_to_the_24(self):
        self.assert_refuses('16777216', first=2 ** 24 - 2999)
        self.assertFalse(self.out.exists())
        self.run_round(Programs(), first=2 ** 24 - 3000)

    def test_refuses_games_that_are_not_whole_parts(self):
        for games in 0, 1000, 2500:
            self.assert_refuses('--games', games=games)

    def test_the_folder_says_what_it_was_started_with(self):
        self.run_round(Programs())
        started = json.loads((self.out / 'round.json').read_text())
        self.assertEqual((started['--first-seed'], started['--games']), (5000, 3000))


if __name__ == '__main__':
    unittest.main()
