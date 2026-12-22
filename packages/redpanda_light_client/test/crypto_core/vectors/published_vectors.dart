/// Known-answer vectors from published sources, transcribed by hand. All
/// byte values are lower-case hex.
///
/// `check_published_vectors.py` (next to this file) verifies that every
/// value here occurs literally in a downloaded copy of its source; no value
/// was computed with the code under test.
///
/// The longer vector sets (RFC 8032, Wycheproof) are in
/// `generated_vectors.dart`, written by `gen_vectors.py`.
library;

import 'generated_vectors.dart';

/// One X25519 function evaluation: `sharedSecret = X25519(privateKey,
/// peerPublicKey)`; [publicKey] is `X25519(privateKey, 9)` where the source
/// gives it.
class DhVector {
  final String name;
  final String privateKey;
  final String? publicKey;
  final String peerPublicKey;
  final String sharedSecret;

  const DhVector({
    required this.name,
    required this.privateKey,
    this.publicKey,
    required this.peerPublicKey,
    required this.sharedSecret,
  });
}

/// RFC 7748 §5.2 (the two X25519 function vectors) and §6.1 (Alice/Bob, both
/// directions). Source: https://www.rfc-editor.org/rfc/rfc7748.txt
///
/// The second §5.2 vector has the unused top bit of the u-coordinate set; an
/// implementation must mask it.
const List<DhVector> rfc7748X25519Vectors = [
  DhVector(
    name: 'RFC 7748 §5.2 vector 1',
    privateKey:
        'a546e36bf0527c9d3b16154b82465edd62144c0ac1fc5a18506a2244ba449ac4',
    peerPublicKey:
        'e6db6867583030db3594c1a424b15f7c726624ec26b3353b10a903a6d0ab1c4c',
    sharedSecret:
        'c3da55379de9c6908e94ea4df28d084f32eccf03491c71f754b4075577a28552',
  ),
  DhVector(
    name: 'RFC 7748 §5.2 vector 2',
    privateKey:
        '4b66e9d4d1b4673c5ad22691957d6af5c11b6421e0ea01d42ca4169e7918ba0d',
    peerPublicKey:
        'e5210f12786811d3f4b7959d0538ae2c31dbe7106fc03c3efc4cd549c715a493',
    sharedSecret:
        '95cbde9476e8907d7aade45cb4b873f88b595a68799fa152e6f8f7647aac7957',
  ),
  DhVector(
    name: 'RFC 7748 §6.1 Alice',
    privateKey:
        '77076d0a7318a57d3c16c17251b26645df4c2f87ebc0992ab177fba51db92c2a',
    publicKey:
        '8520f0098930a754748b7ddcb43ef75a0dbf3a0d26381af4eba4a98eaa9b4e6a',
    peerPublicKey:
        'de9edb7d7b7dc1b4d35b61c2ece435373f8343c85b78674dadfc7e146f882b4f',
    sharedSecret:
        '4a5d9d5ba4ce2de1728e3bf480350f25e07e21c947d19e3376f09b3c1e161742',
  ),
  DhVector(
    name: 'RFC 7748 §6.1 Bob',
    privateKey:
        '5dab087e624a8a4b79e17f8b83800ee66f3bb1292618b6fd1c2f8b27ff88e0eb',
    publicKey:
        'de9edb7d7b7dc1b4d35b61c2ece435373f8343c85b78674dadfc7e146f882b4f',
    peerPublicKey:
        '8520f0098930a754748b7ddcb43ef75a0dbf3a0d26381af4eba4a98eaa9b4e6a',
    sharedSecret:
        '4a5d9d5ba4ce2de1728e3bf480350f25e07e21c947d19e3376f09b3c1e161742',
  ),
];

/// RFC 7748 §5.2, iterated X25519 starting from k = u = 9: the result after
/// 1 and after 1 000 iterations.
const String rfc7748IterationStart =
    '0900000000000000000000000000000000000000000000000000000000000000';
const String rfc7748After1Iteration =
    '422c8e7a6227d7bca1350b3e2bb7279f7897b87bb6854b783c60e80311ae3079';
const String rfc7748After1000Iterations =
    '684cf59ba83309552800ef566f2f4d3c1c3887c49360e3875f2eb94d99532c51';

/// One HKDF test case: extract gives [prk], expand gives [okm] of [length]
/// bytes.
class HkdfVector {
  final String name;
  final String ikm;
  final String salt;
  final String info;
  final int length;
  final String prk;
  final String okm;

  const HkdfVector({
    required this.name,
    required this.ikm,
    required this.salt,
    required this.info,
    required this.length,
    required this.prk,
    required this.okm,
  });
}

/// RFC 5869 Appendix A.1–A.3 (the SHA-256 test cases).
/// Source: https://www.rfc-editor.org/rfc/rfc5869.txt
const List<HkdfVector> rfc5869HkdfSha256Vectors = [
  HkdfVector(
    name: 'RFC 5869 A.1 (basic)',
    ikm: '0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b',
    salt: '000102030405060708090a0b0c',
    info: 'f0f1f2f3f4f5f6f7f8f9',
    length: 42,
    prk: '077709362c2e32df0ddc3f0dc47bba6390b6c73bb50f9c3122ec844ad7c2b3e5',
    okm:
        '3cb25f25faacd57a90434f64d0362f2a2d2d0a90cf1a5a4c5db02d56ecc4c5bf'
        '34007208d5b887185865',
  ),
  HkdfVector(
    name: 'RFC 5869 A.2 (longer inputs/outputs)',
    ikm:
        '000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f'
        '202122232425262728292a2b2c2d2e2f303132333435363738393a3b3c3d3e3f'
        '404142434445464748494a4b4c4d4e4f',
    salt:
        '606162636465666768696a6b6c6d6e6f707172737475767778797a7b7c7d7e7f'
        '808182838485868788898a8b8c8d8e8f909192939495969798999a9b9c9d9e9f'
        'a0a1a2a3a4a5a6a7a8a9aaabacadaeaf',
    info:
        'b0b1b2b3b4b5b6b7b8b9babbbcbdbebfc0c1c2c3c4c5c6c7c8c9cacbcccdcecf'
        'd0d1d2d3d4d5d6d7d8d9dadbdcdddedfe0e1e2e3e4e5e6e7e8e9eaebecedeeef'
        'f0f1f2f3f4f5f6f7f8f9fafbfcfdfeff',
    length: 82,
    prk: '06a6b88c5853361a06104c9ceb35b45cef760014904671014a193f40c15fc244',
    okm:
        'b11e398dc80327a1c8e7f78c596a49344f012eda2d4efad8a050cc4c19afa97c'
        '59045a99cac7827271cb41c65e590e09da3275600c2f09b8367793a9aca3db71'
        'cc30c58179ec3e87c14c01d5c1f3434f1d87',
  ),
  HkdfVector(
    name: 'RFC 5869 A.3 (zero-length salt and info)',
    ikm: '0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b',
    salt: '',
    info: '',
    length: 42,
    prk: '19ef24a32c717b167f33a91d6f648bdf96596776afdb6377ac434c1c293ccb04',
    okm:
        '8da4e775a563c18f715f802a063c5a31b8a11f5c5ee1879ec3454e5f3c738d2d'
        '9d201395faa4b61a96c8',
  ),
];

/// A hash of an ASCII [message].
class HashVector {
  final String name;
  final String message;
  final String digest;

  const HashVector({
    required this.name,
    required this.message,
    required this.digest,
  });
}

/// SHA-256 examples: the FIPS 180 examples "abc" (one block) and the 448-bit
/// two-block message, as reprinted in RFC 6234 §8.5 (TEST1, TEST2_1), and
/// the digest of the empty message (NIST CAVP `SHA256ShortMsg.rsp`, Len = 0;
/// cross-checked against Go's `crypto/sha256` test table).
const List<HashVector> nistSha256Vectors = [
  HashVector(
    name: 'SHA-256("abc")',
    message: 'abc',
    digest: 'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad',
  ),
  HashVector(
    name: 'SHA-256("")',
    message: '',
    digest: 'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855',
  ),
  HashVector(
    name: 'SHA-256(448-bit message)',
    message: 'abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq',
    digest: '248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1',
  ),
];

/// AES-256-GCM test cases 13–16 of McGrew & Viega, "The Galois/Counter Mode
/// of Operation (GCM)", Appendix B (the 256-bit-key cases with a 96-bit IV;
/// the GCM specification submitted to NIST). Cross-checked against the copy
/// of these cases in OpenSSL 3.3.0 `evpciph_aes_common.txt`.
const List<AeadVector> gcmSpecAes256Vectors = [
  AeadVector(
    name: 'GCM spec test case 13',
    key: '0000000000000000000000000000000000000000000000000000000000000000',
    nonce: '000000000000000000000000',
    aad: '',
    plaintext: '',
    ciphertext: '',
    tag: '530f8afbc74536b9a963b4f1c4cb738b',
  ),
  AeadVector(
    name: 'GCM spec test case 14',
    key: '0000000000000000000000000000000000000000000000000000000000000000',
    nonce: '000000000000000000000000',
    aad: '',
    plaintext: '00000000000000000000000000000000',
    ciphertext: 'cea7403d4d606b6e074ec5d3baf39d18',
    tag: 'd0d1c8a799996bf0265b98b5d48ab919',
  ),
  AeadVector(
    name: 'GCM spec test case 15',
    key: 'feffe9928665731c6d6a8f9467308308feffe9928665731c6d6a8f9467308308',
    nonce: 'cafebabefacedbaddecaf888',
    aad: '',
    plaintext:
        'd9313225f88406e5a55909c5aff5269a86a7a9531534f7da2e4c303d8a318a72'
        '1c3c0c95956809532fcf0e2449a6b525b16aedf5aa0de657ba637b391aafd255',
    ciphertext:
        '522dc1f099567d07f47f37a32a84427d643a8cdcbfe5c0c97598a2bd2555d1aa'
        '8cb08e48590dbb3da7b08b1056828838c5f61e6393ba7a0abcc9f662898015ad',
    tag: 'b094dac5d93471bdec1a502270e3cc6c',
  ),
  AeadVector(
    name: 'GCM spec test case 16',
    key: 'feffe9928665731c6d6a8f9467308308feffe9928665731c6d6a8f9467308308',
    nonce: 'cafebabefacedbaddecaf888',
    aad: 'feedfacedeadbeeffeedfacedeadbeefabaddad2',
    plaintext:
        'd9313225f88406e5a55909c5aff5269a86a7a9531534f7da2e4c303d8a318a72'
        '1c3c0c95956809532fcf0e2449a6b525b16aedf5aa0de657ba637b39',
    ciphertext:
        '522dc1f099567d07f47f37a32a84427d643a8cdcbfe5c0c97598a2bd2555d1aa'
        '8cb08e48590dbb3da7b08b1056828838c5f61e6393ba7a0abcc9f662',
    tag: '76fc6ece0f4e1768cddf8853bb2d551b',
  ),
];

/// SHA-512 examples: the FIPS 180 examples "abc" (one block) and the 896-bit
/// two-block message, as reprinted in RFC 6234 §8.5 (TEST1, TEST2_2), and
/// the digest of the empty message (NIST CAVP `SHA512ShortMsg.rsp`, Len = 0;
/// cross-checked against Go's `crypto/sha512` test table).
const List<HashVector> nistSha512Vectors = [
  HashVector(
    name: 'SHA-512("abc")',
    message: 'abc',
    digest:
        'ddaf35a193617abacc417349ae20413112e6fa4e89a97ea20a9eeee64b55d39a'
        '2192992a274fc1a836ba3c23a3feebbd454d4423643ce80e2a9ac94fa54ca49f',
  ),
  HashVector(
    name: 'SHA-512("")',
    message: '',
    digest:
        'cf83e1357eefb8bdf1542850d66d8007d620e4050b5715dc83f4a921d36ce9ce'
        '47d0d13c5d85f2b0ff8318d2877eec2f63b931bd47417a81a538327af927da3e',
  ),
  HashVector(
    name: 'SHA-512(896-bit message)',
    message:
        'abcdefghbcdefghicdefghijdefghijkefghijklfghijklmghijklmnhijklmno'
        'ijklmnopjklmnopqklmnopqrlmnopqrsmnopqrstnopqrstu',
    digest:
        '8e959b75dae313da8cf4f72814fc143f8f7779c6eb9f7fa17299aeadb6889018'
        '501d289e4900f7e4331b99dec4b5433ac7d329eeb6dd26545e96e55b874be909',
  ),
];

/// The AEAD_CHACHA20_POLY1305 example of RFC 8439 §2.8.2 ("Ladies and
/// Gentlemen of the class of '99 ..."), as written out in hex in OpenSSL
/// 3.3.0 `evpciph_chacha.txt`.
const List<AeadVector> rfc8439ChaCha20Poly1305Vectors = [
  AeadVector(
    name: 'RFC 8439 §2.8.2',
    key: '808182838485868788898a8b8c8d8e8f909192939495969798999a9b9c9d9e9f',
    nonce: '070000004041424344454647',
    aad: '50515253c0c1c2c3c4c5c6c7',
    plaintext:
        '4c616469657320616e642047656e746c656d656e206f662074686520636c6173'
        '73206f66202739393a204966204920636f756c64206f6666657220796f75206f'
        '6e6c79206f6e652074697020666f7220746865206675747572652c2073756e73'
        '637265656e20776f756c642062652069742e',
    ciphertext:
        'd31a8d34648e60db7b86afbc53ef7ec2a4aded51296e08fea9e2b5a736ee62d6'
        '3dbea45e8ca9671282fafb69da92728b1a71de0a9e060b2905d6a5b67ecd3b36'
        '92ddbd7f2d778b8c9803aee328091b58fab324e4fad675945585808b4831d7bc'
        '3ff4def08e4b7a9de576d26586cec64b6116',
    tag: '1ae10b594f09e26a7e902ecbd0600691',
  ),
];
