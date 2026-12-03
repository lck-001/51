"""Negative boundaries for the one reviewed public synthetic audio fixture."""
from pathlib import Path
import unittest

from public_fixture_policy import is_reviewed_public_fixture


class PublicFixturePolicyTest(unittest.TestCase):
    path = 'validation/playback-01/examples/public-example.wav'

    @classmethod
    def setUpClass(cls):
        cls.audio = (Path(__file__).resolve().parents[1] / cls.path).read_bytes()

    def test_exact_reviewed_bytes_at_exact_path_are_allowed(self):
        self.assertTrue(is_reviewed_public_fixture(self.path, self.audio))

    def test_same_audio_at_any_other_path_is_still_blocked(self):
        for path in ('recordings/public-example.wav', 'private.wav',
                     self.path.upper(), '../' + self.path):
            with self.subTest(path=path):
                self.assertFalse(is_reviewed_public_fixture(path, self.audio))

    def test_modified_audio_at_reviewed_path_is_blocked(self):
        changed = bytearray(self.audio)
        changed[44] ^= 1
        self.assertFalse(is_reviewed_public_fixture(self.path, changed))

    def test_truncated_or_appended_audio_is_blocked(self):
        for data in (self.audio[:-1], self.audio + b'\0', b''):
            with self.subTest(size=len(data)):
                self.assertFalse(is_reviewed_public_fixture(self.path, data))

    def test_same_size_unreviewed_media_is_blocked(self):
        self.assertFalse(is_reviewed_public_fixture(self.path, bytes(len(self.audio))))


if __name__ == '__main__':
    unittest.main()
