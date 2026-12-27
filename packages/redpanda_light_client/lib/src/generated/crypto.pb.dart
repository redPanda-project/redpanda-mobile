// This is a generated file - do not edit.
//
// Generated from crypto.proto.

// @dart = 3.3

// ignore_for_file: annotate_overrides, camel_case_types, comment_references
// ignore_for_file: constant_identifier_names
// ignore_for_file: curly_braces_in_flow_control_structures
// ignore_for_file: deprecated_member_use_from_same_package, library_prefixes
// ignore_for_file: non_constant_identifier_names, prefer_relative_imports

import 'dart:core' as $core;

import 'package:fixnum/fixnum.dart' as $fixnum;
import 'package:protobuf/protobuf.dart' as $pb;

import 'crypto.pbenum.dart';

export 'package:protobuf/protobuf.dart' show GeneratedMessageGenericExtensions;

export 'crypto.pbenum.dart';

class TypedKey extends $pb.GeneratedMessage {
  factory TypedKey({
    $core.int? algId,
    $core.List<$core.int>? key,
  }) {
    final result = TypedKey._();
    if (algId != null) result.algId = algId;
    if (key != null) result.key = key;
    return result;
  }

  TypedKey._();

  factory TypedKey.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      TypedKey()..mergeFromBuffer(data, registry);
  factory TypedKey.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      TypedKey()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'TypedKey',
      package: const $pb.PackageName(
          _omitMessageNames ? '' : 'im.redpanda.crypto.proto'),
      createEmptyInstance: TypedKey.$_createMessage)
    ..aI(1, _omitFieldNames ? '' : 'algId', fieldType: $pb.PbFieldType.OU3)
    ..a<$core.List<$core.int>>(
        2, _omitFieldNames ? '' : 'key', $pb.PbFieldType.OY)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  TypedKey clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  TypedKey copyWith(void Function(TypedKey) updates) =>
      super.copyWith((message) => updates(message as TypedKey)) as TypedKey;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use TypedKey() / TypedKey.new instead')
  static TypedKey create() => TypedKey._();
  static $pb.GeneratedMessage $_createMessage() => TypedKey._();
  @$core.override
  TypedKey createEmptyInstance() => TypedKey._();
  @$core.pragma('dart2js:noInline')
  static TypedKey getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<TypedKey>(TypedKey.$_createMessage);
  static TypedKey? _defaultInstance;

  @$pb.TagNumber(1)
  $core.int get algId => $_getIZ(0);
  @$pb.TagNumber(1)
  set algId($core.int value) => $_setUnsignedInt32(0, value);
  @$pb.TagNumber(1)
  $core.bool hasAlgId() => $_has(0);
  @$pb.TagNumber(1)
  void clearAlgId() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.List<$core.int> get key => $_getN(1);
  @$pb.TagNumber(2)
  set key($core.List<$core.int> value) => $_setBytes(1, value);
  @$pb.TagNumber(2)
  $core.bool hasKey() => $_has(1);
  @$pb.TagNumber(2)
  void clearKey() => $_clearField(2);
}

/// The operational keys of one identity. Signatures cover the exact serialized bytes of this
/// message, so a receiver verifies the bytes it got and never a re-serialization.
class KeyBundle extends $pb.GeneratedMessage {
  factory KeyBundle({
    $core.List<$core.int>? identityTlv,
    $core.List<$core.int>? powNonce,
    $fixnum.Int64? seq,
    $fixnum.Int64? notAfter,
    $core.Iterable<TypedKey>? sigKeys,
    $core.Iterable<TypedKey>? kemKeys,
    $core.Iterable<$core.int>? suites,
  }) {
    final result = KeyBundle._();
    if (identityTlv != null) result.identityTlv = identityTlv;
    if (powNonce != null) result.powNonce = powNonce;
    if (seq != null) result.seq = seq;
    if (notAfter != null) result.notAfter = notAfter;
    if (sigKeys != null) result.sigKeys.addAll(sigKeys);
    if (kemKeys != null) result.kemKeys.addAll(kemKeys);
    if (suites != null) result.suites.addAll(suites);
    return result;
  }

  KeyBundle._();

  factory KeyBundle.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      KeyBundle()..mergeFromBuffer(data, registry);
  factory KeyBundle.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      KeyBundle()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'KeyBundle',
      package: const $pb.PackageName(
          _omitMessageNames ? '' : 'im.redpanda.crypto.proto'),
      createEmptyInstance: KeyBundle.$_createMessage)
    ..a<$core.List<$core.int>>(
        1, _omitFieldNames ? '' : 'identityTlv', $pb.PbFieldType.OY)
    ..a<$core.List<$core.int>>(
        2, _omitFieldNames ? '' : 'powNonce', $pb.PbFieldType.OY)
    ..a<$fixnum.Int64>(3, _omitFieldNames ? '' : 'seq', $pb.PbFieldType.OU6,
        defaultOrMaker: $fixnum.Int64.ZERO)
    ..a<$fixnum.Int64>(
        4, _omitFieldNames ? '' : 'notAfter', $pb.PbFieldType.OU6,
        defaultOrMaker: $fixnum.Int64.ZERO)
    ..pPM<TypedKey>(5, _omitFieldNames ? '' : 'sigKeys',
        subBuilder: TypedKey.$_createMessage)
    ..pPM<TypedKey>(6, _omitFieldNames ? '' : 'kemKeys',
        subBuilder: TypedKey.$_createMessage)
    ..p<$core.int>(7, _omitFieldNames ? '' : 'suites', $pb.PbFieldType.KU3)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  KeyBundle clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  KeyBundle copyWith(void Function(KeyBundle) updates) =>
      super.copyWith((message) => updates(message as KeyBundle)) as KeyBundle;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use KeyBundle() / KeyBundle.new instead')
  static KeyBundle create() => KeyBundle._();
  static $pb.GeneratedMessage $_createMessage() => KeyBundle._();
  @$core.override
  KeyBundle createEmptyInstance() => KeyBundle._();
  @$core.pragma('dart2js:noInline')
  static KeyBundle getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<KeyBundle>(KeyBundle.$_createMessage);
  static KeyBundle? _defaultInstance;

  @$pb.TagNumber(1)
  $core.List<$core.int> get identityTlv => $_getN(0);
  @$pb.TagNumber(1)
  set identityTlv($core.List<$core.int> value) => $_setBytes(0, value);
  @$pb.TagNumber(1)
  $core.bool hasIdentityTlv() => $_has(0);
  @$pb.TagNumber(1)
  void clearIdentityTlv() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.List<$core.int> get powNonce => $_getN(1);
  @$pb.TagNumber(2)
  set powNonce($core.List<$core.int> value) => $_setBytes(1, value);
  @$pb.TagNumber(2)
  $core.bool hasPowNonce() => $_has(1);
  @$pb.TagNumber(2)
  void clearPowNonce() => $_clearField(2);

  /// Strictly increasing per identity; 1 .. 2^63-1.
  @$pb.TagNumber(3)
  $fixnum.Int64 get seq => $_getI64(2);
  @$pb.TagNumber(3)
  set seq($fixnum.Int64 value) => $_setInt64(2, value);
  @$pb.TagNumber(3)
  $core.bool hasSeq() => $_has(2);
  @$pb.TagNumber(3)
  void clearSeq() => $_clearField(3);

  /// Unix seconds, 1 .. 2^63-1; receivers reject an expired bundle.
  @$pb.TagNumber(4)
  $fixnum.Int64 get notAfter => $_getI64(3);
  @$pb.TagNumber(4)
  set notAfter($fixnum.Int64 value) => $_setInt64(3, value);
  @$pb.TagNumber(4)
  $core.bool hasNotAfter() => $_has(3);
  @$pb.TagNumber(4)
  void clearNotAfter() => $_clearField(4);

  /// Operational signature set, strictly ascending by alg_id.
  @$pb.TagNumber(5)
  $pb.PbList<TypedKey> get sigKeys => $_getList(4);

  /// Static KEM/DH keys, one per alg_id, strictly ascending by alg_id.
  @$pb.TagNumber(6)
  $pb.PbList<TypedKey> get kemKeys => $_getList(5);

  /// ONION suites this node accepts, preference order.
  @$pb.TagNumber(7)
  $pb.PbList<$core.int> get suites => $_getList(6);
}

class Signature extends $pb.GeneratedMessage {
  factory Signature({
    $core.int? algId,
    $core.List<$core.int>? sig,
  }) {
    final result = Signature._();
    if (algId != null) result.algId = algId;
    if (sig != null) result.sig = sig;
    return result;
  }

  Signature._();

  factory Signature.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      Signature()..mergeFromBuffer(data, registry);
  factory Signature.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      Signature()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'Signature',
      package: const $pb.PackageName(
          _omitMessageNames ? '' : 'im.redpanda.crypto.proto'),
      createEmptyInstance: Signature.$_createMessage)
    ..aI(1, _omitFieldNames ? '' : 'algId', fieldType: $pb.PbFieldType.OU3)
    ..a<$core.List<$core.int>>(
        2, _omitFieldNames ? '' : 'sig', $pb.PbFieldType.OY)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  Signature clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  Signature copyWith(void Function(Signature) updates) =>
      super.copyWith((message) => updates(message as Signature)) as Signature;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use Signature() / Signature.new instead')
  static Signature create() => Signature._();
  static $pb.GeneratedMessage $_createMessage() => Signature._();
  @$core.override
  Signature createEmptyInstance() => Signature._();
  @$core.pragma('dart2js:noInline')
  static Signature getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<Signature>(Signature.$_createMessage);
  static Signature? _defaultInstance;

  @$pb.TagNumber(1)
  $core.int get algId => $_getIZ(0);
  @$pb.TagNumber(1)
  set algId($core.int value) => $_setUnsignedInt32(0, value);
  @$pb.TagNumber(1)
  $core.bool hasAlgId() => $_has(0);
  @$pb.TagNumber(1)
  void clearAlgId() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.List<$core.int> get sig => $_getN(1);
  @$pb.TagNumber(2)
  set sig($core.List<$core.int> value) => $_setBytes(1, value);
  @$pb.TagNumber(2)
  $core.bool hasSig() => $_has(1);
  @$pb.TagNumber(2)
  void clearSig() => $_clearField(2);
}

/// A composite signature: strictly ascending by alg_id, one entry per signing key.
class SignatureBlock extends $pb.GeneratedMessage {
  factory SignatureBlock({
    $core.Iterable<Signature>? sigs,
  }) {
    final result = SignatureBlock._();
    if (sigs != null) result.sigs.addAll(sigs);
    return result;
  }

  SignatureBlock._();

  factory SignatureBlock.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SignatureBlock()..mergeFromBuffer(data, registry);
  factory SignatureBlock.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SignatureBlock()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'SignatureBlock',
      package: const $pb.PackageName(
          _omitMessageNames ? '' : 'im.redpanda.crypto.proto'),
      createEmptyInstance: SignatureBlock.$_createMessage)
    ..pPM<Signature>(1, _omitFieldNames ? '' : 'sigs',
        subBuilder: Signature.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SignatureBlock clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SignatureBlock copyWith(void Function(SignatureBlock) updates) =>
      super.copyWith((message) => updates(message as SignatureBlock))
          as SignatureBlock;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use SignatureBlock() / SignatureBlock.new instead')
  static SignatureBlock create() => SignatureBlock._();
  static $pb.GeneratedMessage $_createMessage() => SignatureBlock._();
  @$core.override
  SignatureBlock createEmptyInstance() => SignatureBlock._();
  @$core.pragma('dart2js:noInline')
  static SignatureBlock getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<SignatureBlock>(
          SignatureBlock.$_createMessage);
  static SignatureBlock? _defaultInstance;

  @$pb.TagNumber(1)
  $pb.PbList<Signature> get sigs => $_getList(0);
}

class SignedKeyBundle extends $pb.GeneratedMessage {
  factory SignedKeyBundle({
    $core.List<$core.int>? bundle,
    SignatureBlock? anchorSigs,
  }) {
    final result = SignedKeyBundle._();
    if (bundle != null) result.bundle = bundle;
    if (anchorSigs != null) result.anchorSigs = anchorSigs;
    return result;
  }

  SignedKeyBundle._();

  factory SignedKeyBundle.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SignedKeyBundle()..mergeFromBuffer(data, registry);
  factory SignedKeyBundle.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SignedKeyBundle()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'SignedKeyBundle',
      package: const $pb.PackageName(
          _omitMessageNames ? '' : 'im.redpanda.crypto.proto'),
      createEmptyInstance: SignedKeyBundle.$_createMessage)
    ..a<$core.List<$core.int>>(
        1, _omitFieldNames ? '' : 'bundle', $pb.PbFieldType.OY)
    ..aOM<SignatureBlock>(2, _omitFieldNames ? '' : 'anchorSigs',
        subBuilder: SignatureBlock.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SignedKeyBundle clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SignedKeyBundle copyWith(void Function(SignedKeyBundle) updates) =>
      super.copyWith((message) => updates(message as SignedKeyBundle))
          as SignedKeyBundle;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use SignedKeyBundle() / SignedKeyBundle.new instead')
  static SignedKeyBundle create() => SignedKeyBundle._();
  static $pb.GeneratedMessage $_createMessage() => SignedKeyBundle._();
  @$core.override
  SignedKeyBundle createEmptyInstance() => SignedKeyBundle._();
  @$core.pragma('dart2js:noInline')
  static SignedKeyBundle getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<SignedKeyBundle>(
          SignedKeyBundle.$_createMessage);
  static SignedKeyBundle? _defaultInstance;

  /// Serialized KeyBundle; the signed bytes, context "key bundle" under "rp-sig-v1".
  @$pb.TagNumber(1)
  $core.List<$core.int> get bundle => $_getN(0);
  @$pb.TagNumber(1)
  set bundle($core.List<$core.int> value) => $_setBytes(0, value);
  @$pb.TagNumber(1)
  $core.bool hasBundle() => $_has(0);
  @$pb.TagNumber(1)
  void clearBundle() => $_clearField(1);

  @$pb.TagNumber(2)
  SignatureBlock get anchorSigs => $_getN(1);
  @$pb.TagNumber(2)
  set anchorSigs(SignatureBlock value) => $_setField(2, value);
  @$pb.TagNumber(2)
  $core.bool hasAnchorSigs() => $_has(1);
  @$pb.TagNumber(2)
  void clearAnchorSigs() => $_clearField(2);
  @$pb.TagNumber(2)
  SignatureBlock ensureAnchorSigs() => $_ensure(1);
}

class SuiteRule extends $pb.GeneratedMessage {
  factory SuiteRule({
    $core.int? suiteId,
    SuiteState? state,
    $fixnum.Int64? sunsetHint,
  }) {
    final result = SuiteRule._();
    if (suiteId != null) result.suiteId = suiteId;
    if (state != null) result.state = state;
    if (sunsetHint != null) result.sunsetHint = sunsetHint;
    return result;
  }

  SuiteRule._();

  factory SuiteRule.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SuiteRule()..mergeFromBuffer(data, registry);
  factory SuiteRule.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SuiteRule()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'SuiteRule',
      package: const $pb.PackageName(
          _omitMessageNames ? '' : 'im.redpanda.crypto.proto'),
      createEmptyInstance: SuiteRule.$_createMessage)
    ..aI(1, _omitFieldNames ? '' : 'suiteId', fieldType: $pb.PbFieldType.OU3)
    ..aE<SuiteState>(2, _omitFieldNames ? '' : 'state',
        enumValues: SuiteState.values)
    ..a<$fixnum.Int64>(
        3, _omitFieldNames ? '' : 'sunsetHint', $pb.PbFieldType.OU6,
        defaultOrMaker: $fixnum.Int64.ZERO)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SuiteRule clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SuiteRule copyWith(void Function(SuiteRule) updates) =>
      super.copyWith((message) => updates(message as SuiteRule)) as SuiteRule;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use SuiteRule() / SuiteRule.new instead')
  static SuiteRule create() => SuiteRule._();
  static $pb.GeneratedMessage $_createMessage() => SuiteRule._();
  @$core.override
  SuiteRule createEmptyInstance() => SuiteRule._();
  @$core.pragma('dart2js:noInline')
  static SuiteRule getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<SuiteRule>(SuiteRule.$_createMessage);
  static SuiteRule? _defaultInstance;

  @$pb.TagNumber(1)
  $core.int get suiteId => $_getIZ(0);
  @$pb.TagNumber(1)
  set suiteId($core.int value) => $_setUnsignedInt32(0, value);
  @$pb.TagNumber(1)
  $core.bool hasSuiteId() => $_has(0);
  @$pb.TagNumber(1)
  void clearSuiteId() => $_clearField(1);

  @$pb.TagNumber(2)
  SuiteState get state => $_getN(1);
  @$pb.TagNumber(2)
  set state(SuiteState value) => $_setField(2, value);
  @$pb.TagNumber(2)
  $core.bool hasState() => $_has(1);
  @$pb.TagNumber(2)
  void clearState() => $_clearField(2);

  /// A hint for logs and UI only.
  @$pb.TagNumber(3)
  $fixnum.Int64 get sunsetHint => $_getI64(2);
  @$pb.TagNumber(3)
  set sunsetHint($fixnum.Int64 value) => $_setInt64(2, value);
  @$pb.TagNumber(3)
  $core.bool hasSunsetHint() => $_has(2);
  @$pb.TagNumber(3)
  void clearSunsetHint() => $_clearField(3);
}

/// One accepted operational signature set.
class SigSet extends $pb.GeneratedMessage {
  factory SigSet({
    $core.Iterable<$core.int>? algIds,
  }) {
    final result = SigSet._();
    if (algIds != null) result.algIds.addAll(algIds);
    return result;
  }

  SigSet._();

  factory SigSet.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SigSet()..mergeFromBuffer(data, registry);
  factory SigSet.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SigSet()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'SigSet',
      package: const $pb.PackageName(
          _omitMessageNames ? '' : 'im.redpanda.crypto.proto'),
      createEmptyInstance: SigSet.$_createMessage)
    ..p<$core.int>(1, _omitFieldNames ? '' : 'algIds', $pb.PbFieldType.KU3)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SigSet clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SigSet copyWith(void Function(SigSet) updates) =>
      super.copyWith((message) => updates(message as SigSet)) as SigSet;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use SigSet() / SigSet.new instead')
  static SigSet create() => SigSet._();
  static $pb.GeneratedMessage $_createMessage() => SigSet._();
  @$core.override
  SigSet createEmptyInstance() => SigSet._();
  @$core.pragma('dart2js:noInline')
  static SigSet getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<SigSet>(SigSet.$_createMessage);
  static SigSet? _defaultInstance;

  @$pb.TagNumber(1)
  $pb.PbList<$core.int> get algIds => $_getList(0);
}

class CryptoPolicy extends $pb.GeneratedMessage {
  factory CryptoPolicy({
    $core.int? rootProfile,
    $fixnum.Int64? epoch,
    $fixnum.Int64? issuedAt,
    $core.Iterable<SuiteRule>? rules,
    $core.Iterable<SigSet>? nodeSigSets,
  }) {
    final result = CryptoPolicy._();
    if (rootProfile != null) result.rootProfile = rootProfile;
    if (epoch != null) result.epoch = epoch;
    if (issuedAt != null) result.issuedAt = issuedAt;
    if (rules != null) result.rules.addAll(rules);
    if (nodeSigSets != null) result.nodeSigSets.addAll(nodeSigSets);
    return result;
  }

  CryptoPolicy._();

  factory CryptoPolicy.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      CryptoPolicy()..mergeFromBuffer(data, registry);
  factory CryptoPolicy.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      CryptoPolicy()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'CryptoPolicy',
      package: const $pb.PackageName(
          _omitMessageNames ? '' : 'im.redpanda.crypto.proto'),
      createEmptyInstance: CryptoPolicy.$_createMessage)
    ..aI(1, _omitFieldNames ? '' : 'rootProfile',
        fieldType: $pb.PbFieldType.OU3)
    ..a<$fixnum.Int64>(2, _omitFieldNames ? '' : 'epoch', $pb.PbFieldType.OU6,
        defaultOrMaker: $fixnum.Int64.ZERO)
    ..a<$fixnum.Int64>(
        3, _omitFieldNames ? '' : 'issuedAt', $pb.PbFieldType.OU6,
        defaultOrMaker: $fixnum.Int64.ZERO)
    ..pPM<SuiteRule>(4, _omitFieldNames ? '' : 'rules',
        subBuilder: SuiteRule.$_createMessage)
    ..pPM<SigSet>(5, _omitFieldNames ? '' : 'nodeSigSets',
        subBuilder: SigSet.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  CryptoPolicy clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  CryptoPolicy copyWith(void Function(CryptoPolicy) updates) =>
      super.copyWith((message) => updates(message as CryptoPolicy))
          as CryptoPolicy;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use CryptoPolicy() / CryptoPolicy.new instead')
  static CryptoPolicy create() => CryptoPolicy._();
  static $pb.GeneratedMessage $_createMessage() => CryptoPolicy._();
  @$core.override
  CryptoPolicy createEmptyInstance() => CryptoPolicy._();
  @$core.pragma('dart2js:noInline')
  static CryptoPolicy getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<CryptoPolicy>(
          CryptoPolicy.$_createMessage);
  static CryptoPolicy? _defaultInstance;

  /// Inside the signed bytes.
  @$pb.TagNumber(1)
  $core.int get rootProfile => $_getIZ(0);
  @$pb.TagNumber(1)
  set rootProfile($core.int value) => $_setUnsignedInt32(0, value);
  @$pb.TagNumber(1)
  $core.bool hasRootProfile() => $_has(0);
  @$pb.TagNumber(1)
  void clearRootProfile() => $_clearField(1);

  /// Strictly increasing; 1 .. 2^63-1.
  @$pb.TagNumber(2)
  $fixnum.Int64 get epoch => $_getI64(1);
  @$pb.TagNumber(2)
  set epoch($fixnum.Int64 value) => $_setInt64(1, value);
  @$pb.TagNumber(2)
  $core.bool hasEpoch() => $_has(1);
  @$pb.TagNumber(2)
  void clearEpoch() => $_clearField(2);

  /// Unix seconds, information only.
  @$pb.TagNumber(3)
  $fixnum.Int64 get issuedAt => $_getI64(2);
  @$pb.TagNumber(3)
  set issuedAt($fixnum.Int64 value) => $_setInt64(2, value);
  @$pb.TagNumber(3)
  $core.bool hasIssuedAt() => $_has(2);
  @$pb.TagNumber(3)
  void clearIssuedAt() => $_clearField(3);

  /// All layers; order = preference within a layer.
  @$pb.TagNumber(4)
  $pb.PbList<SuiteRule> get rules => $_getList(3);

  /// Preference order.
  @$pb.TagNumber(5)
  $pb.PbList<SigSet> get nodeSigSets => $_getList(4);
}

class SignedPolicy extends $pb.GeneratedMessage {
  factory SignedPolicy({
    $core.List<$core.int>? policy,
    $core.Iterable<Signature>? rootSigs,
  }) {
    final result = SignedPolicy._();
    if (policy != null) result.policy = policy;
    if (rootSigs != null) result.rootSigs.addAll(rootSigs);
    return result;
  }

  SignedPolicy._();

  factory SignedPolicy.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SignedPolicy()..mergeFromBuffer(data, registry);
  factory SignedPolicy.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SignedPolicy()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'SignedPolicy',
      package: const $pb.PackageName(
          _omitMessageNames ? '' : 'im.redpanda.crypto.proto'),
      createEmptyInstance: SignedPolicy.$_createMessage)
    ..a<$core.List<$core.int>>(
        1, _omitFieldNames ? '' : 'policy', $pb.PbFieldType.OY)
    ..pPM<Signature>(2, _omitFieldNames ? '' : 'rootSigs',
        subBuilder: Signature.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SignedPolicy clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SignedPolicy copyWith(void Function(SignedPolicy) updates) =>
      super.copyWith((message) => updates(message as SignedPolicy))
          as SignedPolicy;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use SignedPolicy() / SignedPolicy.new instead')
  static SignedPolicy create() => SignedPolicy._();
  static $pb.GeneratedMessage $_createMessage() => SignedPolicy._();
  @$core.override
  SignedPolicy createEmptyInstance() => SignedPolicy._();
  @$core.pragma('dart2js:noInline')
  static SignedPolicy getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<SignedPolicy>(
          SignedPolicy.$_createMessage);
  static SignedPolicy? _defaultInstance;

  /// Serialized CryptoPolicy. Signed are the ASCII bytes "rp-policy-v1" followed by the exact bytes
  /// of this field.
  @$pb.TagNumber(1)
  $core.List<$core.int> get policy => $_getN(0);
  @$pb.TagNumber(1)
  set policy($core.List<$core.int> value) => $_setBytes(0, value);
  @$pb.TagNumber(1)
  $core.bool hasPolicy() => $_has(0);
  @$pb.TagNumber(1)
  void clearPolicy() => $_clearField(1);

  @$pb.TagNumber(2)
  $pb.PbList<Signature> get rootSigs => $_getList(1);
}

class ClientHello extends $pb.GeneratedMessage {
  factory ClientHello({
    $core.int? clientType,
    $core.Iterable<$core.int>? suites,
    $fixnum.Int64? policyEpoch,
    $core.List<$core.int>? nonce,
    $core.int? shareSuite,
    $core.List<$core.int>? kemPublic,
    $core.int? listenPort,
  }) {
    final result = ClientHello._();
    if (clientType != null) result.clientType = clientType;
    if (suites != null) result.suites.addAll(suites);
    if (policyEpoch != null) result.policyEpoch = policyEpoch;
    if (nonce != null) result.nonce = nonce;
    if (shareSuite != null) result.shareSuite = shareSuite;
    if (kemPublic != null) result.kemPublic = kemPublic;
    if (listenPort != null) result.listenPort = listenPort;
    return result;
  }

  ClientHello._();

  factory ClientHello.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ClientHello()..mergeFromBuffer(data, registry);
  factory ClientHello.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ClientHello()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'ClientHello',
      package: const $pb.PackageName(
          _omitMessageNames ? '' : 'im.redpanda.crypto.proto'),
      createEmptyInstance: ClientHello.$_createMessage)
    ..aI(1, _omitFieldNames ? '' : 'clientType', fieldType: $pb.PbFieldType.OU3)
    ..p<$core.int>(2, _omitFieldNames ? '' : 'suites', $pb.PbFieldType.KU3)
    ..a<$fixnum.Int64>(
        3, _omitFieldNames ? '' : 'policyEpoch', $pb.PbFieldType.OU6,
        defaultOrMaker: $fixnum.Int64.ZERO)
    ..a<$core.List<$core.int>>(
        4, _omitFieldNames ? '' : 'nonce', $pb.PbFieldType.OY)
    ..aI(5, _omitFieldNames ? '' : 'shareSuite', fieldType: $pb.PbFieldType.OU3)
    ..a<$core.List<$core.int>>(
        6, _omitFieldNames ? '' : 'kemPublic', $pb.PbFieldType.OY)
    ..aI(7, _omitFieldNames ? '' : 'listenPort', fieldType: $pb.PbFieldType.OU3)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ClientHello clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ClientHello copyWith(void Function(ClientHello) updates) =>
      super.copyWith((message) => updates(message as ClientHello))
          as ClientHello;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use ClientHello() / ClientHello.new instead')
  static ClientHello create() => ClientHello._();
  static $pb.GeneratedMessage $_createMessage() => ClientHello._();
  @$core.override
  ClientHello createEmptyInstance() => ClientHello._();
  @$core.pragma('dart2js:noInline')
  static ClientHello getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<ClientHello>(
          ClientHello.$_createMessage);
  static ClientHello? _defaultInstance;

  @$pb.TagNumber(1)
  $core.int get clientType => $_getIZ(0);
  @$pb.TagNumber(1)
  set clientType($core.int value) => $_setUnsignedInt32(0, value);
  @$pb.TagNumber(1)
  $core.bool hasClientType() => $_has(0);
  @$pb.TagNumber(1)
  void clearClientType() => $_clearField(1);

  /// Offered LINK suites in preference order: 1 .. 16 entries, no duplicates.
  @$pb.TagNumber(2)
  $pb.PbList<$core.int> get suites => $_getList(1);

  @$pb.TagNumber(3)
  $fixnum.Int64 get policyEpoch => $_getI64(2);
  @$pb.TagNumber(3)
  set policyEpoch($fixnum.Int64 value) => $_setInt64(2, value);
  @$pb.TagNumber(3)
  $core.bool hasPolicyEpoch() => $_has(2);
  @$pb.TagNumber(3)
  void clearPolicyEpoch() => $_clearField(3);

  @$pb.TagNumber(4)
  $core.List<$core.int> get nonce => $_getN(3);
  @$pb.TagNumber(4)
  set nonce($core.List<$core.int> value) => $_setBytes(3, value);
  @$pb.TagNumber(4)
  $core.bool hasNonce() => $_has(3);
  @$pb.TagNumber(4)
  void clearNonce() => $_clearField(4);

  /// Equals suites[0], except in the second ClientHello after a retry: there it is the
  /// selected_suite of that retry, and kem_public is a newly generated key for it (the node does not
  /// check that it differs from the first one). Every other field is as in the first ClientHello; the
  /// offer is never reordered or shortened.
  @$pb.TagNumber(5)
  $core.int get shareSuite => $_getIZ(4);
  @$pb.TagNumber(5)
  set shareSuite($core.int value) => $_setUnsignedInt32(4, value);
  @$pb.TagNumber(5)
  $core.bool hasShareSuite() => $_has(4);
  @$pb.TagNumber(5)
  void clearShareSuite() => $_clearField(5);

  @$pb.TagNumber(6)
  $core.List<$core.int> get kemPublic => $_getN(5);
  @$pb.TagNumber(6)
  set kemPublic($core.List<$core.int> value) => $_setBytes(5, value);
  @$pb.TagNumber(6)
  $core.bool hasKemPublic() => $_has(5);
  @$pb.TagNumber(6)
  void clearKemPublic() => $_clearField(6);

  @$pb.TagNumber(7)
  $core.int get listenPort => $_getIZ(6);
  @$pb.TagNumber(7)
  set listenPort($core.int value) => $_setUnsignedInt32(6, value);
  @$pb.TagNumber(7)
  $core.bool hasListenPort() => $_has(6);
  @$pb.TagNumber(7)
  void clearListenPort() => $_clearField(7);
}

/// Retry (retry = true), at most one: the node selects by its own preference, and selected_suite is
/// offered, is not the share_suite of the ClientHello and is listed in suites. The dialer answers
/// with a second ClientHello; the final ServerHello has retry = false and repeats selected_suite,
/// suites and policy_epoch of the retry. Its nonce is drawn anew; the dialer does not compare it
/// with the nonce of the retry. The transcript of such a handshake starts with
/// H(first ClientHello frame, type and length included) as bare hash bytes, H being the hash of
/// selected_suite, followed by the retry ServerHello, the second ClientHello and the final
/// ServerHello as framed bytes.
class ServerHello extends $pb.GeneratedMessage {
  factory ServerHello({
    $core.int? selectedSuite,
    $core.Iterable<$core.int>? suites,
    $fixnum.Int64? policyEpoch,
    $core.List<$core.int>? nonce,
    $core.List<$core.int>? kemCiphertext,
    $core.bool? retry,
  }) {
    final result = ServerHello._();
    if (selectedSuite != null) result.selectedSuite = selectedSuite;
    if (suites != null) result.suites.addAll(suites);
    if (policyEpoch != null) result.policyEpoch = policyEpoch;
    if (nonce != null) result.nonce = nonce;
    if (kemCiphertext != null) result.kemCiphertext = kemCiphertext;
    if (retry != null) result.retry = retry;
    return result;
  }

  ServerHello._();

  factory ServerHello.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ServerHello()..mergeFromBuffer(data, registry);
  factory ServerHello.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ServerHello()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'ServerHello',
      package: const $pb.PackageName(
          _omitMessageNames ? '' : 'im.redpanda.crypto.proto'),
      createEmptyInstance: ServerHello.$_createMessage)
    ..aI(1, _omitFieldNames ? '' : 'selectedSuite',
        fieldType: $pb.PbFieldType.OU3)
    ..p<$core.int>(2, _omitFieldNames ? '' : 'suites', $pb.PbFieldType.KU3)
    ..a<$fixnum.Int64>(
        3, _omitFieldNames ? '' : 'policyEpoch', $pb.PbFieldType.OU6,
        defaultOrMaker: $fixnum.Int64.ZERO)
    ..a<$core.List<$core.int>>(
        4, _omitFieldNames ? '' : 'nonce', $pb.PbFieldType.OY)
    ..a<$core.List<$core.int>>(
        5, _omitFieldNames ? '' : 'kemCiphertext', $pb.PbFieldType.OY)
    ..aOB(6, _omitFieldNames ? '' : 'retry')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ServerHello clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ServerHello copyWith(void Function(ServerHello) updates) =>
      super.copyWith((message) => updates(message as ServerHello))
          as ServerHello;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use ServerHello() / ServerHello.new instead')
  static ServerHello create() => ServerHello._();
  static $pb.GeneratedMessage $_createMessage() => ServerHello._();
  @$core.override
  ServerHello createEmptyInstance() => ServerHello._();
  @$core.pragma('dart2js:noInline')
  static ServerHello getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<ServerHello>(
          ServerHello.$_createMessage);
  static ServerHello? _defaultInstance;

  @$pb.TagNumber(1)
  $core.int get selectedSuite => $_getIZ(0);
  @$pb.TagNumber(1)
  set selectedSuite($core.int value) => $_setUnsignedInt32(0, value);
  @$pb.TagNumber(1)
  $core.bool hasSelectedSuite() => $_has(0);
  @$pb.TagNumber(1)
  void clearSelectedSuite() => $_clearField(1);

  /// Everything the node would accept, preference order: 1 .. 16 entries, no duplicates.
  @$pb.TagNumber(2)
  $pb.PbList<$core.int> get suites => $_getList(1);

  @$pb.TagNumber(3)
  $fixnum.Int64 get policyEpoch => $_getI64(2);
  @$pb.TagNumber(3)
  set policyEpoch($fixnum.Int64 value) => $_setInt64(2, value);
  @$pb.TagNumber(3)
  $core.bool hasPolicyEpoch() => $_has(2);
  @$pb.TagNumber(3)
  void clearPolicyEpoch() => $_clearField(3);

  @$pb.TagNumber(4)
  $core.List<$core.int> get nonce => $_getN(3);
  @$pb.TagNumber(4)
  set nonce($core.List<$core.int> value) => $_setBytes(3, value);
  @$pb.TagNumber(4)
  $core.bool hasNonce() => $_has(3);
  @$pb.TagNumber(4)
  void clearNonce() => $_clearField(4);

  @$pb.TagNumber(5)
  $core.List<$core.int> get kemCiphertext => $_getN(4);
  @$pb.TagNumber(5)
  set kemCiphertext($core.List<$core.int> value) => $_setBytes(4, value);
  @$pb.TagNumber(5)
  $core.bool hasKemCiphertext() => $_has(4);
  @$pb.TagNumber(5)
  void clearKemCiphertext() => $_clearField(5);

  @$pb.TagNumber(6)
  $core.bool get retry => $_getBF(5);
  @$pb.TagNumber(6)
  set retry($core.bool value) => $_setBool(5, value);
  @$pb.TagNumber(6)
  $core.bool hasRetry() => $_has(5);
  @$pb.TagNumber(6)
  void clearRetry() => $_clearField(6);
}

/// Brings the policy of one side to the other. "Higher epoch" always compares the policy_epoch of the
/// two hellos, not what a side holds by now. signed_policy is the policy the sender held when the
/// handshake began.
///
/// Sending, at most once: the side whose hello named the higher epoch sends it. The node sends it
/// right after the final ServerHello. The dialer sends it as its next frame once it has read the
/// final ServerHello. Nobody sends it after a retry ServerHello. The only other case is the dialer's
/// answer to an Alert (see Alert).
///
/// Receiving, at most once: from the final ServerHello until the receiver has accepted the sender's
/// Finished, and only if the sender's hello named the higher epoch. After its Alert the node takes
/// it if the epoch of the ClientHello is higher than that of the node's policy. A PolicyOffer at any
/// other time closes the connection.
///
/// The receiver applies it like any policy, before it judges the suite and the peer's signature set.
/// It judges both before it completes the handshake and closes if the policy then in force does not
/// accept them. After an Alert every PolicyOffer ends the connection (see Alert). Otherwise the offer
/// itself closes the connection only in these cases:
///   - the message is not valid protobuf, or signed_policy is malformed;
///   - a signature is wrong, or the signatures do not have the shape of the root profile;
///   - the policy is refused for its age (its epoch is below that of the receiver's policy, or below
///     the lowest epoch the receiver accepts) and its epoch is also below the policy_epoch of the
///     sender's hello.
/// Signatures are judged only for a policy the receiver would otherwise apply, so not for one refused
/// for its age, one for another root profile or the one in force. Of another policy with the epoch of
/// the one in force, which is never applied, a receiver may judge the Ed25519 signature alone. Every
/// other outcome goes on under the receiver's own policy, for example: the receiver has this policy
/// already, it is for another root profile, it exceeds a size limit of policies, or it cannot be
/// stored.
/// The lowest accepted epoch is checked before the root profile: a policy below it counts as refused
/// for its age, here and after an Alert, whatever its root profile is.
class PolicyOffer extends $pb.GeneratedMessage {
  factory PolicyOffer({
    $core.List<$core.int>? signedPolicy,
  }) {
    final result = PolicyOffer._();
    if (signedPolicy != null) result.signedPolicy = signedPolicy;
    return result;
  }

  PolicyOffer._();

  factory PolicyOffer.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      PolicyOffer()..mergeFromBuffer(data, registry);
  factory PolicyOffer.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      PolicyOffer()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'PolicyOffer',
      package: const $pb.PackageName(
          _omitMessageNames ? '' : 'im.redpanda.crypto.proto'),
      createEmptyInstance: PolicyOffer.$_createMessage)
    ..a<$core.List<$core.int>>(
        1, _omitFieldNames ? '' : 'signedPolicy', $pb.PbFieldType.OY)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  PolicyOffer clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  PolicyOffer copyWith(void Function(PolicyOffer) updates) =>
      super.copyWith((message) => updates(message as PolicyOffer))
          as PolicyOffer;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use PolicyOffer() / PolicyOffer.new instead')
  static PolicyOffer create() => PolicyOffer._();
  static $pb.GeneratedMessage $_createMessage() => PolicyOffer._();
  @$core.override
  PolicyOffer createEmptyInstance() => PolicyOffer._();
  @$core.pragma('dart2js:noInline')
  static PolicyOffer getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<PolicyOffer>(
          PolicyOffer.$_createMessage);
  static PolicyOffer? _defaultInstance;

  @$pb.TagNumber(1)
  $core.List<$core.int> get signedPolicy => $_getN(0);
  @$pb.TagNumber(1)
  set signedPolicy($core.List<$core.int> value) => $_setBytes(0, value);
  @$pb.TagNumber(1)
  $core.bool hasSignedPolicy() => $_has(0);
  @$pb.TagNumber(1)
  void clearSignedPolicy() => $_clearField(1);
}

/// Exactly one of the two fields is set.
class Identity extends $pb.GeneratedMessage {
  factory Identity({
    $core.List<$core.int>? signedKeyBundle,
    $core.List<$core.int>? keyBundleRef,
  }) {
    final result = Identity._();
    if (signedKeyBundle != null) result.signedKeyBundle = signedKeyBundle;
    if (keyBundleRef != null) result.keyBundleRef = keyBundleRef;
    return result;
  }

  Identity._();

  factory Identity.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      Identity()..mergeFromBuffer(data, registry);
  factory Identity.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      Identity()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'Identity',
      package: const $pb.PackageName(
          _omitMessageNames ? '' : 'im.redpanda.crypto.proto'),
      createEmptyInstance: Identity.$_createMessage)
    ..a<$core.List<$core.int>>(
        1, _omitFieldNames ? '' : 'signedKeyBundle', $pb.PbFieldType.OY)
    ..a<$core.List<$core.int>>(
        2, _omitFieldNames ? '' : 'keyBundleRef', $pb.PbFieldType.OY)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  Identity clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  Identity copyWith(void Function(Identity) updates) =>
      super.copyWith((message) => updates(message as Identity)) as Identity;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use Identity() / Identity.new instead')
  static Identity create() => Identity._();
  static $pb.GeneratedMessage $_createMessage() => Identity._();
  @$core.override
  Identity createEmptyInstance() => Identity._();
  @$core.pragma('dart2js:noInline')
  static Identity getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<Identity>(Identity.$_createMessage);
  static Identity? _defaultInstance;

  @$pb.TagNumber(1)
  $core.List<$core.int> get signedKeyBundle => $_getN(0);
  @$pb.TagNumber(1)
  set signedKeyBundle($core.List<$core.int> value) => $_setBytes(0, value);
  @$pb.TagNumber(1)
  $core.bool hasSignedKeyBundle() => $_has(0);
  @$pb.TagNumber(1)
  void clearSignedKeyBundle() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.List<$core.int> get keyBundleRef => $_getN(1);
  @$pb.TagNumber(2)
  set keyBundleRef($core.List<$core.int> value) => $_setBytes(1, value);
  @$pb.TagNumber(2)
  $core.bool hasKeyBundleRef() => $_has(1);
  @$pb.TagNumber(2)
  void clearKeyBundleRef() => $_clearField(2);
}

/// Answer to a ref the receiver cannot resolve, at most once. Its body is empty.
class NeedBundle extends $pb.GeneratedMessage {
  factory NeedBundle() => NeedBundle._();

  NeedBundle._();

  factory NeedBundle.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      NeedBundle()..mergeFromBuffer(data, registry);
  factory NeedBundle.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      NeedBundle()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'NeedBundle',
      package: const $pb.PackageName(
          _omitMessageNames ? '' : 'im.redpanda.crypto.proto'),
      createEmptyInstance: NeedBundle.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  NeedBundle clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  NeedBundle copyWith(void Function(NeedBundle) updates) =>
      super.copyWith((message) => updates(message as NeedBundle)) as NeedBundle;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use NeedBundle() / NeedBundle.new instead')
  static NeedBundle create() => NeedBundle._();
  static $pb.GeneratedMessage $_createMessage() => NeedBundle._();
  @$core.override
  NeedBundle createEmptyInstance() => NeedBundle._();
  @$core.pragma('dart2js:noInline')
  static NeedBundle getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<NeedBundle>(NeedBundle.$_createMessage);
  static NeedBundle? _defaultInstance;
}

class Verify extends $pb.GeneratedMessage {
  factory Verify({
    SignatureBlock? transcriptSig,
  }) {
    final result = Verify._();
    if (transcriptSig != null) result.transcriptSig = transcriptSig;
    return result;
  }

  Verify._();

  factory Verify.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      Verify()..mergeFromBuffer(data, registry);
  factory Verify.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      Verify()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'Verify',
      package: const $pb.PackageName(
          _omitMessageNames ? '' : 'im.redpanda.crypto.proto'),
      createEmptyInstance: Verify.$_createMessage)
    ..aOM<SignatureBlock>(1, _omitFieldNames ? '' : 'transcriptSig',
        subBuilder: SignatureBlock.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  Verify clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  Verify copyWith(void Function(Verify) updates) =>
      super.copyWith((message) => updates(message as Verify)) as Verify;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use Verify() / Verify.new instead')
  static Verify create() => Verify._();
  static $pb.GeneratedMessage $_createMessage() => Verify._();
  @$core.override
  Verify createEmptyInstance() => Verify._();
  @$core.pragma('dart2js:noInline')
  static Verify getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<Verify>(Verify.$_createMessage);
  static Verify? _defaultInstance;

  @$pb.TagNumber(1)
  SignatureBlock get transcriptSig => $_getN(0);
  @$pb.TagNumber(1)
  set transcriptSig(SignatureBlock value) => $_setField(1, value);
  @$pb.TagNumber(1)
  $core.bool hasTranscriptSig() => $_has(0);
  @$pb.TagNumber(1)
  void clearTranscriptSig() => $_clearField(1);
  @$pb.TagNumber(1)
  SignatureBlock ensureTranscriptSig() => $_ensure(0);
}

class Finished extends $pb.GeneratedMessage {
  factory Finished({
    $core.List<$core.int>? mac,
  }) {
    final result = Finished._();
    if (mac != null) result.mac = mac;
    return result;
  }

  Finished._();

  factory Finished.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      Finished()..mergeFromBuffer(data, registry);
  factory Finished.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      Finished()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'Finished',
      package: const $pb.PackageName(
          _omitMessageNames ? '' : 'im.redpanda.crypto.proto'),
      createEmptyInstance: Finished.$_createMessage)
    ..a<$core.List<$core.int>>(
        1, _omitFieldNames ? '' : 'mac', $pb.PbFieldType.OY)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  Finished clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  Finished copyWith(void Function(Finished) updates) =>
      super.copyWith((message) => updates(message as Finished)) as Finished;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use Finished() / Finished.new instead')
  static Finished create() => Finished._();
  static $pb.GeneratedMessage $_createMessage() => Finished._();
  @$core.override
  Finished createEmptyInstance() => Finished._();
  @$core.pragma('dart2js:noInline')
  static Finished getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<Finished>(Finished.$_createMessage);
  static Finished? _defaultInstance;

  @$pb.TagNumber(1)
  $core.List<$core.int> get mac => $_getN(0);
  @$pb.TagNumber(1)
  set mac($core.List<$core.int> value) => $_setBytes(0, value);
  @$pb.TagNumber(1)
  $core.bool hasMac() => $_has(0);
  @$pb.TagNumber(1)
  void clearMac() => $_clearField(1);
}

/// Plaintext. Only the node sends it, only in answer to the first ClientHello. The dialer accepts it
/// only before any ServerHello, so never after a retry. Code 1 means that there is no common suite;
/// signed_policy is then the policy the node held when the handshake began, a serialized
/// SignedPolicy. On any other code the dialer closes and ignores signed_policy.
///
/// On code 1 the dialer verifies signed_policy like any policy and applies it if it is newer. Then it
/// closes and dials again the normal way. The one exception is a node that is behind, which is the
/// case only if both hold: the dialer refused the policy for its age (its epoch is below that of the
/// dialer's policy, or below the lowest epoch the dialer accepts), and its epoch is below the
/// policy_epoch of the dialer's own ClientHello. Then the dialer sends its PolicyOffer and waits for
/// the node to close.
///
/// An Alert is not authenticated: without a valid newer policy it changes nothing the dialer stores
/// and sets no lasting penalty.
///
/// After its Alert the node closes once it has read and applied a PolicyOffer it may take (see
/// PolicyOffer). Otherwise the dialer or the handshake deadline ends the connection.
class Alert extends $pb.GeneratedMessage {
  factory Alert({
    $core.int? code,
    $core.List<$core.int>? signedPolicy,
  }) {
    final result = Alert._();
    if (code != null) result.code = code;
    if (signedPolicy != null) result.signedPolicy = signedPolicy;
    return result;
  }

  Alert._();

  factory Alert.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      Alert()..mergeFromBuffer(data, registry);
  factory Alert.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      Alert()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'Alert',
      package: const $pb.PackageName(
          _omitMessageNames ? '' : 'im.redpanda.crypto.proto'),
      createEmptyInstance: Alert.$_createMessage)
    ..aI(1, _omitFieldNames ? '' : 'code', fieldType: $pb.PbFieldType.OU3)
    ..a<$core.List<$core.int>>(
        2, _omitFieldNames ? '' : 'signedPolicy', $pb.PbFieldType.OY)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  Alert clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  Alert copyWith(void Function(Alert) updates) =>
      super.copyWith((message) => updates(message as Alert)) as Alert;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use Alert() / Alert.new instead')
  static Alert create() => Alert._();
  static $pb.GeneratedMessage $_createMessage() => Alert._();
  @$core.override
  Alert createEmptyInstance() => Alert._();
  @$core.pragma('dart2js:noInline')
  static Alert getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<Alert>(Alert.$_createMessage);
  static Alert? _defaultInstance;

  @$pb.TagNumber(1)
  $core.int get code => $_getIZ(0);
  @$pb.TagNumber(1)
  set code($core.int value) => $_setUnsignedInt32(0, value);
  @$pb.TagNumber(1)
  $core.bool hasCode() => $_has(0);
  @$pb.TagNumber(1)
  void clearCode() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.List<$core.int> get signedPolicy => $_getN(1);
  @$pb.TagNumber(2)
  set signedPolicy($core.List<$core.int> value) => $_setBytes(1, value);
  @$pb.TagNumber(2)
  $core.bool hasSignedPolicy() => $_has(1);
  @$pb.TagNumber(2)
  void clearSignedPolicy() => $_clearField(2);
}

/// Asks for the key bundle of one identity. A node sends it to a node, a light client to a node.
/// A request is open until its answer arrives, for 10 s at most. A requester has at most 4 requests
/// open on a connection, and one per fingerprint. The receiver answers every well-formed request
/// with one KeyBundleAnswer; a malformed one is skipped and gets none.
class KeyBundleRequest extends $pb.GeneratedMessage {
  factory KeyBundleRequest({
    $core.List<$core.int>? fingerprint,
  }) {
    final result = KeyBundleRequest._();
    if (fingerprint != null) result.fingerprint = fingerprint;
    return result;
  }

  KeyBundleRequest._();

  factory KeyBundleRequest.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      KeyBundleRequest()..mergeFromBuffer(data, registry);
  factory KeyBundleRequest.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      KeyBundleRequest()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'KeyBundleRequest',
      package: const $pb.PackageName(
          _omitMessageNames ? '' : 'im.redpanda.crypto.proto'),
      createEmptyInstance: KeyBundleRequest.$_createMessage)
    ..a<$core.List<$core.int>>(
        1, _omitFieldNames ? '' : 'fingerprint', $pb.PbFieldType.OY)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  KeyBundleRequest clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  KeyBundleRequest copyWith(void Function(KeyBundleRequest) updates) =>
      super.copyWith((message) => updates(message as KeyBundleRequest))
          as KeyBundleRequest;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use KeyBundleRequest() / KeyBundleRequest.new instead')
  static KeyBundleRequest create() => KeyBundleRequest._();
  static $pb.GeneratedMessage $_createMessage() => KeyBundleRequest._();
  @$core.override
  KeyBundleRequest createEmptyInstance() => KeyBundleRequest._();
  @$core.pragma('dart2js:noInline')
  static KeyBundleRequest getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<KeyBundleRequest>(
          KeyBundleRequest.$_createMessage);
  static KeyBundleRequest? _defaultInstance;

  @$pb.TagNumber(1)
  $core.List<$core.int> get fingerprint => $_getN(0);
  @$pb.TagNumber(1)
  set fingerprint($core.List<$core.int> value) => $_setBytes(0, value);
  @$pb.TagNumber(1)
  $core.bool hasFingerprint() => $_has(0);
  @$pb.TagNumber(1)
  void clearFingerprint() => $_clearField(1);
}

/// A node sends it in answer to a KeyBundleRequest. It is valid only to an open request on the same
/// connection and only with exactly the fingerprint of that request; any other answer, one after the
/// 10 s included, is skipped. The receiver verifies the bundle like any other (SPEC §3.2): the
/// sender only carries it. A node hands out at most bundleFetchesPerConnectionAndDay (crypto
/// registry) bundles on a connection within a day and answers empty above that. A day is a period of
/// 24 h counted from the establishment of the connection; the count starts again with each period.
/// An empty answer does not count.
class KeyBundleAnswer extends $pb.GeneratedMessage {
  factory KeyBundleAnswer({
    $core.List<$core.int>? fingerprint,
    $core.List<$core.int>? signedKeyBundle,
  }) {
    final result = KeyBundleAnswer._();
    if (fingerprint != null) result.fingerprint = fingerprint;
    if (signedKeyBundle != null) result.signedKeyBundle = signedKeyBundle;
    return result;
  }

  KeyBundleAnswer._();

  factory KeyBundleAnswer.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      KeyBundleAnswer()..mergeFromBuffer(data, registry);
  factory KeyBundleAnswer.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      KeyBundleAnswer()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'KeyBundleAnswer',
      package: const $pb.PackageName(
          _omitMessageNames ? '' : 'im.redpanda.crypto.proto'),
      createEmptyInstance: KeyBundleAnswer.$_createMessage)
    ..a<$core.List<$core.int>>(
        1, _omitFieldNames ? '' : 'fingerprint', $pb.PbFieldType.OY)
    ..a<$core.List<$core.int>>(
        2, _omitFieldNames ? '' : 'signedKeyBundle', $pb.PbFieldType.OY)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  KeyBundleAnswer clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  KeyBundleAnswer copyWith(void Function(KeyBundleAnswer) updates) =>
      super.copyWith((message) => updates(message as KeyBundleAnswer))
          as KeyBundleAnswer;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use KeyBundleAnswer() / KeyBundleAnswer.new instead')
  static KeyBundleAnswer create() => KeyBundleAnswer._();
  static $pb.GeneratedMessage $_createMessage() => KeyBundleAnswer._();
  @$core.override
  KeyBundleAnswer createEmptyInstance() => KeyBundleAnswer._();
  @$core.pragma('dart2js:noInline')
  static KeyBundleAnswer getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<KeyBundleAnswer>(
          KeyBundleAnswer.$_createMessage);
  static KeyBundleAnswer? _defaultInstance;

  @$pb.TagNumber(1)
  $core.List<$core.int> get fingerprint => $_getN(0);
  @$pb.TagNumber(1)
  set fingerprint($core.List<$core.int> value) => $_setBytes(0, value);
  @$pb.TagNumber(1)
  $core.bool hasFingerprint() => $_has(0);
  @$pb.TagNumber(1)
  void clearFingerprint() => $_clearField(1);

  /// A serialized SignedKeyBundle of this fingerprint. Empty: the sender does not have it or does
  /// not hand it out now; the requester may ask elsewhere.
  @$pb.TagNumber(2)
  $core.List<$core.int> get signedKeyBundle => $_getN(1);
  @$pb.TagNumber(2)
  set signedKeyBundle($core.List<$core.int> value) => $_setBytes(1, value);
  @$pb.TagNumber(2)
  $core.bool hasSignedKeyBundle() => $_has(1);
  @$pb.TagNumber(2)
  void clearSignedKeyBundle() => $_clearField(2);
}

/// Either side sends it, light clients included, whenever its policy in effect changes, once per
/// epoch, on every finished connection, also if the other side has already named that epoch: this is
/// how the side that delivered the policy learns that it is applied. It also sends it after the
/// handshake if its policy changed during the handshake or its epoch is above the one in the other
/// side's hello. It is a claim and changes nothing by itself. A receiver with a lower epoch sends
/// POLICY_REQUEST, as does one that got no PolicyOffer from a side whose hello named a higher epoch
/// (SPEC §4.3).
///
/// At most one request is open on a connection. It is made for the highest epoch the other side has
/// named when it is sent (hello or PolicyAnnounce) and is open until its answer arrives, for 15 s at
/// most. A try is unsuccessful if no answer arrives in that time, if the delivered policy is for
/// another root profile, exceeds a size limit or cannot be stored, or if it leaves the requester's
/// epoch unchanged while nothing higher has been announced. After an unsuccessful try the requester
/// waits 65 s before it asks again on this connection, and then asks while the other side's epoch is
/// above its own. After any other answer it compares the epochs again at once: a higher one may have
/// been announced meanwhile.
class PolicyAnnounce extends $pb.GeneratedMessage {
  factory PolicyAnnounce({
    $fixnum.Int64? epoch,
  }) {
    final result = PolicyAnnounce._();
    if (epoch != null) result.epoch = epoch;
    return result;
  }

  PolicyAnnounce._();

  factory PolicyAnnounce.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      PolicyAnnounce()..mergeFromBuffer(data, registry);
  factory PolicyAnnounce.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      PolicyAnnounce()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'PolicyAnnounce',
      package: const $pb.PackageName(
          _omitMessageNames ? '' : 'im.redpanda.crypto.proto'),
      createEmptyInstance: PolicyAnnounce.$_createMessage)
    ..a<$fixnum.Int64>(1, _omitFieldNames ? '' : 'epoch', $pb.PbFieldType.OU6,
        defaultOrMaker: $fixnum.Int64.ZERO)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  PolicyAnnounce clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  PolicyAnnounce copyWith(void Function(PolicyAnnounce) updates) =>
      super.copyWith((message) => updates(message as PolicyAnnounce))
          as PolicyAnnounce;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use PolicyAnnounce() / PolicyAnnounce.new instead')
  static PolicyAnnounce create() => PolicyAnnounce._();
  static $pb.GeneratedMessage $_createMessage() => PolicyAnnounce._();
  @$core.override
  PolicyAnnounce createEmptyInstance() => PolicyAnnounce._();
  @$core.pragma('dart2js:noInline')
  static PolicyAnnounce getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<PolicyAnnounce>(
          PolicyAnnounce.$_createMessage);
  static PolicyAnnounce? _defaultInstance;

  @$pb.TagNumber(1)
  $fixnum.Int64 get epoch => $_getI64(0);
  @$pb.TagNumber(1)
  set epoch($fixnum.Int64 value) => $_setInt64(0, value);
  @$pb.TagNumber(1)
  $core.bool hasEpoch() => $_has(0);
  @$pb.TagNumber(1)
  void clearEpoch() => $_clearField(1);
}

/// Either side sends it in answer to POLICY_REQUEST, only if its epoch is above the policy_epoch of
/// the requester's hello, and does not answer otherwise. It delivers a higher epoch than its last
/// PolicyAnswer on the connection at once; the same epoch again no sooner than 60 s after the last
/// delivery of it and at most 5 times in all on a connection (a PolicyOffer of the handshake does not
/// count). A request it does not answer for these reasons is ignored.
///
/// It is valid only to an open request on the same connection; a late or unrequested answer is
/// skipped. The receiver applies it like any policy (SPEC §6.2). Exception to the rule above on
/// skipping: the receiver closes the connection and penalizes the sender, in memory only (SPEC §4.3,
/// §6.3), if
///   - the delivered policy's epoch is below the one the request was made for, also if the receiver
///     has that policy already: an honest sender's epoch never falls within a connection; or
///   - signed_policy is malformed, or its signatures are wrong or do not have the shape of the root
///     profile, as judged for a PolicyOffer.
/// Neither applies, whatever epoch the policy states, if it is for another root profile, exceeds a
/// size limit, cannot be stored or is superseded by a policy the receiver took meanwhile.
class PolicyAnswer extends $pb.GeneratedMessage {
  factory PolicyAnswer({
    $core.List<$core.int>? signedPolicy,
  }) {
    final result = PolicyAnswer._();
    if (signedPolicy != null) result.signedPolicy = signedPolicy;
    return result;
  }

  PolicyAnswer._();

  factory PolicyAnswer.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      PolicyAnswer()..mergeFromBuffer(data, registry);
  factory PolicyAnswer.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      PolicyAnswer()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'PolicyAnswer',
      package: const $pb.PackageName(
          _omitMessageNames ? '' : 'im.redpanda.crypto.proto'),
      createEmptyInstance: PolicyAnswer.$_createMessage)
    ..a<$core.List<$core.int>>(
        1, _omitFieldNames ? '' : 'signedPolicy', $pb.PbFieldType.OY)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  PolicyAnswer clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  PolicyAnswer copyWith(void Function(PolicyAnswer) updates) =>
      super.copyWith((message) => updates(message as PolicyAnswer))
          as PolicyAnswer;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use PolicyAnswer() / PolicyAnswer.new instead')
  static PolicyAnswer create() => PolicyAnswer._();
  static $pb.GeneratedMessage $_createMessage() => PolicyAnswer._();
  @$core.override
  PolicyAnswer createEmptyInstance() => PolicyAnswer._();
  @$core.pragma('dart2js:noInline')
  static PolicyAnswer getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<PolicyAnswer>(
          PolicyAnswer.$_createMessage);
  static PolicyAnswer? _defaultInstance;

  @$pb.TagNumber(1)
  $core.List<$core.int> get signedPolicy => $_getN(0);
  @$pb.TagNumber(1)
  set signedPolicy($core.List<$core.int> value) => $_setBytes(0, value);
  @$pb.TagNumber(1)
  $core.bool hasSignedPolicy() => $_has(0);
  @$pb.TagNumber(1)
  void clearSignedPolicy() => $_clearField(1);
}

const $core.bool _omitFieldNames =
    $core.bool.fromEnvironment('protobuf.omit_field_names');
const $core.bool _omitMessageNames =
    $core.bool.fromEnvironment('protobuf.omit_message_names');
