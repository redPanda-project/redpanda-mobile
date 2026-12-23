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

const $core.bool _omitFieldNames =
    $core.bool.fromEnvironment('protobuf.omit_field_names');
const $core.bool _omitMessageNames =
    $core.bool.fromEnvironment('protobuf.omit_message_names');
