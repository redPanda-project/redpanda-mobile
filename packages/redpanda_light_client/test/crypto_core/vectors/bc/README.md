# Signatures made by BouncyCastle

Keys and pure, empty-context signatures of fixed seeds, produced by BouncyCastle 1.85 through a
small Java program of this project: an implementation independent of the one the adapters use.
The signatures are base64 here (hex in the source), nothing else is changed. Picked by
`../select_signature_vectors.py`; SHA-256 of the source file:
`f0f6a46bd0681e3261595ff2e2c9bbce506941248c3191f73aed0059af169827`.

The program is not part of this repository, so the source file cannot be rebuilt from here.
These cases show that the Dart adapters agree with BouncyCastle 1.85, not with the adapters of
redpandaj. For ML-DSA-87 that is shown by the signature block vectors of redpandaj, read by the
tests of the signature block; redpandaj has no such file for SLH-DSA-SHA2-256s.
