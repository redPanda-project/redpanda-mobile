#!/usr/bin/env python3
"""Writes the committed selection of the Wycheproof files for
ChaCha20-Poly1305 and HKDF-SHA-512.

Usage: python3 -I select_classical_vectors.py <full-dir> <out-dir>

<full-dir> holds wycheproof/ as under `src/test/resources/vectors/` of
redpandaj; <out-dir> is this directory. Only whole test cases are dropped, no
value is changed. Within each test group the cases are sorted into kinds
(result, flags and comment without its expected-tag suffix); of each kind the
first and the last stay. Of the pseudorandom ChaCha20-Poly1305 cases, those
with message and AAD lengths around the 16- and 64-byte block boundaries stay
in addition.
"""
import hashlib
import json
import pathlib
import re
import sys

FILES = ['chacha20_poly1305_test.json', 'hkdf_sha512_test.json']
MESSAGE_LENGTHS = {0, 1, 15, 16, 17, 63, 64, 65, 127, 128, 513}
AAD_LENGTHS = {1, 15, 16, 17, 513}


def select(tests):
    kinds = {}
    for case in tests:
        comment = re.sub(r' expected tag:.*', '', case['comment'])
        kinds.setdefault((case['result'], tuple(case['flags']), comment), []).append(case)
    keep = {case['tcId'] for cases in kinds.values() for case in (cases[0], cases[-1])}
    for case in tests:
        if 'Pseudorandom' in case['flags'] and 'msg' in case:
            msg, aad = len(case['msg']) // 2, len(case['aad']) // 2
            if (aad == 0 and msg in MESSAGE_LENGTHS) or (msg == 16 and aad in AAD_LENGTHS):
                keep.add(case['tcId'])
    return [case for case in tests if case['tcId'] in keep]


def main(full, out):
    rows = []
    for name in FILES:
        raw = (full / 'wycheproof' / name).read_bytes()
        data = json.loads(raw)
        counts = []
        for group in data['testGroups']:
            total = len(group['tests'])
            group['tests'] = select(group['tests'])
            counts.append(f"{len(group['tests'])} of {total}")
        data['numberOfTests'] = sum(len(g['tests']) for g in data['testGroups'])
        (out / 'wycheproof' / name).write_text(json.dumps(data, indent=1) + '\n')
        rows.append(f"| `{name}` | `{hashlib.sha256(raw).hexdigest()}` | {', '.join(counts)} |")
    (out / 'wycheproof' / 'README-classical.md').write_text(README + '\n'.join(rows) + '\n')


README = """# Wycheproof vectors, ChaCha20-Poly1305 and HKDF-SHA-512 (selection)

From [C2SP/wycheproof](https://github.com/C2SP/wycheproof), `testvectors_v1/`, commit
`cb2308fa39a7451e03405ef4796d62dc9924d82d`. Licensed under the Apache License, Version 2.0
(<https://github.com/C2SP/wycheproof/blob/main/LICENSE>). Copyright the Project Wycheproof
authors. Modified by selecting test cases; test data only.

A selection made by `../select_classical_vectors.py` (which describes the rule): whole test cases
were dropped, no value was changed. Do not edit the files by hand. To run the full files, point
`CRYPTO_VECTORS_DIR` at a directory holding them under `wycheproof/`, for example
`src/test/resources/vectors` of a redpandaj checkout.

The source files are those of
[redPanda-project/redpandaj](https://github.com/redPanda-project/redpandaj), commit
`43c7ac3b072b26d78fbe0462abf1f11d2f5f6b7f`, `src/test/resources/vectors/`.

| File | SHA-256 of the source file | Groups: cases kept |
| --- | --- | --- |
"""

if __name__ == '__main__':
    main(pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2]))
