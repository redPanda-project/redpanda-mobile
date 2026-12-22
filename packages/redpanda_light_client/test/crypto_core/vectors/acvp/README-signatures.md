# NIST ACVP vectors, ML-DSA-87 and SLH-DSA-SHA2-256s (selection)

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
| `ML-DSA-keyGen-FIPS204-87.json` | `bd80fd2504626ebcbb90ae8d9e3a135b8b4ac8091a335bbdc0b1a6f377ca1c26` | 2 of 10 |
| `ML-DSA-sigGen-FIPS204-87.json` | `d624158dc6de60bb02c627e143f5c310c34ff1d2fb8895320ffee1a922422806` | 2 of 8 |
| `ML-DSA-sigVer-FIPS204-87.json` | `bf8b6a07201e2c49a3b2c5c68365fe64100e86c0f0e8baa01809983d027b8528` | 1 of 6 |
| `SLH-DSA-keyGen-FIPS205-SHA2-256s.json` | `b79d0904300bd1b6d49a06e7d0d94ff2aa932f77a795618e0b2b459bde51ca7c` | 2 of 10 |
| `SLH-DSA-sigGen-FIPS205-SHA2-256s.json` | `d634b0f434f5862bacc065c4c52fe3fe08daf24e65219b6735f4de3212a1300f` | 2 of 4 |
| `SLH-DSA-sigVer-FIPS205-SHA2-256s.json` | `3a3ab21d80dbce72b9797d9fc2ae0e39747d50fa610177a8d5de0d383c774214` | 1 of 4 |
