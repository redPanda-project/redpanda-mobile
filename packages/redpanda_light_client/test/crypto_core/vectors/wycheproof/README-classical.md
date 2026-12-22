# Wycheproof vectors, ChaCha20-Poly1305 and HKDF-SHA-512 (selection)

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
| `chacha20_poly1305_test.json` | `fe61d25f90e1bde4461d00eafe61049e5f29bd999f36b766df9cda90906ad53d` | 159 of 316, 1 of 1, 1 of 1, 1 of 1, 1 of 1, 1 of 1, 1 of 1, 1 of 1, 1 of 1, 1 of 1 |
| `hkdf_sha512_test.json` | `bb9a21f4e86041caf5d7792b030349f8ff289087f195b2fbc0fc0afc39deca6f` | 7 of 23, 7 of 23, 7 of 23, 8 of 14 |
