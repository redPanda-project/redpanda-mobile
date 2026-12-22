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

# Ed25519 verification (T235)

`ed25519-verify-bc.json` holds 4085 signature checks with BouncyCastle's verdict. App and node
check Ed25519 signatures by the same rule; `../../ed25519_verify_vectors_test.dart` compares the
Dart adapter with every verdict.

- `gen_ed25519_verify_cases.py` writes the cases (Python, standard library only, its own curve
  arithmetic, all values from a fixed seed).
- `Ed25519Verdicts.java` adds the verdicts, with BouncyCastle only:
  `Ed25519PublicKeyParameters` and `Ed25519Signer`, the two classes the node verifies with. A key
  BouncyCastle does not build gives `false`. It prints the count per kind and verdict.

BouncyCastle 1.85 (`bcprov-jdk18on-1.85.jar`, SHA-256
`20af26bf6060bb8005cc2389916812c1e0e998dc48d2ced7131b89461b54cff7`), made with OpenJDK 21 and
Python 3.14. From this directory, with `$BC` the path of the jar and `$TMP` a scratch directory:

```
python3 -I gen_ed25519_verify_cases.py $TMP/cases.json
java -cp $BC Ed25519Verdicts.java $TMP/cases.json ed25519-verify-bc.json
```

Two runs write the same bytes. After a BouncyCastle upgrade of the node, run the second command
with the new jar: a changed verdict means the Dart rule has to follow.
