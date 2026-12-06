import contextlib
import importlib.util
import io
from pathlib import Path
import unittest

path = Path(__file__).resolve().parents[1] / 'scripts/check_text.py'
spec = importlib.util.spec_from_file_location('check_text', path)
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)

class ComparisonTest(unittest.TestCase):
    def result(self, expected, received):
        with contextlib.redirect_stdout(io.StringIO()):
            return module.compare(expected, received)

    def test_exact_synthetic_profiles(self):
        for text in module.EXPECTED.values():
            self.assertEqual(self.result(text,text),0)

    def test_missed_repeated_or_reordered_characters(self):
        text = module.EXPECTED[4]
        for actual in (text[1:],text+text[-1],text.replace('Scala','Salca'),text+' ',text+'\n'):
            self.assertEqual(self.result(text,actual),1)

    def test_no_unicode_normalization_or_width_conversion(self):
        self.assertEqual(self.result('é','e\u0301'),1)
        self.assertEqual(self.result('123','１２３'),1)

if __name__ == '__main__':
    unittest.main()
