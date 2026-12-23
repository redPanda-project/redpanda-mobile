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

import 'package:protobuf/protobuf.dart' as $pb;

/// A state this build does not know counts as FORBIDDEN. Generated readers report it differently per
/// language: as unrecognized, or as an unknown field 2 of the SuiteRule next to the default or an
/// earlier value. Any unknown field 2 means FORBIDDEN; the receiver has to tell this apart itself.
/// A missing state is EXPERIMENTAL.
class SuiteState extends $pb.ProtobufEnum {
  static const SuiteState EXPERIMENTAL =
      SuiteState._(0, _omitEnumNames ? '' : 'EXPERIMENTAL');
  static const SuiteState ACTIVE =
      SuiteState._(1, _omitEnumNames ? '' : 'ACTIVE');
  static const SuiteState PREFERRED =
      SuiteState._(2, _omitEnumNames ? '' : 'PREFERRED');
  static const SuiteState SUNSET =
      SuiteState._(3, _omitEnumNames ? '' : 'SUNSET');
  static const SuiteState FORBIDDEN =
      SuiteState._(4, _omitEnumNames ? '' : 'FORBIDDEN');

  static const $core.List<SuiteState> values = <SuiteState>[
    EXPERIMENTAL,
    ACTIVE,
    PREFERRED,
    SUNSET,
    FORBIDDEN,
  ];

  static final $core.List<SuiteState?> _byValue =
      $pb.ProtobufEnum.$_initByValueList(values, 4);
  static SuiteState? valueOf($core.int value) =>
      value < 0 || value >= _byValue.length ? null : _byValue[value];

  const SuiteState._(super.value, super.name);
}

const $core.bool _omitEnumNames =
    $core.bool.fromEnvironment('protobuf.omit_enum_names');
