# NIST ACVP vectors, ML-KEM-1024 (selection)

From [usnistgov/ACVP-Server](https://github.com/usnistgov/ACVP-Server), commit
`c719d09ba78c58c8a2083f0967c23fafb2e088bc`, `gen-val/json-files/*/internalProjection.json`,
already filtered to ML-KEM-1024 by redpandaj. Source: National Institute of Standards and
Technology (NIST). NIST-developed software is provided as a public service; it may be used,
copied, modified and distributed provided the notice is kept and NIST is acknowledged as the
source. Provided "AS IS"; test data only.

A selection made by `../select_kem_vectors.py` (which describes the rule): whole test cases were
dropped, no value was changed. Do not edit the files by hand. To run the full files, point
`CRYPTO_VECTORS_DIR` at a directory holding `acvp/` and `wycheproof/`, for example
`src/test/resources/vectors` of a redpandaj checkout.

The source files are those of
[redPanda-project/redpandaj](https://github.com/redPanda-project/redpandaj), commit
`43c7ac3b072b26d78fbe0462abf1f11d2f5f6b7f`, `src/test/resources/vectors/`.

| File | SHA-256 of the source file | Cases kept, per test group |
| --- | --- | --- |
| `ML-KEM-keyGen-FIPS203-1024.json` | `1b7ce7d9a0d99d64bc12f3ccf4270e1c860538f1faba985c70dd5bf1181f7b22` | 3 of 25 |
| `ML-KEM-encapDecap-FIPS203-1024.json` | `31dce81697c2ecd4d7051d4fb973c6f41dca3487b61e627de224f0f4e2d9604f` | 3 of 25, 4 of 10, 4 of 10, 4 of 10 |
