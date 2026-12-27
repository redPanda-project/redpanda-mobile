// This is a generated file - do not edit.
//
// Generated from crypto.proto.

// @dart = 3.3

// ignore_for_file: annotate_overrides, camel_case_types, comment_references
// ignore_for_file: constant_identifier_names
// ignore_for_file: curly_braces_in_flow_control_structures
// ignore_for_file: deprecated_member_use_from_same_package, library_prefixes
// ignore_for_file: non_constant_identifier_names, prefer_relative_imports
// ignore_for_file: unused_import

import 'dart:convert' as $convert;
import 'dart:core' as $core;
import 'dart:typed_data' as $typed_data;

@$core.Deprecated('Use suiteStateDescriptor instead')
const SuiteState$json = {
  '1': 'SuiteState',
  '2': [
    {'1': 'EXPERIMENTAL', '2': 0},
    {'1': 'ACTIVE', '2': 1},
    {'1': 'PREFERRED', '2': 2},
    {'1': 'SUNSET', '2': 3},
    {'1': 'FORBIDDEN', '2': 4},
  ],
};

/// Descriptor for `SuiteState`. Decode as a `google.protobuf.EnumDescriptorProto`.
final $typed_data.Uint8List suiteStateDescriptor = $convert.base64Decode(
    'CgpTdWl0ZVN0YXRlEhAKDEVYUEVSSU1FTlRBTBAAEgoKBkFDVElWRRABEg0KCVBSRUZFUlJFRB'
    'ACEgoKBlNVTlNFVBADEg0KCUZPUkJJRERFThAE');

@$core.Deprecated('Use typedKeyDescriptor instead')
const TypedKey$json = {
  '1': 'TypedKey',
  '2': [
    {'1': 'alg_id', '3': 1, '4': 1, '5': 13, '10': 'algId'},
    {'1': 'key', '3': 2, '4': 1, '5': 12, '10': 'key'},
  ],
};

/// Descriptor for `TypedKey`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List typedKeyDescriptor = $convert.base64Decode(
    'CghUeXBlZEtleRIVCgZhbGdfaWQYASABKA1SBWFsZ0lkEhAKA2tleRgCIAEoDFIDa2V5');

@$core.Deprecated('Use keyBundleDescriptor instead')
const KeyBundle$json = {
  '1': 'KeyBundle',
  '2': [
    {'1': 'identity_tlv', '3': 1, '4': 1, '5': 12, '10': 'identityTlv'},
    {'1': 'pow_nonce', '3': 2, '4': 1, '5': 12, '10': 'powNonce'},
    {'1': 'seq', '3': 3, '4': 1, '5': 4, '10': 'seq'},
    {'1': 'not_after', '3': 4, '4': 1, '5': 4, '10': 'notAfter'},
    {
      '1': 'sig_keys',
      '3': 5,
      '4': 3,
      '5': 11,
      '6': '.im.redpanda.crypto.proto.TypedKey',
      '10': 'sigKeys'
    },
    {
      '1': 'kem_keys',
      '3': 6,
      '4': 3,
      '5': 11,
      '6': '.im.redpanda.crypto.proto.TypedKey',
      '10': 'kemKeys'
    },
    {'1': 'suites', '3': 7, '4': 3, '5': 13, '10': 'suites'},
  ],
  '9': [
    {'1': 8, '2': 9},
  ],
};

/// Descriptor for `KeyBundle`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List keyBundleDescriptor = $convert.base64Decode(
    'CglLZXlCdW5kbGUSIQoMaWRlbnRpdHlfdGx2GAEgASgMUgtpZGVudGl0eVRsdhIbCglwb3dfbm'
    '9uY2UYAiABKAxSCHBvd05vbmNlEhAKA3NlcRgDIAEoBFIDc2VxEhsKCW5vdF9hZnRlchgEIAEo'
    'BFIIbm90QWZ0ZXISPQoIc2lnX2tleXMYBSADKAsyIi5pbS5yZWRwYW5kYS5jcnlwdG8ucHJvdG'
    '8uVHlwZWRLZXlSB3NpZ0tleXMSPQoIa2VtX2tleXMYBiADKAsyIi5pbS5yZWRwYW5kYS5jcnlw'
    'dG8ucHJvdG8uVHlwZWRLZXlSB2tlbUtleXMSFgoGc3VpdGVzGAcgAygNUgZzdWl0ZXNKBAgIEA'
    'k=');

@$core.Deprecated('Use signatureDescriptor instead')
const Signature$json = {
  '1': 'Signature',
  '2': [
    {'1': 'alg_id', '3': 1, '4': 1, '5': 13, '10': 'algId'},
    {'1': 'sig', '3': 2, '4': 1, '5': 12, '10': 'sig'},
  ],
};

/// Descriptor for `Signature`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List signatureDescriptor = $convert.base64Decode(
    'CglTaWduYXR1cmUSFQoGYWxnX2lkGAEgASgNUgVhbGdJZBIQCgNzaWcYAiABKAxSA3NpZw==');

@$core.Deprecated('Use signatureBlockDescriptor instead')
const SignatureBlock$json = {
  '1': 'SignatureBlock',
  '2': [
    {
      '1': 'sigs',
      '3': 1,
      '4': 3,
      '5': 11,
      '6': '.im.redpanda.crypto.proto.Signature',
      '10': 'sigs'
    },
  ],
};

/// Descriptor for `SignatureBlock`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List signatureBlockDescriptor = $convert.base64Decode(
    'Cg5TaWduYXR1cmVCbG9jaxI3CgRzaWdzGAEgAygLMiMuaW0ucmVkcGFuZGEuY3J5cHRvLnByb3'
    'RvLlNpZ25hdHVyZVIEc2lncw==');

@$core.Deprecated('Use signedKeyBundleDescriptor instead')
const SignedKeyBundle$json = {
  '1': 'SignedKeyBundle',
  '2': [
    {'1': 'bundle', '3': 1, '4': 1, '5': 12, '10': 'bundle'},
    {
      '1': 'anchor_sigs',
      '3': 2,
      '4': 1,
      '5': 11,
      '6': '.im.redpanda.crypto.proto.SignatureBlock',
      '10': 'anchorSigs'
    },
  ],
};

/// Descriptor for `SignedKeyBundle`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List signedKeyBundleDescriptor = $convert.base64Decode(
    'Cg9TaWduZWRLZXlCdW5kbGUSFgoGYnVuZGxlGAEgASgMUgZidW5kbGUSSQoLYW5jaG9yX3NpZ3'
    'MYAiABKAsyKC5pbS5yZWRwYW5kYS5jcnlwdG8ucHJvdG8uU2lnbmF0dXJlQmxvY2tSCmFuY2hv'
    'clNpZ3M=');

@$core.Deprecated('Use suiteRuleDescriptor instead')
const SuiteRule$json = {
  '1': 'SuiteRule',
  '2': [
    {'1': 'suite_id', '3': 1, '4': 1, '5': 13, '10': 'suiteId'},
    {
      '1': 'state',
      '3': 2,
      '4': 1,
      '5': 14,
      '6': '.im.redpanda.crypto.proto.SuiteState',
      '10': 'state'
    },
    {'1': 'sunset_hint', '3': 3, '4': 1, '5': 4, '10': 'sunsetHint'},
  ],
};

/// Descriptor for `SuiteRule`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List suiteRuleDescriptor = $convert.base64Decode(
    'CglTdWl0ZVJ1bGUSGQoIc3VpdGVfaWQYASABKA1SB3N1aXRlSWQSOgoFc3RhdGUYAiABKA4yJC'
    '5pbS5yZWRwYW5kYS5jcnlwdG8ucHJvdG8uU3VpdGVTdGF0ZVIFc3RhdGUSHwoLc3Vuc2V0X2hp'
    'bnQYAyABKARSCnN1bnNldEhpbnQ=');

@$core.Deprecated('Use sigSetDescriptor instead')
const SigSet$json = {
  '1': 'SigSet',
  '2': [
    {'1': 'alg_ids', '3': 1, '4': 3, '5': 13, '10': 'algIds'},
  ],
};

/// Descriptor for `SigSet`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List sigSetDescriptor =
    $convert.base64Decode('CgZTaWdTZXQSFwoHYWxnX2lkcxgBIAMoDVIGYWxnSWRz');

@$core.Deprecated('Use cryptoPolicyDescriptor instead')
const CryptoPolicy$json = {
  '1': 'CryptoPolicy',
  '2': [
    {'1': 'root_profile', '3': 1, '4': 1, '5': 13, '10': 'rootProfile'},
    {'1': 'epoch', '3': 2, '4': 1, '5': 4, '10': 'epoch'},
    {'1': 'issued_at', '3': 3, '4': 1, '5': 4, '10': 'issuedAt'},
    {
      '1': 'rules',
      '3': 4,
      '4': 3,
      '5': 11,
      '6': '.im.redpanda.crypto.proto.SuiteRule',
      '10': 'rules'
    },
    {
      '1': 'node_sig_sets',
      '3': 5,
      '4': 3,
      '5': 11,
      '6': '.im.redpanda.crypto.proto.SigSet',
      '10': 'nodeSigSets'
    },
  ],
};

/// Descriptor for `CryptoPolicy`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List cryptoPolicyDescriptor = $convert.base64Decode(
    'CgxDcnlwdG9Qb2xpY3kSIQoMcm9vdF9wcm9maWxlGAEgASgNUgtyb290UHJvZmlsZRIUCgVlcG'
    '9jaBgCIAEoBFIFZXBvY2gSGwoJaXNzdWVkX2F0GAMgASgEUghpc3N1ZWRBdBI5CgVydWxlcxgE'
    'IAMoCzIjLmltLnJlZHBhbmRhLmNyeXB0by5wcm90by5TdWl0ZVJ1bGVSBXJ1bGVzEkQKDW5vZG'
    'Vfc2lnX3NldHMYBSADKAsyIC5pbS5yZWRwYW5kYS5jcnlwdG8ucHJvdG8uU2lnU2V0Ugtub2Rl'
    'U2lnU2V0cw==');

@$core.Deprecated('Use signedPolicyDescriptor instead')
const SignedPolicy$json = {
  '1': 'SignedPolicy',
  '2': [
    {'1': 'policy', '3': 1, '4': 1, '5': 12, '10': 'policy'},
    {
      '1': 'root_sigs',
      '3': 2,
      '4': 3,
      '5': 11,
      '6': '.im.redpanda.crypto.proto.Signature',
      '10': 'rootSigs'
    },
  ],
};

/// Descriptor for `SignedPolicy`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List signedPolicyDescriptor = $convert.base64Decode(
    'CgxTaWduZWRQb2xpY3kSFgoGcG9saWN5GAEgASgMUgZwb2xpY3kSQAoJcm9vdF9zaWdzGAIgAy'
    'gLMiMuaW0ucmVkcGFuZGEuY3J5cHRvLnByb3RvLlNpZ25hdHVyZVIIcm9vdFNpZ3M=');

@$core.Deprecated('Use clientHelloDescriptor instead')
const ClientHello$json = {
  '1': 'ClientHello',
  '2': [
    {'1': 'client_type', '3': 1, '4': 1, '5': 13, '10': 'clientType'},
    {'1': 'suites', '3': 2, '4': 3, '5': 13, '10': 'suites'},
    {'1': 'policy_epoch', '3': 3, '4': 1, '5': 4, '10': 'policyEpoch'},
    {'1': 'nonce', '3': 4, '4': 1, '5': 12, '10': 'nonce'},
    {'1': 'share_suite', '3': 5, '4': 1, '5': 13, '10': 'shareSuite'},
    {'1': 'kem_public', '3': 6, '4': 1, '5': 12, '10': 'kemPublic'},
    {'1': 'listen_port', '3': 7, '4': 1, '5': 13, '10': 'listenPort'},
  ],
};

/// Descriptor for `ClientHello`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List clientHelloDescriptor = $convert.base64Decode(
    'CgtDbGllbnRIZWxsbxIfCgtjbGllbnRfdHlwZRgBIAEoDVIKY2xpZW50VHlwZRIWCgZzdWl0ZX'
    'MYAiADKA1SBnN1aXRlcxIhCgxwb2xpY3lfZXBvY2gYAyABKARSC3BvbGljeUVwb2NoEhQKBW5v'
    'bmNlGAQgASgMUgVub25jZRIfCgtzaGFyZV9zdWl0ZRgFIAEoDVIKc2hhcmVTdWl0ZRIdCgprZW'
    '1fcHVibGljGAYgASgMUglrZW1QdWJsaWMSHwoLbGlzdGVuX3BvcnQYByABKA1SCmxpc3RlblBv'
    'cnQ=');

@$core.Deprecated('Use serverHelloDescriptor instead')
const ServerHello$json = {
  '1': 'ServerHello',
  '2': [
    {'1': 'selected_suite', '3': 1, '4': 1, '5': 13, '10': 'selectedSuite'},
    {'1': 'suites', '3': 2, '4': 3, '5': 13, '10': 'suites'},
    {'1': 'policy_epoch', '3': 3, '4': 1, '5': 4, '10': 'policyEpoch'},
    {'1': 'nonce', '3': 4, '4': 1, '5': 12, '10': 'nonce'},
    {'1': 'kem_ciphertext', '3': 5, '4': 1, '5': 12, '10': 'kemCiphertext'},
    {'1': 'retry', '3': 6, '4': 1, '5': 8, '10': 'retry'},
  ],
};

/// Descriptor for `ServerHello`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List serverHelloDescriptor = $convert.base64Decode(
    'CgtTZXJ2ZXJIZWxsbxIlCg5zZWxlY3RlZF9zdWl0ZRgBIAEoDVINc2VsZWN0ZWRTdWl0ZRIWCg'
    'ZzdWl0ZXMYAiADKA1SBnN1aXRlcxIhCgxwb2xpY3lfZXBvY2gYAyABKARSC3BvbGljeUVwb2No'
    'EhQKBW5vbmNlGAQgASgMUgVub25jZRIlCg5rZW1fY2lwaGVydGV4dBgFIAEoDFINa2VtQ2lwaG'
    'VydGV4dBIUCgVyZXRyeRgGIAEoCFIFcmV0cnk=');

@$core.Deprecated('Use policyOfferDescriptor instead')
const PolicyOffer$json = {
  '1': 'PolicyOffer',
  '2': [
    {'1': 'signed_policy', '3': 1, '4': 1, '5': 12, '10': 'signedPolicy'},
  ],
};

/// Descriptor for `PolicyOffer`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List policyOfferDescriptor = $convert.base64Decode(
    'CgtQb2xpY3lPZmZlchIjCg1zaWduZWRfcG9saWN5GAEgASgMUgxzaWduZWRQb2xpY3k=');

@$core.Deprecated('Use identityDescriptor instead')
const Identity$json = {
  '1': 'Identity',
  '2': [
    {
      '1': 'signed_key_bundle',
      '3': 1,
      '4': 1,
      '5': 12,
      '10': 'signedKeyBundle'
    },
    {'1': 'key_bundle_ref', '3': 2, '4': 1, '5': 12, '10': 'keyBundleRef'},
  ],
};

/// Descriptor for `Identity`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List identityDescriptor = $convert.base64Decode(
    'CghJZGVudGl0eRIqChFzaWduZWRfa2V5X2J1bmRsZRgBIAEoDFIPc2lnbmVkS2V5QnVuZGxlEi'
    'QKDmtleV9idW5kbGVfcmVmGAIgASgMUgxrZXlCdW5kbGVSZWY=');

@$core.Deprecated('Use needBundleDescriptor instead')
const NeedBundle$json = {
  '1': 'NeedBundle',
};

/// Descriptor for `NeedBundle`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List needBundleDescriptor =
    $convert.base64Decode('CgpOZWVkQnVuZGxl');

@$core.Deprecated('Use verifyDescriptor instead')
const Verify$json = {
  '1': 'Verify',
  '2': [
    {
      '1': 'transcript_sig',
      '3': 1,
      '4': 1,
      '5': 11,
      '6': '.im.redpanda.crypto.proto.SignatureBlock',
      '10': 'transcriptSig'
    },
  ],
};

/// Descriptor for `Verify`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List verifyDescriptor = $convert.base64Decode(
    'CgZWZXJpZnkSTwoOdHJhbnNjcmlwdF9zaWcYASABKAsyKC5pbS5yZWRwYW5kYS5jcnlwdG8ucH'
    'JvdG8uU2lnbmF0dXJlQmxvY2tSDXRyYW5zY3JpcHRTaWc=');

@$core.Deprecated('Use finishedDescriptor instead')
const Finished$json = {
  '1': 'Finished',
  '2': [
    {'1': 'mac', '3': 1, '4': 1, '5': 12, '10': 'mac'},
  ],
};

/// Descriptor for `Finished`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List finishedDescriptor =
    $convert.base64Decode('CghGaW5pc2hlZBIQCgNtYWMYASABKAxSA21hYw==');

@$core.Deprecated('Use alertDescriptor instead')
const Alert$json = {
  '1': 'Alert',
  '2': [
    {'1': 'code', '3': 1, '4': 1, '5': 13, '10': 'code'},
    {'1': 'signed_policy', '3': 2, '4': 1, '5': 12, '10': 'signedPolicy'},
  ],
};

/// Descriptor for `Alert`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List alertDescriptor = $convert.base64Decode(
    'CgVBbGVydBISCgRjb2RlGAEgASgNUgRjb2RlEiMKDXNpZ25lZF9wb2xpY3kYAiABKAxSDHNpZ2'
    '5lZFBvbGljeQ==');

@$core.Deprecated('Use keyBundleRequestDescriptor instead')
const KeyBundleRequest$json = {
  '1': 'KeyBundleRequest',
  '2': [
    {'1': 'fingerprint', '3': 1, '4': 1, '5': 12, '10': 'fingerprint'},
  ],
};

/// Descriptor for `KeyBundleRequest`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List keyBundleRequestDescriptor = $convert.base64Decode(
    'ChBLZXlCdW5kbGVSZXF1ZXN0EiAKC2ZpbmdlcnByaW50GAEgASgMUgtmaW5nZXJwcmludA==');

@$core.Deprecated('Use keyBundleAnswerDescriptor instead')
const KeyBundleAnswer$json = {
  '1': 'KeyBundleAnswer',
  '2': [
    {'1': 'fingerprint', '3': 1, '4': 1, '5': 12, '10': 'fingerprint'},
    {
      '1': 'signed_key_bundle',
      '3': 2,
      '4': 1,
      '5': 12,
      '10': 'signedKeyBundle'
    },
  ],
};

/// Descriptor for `KeyBundleAnswer`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List keyBundleAnswerDescriptor = $convert.base64Decode(
    'Cg9LZXlCdW5kbGVBbnN3ZXISIAoLZmluZ2VycHJpbnQYASABKAxSC2ZpbmdlcnByaW50EioKEX'
    'NpZ25lZF9rZXlfYnVuZGxlGAIgASgMUg9zaWduZWRLZXlCdW5kbGU=');

@$core.Deprecated('Use policyAnnounceDescriptor instead')
const PolicyAnnounce$json = {
  '1': 'PolicyAnnounce',
  '2': [
    {'1': 'epoch', '3': 1, '4': 1, '5': 4, '10': 'epoch'},
  ],
};

/// Descriptor for `PolicyAnnounce`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List policyAnnounceDescriptor = $convert
    .base64Decode('Cg5Qb2xpY3lBbm5vdW5jZRIUCgVlcG9jaBgBIAEoBFIFZXBvY2g=');

@$core.Deprecated('Use policyAnswerDescriptor instead')
const PolicyAnswer$json = {
  '1': 'PolicyAnswer',
  '2': [
    {'1': 'signed_policy', '3': 1, '4': 1, '5': 12, '10': 'signedPolicy'},
  ],
};

/// Descriptor for `PolicyAnswer`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List policyAnswerDescriptor = $convert.base64Decode(
    'CgxQb2xpY3lBbnN3ZXISIwoNc2lnbmVkX3BvbGljeRgBIAEoDFIMc2lnbmVkUG9saWN5');
