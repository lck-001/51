"""Exact reviewed synthetic fixture exception; all other media remain blocked."""
import hashlib

_PUBLIC_FIXTURES = {
    'validation/playback-01/examples/public-example.wav': (
        88204,
        'ef6c5267ac9d2a3dfc1d1074fe06afcdb72300748c4abddbc118f304f403b44c',
    ),
}


def is_reviewed_public_fixture(relative_path, data):
    expected = _PUBLIC_FIXTURES.get(relative_path)
    return expected is not None and len(data) == expected[0] and (
        hashlib.sha256(data).hexdigest() == expected[1]
    )
