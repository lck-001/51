"""Standard-library source tests; no native application or resource API."""
from pathlib import Path
import tempfile
import unittest

import generate_n3_base_predicate as generator


GOOD = '  Need(Leaf(state->base) == L".ui-runs" || Leaf(state->base) == L".ui-runs-n3", "fixed-base-name"); other();\n'


class Extract(unittest.TestCase):
    def test_actual_source_expression_is_extracted_not_a_test_whitelist(self):
        expression = generator.extract_predicate(generator.SOURCE.read_text(encoding='utf-8'))
        self.assertIn('leaf == L".ui-runs"', expression)
        self.assertIn('leaf == L".ui-runs-n3"', expression)

    def test_missing_duplicate_and_extra_syntax_fail(self):
        for text in ['', GOOD + GOOD, GOOD.replace('Leaf(state->base)', 'OtherLeaf(state->base)'),
                     GOOD.replace('Leaf(state->base) == L".ui-runs"', 'evil()'),
                     GOOD.replace(' || ', ' && '), GOOD.replace('L".ui-runs-n3"', 'arbitrary()')]:
            if text == GOOD:
                continue
            with self.assertRaises(ValueError, msg=text):
                generator.extract_predicate(text)

    def test_explicit_new_output_and_never_overwrite(self):
        with tempfile.TemporaryDirectory(prefix='n3-pure-header-') as temporary:
            directory = Path(temporary) / 'new'
            target = generator.generate(directory)
            before = target.read_bytes()
            self.assertIn(b'ActualValidationBaseLeaf', before)
            with self.assertRaises(ValueError):
                generator.generate(directory)
            self.assertEqual(target.read_bytes(), before)
            with self.assertRaises(ValueError):
                generator.generate(Path('relative-not-allowed'))
            with self.assertRaises(ValueError):
                generator.generate(Path(temporary) / 'missing' / 'new')


if __name__ == '__main__':
    unittest.main(verbosity=2)
