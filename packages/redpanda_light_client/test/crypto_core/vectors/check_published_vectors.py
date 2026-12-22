#!/usr/bin/env python3
"""Checks the hand-written published_vectors.dart against the source texts.

Every hex value of 20 or more digits in published_vectors.dart must occur
literally in one of the downloaded sources (whitespace and page breaks
removed, case ignored). Prints one line per value with the source it was
found in and exits 1 if a value is found nowhere. Shorter values (the HKDF
salts/infos of a few bytes, all-zero keys) are too unspecific to search for.

Sources (download into an empty directory, keep the file names):
  rfc7748.txt  https://www.rfc-editor.org/rfc/rfc7748.txt   X25519 (5.2, 6.1)
  rfc5869.txt  https://www.rfc-editor.org/rfc/rfc5869.txt   HKDF (A.1-A.3)
  rfc6234.txt  https://www.rfc-editor.org/rfc/rfc6234.txt   SHA-256 "abc" and
               the 448-bit message (the FIPS 180 examples, section 8.5)
  sha256_test.go  https://raw.githubusercontent.com/golang/go/go1.23.0/src/crypto/sha256/sha256_test.go
               SHA-256 of the empty message
  evpciph_aes_common.txt  https://raw.githubusercontent.com/openssl/openssl/
               openssl-3.3.0/test/recipes/30-test_evp_data/evpciph_aes_common.txt
               the McGrew-Viega GCM specification test cases
  sha512_test.go  https://raw.githubusercontent.com/golang/go/go1.23.0/src/crypto/sha512/sha512_test.go
               SHA-512 of the empty message
  evpciph_chacha.txt  https://raw.githubusercontent.com/openssl/openssl/
               openssl-3.3.0/test/recipes/30-test_evp_data/evpciph_chacha.txt
               the RFC 8439 2.8.2 example in hex

Usage: python3 -I check_published_vectors.py published_vectors.dart <download-dir>
"""
import re, sys

SOURCES = ['rfc7748.txt', 'rfc5869.txt', 'rfc6234.txt', 'sha256_test.go',
           'evpciph_aes_common.txt', 'sha512_test.go',
           'evpciph_chacha.txt']
dart = open(sys.argv[1]).read()
dart = re.sub(r"'\s*\n\s*'", '', dart)  # join adjacent string literals
texts = {}
for name in SOURCES:
    t = open(f'{sys.argv[2]}/{name}').read()
    t = re.sub(r'\n.*\[Page \d+\]\n\f\n.*\n', '\n', t)  # RFC page breaks
    t = re.sub(r'"\s*\n\s*"', '', t)  # C string continuation (RFC 6234)
    t = t.replace('0x', '')
    texts[name] = re.sub(r'\s+', '', t).lower()
missing = 0
pattern = r"(\w+):\s*'([0-9a-f]{20,})'|const String (\w+) =\s*'([0-9a-f]+)'"
for m in re.finditer(pattern, dart):
    name, val = (m.group(1) or m.group(3)), (m.group(2) or m.group(4))
    where = [n for n, t in texts.items() if val in t]
    if not where:
        missing += 1
    print(f"{where[0] if where else 'NOT FOUND':24} {name:28} {val[:24]}... ({len(val)//2} B)")
sys.exit(1 if missing else 0)
