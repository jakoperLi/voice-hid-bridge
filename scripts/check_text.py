"""Compare only manually supplied synthetic test text. No ETX connection."""
import argparse
from pathlib import Path
import sys

EXPECTED = {
    1: 'Hello World 123',
    2: '中',
    3: '中文测试',
    4: '中文 Scala RC32 NoC Kalman 123',
    5: '中文 Scala RC32 NoC Kalman 123',
    6: "aA zZ 09 !@#$%^&*()_+-=[]{};:'\",.<>/?\\|`~",
    7: '[01]Aa01 [02]Bb02 [03]Cc03 [04]Dd04 [05]Ee05 [06]Ff06 [07]Gg07 [08]Hh08 [09]Ii09 [10]Jj10',
}

def compare(expected, actual):
    if actual == expected:
        print(f'PASS: exact match, {len(expected)} Unicode codepoints')
        return 0
    print(f'FAIL: expected {len(expected)}, received {len(actual)} codepoints')
    for i in range(max(len(expected), len(actual))):
        want = expected[i] if i < len(expected) else None
        got = actual[i] if i < len(actual) else None
        if want != got:
            def label(c):
                return '<end>' if c is None else f'{c!r} U+{ord(c):04X}'
            print(f'First mismatch at index {i}: expected {label(want)}, received {label(got)}')
            break
    return 1

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--profile', type=int, choices=EXPECTED, required=True)
    group = parser.add_mutually_exclusive_group(required=True)
    group.add_argument('--file', type=Path)
    group.add_argument('--interactive', action='store_true')
    group.add_argument('--expected', action='store_true', help='Print expected text without a newline')
    parser.add_argument('--ignore-one-final-newline', action='store_true')
    args = parser.parse_args()
    if args.expected:
        sys.stdout.write(EXPECTED[args.profile]); return 0
    if args.file:
        actual = args.file.read_bytes().decode('utf-8')
    else:
        print('Paste the synthetic test line only, then press Return on this Mac:')
        actual = input()
    if args.ignore_one_final_newline and actual.endswith('\n'):
        actual = actual[:-1]
        if actual.endswith('\r'):
            actual = actual[:-1]
    return compare(EXPECTED[args.profile], actual)

if __name__ == '__main__':
    sys.exit(main())
