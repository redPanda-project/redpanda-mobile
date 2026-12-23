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
