"""Extract the actual startup base predicate for a resource-free C++ test.

Writes one header in an explicitly supplied NEW directory. Never compiles,
executes, patches source, or calls Win32/Flutter/COM.
"""
import argparse
import hashlib
from pathlib import Path
import re

HEADER_NAME = 'n3_base_predicate.generated.h'
SOURCE = Path(__file__).resolve().parent.parent / 'ordinary_ui_startup.cpp'


def extract_predicate(text):
    matches = re.findall(
        r'(?m)^\s*Need\((Leaf\(state->base\)[^\n]*?),\s*"fixed-base-name"\);',
        text,
    )
    if len(matches) != 1:
        raise ValueError('exactly-one-actual-base-guard-required')
    expression = matches[0].replace('Leaf(state->base)', 'leaf')
    if re.fullmatch(
        r'leaf\s*==\s*L"[.a-zA-Z0-9_-]+"'
        r'(?:\s*\|\|\s*leaf\s*==\s*L"[.a-zA-Z0-9_-]+")*',
        expression,
    ) is None:
        raise ValueError('closed-literal-equality-or-grammar-only')
    return expression


def generate(output_dir):
    output = Path(output_dir)
    if not output.is_absolute() or output.exists() or not output.parent.is_dir():
        raise ValueError('explicit-new-directory-with-existing-parent-required')
    for parent in (output.parent, *output.parent.parents):
        if parent.is_symlink() or getattr(parent, 'is_junction', lambda: False)():
            raise ValueError('plain-output-parent-required')
    raw = SOURCE.read_bytes()
    expression = extract_predicate(raw.decode('utf-8'))
    header = (
        '// Extracted from actual ordinary_ui_startup.cpp SHA256 '
        + hashlib.sha256(raw).hexdigest()
        + '\n#include <string>\n'
        + 'inline bool ActualValidationBaseLeaf(const std::wstring& leaf) { return '
        + expression
        + '; }\n'
    )
    output.mkdir(exist_ok=False)
    target = output / HEADER_NAME
    with target.open('x', encoding='utf-8', newline='\n') as stream:
        stream.write(header)
    return target


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--output-dir', required=True, type=Path)
    args = parser.parse_args()
    print(generate(args.output_dir))
