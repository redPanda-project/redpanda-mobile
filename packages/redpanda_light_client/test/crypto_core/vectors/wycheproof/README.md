# Wycheproof vectors, ML-KEM-1024 (selection)

From [C2SP/wycheproof](https://github.com/C2SP/wycheproof), `testvectors_v1/`, commit
`cb2308fa39a7451e03405ef4796d62dc9924d82d`. Licensed under the Apache License, Version 2.0
(<https://github.com/C2SP/wycheproof/blob/main/LICENSE>). Copyright the Project Wycheproof
authors. Modified by selecting test cases; test data only.

A selection made by `../select_kem_vectors.py` (which describes the rule): whole test cases were
dropped, no value was changed. Do not edit the files by hand. To run the full files, point
`CRYPTO_VECTORS_DIR` at a directory holding `acvp/` and `wycheproof/`, for example
`src/test/resources/vectors` of a redpandaj checkout.

The source files are those of
[redPanda-project/redpandaj](https://github.com/redPanda-project/redpandaj), commit
`43c7ac3b072b26d78fbe0462abf1f11d2f5f6b7f`, `src/test/resources/vectors/`.

| File | SHA-256 of the source file | Cases kept, per test group |
| --- | --- | --- |
| `mlkem_1024_test.json` | `17c5b764d78c05522f1980fcb41d82add573f11de5d13004ae0b83bf46d9c43a` | 1 of 1, 20 of 192, 4 of 9 |
| `mlkem_1024_encaps_test.json` | `da41e8daf57e40a6b334a722e3f56067817352f5583fdb2434da1a2cd611358e` | 3 of 16, 16 of 253 |
