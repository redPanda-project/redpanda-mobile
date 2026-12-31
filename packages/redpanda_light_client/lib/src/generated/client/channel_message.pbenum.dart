// This is a generated file - do not edit.
//
// Generated from client/channel_message.proto.

// @dart = 3.3

// ignore_for_file: annotate_overrides, camel_case_types, comment_references
// ignore_for_file: constant_identifier_names
// ignore_for_file: curly_braces_in_flow_control_structures
// ignore_for_file: deprecated_member_use_from_same_package, library_prefixes
// ignore_for_file: non_constant_identifier_names, prefer_relative_imports

import 'dart:core' as $core;

import 'package:protobuf/protobuf.dart' as $pb;

class Reaction_Kind extends $pb.ProtobufEnum {
  static const Reaction_Kind UNSPECIFIED =
      Reaction_Kind._(0, _omitEnumNames ? '' : 'UNSPECIFIED');
  static const Reaction_Kind NONE =
      Reaction_Kind._(1, _omitEnumNames ? '' : 'NONE');
  static const Reaction_Kind THUMBS_UP =
      Reaction_Kind._(2, _omitEnumNames ? '' : 'THUMBS_UP');
  static const Reaction_Kind HEART =
      Reaction_Kind._(3, _omitEnumNames ? '' : 'HEART');
  static const Reaction_Kind LAUGH =
      Reaction_Kind._(4, _omitEnumNames ? '' : 'LAUGH');
  static const Reaction_Kind SURPRISED =
      Reaction_Kind._(5, _omitEnumNames ? '' : 'SURPRISED');
  static const Reaction_Kind SAD =
      Reaction_Kind._(6, _omitEnumNames ? '' : 'SAD');
  static const Reaction_Kind THANKS =
      Reaction_Kind._(7, _omitEnumNames ? '' : 'THANKS');

  static const $core.List<Reaction_Kind> values = <Reaction_Kind>[
    UNSPECIFIED,
    NONE,
    THUMBS_UP,
    HEART,
    LAUGH,
    SURPRISED,
    SAD,
    THANKS,
  ];

  static final $core.List<Reaction_Kind?> _byValue =
      $pb.ProtobufEnum.$_initByValueList(values, 7);
  static Reaction_Kind? valueOf($core.int value) =>
      value < 0 || value >= _byValue.length ? null : _byValue[value];

  const Reaction_Kind._(super.value, super.name);
}

class PictureState_State extends $pb.ProtobufEnum {
  static const PictureState_State UNSPECIFIED =
      PictureState_State._(0, _omitEnumNames ? '' : 'UNSPECIFIED');
  static const PictureState_State MISSING =
      PictureState_State._(1, _omitEnumNames ? '' : 'MISSING');
  static const PictureState_State COMPLETE =
      PictureState_State._(2, _omitEnumNames ? '' : 'COMPLETE');
  static const PictureState_State REFUSED =
      PictureState_State._(3, _omitEnumNames ? '' : 'REFUSED');

  static const $core.List<PictureState_State> values = <PictureState_State>[
    UNSPECIFIED,
    MISSING,
    COMPLETE,
    REFUSED,
  ];

  static final $core.List<PictureState_State?> _byValue =
      $pb.ProtobufEnum.$_initByValueList(values, 3);
  static PictureState_State? valueOf($core.int value) =>
      value < 0 || value >= _byValue.length ? null : _byValue[value];

  const PictureState_State._(super.value, super.name);
}

class Sign_Presence extends $pb.ProtobufEnum {
  static const Sign_Presence UNSPECIFIED =
      Sign_Presence._(0, _omitEnumNames ? '' : 'UNSPECIFIED');
  static const Sign_Presence HERE =
      Sign_Presence._(1, _omitEnumNames ? '' : 'HERE');
  static const Sign_Presence GONE =
      Sign_Presence._(2, _omitEnumNames ? '' : 'GONE');

  static const $core.List<Sign_Presence> values = <Sign_Presence>[
    UNSPECIFIED,
    HERE,
    GONE,
  ];

  static final $core.List<Sign_Presence?> _byValue =
      $pb.ProtobufEnum.$_initByValueList(values, 2);
  static Sign_Presence? valueOf($core.int value) =>
      value < 0 || value >= _byValue.length ? null : _byValue[value];

  const Sign_Presence._(super.value, super.name);
}

const $core.bool _omitEnumNames =
    $core.bool.fromEnvironment('protobuf.omit_enum_names');
