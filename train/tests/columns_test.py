import json
import pathlib
import tempfile
import unittest

from net.columns import read_columns

FIRST = {'i': [1, 600], 'f': [1.0, 0.1], 'a': [3, 7], 'v': [2.1, -1.0], 'se': [0.0, 2.7]}
SECOND = {'i': [5], 'f': [1], 'a': [0, 2, 159], 'v': [4, 0.3, -7.5], 'se': [0.1, 1, 0.2]}


class ColumnsTest(unittest.TestCase):
    def read(self, text):
        with tempfile.TemporaryDirectory() as d:
            path = pathlib.Path(d, 'in.jsonl')
            path.write_text(text, encoding='utf-8')
            return read_columns(path)

    def test_a_blank_line_is_no_row(self):
        c = self.read(f'{json.dumps(FIRST)}\n\n  \n{json.dumps(SECOND)}\n')
        self.assertEqual(c.rows, 2)
        self.assertEqual(list(c.input_row), [0, 0, 1])
        self.assertEqual(list(c.input), [1, 600, 5])
        self.assertEqual(list(c.input_value), [1.0, 0.1, 1.0])
        self.assertEqual(list(c.move_row), [0, 0, 1, 1, 1])
        self.assertEqual(list(c.move), [3, 7, 0, 2, 159])
        # Equal to the last bit: still in double precision.
        self.assertEqual(list(c.value), [2.1, -1.0, 4.0, 0.3, -7.5])
        self.assertEqual(list(c.std_error), [0.0, 2.7, 0.1, 1.0, 0.2])

    def test_files_without_a_line_have_no_rows(self):
        for text in '', '\n \n':
            c = self.read(text)
            self.assertEqual(c.rows, 0)
            self.assertEqual([len(column) for column in c[1:]], [0] * 7)

    def test_a_line_whose_lists_do_not_match_is_refused(self):
        # In flat columns, a value too few would move all the later ones.
        for key in 'f', 'v', 'se':
            wrong = {**FIRST, key: FIRST[key][:1]}
            with self.assertRaisesRegex(ValueError, 'line 3'):
                self.read(f'{json.dumps(SECOND)}\n\n{json.dumps(wrong)}\n')


if __name__ == '__main__':
    unittest.main()
