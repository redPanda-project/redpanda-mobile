#!/usr/bin/env python3
"""Writes the committed selection of the ML-KEM-1024 ACVP and Wycheproof files.

Usage: python3 -I select_kem_vectors.py <full-dir> <out-dir>

<full-dir> holds acvp/ and wycheproof/ as under `src/test/resources/vectors/`
of redpandaj; <out-dir> is this directory. Only whole test cases are dropped,
no value is changed. Within each test group the cases are sorted into kinds
(result, flags and ACVP reason or Wycheproof comment with its numbers
blanked); of each kind the first, the last and, where three are kept, a
middle case stay. Wrong lengths also keep the case closest to the right one.
The README.md files record the sources and their SHA-256.
"""
import hashlib
import json
import pathlib
import re
import sys

FILES = {
    'acvp': ['ML-KEM-keyGen-FIPS203-1024.json', 'ML-KEM-encapDecap-FIPS203-1024.json'],
    'wycheproof': ['mlkem_1024_test.json', 'mlkem_1024_encaps_test.json'],
}


def kind(case):
    comment = re.sub(r'\d+', 'N', case.get('reason', case.get('comment', '')))
    return (case.get('result', case.get('testPassed')), tuple(case.get('flags', [])), comment)


def quota(key):
    result, flags, comment = key
    if comment in ('', 'Public key not reduced') or comment.startswith('Test vector based'):
        return 3  # ACVP AFT, the modulus cases and the plain valid ones
    if comment.startswith('Rho ') or comment.startswith('Zero ') or comment.startswith('message '):
        return 1
    return 2


def select(tests):
    kinds = {}
    for case in tests:
        kinds.setdefault(kind(case), []).append(case)
    keep = set()
    for key, cases in kinds.items():
        n = quota(key)
        picks = [cases[0], cases[-1], cases[len(cases) // 2]][:n]
        if 'too short' in key[2] or 'too long' in key[2]:
            # The length closest to the right one (off by one where there is one).
            field, size = (('seed', 128) if 'Private' in key[2] else
                           ('c', 3136) if 'Ciphertext' in key[2] else ('ek', 3136))
            picks[-1] = min(cases, key=lambda case: abs(len(case[field]) - size))
        keep.update(case['tcId'] for case in picks)
    return [case for case in tests if case['tcId'] in keep]


def main(full, out):
    for directory, names in FILES.items():
        rows = []
        for name in names:
            raw = (full / directory / name).read_bytes()
            data = json.loads(raw)
            counts = []
            for group in data['testGroups']:
                total = len(group['tests'])
                group['tests'] = select(group['tests'])
                counts.append(f"{len(group['tests'])} of {total}")
            if 'numberOfTests' in data:
                data['numberOfTests'] = sum(len(g['tests']) for g in data['testGroups'])
            (out / directory).mkdir(exist_ok=True)
            (out / directory / name).write_text(json.dumps(data, indent=1) + '\n')
            rows.append(f"| `{name}` | `{hashlib.sha256(raw).hexdigest()}` | {', '.join(counts)} |")
        (out / directory / 'README.md').write_text(README[directory] + '\n'.join(rows) + '\n')


COMMON = """
A selection made by `../select_kem_vectors.py` (which describes the rule): whole test cases were
dropped, no value was changed. Do not edit the files by hand. To run the full files, point
`CRYPTO_VECTORS_DIR` at a directory holding `acvp/` and `wycheproof/`, for example
`src/test/resources/vectors` of a redpandaj checkout.

The source files are those of
[redPanda-project/redpandaj](https://github.com/redPanda-project/redpandaj), commit
`43c7ac3b072b26d78fbe0462abf1f11d2f5f6b7f`, `src/test/resources/vectors/`.

| File | SHA-256 of the source file | Cases kept, per test group |
| --- | --- | --- |
"""

README = {
    'acvp': """# NIST ACVP vectors, ML-KEM-1024 (selection)

From [usnistgov/ACVP-Server](https://github.com/usnistgov/ACVP-Server), commit
`c719d09ba78c58c8a2083f0967c23fafb2e088bc`, `gen-val/json-files/*/internalProjection.json`,
already filtered to ML-KEM-1024 by redpandaj. Source: National Institute of Standards and
Technology (NIST). NIST-developed software is provided as a public service; it may be used,
copied, modified and distributed provided the notice is kept and NIST is acknowledged as the
source. Provided "AS IS"; test data only.
""" + COMMON,
    'wycheproof': """# Wycheproof vectors, ML-KEM-1024 (selection)

From [C2SP/wycheproof](https://github.com/C2SP/wycheproof), `testvectors_v1/`, commit
`cb2308fa39a7451e03405ef4796d62dc9924d82d`. Licensed under the Apache License, Version 2.0
(<https://github.com/C2SP/wycheproof/blob/main/LICENSE>). Copyright the Project Wycheproof
authors. Modified by selecting test cases; test data only.
""" + COMMON,
}

if __name__ == '__main__':
    main(pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2]))
