import pathlib
import tempfile
import unittest

try:
    import pyarrow as pa
    import pyarrow.parquet as pq
    import to_parquet
except ImportError:  # pyarrow lives in train/.venv only
    pa = None


@unittest.skipIf(pa is None, 'needs pyarrow (run with train/.venv/bin/python)')
class WriteTest(unittest.TestCase):
    schema = pa and pa.schema([('n', pa.int64())])

    def test_a_failed_run_keeps_the_earlier_file_and_leaves_no_other(self):
        with tempfile.TemporaryDirectory() as d:
            dest = pathlib.Path(d) / 'train.parquet'
            to_parquet.write(iter([{'n': 1}]), dest, self.schema, base=pathlib.Path(d))

            def broken():
                yield {'n': 2}
                raise ValueError('no real-hand row')
            with self.assertRaises(ValueError):
                to_parquet.write(broken(), dest, self.schema, base=pathlib.Path(d))
            self.assertEqual(pq.read_table(dest).to_pylist(), [{'n': 1}])
            self.assertEqual([p.name for p in pathlib.Path(d).iterdir()], ['train.parquet'])


if __name__ == '__main__':
    unittest.main()
