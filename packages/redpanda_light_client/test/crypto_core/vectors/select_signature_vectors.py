#!/usr/bin/env python3
"""Writes the committed ML-DSA-87 and SLH-DSA-SHA2-256s vector files.

Usage: python3 -I select_signature_vectors.py <full-dir> <out-dir> <java-bc.json>

<full-dir> holds acvp/ as under `src/test/resources/vectors/` of redpandaj and
wycheproof/mldsa_87_verify_test.json of C2SP/wycheproof; <out-dir> is this
directory; <java-bc.json> is the output of a BouncyCastle program that writes
keys and signatures of fixed seeds. Only whole test cases are dropped (and,
for Wycheproof, the redundant DER form of each public key); no value is
changed. The README files record the sources and their SHA-256.
"""
import base64
import hashlib
import json
import pathlib
import sys

# The adapters sign and verify with an empty context only, and a signature of
# these sizes is large: the cases listed here are the empty-context ones that
# fit (ACVP tcId).
ACVP = {
    'ML-DSA-keyGen-FIPS204-87.json': [51, 60],
    'ML-DSA-sigGen-FIPS204-87.json': [66, 247],
    'ML-DSA-sigVer-FIPS204-87.json': [72],
    'SLH-DSA-keyGen-FIPS205-SHA2-256s.json': [81, 90],
    'SLH-DSA-sigGen-FIPS205-SHA2-256s.json': [196, 510],
    'SLH-DSA-sigVer-FIPS205-SHA2-256s.json': [316],
}

# Wycheproof: every way of encoding the hints wrongly, ...
EVERY = 'InvalidHintsEncoding'
# ... and of these comments the first case that carries each.
FIRST_OF = [
    'short public key',
    'long public key',
    'short signature',
    'long signature',
    'in the positive direction',
    'in the negative direction',
    'is exactly gamma1 - tau*eta',
    'is exactly -(gamma1 - tau*eta)',
    'bit flip in c_tilde',
    'bit flip in z[0]',
    'bit flip in hints',
    'omits a reduction',  # the valid one
    'wrongly accepted by a verifier that omits a reduction',
    'signature that calls use_hint',
    'invalid signature that calls use_hint',
    'baseline',
    'valid signature with maximum',
    'one polynomial has zero hints',
    'catches strcmp',
]


def read(path):
    raw = path.read_bytes()
    return json.loads(raw), hashlib.sha256(raw).hexdigest()


def write(path, data):
    path.parent.mkdir(exist_ok=True)
    path.write_text(json.dumps(data, indent=1) + '\n')


def total(data):
    return sum(len(group['tests']) for group in data['testGroups'])


def acvp(full, out):
    rows = []
    for name, keep in ACVP.items():
        data, digest = read(full / 'acvp' / name)
        before = total(data)
        for group in data['testGroups']:
            group['tests'] = [t for t in group['tests'] if t['tcId'] in keep]
        data['testGroups'] = [g for g in data['testGroups'] if g['tests']]
        assert total(data) == len(keep), name
        write(out / 'acvp' / name, data)
        rows.append(f'| `{name}` | `{digest}` | {len(keep)} of {before} |')
    (out / 'acvp' / 'README-signatures.md').write_text(
        README_ACVP + '\n'.join(rows) + '\n')


def wycheproof(full, out):
    name = 'mldsa_87_verify_test.json'
    data, digest = read(full / 'wycheproof' / name)
    before = total(data)
    cases = [t for g in data['testGroups'] for t in g['tests'] if not t.get('ctx')]
    keep = {t['tcId'] for t in cases if EVERY in t['flags']}
    for text in FIRST_OF:
        keep.add(next(t['tcId'] for t in cases if text in t['comment']))
    for group in data['testGroups']:
        group['tests'] = [t for t in group['tests'] if t['tcId'] in keep]
        group.pop('publicKeyDer', None)
    data['testGroups'] = [g for g in data['testGroups'] if g['tests']]
    data['numberOfTests'] = total(data)
    write(out / 'wycheproof' / name, data)
    (out / 'wycheproof' / 'README-signatures.md').write_text(
        README_WYCHEPROOF +
        f'| `{name}` | `{digest}` | {total(data)} of {before} |\n')


def bouncycastle(source, out):
    data, digest = read(source)
    cases = []
    # ML-DSA-87: one deterministic and one hedged case; SLH-DSA: one case.
    for alg, deterministic, message_length in [
            ('ML-DSA-87', True, 64), ('ML-DSA-87', False, 300),
            ('SLH-DSA-SHA2-256s', True, 64)]:
        case = next(c for c in data['sig']
                    if c['alg'] == alg and c['ctx'] == ''
                    and c['deterministic'] == deterministic
                    and len(c['msg']) == 2 * message_length)
        kept = {k: case[k] for k in ['alg', 'deterministic', 'seed', 'pk', 'msg']}
        kept['sigBase64'] = base64.b64encode(bytes.fromhex(case['sig'])).decode()
        cases.append(kept)
    write(out / 'bc' / 'signatures-bc.json',
          {'producer': data['producer'], 'cases': cases})
    (out / 'bc' / 'README.md').write_text(README_BC.format(digest=digest))


README_ACVP = """# NIST ACVP vectors, ML-DSA-87 and SLH-DSA-SHA2-256s (selection)

From [usnistgov/ACVP-Server](https://github.com/usnistgov/ACVP-Server), commit
`c719d09ba78c58c8a2083f0967c23fafb2e088bc`, `gen-val/json-files/*/internalProjection.json`,
already filtered by redpandaj to these parameter sets and to the external, pure interface.
Source: National Institute of Standards and Technology (NIST). NIST-developed software is
provided as a public service; it may be used, copied, modified and distributed provided the
notice is kept and NIST is acknowledged as the source. Provided "AS IS"; test data only.

A selection made by `../select_signature_vectors.py`: whole test cases were dropped, no value
was changed. Do not edit the files by hand. The source files are those of
[redPanda-project/redpandaj](https://github.com/redPanda-project/redpandaj), commit
`43c7ac3b072b26d78fbe0462abf1f11d2f5f6b7f`, `src/test/resources/vectors/acvp/`. To run them in
full, point `CRYPTO_VECTORS_DIR` at a directory holding that `acvp/` and the Wycheproof file
under `wycheproof/`.

The sigGen and sigVer cases left out have a non-empty context, which the adapters do not take.
The keyGen cases are a sample: 2 of 10 for each scheme.

| File | SHA-256 of the source file | Cases kept |
| --- | --- | --- |
"""

README_WYCHEPROOF = """# Wycheproof vectors, ML-DSA-87 verification (selection)

From [C2SP/wycheproof](https://github.com/C2SP/wycheproof), `testvectors_v1/`, commit
`cb2308fa39a7451e03405ef4796d62dc9924d82d`. Licensed under the Apache License, Version 2.0
(<https://github.com/C2SP/wycheproof/blob/main/LICENSE>). Copyright the Project Wycheproof
authors. Modified by selecting test cases with an empty context and dropping the DER form of the
public keys (`../select_signature_vectors.py`); test data only.

| File | SHA-256 of the source file | Cases kept |
| --- | --- | --- |
"""

README_BC = """# Signatures made by BouncyCastle

Keys and pure, empty-context signatures of fixed seeds, produced by BouncyCastle 1.85 through a
small Java program of this project: an implementation independent of the one the adapters use.
The signatures are base64 here (hex in the source), nothing else is changed. Picked by
`../select_signature_vectors.py`; SHA-256 of the source file:
`{digest}`.

The program is not part of this repository, so the source file cannot be rebuilt from here.
These cases show that the Dart adapters agree with BouncyCastle 1.85, not with the adapters of
redpandaj. For ML-DSA-87 that is shown by the signature block vectors of redpandaj, read by the
tests of the signature block; redpandaj has no such file for SLH-DSA-SHA2-256s.
"""


def main(full, out, bc):
    acvp(full, out)
    wycheproof(full, out)
    bouncycastle(bc, out)


if __name__ == '__main__':
    main(*(pathlib.Path(a) for a in sys.argv[1:4]))
