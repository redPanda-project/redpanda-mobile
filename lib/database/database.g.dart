// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'database.dart';

// ignore_for_file: type=lint
class $UsersTable extends Users with TableInfo<$UsersTable, User> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $UsersTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _uuidMeta = const VerificationMeta('uuid');
  @override
  late final GeneratedColumn<String> uuid = GeneratedColumn<String>(
    'uuid',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _usernameMeta = const VerificationMeta(
    'username',
  );
  @override
  late final GeneratedColumn<String> username = GeneratedColumn<String>(
    'username',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _avatarUrlMeta = const VerificationMeta(
    'avatarUrl',
  );
  @override
  late final GeneratedColumn<String> avatarUrl = GeneratedColumn<String>(
    'avatar_url',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _publicKeyMeta = const VerificationMeta(
    'publicKey',
  );
  @override
  late final GeneratedColumn<String> publicKey = GeneratedColumn<String>(
    'public_key',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  @override
  List<GeneratedColumn> get $columns => [uuid, username, avatarUrl, publicKey];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'users';
  @override
  VerificationContext validateIntegrity(
    Insertable<User> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('uuid')) {
      context.handle(
        _uuidMeta,
        uuid.isAcceptableOrUnknown(data['uuid']!, _uuidMeta),
      );
    } else if (isInserting) {
      context.missing(_uuidMeta);
    }
    if (data.containsKey('username')) {
      context.handle(
        _usernameMeta,
        username.isAcceptableOrUnknown(data['username']!, _usernameMeta),
      );
    } else if (isInserting) {
      context.missing(_usernameMeta);
    }
    if (data.containsKey('avatar_url')) {
      context.handle(
        _avatarUrlMeta,
        avatarUrl.isAcceptableOrUnknown(data['avatar_url']!, _avatarUrlMeta),
      );
    }
    if (data.containsKey('public_key')) {
      context.handle(
        _publicKeyMeta,
        publicKey.isAcceptableOrUnknown(data['public_key']!, _publicKeyMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {uuid};
  @override
  User map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return User(
      uuid: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}uuid'],
      )!,
      username: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}username'],
      )!,
      avatarUrl: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}avatar_url'],
      ),
      publicKey: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}public_key'],
      ),
    );
  }

  @override
  $UsersTable createAlias(String alias) {
    return $UsersTable(attachedDatabase, alias);
  }
}

class User extends DataClass implements Insertable<User> {
  final String uuid;
  final String username;
  final String? avatarUrl;
  final String? publicKey;
  const User({
    required this.uuid,
    required this.username,
    this.avatarUrl,
    this.publicKey,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['uuid'] = Variable<String>(uuid);
    map['username'] = Variable<String>(username);
    if (!nullToAbsent || avatarUrl != null) {
      map['avatar_url'] = Variable<String>(avatarUrl);
    }
    if (!nullToAbsent || publicKey != null) {
      map['public_key'] = Variable<String>(publicKey);
    }
    return map;
  }

  UsersCompanion toCompanion(bool nullToAbsent) {
    return UsersCompanion(
      uuid: Value(uuid),
      username: Value(username),
      avatarUrl: avatarUrl == null && nullToAbsent
          ? const Value.absent()
          : Value(avatarUrl),
      publicKey: publicKey == null && nullToAbsent
          ? const Value.absent()
          : Value(publicKey),
    );
  }

  factory User.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return User(
      uuid: serializer.fromJson<String>(json['uuid']),
      username: serializer.fromJson<String>(json['username']),
      avatarUrl: serializer.fromJson<String?>(json['avatarUrl']),
      publicKey: serializer.fromJson<String?>(json['publicKey']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'uuid': serializer.toJson<String>(uuid),
      'username': serializer.toJson<String>(username),
      'avatarUrl': serializer.toJson<String?>(avatarUrl),
      'publicKey': serializer.toJson<String?>(publicKey),
    };
  }

  User copyWith({
    String? uuid,
    String? username,
    Value<String?> avatarUrl = const Value.absent(),
    Value<String?> publicKey = const Value.absent(),
  }) => User(
    uuid: uuid ?? this.uuid,
    username: username ?? this.username,
    avatarUrl: avatarUrl.present ? avatarUrl.value : this.avatarUrl,
    publicKey: publicKey.present ? publicKey.value : this.publicKey,
  );
  User copyWithCompanion(UsersCompanion data) {
    return User(
      uuid: data.uuid.present ? data.uuid.value : this.uuid,
      username: data.username.present ? data.username.value : this.username,
      avatarUrl: data.avatarUrl.present ? data.avatarUrl.value : this.avatarUrl,
      publicKey: data.publicKey.present ? data.publicKey.value : this.publicKey,
    );
  }

  @override
  String toString() {
    return (StringBuffer('User(')
          ..write('uuid: $uuid, ')
          ..write('username: $username, ')
          ..write('avatarUrl: $avatarUrl, ')
          ..write('publicKey: $publicKey')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(uuid, username, avatarUrl, publicKey);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is User &&
          other.uuid == this.uuid &&
          other.username == this.username &&
          other.avatarUrl == this.avatarUrl &&
          other.publicKey == this.publicKey);
}

class UsersCompanion extends UpdateCompanion<User> {
  final Value<String> uuid;
  final Value<String> username;
  final Value<String?> avatarUrl;
  final Value<String?> publicKey;
  final Value<int> rowid;
  const UsersCompanion({
    this.uuid = const Value.absent(),
    this.username = const Value.absent(),
    this.avatarUrl = const Value.absent(),
    this.publicKey = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  UsersCompanion.insert({
    required String uuid,
    required String username,
    this.avatarUrl = const Value.absent(),
    this.publicKey = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : uuid = Value(uuid),
       username = Value(username);
  static Insertable<User> custom({
    Expression<String>? uuid,
    Expression<String>? username,
    Expression<String>? avatarUrl,
    Expression<String>? publicKey,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (uuid != null) 'uuid': uuid,
      if (username != null) 'username': username,
      if (avatarUrl != null) 'avatar_url': avatarUrl,
      if (publicKey != null) 'public_key': publicKey,
      if (rowid != null) 'rowid': rowid,
    });
  }

  UsersCompanion copyWith({
    Value<String>? uuid,
    Value<String>? username,
    Value<String?>? avatarUrl,
    Value<String?>? publicKey,
    Value<int>? rowid,
  }) {
    return UsersCompanion(
      uuid: uuid ?? this.uuid,
      username: username ?? this.username,
      avatarUrl: avatarUrl ?? this.avatarUrl,
      publicKey: publicKey ?? this.publicKey,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (uuid.present) {
      map['uuid'] = Variable<String>(uuid.value);
    }
    if (username.present) {
      map['username'] = Variable<String>(username.value);
    }
    if (avatarUrl.present) {
      map['avatar_url'] = Variable<String>(avatarUrl.value);
    }
    if (publicKey.present) {
      map['public_key'] = Variable<String>(publicKey.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('UsersCompanion(')
          ..write('uuid: $uuid, ')
          ..write('username: $username, ')
          ..write('avatarUrl: $avatarUrl, ')
          ..write('publicKey: $publicKey, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $ChannelsTable extends Channels
    with TableInfo<$ChannelsTable, ChannelRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $ChannelsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _conversationIdMeta = const VerificationMeta(
    'conversationId',
  );
  @override
  late final GeneratedColumn<String> conversationId = GeneratedColumn<String>(
    'uuid',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _labelMeta = const VerificationMeta('label');
  @override
  late final GeneratedColumn<String> label = GeneratedColumn<String>(
    'label',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _encryptionKeyMeta = const VerificationMeta(
    'encryptionKey',
  );
  @override
  late final GeneratedColumn<String> encryptionKey = GeneratedColumn<String>(
    'encryption_key',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _channelSecretMeta = const VerificationMeta(
    'channelSecret',
  );
  @override
  late final GeneratedColumn<String> channelSecret = GeneratedColumn<String>(
    'channel_secret',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _authPrivateKeyMeta = const VerificationMeta(
    'authPrivateKey',
  );
  @override
  late final GeneratedColumn<String> authPrivateKey = GeneratedColumn<String>(
    'auth_private_key',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _authPublicKeyMeta = const VerificationMeta(
    'authPublicKey',
  );
  @override
  late final GeneratedColumn<String> authPublicKey = GeneratedColumn<String>(
    'auth_public_key',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _counterpartOhEndpointMeta =
      const VerificationMeta('counterpartOhEndpoint');
  @override
  late final GeneratedColumn<String> counterpartOhEndpoint =
      GeneratedColumn<String>(
        'peer_oh_endpoint',
        aliasedName,
        true,
        type: DriftSqlType.string,
        requiredDuringInsert: false,
      );
  static const VerificationMeta _counterpartOhIdMeta = const VerificationMeta(
    'counterpartOhId',
  );
  @override
  late final GeneratedColumn<String> counterpartOhId = GeneratedColumn<String>(
    'peer_oh_id',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _counterpartOhPublicKeyMeta =
      const VerificationMeta('counterpartOhPublicKey');
  @override
  late final GeneratedColumn<String> counterpartOhPublicKey =
      GeneratedColumn<String>(
        'peer_oh_public_key',
        aliasedName,
        true,
        type: DriftSqlType.string,
        requiredDuringInsert: false,
      );
  static const VerificationMeta _counterpartOhSetMeta = const VerificationMeta(
    'counterpartOhSet',
  );
  @override
  late final GeneratedColumn<String> counterpartOhSet = GeneratedColumn<String>(
    'peer_oh_set',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _lastSeenMeta = const VerificationMeta(
    'lastSeen',
  );
  @override
  late final GeneratedColumn<DateTime> lastSeen = GeneratedColumn<DateTime>(
    'last_seen',
    aliasedName,
    true,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _ratchetStateMeta = const VerificationMeta(
    'ratchetState',
  );
  @override
  late final GeneratedColumn<String> ratchetState = GeneratedColumn<String>(
    'ratchet_state',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _pendingRgbMeta = const VerificationMeta(
    'pendingRgb',
  );
  @override
  late final GeneratedColumn<String> pendingRgb = GeneratedColumn<String>(
    'pending_rgb',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _openCodeMeta = const VerificationMeta(
    'openCode',
  );
  @override
  late final GeneratedColumn<bool> openCode = GeneratedColumn<bool>(
    'open_code',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("open_code" IN (0, 1))',
    ),
    defaultValue: const Constant(false),
  );
  static const VerificationMeta _nameByHandMeta = const VerificationMeta(
    'nameByHand',
  );
  @override
  late final GeneratedColumn<bool> nameByHand = GeneratedColumn<bool>(
    'name_by_hand',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("name_by_hand" IN (0, 1))',
    ),
    defaultValue: const Constant(false),
  );
  static const VerificationMeta _pairingMeta = const VerificationMeta(
    'pairing',
  );
  @override
  late final GeneratedColumn<String> pairing = GeneratedColumn<String>(
    'pairing',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  @override
  List<GeneratedColumn> get $columns => [
    conversationId,
    label,
    encryptionKey,
    channelSecret,
    authPrivateKey,
    authPublicKey,
    counterpartOhEndpoint,
    counterpartOhId,
    counterpartOhPublicKey,
    counterpartOhSet,
    lastSeen,
    ratchetState,
    pendingRgb,
    openCode,
    nameByHand,
    pairing,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'channels';
  @override
  VerificationContext validateIntegrity(
    Insertable<ChannelRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('uuid')) {
      context.handle(
        _conversationIdMeta,
        conversationId.isAcceptableOrUnknown(
          data['uuid']!,
          _conversationIdMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_conversationIdMeta);
    }
    if (data.containsKey('label')) {
      context.handle(
        _labelMeta,
        label.isAcceptableOrUnknown(data['label']!, _labelMeta),
      );
    } else if (isInserting) {
      context.missing(_labelMeta);
    }
    if (data.containsKey('encryption_key')) {
      context.handle(
        _encryptionKeyMeta,
        encryptionKey.isAcceptableOrUnknown(
          data['encryption_key']!,
          _encryptionKeyMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_encryptionKeyMeta);
    }
    if (data.containsKey('channel_secret')) {
      context.handle(
        _channelSecretMeta,
        channelSecret.isAcceptableOrUnknown(
          data['channel_secret']!,
          _channelSecretMeta,
        ),
      );
    }
    if (data.containsKey('auth_private_key')) {
      context.handle(
        _authPrivateKeyMeta,
        authPrivateKey.isAcceptableOrUnknown(
          data['auth_private_key']!,
          _authPrivateKeyMeta,
        ),
      );
    }
    if (data.containsKey('auth_public_key')) {
      context.handle(
        _authPublicKeyMeta,
        authPublicKey.isAcceptableOrUnknown(
          data['auth_public_key']!,
          _authPublicKeyMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_authPublicKeyMeta);
    }
    if (data.containsKey('peer_oh_endpoint')) {
      context.handle(
        _counterpartOhEndpointMeta,
        counterpartOhEndpoint.isAcceptableOrUnknown(
          data['peer_oh_endpoint']!,
          _counterpartOhEndpointMeta,
        ),
      );
    }
    if (data.containsKey('peer_oh_id')) {
      context.handle(
        _counterpartOhIdMeta,
        counterpartOhId.isAcceptableOrUnknown(
          data['peer_oh_id']!,
          _counterpartOhIdMeta,
        ),
      );
    }
    if (data.containsKey('peer_oh_public_key')) {
      context.handle(
        _counterpartOhPublicKeyMeta,
        counterpartOhPublicKey.isAcceptableOrUnknown(
          data['peer_oh_public_key']!,
          _counterpartOhPublicKeyMeta,
        ),
      );
    }
    if (data.containsKey('peer_oh_set')) {
      context.handle(
        _counterpartOhSetMeta,
        counterpartOhSet.isAcceptableOrUnknown(
          data['peer_oh_set']!,
          _counterpartOhSetMeta,
        ),
      );
    }
    if (data.containsKey('last_seen')) {
      context.handle(
        _lastSeenMeta,
        lastSeen.isAcceptableOrUnknown(data['last_seen']!, _lastSeenMeta),
      );
    }
    if (data.containsKey('ratchet_state')) {
      context.handle(
        _ratchetStateMeta,
        ratchetState.isAcceptableOrUnknown(
          data['ratchet_state']!,
          _ratchetStateMeta,
        ),
      );
    }
    if (data.containsKey('pending_rgb')) {
      context.handle(
        _pendingRgbMeta,
        pendingRgb.isAcceptableOrUnknown(data['pending_rgb']!, _pendingRgbMeta),
      );
    }
    if (data.containsKey('open_code')) {
      context.handle(
        _openCodeMeta,
        openCode.isAcceptableOrUnknown(data['open_code']!, _openCodeMeta),
      );
    }
    if (data.containsKey('name_by_hand')) {
      context.handle(
        _nameByHandMeta,
        nameByHand.isAcceptableOrUnknown(
          data['name_by_hand']!,
          _nameByHandMeta,
        ),
      );
    }
    if (data.containsKey('pairing')) {
      context.handle(
        _pairingMeta,
        pairing.isAcceptableOrUnknown(data['pairing']!, _pairingMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {conversationId};
  @override
  ChannelRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return ChannelRow(
      conversationId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}uuid'],
      )!,
      label: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}label'],
      )!,
      encryptionKey: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}encryption_key'],
      )!,
      channelSecret: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}channel_secret'],
      ),
      authPrivateKey: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}auth_private_key'],
      ),
      authPublicKey: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}auth_public_key'],
      )!,
      counterpartOhEndpoint: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}peer_oh_endpoint'],
      ),
      counterpartOhId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}peer_oh_id'],
      ),
      counterpartOhPublicKey: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}peer_oh_public_key'],
      ),
      counterpartOhSet: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}peer_oh_set'],
      ),
      lastSeen: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}last_seen'],
      ),
      ratchetState: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}ratchet_state'],
      ),
      pendingRgb: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}pending_rgb'],
      ),
      openCode: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}open_code'],
      )!,
      nameByHand: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}name_by_hand'],
      )!,
      pairing: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}pairing'],
      ),
    );
  }

  @override
  $ChannelsTable createAlias(String alias) {
    return $ChannelsTable(attachedDatabase, alias);
  }
}

class ChannelRow extends DataClass implements Insertable<ChannelRow> {
  /// The conversation id: `SHA256(channel_pk)` as hex (spec Decision 1).
  ///
  /// T114: this is THE identifier of a 1:1 conversation. It used to be called
  /// `uuid` here, `channelId` in the repositories and `peerUuid` in the chat
  /// screen — four names (with `Messages.conversationId`) for one string. The
  /// app layer says `conversationId` now; the SQL column keeps its historical
  /// name so no migration is needed.
  final String conversationId;
  final String label;
  final String encryptionKey;
  final String? channelSecret;
  final String? authPrivateKey;
  final String authPublicKey;
  final String? counterpartOhEndpoint;
  final String? counterpartOhId;
  final String? counterpartOhPublicKey;
  final String? counterpartOhSet;
  final DateTime? lastSeen;
  final String? ratchetState;
  final String? pendingRgb;
  final bool openCode;
  final bool nameByHand;
  final String? pairing;
  const ChannelRow({
    required this.conversationId,
    required this.label,
    required this.encryptionKey,
    this.channelSecret,
    this.authPrivateKey,
    required this.authPublicKey,
    this.counterpartOhEndpoint,
    this.counterpartOhId,
    this.counterpartOhPublicKey,
    this.counterpartOhSet,
    this.lastSeen,
    this.ratchetState,
    this.pendingRgb,
    required this.openCode,
    required this.nameByHand,
    this.pairing,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['uuid'] = Variable<String>(conversationId);
    map['label'] = Variable<String>(label);
    map['encryption_key'] = Variable<String>(encryptionKey);
    if (!nullToAbsent || channelSecret != null) {
      map['channel_secret'] = Variable<String>(channelSecret);
    }
    if (!nullToAbsent || authPrivateKey != null) {
      map['auth_private_key'] = Variable<String>(authPrivateKey);
    }
    map['auth_public_key'] = Variable<String>(authPublicKey);
    if (!nullToAbsent || counterpartOhEndpoint != null) {
      map['peer_oh_endpoint'] = Variable<String>(counterpartOhEndpoint);
    }
    if (!nullToAbsent || counterpartOhId != null) {
      map['peer_oh_id'] = Variable<String>(counterpartOhId);
    }
    if (!nullToAbsent || counterpartOhPublicKey != null) {
      map['peer_oh_public_key'] = Variable<String>(counterpartOhPublicKey);
    }
    if (!nullToAbsent || counterpartOhSet != null) {
      map['peer_oh_set'] = Variable<String>(counterpartOhSet);
    }
    if (!nullToAbsent || lastSeen != null) {
      map['last_seen'] = Variable<DateTime>(lastSeen);
    }
    if (!nullToAbsent || ratchetState != null) {
      map['ratchet_state'] = Variable<String>(ratchetState);
    }
    if (!nullToAbsent || pendingRgb != null) {
      map['pending_rgb'] = Variable<String>(pendingRgb);
    }
    map['open_code'] = Variable<bool>(openCode);
    map['name_by_hand'] = Variable<bool>(nameByHand);
    if (!nullToAbsent || pairing != null) {
      map['pairing'] = Variable<String>(pairing);
    }
    return map;
  }

  ChannelsCompanion toCompanion(bool nullToAbsent) {
    return ChannelsCompanion(
      conversationId: Value(conversationId),
      label: Value(label),
      encryptionKey: Value(encryptionKey),
      channelSecret: channelSecret == null && nullToAbsent
          ? const Value.absent()
          : Value(channelSecret),
      authPrivateKey: authPrivateKey == null && nullToAbsent
          ? const Value.absent()
          : Value(authPrivateKey),
      authPublicKey: Value(authPublicKey),
      counterpartOhEndpoint: counterpartOhEndpoint == null && nullToAbsent
          ? const Value.absent()
          : Value(counterpartOhEndpoint),
      counterpartOhId: counterpartOhId == null && nullToAbsent
          ? const Value.absent()
          : Value(counterpartOhId),
      counterpartOhPublicKey: counterpartOhPublicKey == null && nullToAbsent
          ? const Value.absent()
          : Value(counterpartOhPublicKey),
      counterpartOhSet: counterpartOhSet == null && nullToAbsent
          ? const Value.absent()
          : Value(counterpartOhSet),
      lastSeen: lastSeen == null && nullToAbsent
          ? const Value.absent()
          : Value(lastSeen),
      ratchetState: ratchetState == null && nullToAbsent
          ? const Value.absent()
          : Value(ratchetState),
      pendingRgb: pendingRgb == null && nullToAbsent
          ? const Value.absent()
          : Value(pendingRgb),
      openCode: Value(openCode),
      nameByHand: Value(nameByHand),
      pairing: pairing == null && nullToAbsent
          ? const Value.absent()
          : Value(pairing),
    );
  }

  factory ChannelRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return ChannelRow(
      conversationId: serializer.fromJson<String>(json['conversationId']),
      label: serializer.fromJson<String>(json['label']),
      encryptionKey: serializer.fromJson<String>(json['encryptionKey']),
      channelSecret: serializer.fromJson<String?>(json['channelSecret']),
      authPrivateKey: serializer.fromJson<String?>(json['authPrivateKey']),
      authPublicKey: serializer.fromJson<String>(json['authPublicKey']),
      counterpartOhEndpoint: serializer.fromJson<String?>(
        json['counterpartOhEndpoint'],
      ),
      counterpartOhId: serializer.fromJson<String?>(json['counterpartOhId']),
      counterpartOhPublicKey: serializer.fromJson<String?>(
        json['counterpartOhPublicKey'],
      ),
      counterpartOhSet: serializer.fromJson<String?>(json['counterpartOhSet']),
      lastSeen: serializer.fromJson<DateTime?>(json['lastSeen']),
      ratchetState: serializer.fromJson<String?>(json['ratchetState']),
      pendingRgb: serializer.fromJson<String?>(json['pendingRgb']),
      openCode: serializer.fromJson<bool>(json['openCode']),
      nameByHand: serializer.fromJson<bool>(json['nameByHand']),
      pairing: serializer.fromJson<String?>(json['pairing']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'conversationId': serializer.toJson<String>(conversationId),
      'label': serializer.toJson<String>(label),
      'encryptionKey': serializer.toJson<String>(encryptionKey),
      'channelSecret': serializer.toJson<String?>(channelSecret),
      'authPrivateKey': serializer.toJson<String?>(authPrivateKey),
      'authPublicKey': serializer.toJson<String>(authPublicKey),
      'counterpartOhEndpoint': serializer.toJson<String?>(
        counterpartOhEndpoint,
      ),
      'counterpartOhId': serializer.toJson<String?>(counterpartOhId),
      'counterpartOhPublicKey': serializer.toJson<String?>(
        counterpartOhPublicKey,
      ),
      'counterpartOhSet': serializer.toJson<String?>(counterpartOhSet),
      'lastSeen': serializer.toJson<DateTime?>(lastSeen),
      'ratchetState': serializer.toJson<String?>(ratchetState),
      'pendingRgb': serializer.toJson<String?>(pendingRgb),
      'openCode': serializer.toJson<bool>(openCode),
      'nameByHand': serializer.toJson<bool>(nameByHand),
      'pairing': serializer.toJson<String?>(pairing),
    };
  }

  ChannelRow copyWith({
    String? conversationId,
    String? label,
    String? encryptionKey,
    Value<String?> channelSecret = const Value.absent(),
    Value<String?> authPrivateKey = const Value.absent(),
    String? authPublicKey,
    Value<String?> counterpartOhEndpoint = const Value.absent(),
    Value<String?> counterpartOhId = const Value.absent(),
    Value<String?> counterpartOhPublicKey = const Value.absent(),
    Value<String?> counterpartOhSet = const Value.absent(),
    Value<DateTime?> lastSeen = const Value.absent(),
    Value<String?> ratchetState = const Value.absent(),
    Value<String?> pendingRgb = const Value.absent(),
    bool? openCode,
    bool? nameByHand,
    Value<String?> pairing = const Value.absent(),
  }) => ChannelRow(
    conversationId: conversationId ?? this.conversationId,
    label: label ?? this.label,
    encryptionKey: encryptionKey ?? this.encryptionKey,
    channelSecret: channelSecret.present
        ? channelSecret.value
        : this.channelSecret,
    authPrivateKey: authPrivateKey.present
        ? authPrivateKey.value
        : this.authPrivateKey,
    authPublicKey: authPublicKey ?? this.authPublicKey,
    counterpartOhEndpoint: counterpartOhEndpoint.present
        ? counterpartOhEndpoint.value
        : this.counterpartOhEndpoint,
    counterpartOhId: counterpartOhId.present
        ? counterpartOhId.value
        : this.counterpartOhId,
    counterpartOhPublicKey: counterpartOhPublicKey.present
        ? counterpartOhPublicKey.value
        : this.counterpartOhPublicKey,
    counterpartOhSet: counterpartOhSet.present
        ? counterpartOhSet.value
        : this.counterpartOhSet,
    lastSeen: lastSeen.present ? lastSeen.value : this.lastSeen,
    ratchetState: ratchetState.present ? ratchetState.value : this.ratchetState,
    pendingRgb: pendingRgb.present ? pendingRgb.value : this.pendingRgb,
    openCode: openCode ?? this.openCode,
    nameByHand: nameByHand ?? this.nameByHand,
    pairing: pairing.present ? pairing.value : this.pairing,
  );
  ChannelRow copyWithCompanion(ChannelsCompanion data) {
    return ChannelRow(
      conversationId: data.conversationId.present
          ? data.conversationId.value
          : this.conversationId,
      label: data.label.present ? data.label.value : this.label,
      encryptionKey: data.encryptionKey.present
          ? data.encryptionKey.value
          : this.encryptionKey,
      channelSecret: data.channelSecret.present
          ? data.channelSecret.value
          : this.channelSecret,
      authPrivateKey: data.authPrivateKey.present
          ? data.authPrivateKey.value
          : this.authPrivateKey,
      authPublicKey: data.authPublicKey.present
          ? data.authPublicKey.value
          : this.authPublicKey,
      counterpartOhEndpoint: data.counterpartOhEndpoint.present
          ? data.counterpartOhEndpoint.value
          : this.counterpartOhEndpoint,
      counterpartOhId: data.counterpartOhId.present
          ? data.counterpartOhId.value
          : this.counterpartOhId,
      counterpartOhPublicKey: data.counterpartOhPublicKey.present
          ? data.counterpartOhPublicKey.value
          : this.counterpartOhPublicKey,
      counterpartOhSet: data.counterpartOhSet.present
          ? data.counterpartOhSet.value
          : this.counterpartOhSet,
      lastSeen: data.lastSeen.present ? data.lastSeen.value : this.lastSeen,
      ratchetState: data.ratchetState.present
          ? data.ratchetState.value
          : this.ratchetState,
      pendingRgb: data.pendingRgb.present
          ? data.pendingRgb.value
          : this.pendingRgb,
      openCode: data.openCode.present ? data.openCode.value : this.openCode,
      nameByHand: data.nameByHand.present
          ? data.nameByHand.value
          : this.nameByHand,
      pairing: data.pairing.present ? data.pairing.value : this.pairing,
    );
  }

  @override
  String toString() {
    return (StringBuffer('ChannelRow(')
          ..write('conversationId: $conversationId, ')
          ..write('label: $label, ')
          ..write('encryptionKey: $encryptionKey, ')
          ..write('channelSecret: $channelSecret, ')
          ..write('authPrivateKey: $authPrivateKey, ')
          ..write('authPublicKey: $authPublicKey, ')
          ..write('counterpartOhEndpoint: $counterpartOhEndpoint, ')
          ..write('counterpartOhId: $counterpartOhId, ')
          ..write('counterpartOhPublicKey: $counterpartOhPublicKey, ')
          ..write('counterpartOhSet: $counterpartOhSet, ')
          ..write('lastSeen: $lastSeen, ')
          ..write('ratchetState: $ratchetState, ')
          ..write('pendingRgb: $pendingRgb, ')
          ..write('openCode: $openCode, ')
          ..write('nameByHand: $nameByHand, ')
          ..write('pairing: $pairing')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    conversationId,
    label,
    encryptionKey,
    channelSecret,
    authPrivateKey,
    authPublicKey,
    counterpartOhEndpoint,
    counterpartOhId,
    counterpartOhPublicKey,
    counterpartOhSet,
    lastSeen,
    ratchetState,
    pendingRgb,
    openCode,
    nameByHand,
    pairing,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is ChannelRow &&
          other.conversationId == this.conversationId &&
          other.label == this.label &&
          other.encryptionKey == this.encryptionKey &&
          other.channelSecret == this.channelSecret &&
          other.authPrivateKey == this.authPrivateKey &&
          other.authPublicKey == this.authPublicKey &&
          other.counterpartOhEndpoint == this.counterpartOhEndpoint &&
          other.counterpartOhId == this.counterpartOhId &&
          other.counterpartOhPublicKey == this.counterpartOhPublicKey &&
          other.counterpartOhSet == this.counterpartOhSet &&
          other.lastSeen == this.lastSeen &&
          other.ratchetState == this.ratchetState &&
          other.pendingRgb == this.pendingRgb &&
          other.openCode == this.openCode &&
          other.nameByHand == this.nameByHand &&
          other.pairing == this.pairing);
}

class ChannelsCompanion extends UpdateCompanion<ChannelRow> {
  final Value<String> conversationId;
  final Value<String> label;
  final Value<String> encryptionKey;
  final Value<String?> channelSecret;
  final Value<String?> authPrivateKey;
  final Value<String> authPublicKey;
  final Value<String?> counterpartOhEndpoint;
  final Value<String?> counterpartOhId;
  final Value<String?> counterpartOhPublicKey;
  final Value<String?> counterpartOhSet;
  final Value<DateTime?> lastSeen;
  final Value<String?> ratchetState;
  final Value<String?> pendingRgb;
  final Value<bool> openCode;
  final Value<bool> nameByHand;
  final Value<String?> pairing;
  final Value<int> rowid;
  const ChannelsCompanion({
    this.conversationId = const Value.absent(),
    this.label = const Value.absent(),
    this.encryptionKey = const Value.absent(),
    this.channelSecret = const Value.absent(),
    this.authPrivateKey = const Value.absent(),
    this.authPublicKey = const Value.absent(),
    this.counterpartOhEndpoint = const Value.absent(),
    this.counterpartOhId = const Value.absent(),
    this.counterpartOhPublicKey = const Value.absent(),
    this.counterpartOhSet = const Value.absent(),
    this.lastSeen = const Value.absent(),
    this.ratchetState = const Value.absent(),
    this.pendingRgb = const Value.absent(),
    this.openCode = const Value.absent(),
    this.nameByHand = const Value.absent(),
    this.pairing = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  ChannelsCompanion.insert({
    required String conversationId,
    required String label,
    required String encryptionKey,
    this.channelSecret = const Value.absent(),
    this.authPrivateKey = const Value.absent(),
    required String authPublicKey,
    this.counterpartOhEndpoint = const Value.absent(),
    this.counterpartOhId = const Value.absent(),
    this.counterpartOhPublicKey = const Value.absent(),
    this.counterpartOhSet = const Value.absent(),
    this.lastSeen = const Value.absent(),
    this.ratchetState = const Value.absent(),
    this.pendingRgb = const Value.absent(),
    this.openCode = const Value.absent(),
    this.nameByHand = const Value.absent(),
    this.pairing = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : conversationId = Value(conversationId),
       label = Value(label),
       encryptionKey = Value(encryptionKey),
       authPublicKey = Value(authPublicKey);
  static Insertable<ChannelRow> custom({
    Expression<String>? conversationId,
    Expression<String>? label,
    Expression<String>? encryptionKey,
    Expression<String>? channelSecret,
    Expression<String>? authPrivateKey,
    Expression<String>? authPublicKey,
    Expression<String>? counterpartOhEndpoint,
    Expression<String>? counterpartOhId,
    Expression<String>? counterpartOhPublicKey,
    Expression<String>? counterpartOhSet,
    Expression<DateTime>? lastSeen,
    Expression<String>? ratchetState,
    Expression<String>? pendingRgb,
    Expression<bool>? openCode,
    Expression<bool>? nameByHand,
    Expression<String>? pairing,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (conversationId != null) 'uuid': conversationId,
      if (label != null) 'label': label,
      if (encryptionKey != null) 'encryption_key': encryptionKey,
      if (channelSecret != null) 'channel_secret': channelSecret,
      if (authPrivateKey != null) 'auth_private_key': authPrivateKey,
      if (authPublicKey != null) 'auth_public_key': authPublicKey,
      if (counterpartOhEndpoint != null)
        'peer_oh_endpoint': counterpartOhEndpoint,
      if (counterpartOhId != null) 'peer_oh_id': counterpartOhId,
      if (counterpartOhPublicKey != null)
        'peer_oh_public_key': counterpartOhPublicKey,
      if (counterpartOhSet != null) 'peer_oh_set': counterpartOhSet,
      if (lastSeen != null) 'last_seen': lastSeen,
      if (ratchetState != null) 'ratchet_state': ratchetState,
      if (pendingRgb != null) 'pending_rgb': pendingRgb,
      if (openCode != null) 'open_code': openCode,
      if (nameByHand != null) 'name_by_hand': nameByHand,
      if (pairing != null) 'pairing': pairing,
      if (rowid != null) 'rowid': rowid,
    });
  }

  ChannelsCompanion copyWith({
    Value<String>? conversationId,
    Value<String>? label,
    Value<String>? encryptionKey,
    Value<String?>? channelSecret,
    Value<String?>? authPrivateKey,
    Value<String>? authPublicKey,
    Value<String?>? counterpartOhEndpoint,
    Value<String?>? counterpartOhId,
    Value<String?>? counterpartOhPublicKey,
    Value<String?>? counterpartOhSet,
    Value<DateTime?>? lastSeen,
    Value<String?>? ratchetState,
    Value<String?>? pendingRgb,
    Value<bool>? openCode,
    Value<bool>? nameByHand,
    Value<String?>? pairing,
    Value<int>? rowid,
  }) {
    return ChannelsCompanion(
      conversationId: conversationId ?? this.conversationId,
      label: label ?? this.label,
      encryptionKey: encryptionKey ?? this.encryptionKey,
      channelSecret: channelSecret ?? this.channelSecret,
      authPrivateKey: authPrivateKey ?? this.authPrivateKey,
      authPublicKey: authPublicKey ?? this.authPublicKey,
      counterpartOhEndpoint:
          counterpartOhEndpoint ?? this.counterpartOhEndpoint,
      counterpartOhId: counterpartOhId ?? this.counterpartOhId,
      counterpartOhPublicKey:
          counterpartOhPublicKey ?? this.counterpartOhPublicKey,
      counterpartOhSet: counterpartOhSet ?? this.counterpartOhSet,
      lastSeen: lastSeen ?? this.lastSeen,
      ratchetState: ratchetState ?? this.ratchetState,
      pendingRgb: pendingRgb ?? this.pendingRgb,
      openCode: openCode ?? this.openCode,
      nameByHand: nameByHand ?? this.nameByHand,
      pairing: pairing ?? this.pairing,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (conversationId.present) {
      map['uuid'] = Variable<String>(conversationId.value);
    }
    if (label.present) {
      map['label'] = Variable<String>(label.value);
    }
    if (encryptionKey.present) {
      map['encryption_key'] = Variable<String>(encryptionKey.value);
    }
    if (channelSecret.present) {
      map['channel_secret'] = Variable<String>(channelSecret.value);
    }
    if (authPrivateKey.present) {
      map['auth_private_key'] = Variable<String>(authPrivateKey.value);
    }
    if (authPublicKey.present) {
      map['auth_public_key'] = Variable<String>(authPublicKey.value);
    }
    if (counterpartOhEndpoint.present) {
      map['peer_oh_endpoint'] = Variable<String>(counterpartOhEndpoint.value);
    }
    if (counterpartOhId.present) {
      map['peer_oh_id'] = Variable<String>(counterpartOhId.value);
    }
    if (counterpartOhPublicKey.present) {
      map['peer_oh_public_key'] = Variable<String>(
        counterpartOhPublicKey.value,
      );
    }
    if (counterpartOhSet.present) {
      map['peer_oh_set'] = Variable<String>(counterpartOhSet.value);
    }
    if (lastSeen.present) {
      map['last_seen'] = Variable<DateTime>(lastSeen.value);
    }
    if (ratchetState.present) {
      map['ratchet_state'] = Variable<String>(ratchetState.value);
    }
    if (pendingRgb.present) {
      map['pending_rgb'] = Variable<String>(pendingRgb.value);
    }
    if (openCode.present) {
      map['open_code'] = Variable<bool>(openCode.value);
    }
    if (nameByHand.present) {
      map['name_by_hand'] = Variable<bool>(nameByHand.value);
    }
    if (pairing.present) {
      map['pairing'] = Variable<String>(pairing.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('ChannelsCompanion(')
          ..write('conversationId: $conversationId, ')
          ..write('label: $label, ')
          ..write('encryptionKey: $encryptionKey, ')
          ..write('channelSecret: $channelSecret, ')
          ..write('authPrivateKey: $authPrivateKey, ')
          ..write('authPublicKey: $authPublicKey, ')
          ..write('counterpartOhEndpoint: $counterpartOhEndpoint, ')
          ..write('counterpartOhId: $counterpartOhId, ')
          ..write('counterpartOhPublicKey: $counterpartOhPublicKey, ')
          ..write('counterpartOhSet: $counterpartOhSet, ')
          ..write('lastSeen: $lastSeen, ')
          ..write('ratchetState: $ratchetState, ')
          ..write('pendingRgb: $pendingRgb, ')
          ..write('openCode: $openCode, ')
          ..write('nameByHand: $nameByHand, ')
          ..write('pairing: $pairing, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $MessagesTable extends Messages with TableInfo<$MessagesTable, Message> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $MessagesTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<int> id = GeneratedColumn<int>(
    'id',
    aliasedName,
    false,
    hasAutoIncrement: true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'PRIMARY KEY AUTOINCREMENT',
    ),
  );
  static const VerificationMeta _conversationIdMeta = const VerificationMeta(
    'conversationId',
  );
  @override
  late final GeneratedColumn<String> conversationId = GeneratedColumn<String>(
    'conversation_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'REFERENCES channels (uuid)',
    ),
  );
  static const VerificationMeta _contentMeta = const VerificationMeta(
    'content',
  );
  @override
  late final GeneratedColumn<String> content = GeneratedColumn<String>(
    'content',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _timestampMeta = const VerificationMeta(
    'timestamp',
  );
  @override
  late final GeneratedColumn<DateTime> timestamp = GeneratedColumn<DateTime>(
    'timestamp',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _statusMeta = const VerificationMeta('status');
  @override
  late final GeneratedColumn<int> status = GeneratedColumn<int>(
    'status',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _typeMeta = const VerificationMeta('type');
  @override
  late final GeneratedColumn<int> type = GeneratedColumn<int>(
    'type',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _messageIdMeta = const VerificationMeta(
    'messageId',
  );
  @override
  late final GeneratedColumn<String> messageId = GeneratedColumn<String>(
    'message_id',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _retryCountMeta = const VerificationMeta(
    'retryCount',
  );
  @override
  late final GeneratedColumn<int> retryCount = GeneratedColumn<int>(
    'retry_count',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _lastRetryAtMeta = const VerificationMeta(
    'lastRetryAt',
  );
  @override
  late final GeneratedColumn<DateTime> lastRetryAt = GeneratedColumn<DateTime>(
    'last_retry_at',
    aliasedName,
    true,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _senderMemberIdMeta = const VerificationMeta(
    'senderMemberId',
  );
  @override
  late final GeneratedColumn<String> senderMemberId = GeneratedColumn<String>(
    'sender_member_id',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _directionMeta = const VerificationMeta(
    'direction',
  );
  @override
  late final GeneratedColumn<int> direction = GeneratedColumn<int>(
    'direction',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(MessageDirection.outgoing),
  );
  static const VerificationMeta _arrivedAtMeta = const VerificationMeta(
    'arrivedAt',
  );
  @override
  late final GeneratedColumn<DateTime> arrivedAt = GeneratedColumn<DateTime>(
    'arrived_at',
    aliasedName,
    true,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _readStateMeta = const VerificationMeta(
    'readState',
  );
  @override
  late final GeneratedColumn<int> readState = GeneratedColumn<int>(
    'read_state',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _replyToMeta = const VerificationMeta(
    'replyTo',
  );
  @override
  late final GeneratedColumn<String> replyTo = GeneratedColumn<String>(
    'reply_to',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _routedAtMeta = const VerificationMeta(
    'routedAt',
  );
  @override
  late final GeneratedColumn<DateTime> routedAt = GeneratedColumn<DateTime>(
    'routed_at',
    aliasedName,
    true,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _deliveredAtMeta = const VerificationMeta(
    'deliveredAt',
  );
  @override
  late final GeneratedColumn<DateTime> deliveredAt = GeneratedColumn<DateTime>(
    'delivered_at',
    aliasedName,
    true,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _readAtMeta = const VerificationMeta('readAt');
  @override
  late final GeneratedColumn<DateTime> readAt = GeneratedColumn<DateTime>(
    'read_at',
    aliasedName,
    true,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: false,
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    conversationId,
    content,
    timestamp,
    status,
    type,
    messageId,
    retryCount,
    lastRetryAt,
    senderMemberId,
    direction,
    arrivedAt,
    readState,
    replyTo,
    routedAt,
    deliveredAt,
    readAt,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'messages';
  @override
  VerificationContext validateIntegrity(
    Insertable<Message> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    }
    if (data.containsKey('conversation_id')) {
      context.handle(
        _conversationIdMeta,
        conversationId.isAcceptableOrUnknown(
          data['conversation_id']!,
          _conversationIdMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_conversationIdMeta);
    }
    if (data.containsKey('content')) {
      context.handle(
        _contentMeta,
        content.isAcceptableOrUnknown(data['content']!, _contentMeta),
      );
    } else if (isInserting) {
      context.missing(_contentMeta);
    }
    if (data.containsKey('timestamp')) {
      context.handle(
        _timestampMeta,
        timestamp.isAcceptableOrUnknown(data['timestamp']!, _timestampMeta),
      );
    } else if (isInserting) {
      context.missing(_timestampMeta);
    }
    if (data.containsKey('status')) {
      context.handle(
        _statusMeta,
        status.isAcceptableOrUnknown(data['status']!, _statusMeta),
      );
    } else if (isInserting) {
      context.missing(_statusMeta);
    }
    if (data.containsKey('type')) {
      context.handle(
        _typeMeta,
        type.isAcceptableOrUnknown(data['type']!, _typeMeta),
      );
    } else if (isInserting) {
      context.missing(_typeMeta);
    }
    if (data.containsKey('message_id')) {
      context.handle(
        _messageIdMeta,
        messageId.isAcceptableOrUnknown(data['message_id']!, _messageIdMeta),
      );
    }
    if (data.containsKey('retry_count')) {
      context.handle(
        _retryCountMeta,
        retryCount.isAcceptableOrUnknown(data['retry_count']!, _retryCountMeta),
      );
    }
    if (data.containsKey('last_retry_at')) {
      context.handle(
        _lastRetryAtMeta,
        lastRetryAt.isAcceptableOrUnknown(
          data['last_retry_at']!,
          _lastRetryAtMeta,
        ),
      );
    }
    if (data.containsKey('sender_member_id')) {
      context.handle(
        _senderMemberIdMeta,
        senderMemberId.isAcceptableOrUnknown(
          data['sender_member_id']!,
          _senderMemberIdMeta,
        ),
      );
    }
    if (data.containsKey('direction')) {
      context.handle(
        _directionMeta,
        direction.isAcceptableOrUnknown(data['direction']!, _directionMeta),
      );
    }
    if (data.containsKey('arrived_at')) {
      context.handle(
        _arrivedAtMeta,
        arrivedAt.isAcceptableOrUnknown(data['arrived_at']!, _arrivedAtMeta),
      );
    }
    if (data.containsKey('read_state')) {
      context.handle(
        _readStateMeta,
        readState.isAcceptableOrUnknown(data['read_state']!, _readStateMeta),
      );
    }
    if (data.containsKey('reply_to')) {
      context.handle(
        _replyToMeta,
        replyTo.isAcceptableOrUnknown(data['reply_to']!, _replyToMeta),
      );
    }
    if (data.containsKey('routed_at')) {
      context.handle(
        _routedAtMeta,
        routedAt.isAcceptableOrUnknown(data['routed_at']!, _routedAtMeta),
      );
    }
    if (data.containsKey('delivered_at')) {
      context.handle(
        _deliveredAtMeta,
        deliveredAt.isAcceptableOrUnknown(
          data['delivered_at']!,
          _deliveredAtMeta,
        ),
      );
    }
    if (data.containsKey('read_at')) {
      context.handle(
        _readAtMeta,
        readAt.isAcceptableOrUnknown(data['read_at']!, _readAtMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  Message map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return Message(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}id'],
      )!,
      conversationId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}conversation_id'],
      )!,
      content: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}content'],
      )!,
      timestamp: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}timestamp'],
      )!,
      status: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}status'],
      )!,
      type: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}type'],
      )!,
      messageId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}message_id'],
      ),
      retryCount: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}retry_count'],
      )!,
      lastRetryAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}last_retry_at'],
      ),
      senderMemberId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}sender_member_id'],
      ),
      direction: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}direction'],
      )!,
      arrivedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}arrived_at'],
      ),
      readState: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}read_state'],
      )!,
      replyTo: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}reply_to'],
      ),
      routedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}routed_at'],
      ),
      deliveredAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}delivered_at'],
      ),
      readAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}read_at'],
      ),
    );
  }

  @override
  $MessagesTable createAlias(String alias) {
    return $MessagesTable(attachedDatabase, alias);
  }
}

class Message extends DataClass implements Insertable<Message> {
  final int id;
  final String conversationId;
  final String content;
  final DateTime timestamp;
  final int status;
  final int type;
  final String? messageId;
  final int retryCount;
  final DateTime? lastRetryAt;
  final String? senderMemberId;
  final int direction;
  final DateTime? arrivedAt;
  final int readState;
  final String? replyTo;
  final DateTime? routedAt;
  final DateTime? deliveredAt;
  final DateTime? readAt;
  const Message({
    required this.id,
    required this.conversationId,
    required this.content,
    required this.timestamp,
    required this.status,
    required this.type,
    this.messageId,
    required this.retryCount,
    this.lastRetryAt,
    this.senderMemberId,
    required this.direction,
    this.arrivedAt,
    required this.readState,
    this.replyTo,
    this.routedAt,
    this.deliveredAt,
    this.readAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<int>(id);
    map['conversation_id'] = Variable<String>(conversationId);
    map['content'] = Variable<String>(content);
    map['timestamp'] = Variable<DateTime>(timestamp);
    map['status'] = Variable<int>(status);
    map['type'] = Variable<int>(type);
    if (!nullToAbsent || messageId != null) {
      map['message_id'] = Variable<String>(messageId);
    }
    map['retry_count'] = Variable<int>(retryCount);
    if (!nullToAbsent || lastRetryAt != null) {
      map['last_retry_at'] = Variable<DateTime>(lastRetryAt);
    }
    if (!nullToAbsent || senderMemberId != null) {
      map['sender_member_id'] = Variable<String>(senderMemberId);
    }
    map['direction'] = Variable<int>(direction);
    if (!nullToAbsent || arrivedAt != null) {
      map['arrived_at'] = Variable<DateTime>(arrivedAt);
    }
    map['read_state'] = Variable<int>(readState);
    if (!nullToAbsent || replyTo != null) {
      map['reply_to'] = Variable<String>(replyTo);
    }
    if (!nullToAbsent || routedAt != null) {
      map['routed_at'] = Variable<DateTime>(routedAt);
    }
    if (!nullToAbsent || deliveredAt != null) {
      map['delivered_at'] = Variable<DateTime>(deliveredAt);
    }
    if (!nullToAbsent || readAt != null) {
      map['read_at'] = Variable<DateTime>(readAt);
    }
    return map;
  }

  MessagesCompanion toCompanion(bool nullToAbsent) {
    return MessagesCompanion(
      id: Value(id),
      conversationId: Value(conversationId),
      content: Value(content),
      timestamp: Value(timestamp),
      status: Value(status),
      type: Value(type),
      messageId: messageId == null && nullToAbsent
          ? const Value.absent()
          : Value(messageId),
      retryCount: Value(retryCount),
      lastRetryAt: lastRetryAt == null && nullToAbsent
          ? const Value.absent()
          : Value(lastRetryAt),
      senderMemberId: senderMemberId == null && nullToAbsent
          ? const Value.absent()
          : Value(senderMemberId),
      direction: Value(direction),
      arrivedAt: arrivedAt == null && nullToAbsent
          ? const Value.absent()
          : Value(arrivedAt),
      readState: Value(readState),
      replyTo: replyTo == null && nullToAbsent
          ? const Value.absent()
          : Value(replyTo),
      routedAt: routedAt == null && nullToAbsent
          ? const Value.absent()
          : Value(routedAt),
      deliveredAt: deliveredAt == null && nullToAbsent
          ? const Value.absent()
          : Value(deliveredAt),
      readAt: readAt == null && nullToAbsent
          ? const Value.absent()
          : Value(readAt),
    );
  }

  factory Message.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return Message(
      id: serializer.fromJson<int>(json['id']),
      conversationId: serializer.fromJson<String>(json['conversationId']),
      content: serializer.fromJson<String>(json['content']),
      timestamp: serializer.fromJson<DateTime>(json['timestamp']),
      status: serializer.fromJson<int>(json['status']),
      type: serializer.fromJson<int>(json['type']),
      messageId: serializer.fromJson<String?>(json['messageId']),
      retryCount: serializer.fromJson<int>(json['retryCount']),
      lastRetryAt: serializer.fromJson<DateTime?>(json['lastRetryAt']),
      senderMemberId: serializer.fromJson<String?>(json['senderMemberId']),
      direction: serializer.fromJson<int>(json['direction']),
      arrivedAt: serializer.fromJson<DateTime?>(json['arrivedAt']),
      readState: serializer.fromJson<int>(json['readState']),
      replyTo: serializer.fromJson<String?>(json['replyTo']),
      routedAt: serializer.fromJson<DateTime?>(json['routedAt']),
      deliveredAt: serializer.fromJson<DateTime?>(json['deliveredAt']),
      readAt: serializer.fromJson<DateTime?>(json['readAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<int>(id),
      'conversationId': serializer.toJson<String>(conversationId),
      'content': serializer.toJson<String>(content),
      'timestamp': serializer.toJson<DateTime>(timestamp),
      'status': serializer.toJson<int>(status),
      'type': serializer.toJson<int>(type),
      'messageId': serializer.toJson<String?>(messageId),
      'retryCount': serializer.toJson<int>(retryCount),
      'lastRetryAt': serializer.toJson<DateTime?>(lastRetryAt),
      'senderMemberId': serializer.toJson<String?>(senderMemberId),
      'direction': serializer.toJson<int>(direction),
      'arrivedAt': serializer.toJson<DateTime?>(arrivedAt),
      'readState': serializer.toJson<int>(readState),
      'replyTo': serializer.toJson<String?>(replyTo),
      'routedAt': serializer.toJson<DateTime?>(routedAt),
      'deliveredAt': serializer.toJson<DateTime?>(deliveredAt),
      'readAt': serializer.toJson<DateTime?>(readAt),
    };
  }

  Message copyWith({
    int? id,
    String? conversationId,
    String? content,
    DateTime? timestamp,
    int? status,
    int? type,
    Value<String?> messageId = const Value.absent(),
    int? retryCount,
    Value<DateTime?> lastRetryAt = const Value.absent(),
    Value<String?> senderMemberId = const Value.absent(),
    int? direction,
    Value<DateTime?> arrivedAt = const Value.absent(),
    int? readState,
    Value<String?> replyTo = const Value.absent(),
    Value<DateTime?> routedAt = const Value.absent(),
    Value<DateTime?> deliveredAt = const Value.absent(),
    Value<DateTime?> readAt = const Value.absent(),
  }) => Message(
    id: id ?? this.id,
    conversationId: conversationId ?? this.conversationId,
    content: content ?? this.content,
    timestamp: timestamp ?? this.timestamp,
    status: status ?? this.status,
    type: type ?? this.type,
    messageId: messageId.present ? messageId.value : this.messageId,
    retryCount: retryCount ?? this.retryCount,
    lastRetryAt: lastRetryAt.present ? lastRetryAt.value : this.lastRetryAt,
    senderMemberId: senderMemberId.present
        ? senderMemberId.value
        : this.senderMemberId,
    direction: direction ?? this.direction,
    arrivedAt: arrivedAt.present ? arrivedAt.value : this.arrivedAt,
    readState: readState ?? this.readState,
    replyTo: replyTo.present ? replyTo.value : this.replyTo,
    routedAt: routedAt.present ? routedAt.value : this.routedAt,
    deliveredAt: deliveredAt.present ? deliveredAt.value : this.deliveredAt,
    readAt: readAt.present ? readAt.value : this.readAt,
  );
  Message copyWithCompanion(MessagesCompanion data) {
    return Message(
      id: data.id.present ? data.id.value : this.id,
      conversationId: data.conversationId.present
          ? data.conversationId.value
          : this.conversationId,
      content: data.content.present ? data.content.value : this.content,
      timestamp: data.timestamp.present ? data.timestamp.value : this.timestamp,
      status: data.status.present ? data.status.value : this.status,
      type: data.type.present ? data.type.value : this.type,
      messageId: data.messageId.present ? data.messageId.value : this.messageId,
      retryCount: data.retryCount.present
          ? data.retryCount.value
          : this.retryCount,
      lastRetryAt: data.lastRetryAt.present
          ? data.lastRetryAt.value
          : this.lastRetryAt,
      senderMemberId: data.senderMemberId.present
          ? data.senderMemberId.value
          : this.senderMemberId,
      direction: data.direction.present ? data.direction.value : this.direction,
      arrivedAt: data.arrivedAt.present ? data.arrivedAt.value : this.arrivedAt,
      readState: data.readState.present ? data.readState.value : this.readState,
      replyTo: data.replyTo.present ? data.replyTo.value : this.replyTo,
      routedAt: data.routedAt.present ? data.routedAt.value : this.routedAt,
      deliveredAt: data.deliveredAt.present
          ? data.deliveredAt.value
          : this.deliveredAt,
      readAt: data.readAt.present ? data.readAt.value : this.readAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('Message(')
          ..write('id: $id, ')
          ..write('conversationId: $conversationId, ')
          ..write('content: $content, ')
          ..write('timestamp: $timestamp, ')
          ..write('status: $status, ')
          ..write('type: $type, ')
          ..write('messageId: $messageId, ')
          ..write('retryCount: $retryCount, ')
          ..write('lastRetryAt: $lastRetryAt, ')
          ..write('senderMemberId: $senderMemberId, ')
          ..write('direction: $direction, ')
          ..write('arrivedAt: $arrivedAt, ')
          ..write('readState: $readState, ')
          ..write('replyTo: $replyTo, ')
          ..write('routedAt: $routedAt, ')
          ..write('deliveredAt: $deliveredAt, ')
          ..write('readAt: $readAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    id,
    conversationId,
    content,
    timestamp,
    status,
    type,
    messageId,
    retryCount,
    lastRetryAt,
    senderMemberId,
    direction,
    arrivedAt,
    readState,
    replyTo,
    routedAt,
    deliveredAt,
    readAt,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is Message &&
          other.id == this.id &&
          other.conversationId == this.conversationId &&
          other.content == this.content &&
          other.timestamp == this.timestamp &&
          other.status == this.status &&
          other.type == this.type &&
          other.messageId == this.messageId &&
          other.retryCount == this.retryCount &&
          other.lastRetryAt == this.lastRetryAt &&
          other.senderMemberId == this.senderMemberId &&
          other.direction == this.direction &&
          other.arrivedAt == this.arrivedAt &&
          other.readState == this.readState &&
          other.replyTo == this.replyTo &&
          other.routedAt == this.routedAt &&
          other.deliveredAt == this.deliveredAt &&
          other.readAt == this.readAt);
}

class MessagesCompanion extends UpdateCompanion<Message> {
  final Value<int> id;
  final Value<String> conversationId;
  final Value<String> content;
  final Value<DateTime> timestamp;
  final Value<int> status;
  final Value<int> type;
  final Value<String?> messageId;
  final Value<int> retryCount;
  final Value<DateTime?> lastRetryAt;
  final Value<String?> senderMemberId;
  final Value<int> direction;
  final Value<DateTime?> arrivedAt;
  final Value<int> readState;
  final Value<String?> replyTo;
  final Value<DateTime?> routedAt;
  final Value<DateTime?> deliveredAt;
  final Value<DateTime?> readAt;
  const MessagesCompanion({
    this.id = const Value.absent(),
    this.conversationId = const Value.absent(),
    this.content = const Value.absent(),
    this.timestamp = const Value.absent(),
    this.status = const Value.absent(),
    this.type = const Value.absent(),
    this.messageId = const Value.absent(),
    this.retryCount = const Value.absent(),
    this.lastRetryAt = const Value.absent(),
    this.senderMemberId = const Value.absent(),
    this.direction = const Value.absent(),
    this.arrivedAt = const Value.absent(),
    this.readState = const Value.absent(),
    this.replyTo = const Value.absent(),
    this.routedAt = const Value.absent(),
    this.deliveredAt = const Value.absent(),
    this.readAt = const Value.absent(),
  });
  MessagesCompanion.insert({
    this.id = const Value.absent(),
    required String conversationId,
    required String content,
    required DateTime timestamp,
    required int status,
    required int type,
    this.messageId = const Value.absent(),
    this.retryCount = const Value.absent(),
    this.lastRetryAt = const Value.absent(),
    this.senderMemberId = const Value.absent(),
    this.direction = const Value.absent(),
    this.arrivedAt = const Value.absent(),
    this.readState = const Value.absent(),
    this.replyTo = const Value.absent(),
    this.routedAt = const Value.absent(),
    this.deliveredAt = const Value.absent(),
    this.readAt = const Value.absent(),
  }) : conversationId = Value(conversationId),
       content = Value(content),
       timestamp = Value(timestamp),
       status = Value(status),
       type = Value(type);
  static Insertable<Message> custom({
    Expression<int>? id,
    Expression<String>? conversationId,
    Expression<String>? content,
    Expression<DateTime>? timestamp,
    Expression<int>? status,
    Expression<int>? type,
    Expression<String>? messageId,
    Expression<int>? retryCount,
    Expression<DateTime>? lastRetryAt,
    Expression<String>? senderMemberId,
    Expression<int>? direction,
    Expression<DateTime>? arrivedAt,
    Expression<int>? readState,
    Expression<String>? replyTo,
    Expression<DateTime>? routedAt,
    Expression<DateTime>? deliveredAt,
    Expression<DateTime>? readAt,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (conversationId != null) 'conversation_id': conversationId,
      if (content != null) 'content': content,
      if (timestamp != null) 'timestamp': timestamp,
      if (status != null) 'status': status,
      if (type != null) 'type': type,
      if (messageId != null) 'message_id': messageId,
      if (retryCount != null) 'retry_count': retryCount,
      if (lastRetryAt != null) 'last_retry_at': lastRetryAt,
      if (senderMemberId != null) 'sender_member_id': senderMemberId,
      if (direction != null) 'direction': direction,
      if (arrivedAt != null) 'arrived_at': arrivedAt,
      if (readState != null) 'read_state': readState,
      if (replyTo != null) 'reply_to': replyTo,
      if (routedAt != null) 'routed_at': routedAt,
      if (deliveredAt != null) 'delivered_at': deliveredAt,
      if (readAt != null) 'read_at': readAt,
    });
  }

  MessagesCompanion copyWith({
    Value<int>? id,
    Value<String>? conversationId,
    Value<String>? content,
    Value<DateTime>? timestamp,
    Value<int>? status,
    Value<int>? type,
    Value<String?>? messageId,
    Value<int>? retryCount,
    Value<DateTime?>? lastRetryAt,
    Value<String?>? senderMemberId,
    Value<int>? direction,
    Value<DateTime?>? arrivedAt,
    Value<int>? readState,
    Value<String?>? replyTo,
    Value<DateTime?>? routedAt,
    Value<DateTime?>? deliveredAt,
    Value<DateTime?>? readAt,
  }) {
    return MessagesCompanion(
      id: id ?? this.id,
      conversationId: conversationId ?? this.conversationId,
      content: content ?? this.content,
      timestamp: timestamp ?? this.timestamp,
      status: status ?? this.status,
      type: type ?? this.type,
      messageId: messageId ?? this.messageId,
      retryCount: retryCount ?? this.retryCount,
      lastRetryAt: lastRetryAt ?? this.lastRetryAt,
      senderMemberId: senderMemberId ?? this.senderMemberId,
      direction: direction ?? this.direction,
      arrivedAt: arrivedAt ?? this.arrivedAt,
      readState: readState ?? this.readState,
      replyTo: replyTo ?? this.replyTo,
      routedAt: routedAt ?? this.routedAt,
      deliveredAt: deliveredAt ?? this.deliveredAt,
      readAt: readAt ?? this.readAt,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<int>(id.value);
    }
    if (conversationId.present) {
      map['conversation_id'] = Variable<String>(conversationId.value);
    }
    if (content.present) {
      map['content'] = Variable<String>(content.value);
    }
    if (timestamp.present) {
      map['timestamp'] = Variable<DateTime>(timestamp.value);
    }
    if (status.present) {
      map['status'] = Variable<int>(status.value);
    }
    if (type.present) {
      map['type'] = Variable<int>(type.value);
    }
    if (messageId.present) {
      map['message_id'] = Variable<String>(messageId.value);
    }
    if (retryCount.present) {
      map['retry_count'] = Variable<int>(retryCount.value);
    }
    if (lastRetryAt.present) {
      map['last_retry_at'] = Variable<DateTime>(lastRetryAt.value);
    }
    if (senderMemberId.present) {
      map['sender_member_id'] = Variable<String>(senderMemberId.value);
    }
    if (direction.present) {
      map['direction'] = Variable<int>(direction.value);
    }
    if (arrivedAt.present) {
      map['arrived_at'] = Variable<DateTime>(arrivedAt.value);
    }
    if (readState.present) {
      map['read_state'] = Variable<int>(readState.value);
    }
    if (replyTo.present) {
      map['reply_to'] = Variable<String>(replyTo.value);
    }
    if (routedAt.present) {
      map['routed_at'] = Variable<DateTime>(routedAt.value);
    }
    if (deliveredAt.present) {
      map['delivered_at'] = Variable<DateTime>(deliveredAt.value);
    }
    if (readAt.present) {
      map['read_at'] = Variable<DateTime>(readAt.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('MessagesCompanion(')
          ..write('id: $id, ')
          ..write('conversationId: $conversationId, ')
          ..write('content: $content, ')
          ..write('timestamp: $timestamp, ')
          ..write('status: $status, ')
          ..write('type: $type, ')
          ..write('messageId: $messageId, ')
          ..write('retryCount: $retryCount, ')
          ..write('lastRetryAt: $lastRetryAt, ')
          ..write('senderMemberId: $senderMemberId, ')
          ..write('direction: $direction, ')
          ..write('arrivedAt: $arrivedAt, ')
          ..write('readState: $readState, ')
          ..write('replyTo: $replyTo, ')
          ..write('routedAt: $routedAt, ')
          ..write('deliveredAt: $deliveredAt, ')
          ..write('readAt: $readAt')
          ..write(')'))
        .toString();
  }
}

class $PeersTable extends Peers with TableInfo<$PeersTable, Peer> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $PeersTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _addressMeta = const VerificationMeta(
    'address',
  );
  @override
  late final GeneratedColumn<String> address = GeneratedColumn<String>(
    'address',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _nodeIdMeta = const VerificationMeta('nodeId');
  @override
  late final GeneratedColumn<String> nodeId = GeneratedColumn<String>(
    'node_id',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _encryptionPublicKeyMeta =
      const VerificationMeta('encryptionPublicKey');
  @override
  late final GeneratedColumn<String> encryptionPublicKey =
      GeneratedColumn<String>(
        'encryption_public_key',
        aliasedName,
        true,
        type: DriftSqlType.string,
        requiredDuringInsert: false,
      );
  static const VerificationMeta _averageLatencyMsMeta = const VerificationMeta(
    'averageLatencyMs',
  );
  @override
  late final GeneratedColumn<int> averageLatencyMs = GeneratedColumn<int>(
    'average_latency_ms',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(9999),
  );
  static const VerificationMeta _successCountMeta = const VerificationMeta(
    'successCount',
  );
  @override
  late final GeneratedColumn<int> successCount = GeneratedColumn<int>(
    'success_count',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _failureCountMeta = const VerificationMeta(
    'failureCount',
  );
  @override
  late final GeneratedColumn<int> failureCount = GeneratedColumn<int>(
    'failure_count',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _lastSeenMeta = const VerificationMeta(
    'lastSeen',
  );
  @override
  late final GeneratedColumn<DateTime> lastSeen = GeneratedColumn<DateTime>(
    'last_seen',
    aliasedName,
    true,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: false,
  );
  @override
  List<GeneratedColumn> get $columns => [
    address,
    nodeId,
    encryptionPublicKey,
    averageLatencyMs,
    successCount,
    failureCount,
    lastSeen,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'peers';
  @override
  VerificationContext validateIntegrity(
    Insertable<Peer> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('address')) {
      context.handle(
        _addressMeta,
        address.isAcceptableOrUnknown(data['address']!, _addressMeta),
      );
    } else if (isInserting) {
      context.missing(_addressMeta);
    }
    if (data.containsKey('node_id')) {
      context.handle(
        _nodeIdMeta,
        nodeId.isAcceptableOrUnknown(data['node_id']!, _nodeIdMeta),
      );
    }
    if (data.containsKey('encryption_public_key')) {
      context.handle(
        _encryptionPublicKeyMeta,
        encryptionPublicKey.isAcceptableOrUnknown(
          data['encryption_public_key']!,
          _encryptionPublicKeyMeta,
        ),
      );
    }
    if (data.containsKey('average_latency_ms')) {
      context.handle(
        _averageLatencyMsMeta,
        averageLatencyMs.isAcceptableOrUnknown(
          data['average_latency_ms']!,
          _averageLatencyMsMeta,
        ),
      );
    }
    if (data.containsKey('success_count')) {
      context.handle(
        _successCountMeta,
        successCount.isAcceptableOrUnknown(
          data['success_count']!,
          _successCountMeta,
        ),
      );
    }
    if (data.containsKey('failure_count')) {
      context.handle(
        _failureCountMeta,
        failureCount.isAcceptableOrUnknown(
          data['failure_count']!,
          _failureCountMeta,
        ),
      );
    }
    if (data.containsKey('last_seen')) {
      context.handle(
        _lastSeenMeta,
        lastSeen.isAcceptableOrUnknown(data['last_seen']!, _lastSeenMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {address};
  @override
  Peer map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return Peer(
      address: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}address'],
      )!,
      nodeId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}node_id'],
      ),
      encryptionPublicKey: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}encryption_public_key'],
      ),
      averageLatencyMs: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}average_latency_ms'],
      )!,
      successCount: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}success_count'],
      )!,
      failureCount: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}failure_count'],
      )!,
      lastSeen: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}last_seen'],
      ),
    );
  }

  @override
  $PeersTable createAlias(String alias) {
    return $PeersTable(attachedDatabase, alias);
  }
}

class Peer extends DataClass implements Insertable<Peer> {
  final String address;
  final String? nodeId;

  /// MS04: 32-byte X25519 encryption public key (hex, 64 chars) from the
  /// peer exchange — required for the peer to qualify as a garlic hop.
  final String? encryptionPublicKey;
  final int averageLatencyMs;
  final int successCount;
  final int failureCount;
  final DateTime? lastSeen;
  const Peer({
    required this.address,
    this.nodeId,
    this.encryptionPublicKey,
    required this.averageLatencyMs,
    required this.successCount,
    required this.failureCount,
    this.lastSeen,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['address'] = Variable<String>(address);
    if (!nullToAbsent || nodeId != null) {
      map['node_id'] = Variable<String>(nodeId);
    }
    if (!nullToAbsent || encryptionPublicKey != null) {
      map['encryption_public_key'] = Variable<String>(encryptionPublicKey);
    }
    map['average_latency_ms'] = Variable<int>(averageLatencyMs);
    map['success_count'] = Variable<int>(successCount);
    map['failure_count'] = Variable<int>(failureCount);
    if (!nullToAbsent || lastSeen != null) {
      map['last_seen'] = Variable<DateTime>(lastSeen);
    }
    return map;
  }

  PeersCompanion toCompanion(bool nullToAbsent) {
    return PeersCompanion(
      address: Value(address),
      nodeId: nodeId == null && nullToAbsent
          ? const Value.absent()
          : Value(nodeId),
      encryptionPublicKey: encryptionPublicKey == null && nullToAbsent
          ? const Value.absent()
          : Value(encryptionPublicKey),
      averageLatencyMs: Value(averageLatencyMs),
      successCount: Value(successCount),
      failureCount: Value(failureCount),
      lastSeen: lastSeen == null && nullToAbsent
          ? const Value.absent()
          : Value(lastSeen),
    );
  }

  factory Peer.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return Peer(
      address: serializer.fromJson<String>(json['address']),
      nodeId: serializer.fromJson<String?>(json['nodeId']),
      encryptionPublicKey: serializer.fromJson<String?>(
        json['encryptionPublicKey'],
      ),
      averageLatencyMs: serializer.fromJson<int>(json['averageLatencyMs']),
      successCount: serializer.fromJson<int>(json['successCount']),
      failureCount: serializer.fromJson<int>(json['failureCount']),
      lastSeen: serializer.fromJson<DateTime?>(json['lastSeen']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'address': serializer.toJson<String>(address),
      'nodeId': serializer.toJson<String?>(nodeId),
      'encryptionPublicKey': serializer.toJson<String?>(encryptionPublicKey),
      'averageLatencyMs': serializer.toJson<int>(averageLatencyMs),
      'successCount': serializer.toJson<int>(successCount),
      'failureCount': serializer.toJson<int>(failureCount),
      'lastSeen': serializer.toJson<DateTime?>(lastSeen),
    };
  }

  Peer copyWith({
    String? address,
    Value<String?> nodeId = const Value.absent(),
    Value<String?> encryptionPublicKey = const Value.absent(),
    int? averageLatencyMs,
    int? successCount,
    int? failureCount,
    Value<DateTime?> lastSeen = const Value.absent(),
  }) => Peer(
    address: address ?? this.address,
    nodeId: nodeId.present ? nodeId.value : this.nodeId,
    encryptionPublicKey: encryptionPublicKey.present
        ? encryptionPublicKey.value
        : this.encryptionPublicKey,
    averageLatencyMs: averageLatencyMs ?? this.averageLatencyMs,
    successCount: successCount ?? this.successCount,
    failureCount: failureCount ?? this.failureCount,
    lastSeen: lastSeen.present ? lastSeen.value : this.lastSeen,
  );
  Peer copyWithCompanion(PeersCompanion data) {
    return Peer(
      address: data.address.present ? data.address.value : this.address,
      nodeId: data.nodeId.present ? data.nodeId.value : this.nodeId,
      encryptionPublicKey: data.encryptionPublicKey.present
          ? data.encryptionPublicKey.value
          : this.encryptionPublicKey,
      averageLatencyMs: data.averageLatencyMs.present
          ? data.averageLatencyMs.value
          : this.averageLatencyMs,
      successCount: data.successCount.present
          ? data.successCount.value
          : this.successCount,
      failureCount: data.failureCount.present
          ? data.failureCount.value
          : this.failureCount,
      lastSeen: data.lastSeen.present ? data.lastSeen.value : this.lastSeen,
    );
  }

  @override
  String toString() {
    return (StringBuffer('Peer(')
          ..write('address: $address, ')
          ..write('nodeId: $nodeId, ')
          ..write('encryptionPublicKey: $encryptionPublicKey, ')
          ..write('averageLatencyMs: $averageLatencyMs, ')
          ..write('successCount: $successCount, ')
          ..write('failureCount: $failureCount, ')
          ..write('lastSeen: $lastSeen')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    address,
    nodeId,
    encryptionPublicKey,
    averageLatencyMs,
    successCount,
    failureCount,
    lastSeen,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is Peer &&
          other.address == this.address &&
          other.nodeId == this.nodeId &&
          other.encryptionPublicKey == this.encryptionPublicKey &&
          other.averageLatencyMs == this.averageLatencyMs &&
          other.successCount == this.successCount &&
          other.failureCount == this.failureCount &&
          other.lastSeen == this.lastSeen);
}

class PeersCompanion extends UpdateCompanion<Peer> {
  final Value<String> address;
  final Value<String?> nodeId;
  final Value<String?> encryptionPublicKey;
  final Value<int> averageLatencyMs;
  final Value<int> successCount;
  final Value<int> failureCount;
  final Value<DateTime?> lastSeen;
  final Value<int> rowid;
  const PeersCompanion({
    this.address = const Value.absent(),
    this.nodeId = const Value.absent(),
    this.encryptionPublicKey = const Value.absent(),
    this.averageLatencyMs = const Value.absent(),
    this.successCount = const Value.absent(),
    this.failureCount = const Value.absent(),
    this.lastSeen = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  PeersCompanion.insert({
    required String address,
    this.nodeId = const Value.absent(),
    this.encryptionPublicKey = const Value.absent(),
    this.averageLatencyMs = const Value.absent(),
    this.successCount = const Value.absent(),
    this.failureCount = const Value.absent(),
    this.lastSeen = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : address = Value(address);
  static Insertable<Peer> custom({
    Expression<String>? address,
    Expression<String>? nodeId,
    Expression<String>? encryptionPublicKey,
    Expression<int>? averageLatencyMs,
    Expression<int>? successCount,
    Expression<int>? failureCount,
    Expression<DateTime>? lastSeen,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (address != null) 'address': address,
      if (nodeId != null) 'node_id': nodeId,
      if (encryptionPublicKey != null)
        'encryption_public_key': encryptionPublicKey,
      if (averageLatencyMs != null) 'average_latency_ms': averageLatencyMs,
      if (successCount != null) 'success_count': successCount,
      if (failureCount != null) 'failure_count': failureCount,
      if (lastSeen != null) 'last_seen': lastSeen,
      if (rowid != null) 'rowid': rowid,
    });
  }

  PeersCompanion copyWith({
    Value<String>? address,
    Value<String?>? nodeId,
    Value<String?>? encryptionPublicKey,
    Value<int>? averageLatencyMs,
    Value<int>? successCount,
    Value<int>? failureCount,
    Value<DateTime?>? lastSeen,
    Value<int>? rowid,
  }) {
    return PeersCompanion(
      address: address ?? this.address,
      nodeId: nodeId ?? this.nodeId,
      encryptionPublicKey: encryptionPublicKey ?? this.encryptionPublicKey,
      averageLatencyMs: averageLatencyMs ?? this.averageLatencyMs,
      successCount: successCount ?? this.successCount,
      failureCount: failureCount ?? this.failureCount,
      lastSeen: lastSeen ?? this.lastSeen,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (address.present) {
      map['address'] = Variable<String>(address.value);
    }
    if (nodeId.present) {
      map['node_id'] = Variable<String>(nodeId.value);
    }
    if (encryptionPublicKey.present) {
      map['encryption_public_key'] = Variable<String>(
        encryptionPublicKey.value,
      );
    }
    if (averageLatencyMs.present) {
      map['average_latency_ms'] = Variable<int>(averageLatencyMs.value);
    }
    if (successCount.present) {
      map['success_count'] = Variable<int>(successCount.value);
    }
    if (failureCount.present) {
      map['failure_count'] = Variable<int>(failureCount.value);
    }
    if (lastSeen.present) {
      map['last_seen'] = Variable<DateTime>(lastSeen.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('PeersCompanion(')
          ..write('address: $address, ')
          ..write('nodeId: $nodeId, ')
          ..write('encryptionPublicKey: $encryptionPublicKey, ')
          ..write('averageLatencyMs: $averageLatencyMs, ')
          ..write('successCount: $successCount, ')
          ..write('failureCount: $failureCount, ')
          ..write('lastSeen: $lastSeen, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $OutboundHandlesTable extends OutboundHandles
    with TableInfo<$OutboundHandlesTable, OutboundHandle> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $OutboundHandlesTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<int> id = GeneratedColumn<int>(
    'id',
    aliasedName,
    false,
    hasAutoIncrement: true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'PRIMARY KEY AUTOINCREMENT',
    ),
  );
  static const VerificationMeta _ohIdMeta = const VerificationMeta('ohId');
  @override
  late final GeneratedColumn<String> ohId = GeneratedColumn<String>(
    'oh_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _keypairBytesMeta = const VerificationMeta(
    'keypairBytes',
  );
  @override
  late final GeneratedColumn<Uint8List> keypairBytes =
      GeneratedColumn<Uint8List>(
        'keypair_bytes',
        aliasedName,
        false,
        type: DriftSqlType.blob,
        requiredDuringInsert: true,
      );
  static const VerificationMeta _serverEndpointMeta = const VerificationMeta(
    'serverEndpoint',
  );
  @override
  late final GeneratedColumn<String> serverEndpoint = GeneratedColumn<String>(
    'server_endpoint',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _expiresAtMeta = const VerificationMeta(
    'expiresAt',
  );
  @override
  late final GeneratedColumn<DateTime> expiresAt = GeneratedColumn<DateTime>(
    'expires_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _conversationIdMeta = const VerificationMeta(
    'conversationId',
  );
  @override
  late final GeneratedColumn<String> conversationId = GeneratedColumn<String>(
    'channel_id',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _lastCursorMeta = const VerificationMeta(
    'lastCursor',
  );
  @override
  late final GeneratedColumn<int> lastCursor = GeneratedColumn<int>(
    'last_cursor',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _failedOverAtMeta = const VerificationMeta(
    'failedOverAt',
  );
  @override
  late final GeneratedColumn<DateTime> failedOverAt = GeneratedColumn<DateTime>(
    'failed_over_at',
    aliasedName,
    true,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: false,
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    ohId,
    keypairBytes,
    serverEndpoint,
    expiresAt,
    conversationId,
    lastCursor,
    failedOverAt,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'outbound_handles';
  @override
  VerificationContext validateIntegrity(
    Insertable<OutboundHandle> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    }
    if (data.containsKey('oh_id')) {
      context.handle(
        _ohIdMeta,
        ohId.isAcceptableOrUnknown(data['oh_id']!, _ohIdMeta),
      );
    } else if (isInserting) {
      context.missing(_ohIdMeta);
    }
    if (data.containsKey('keypair_bytes')) {
      context.handle(
        _keypairBytesMeta,
        keypairBytes.isAcceptableOrUnknown(
          data['keypair_bytes']!,
          _keypairBytesMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_keypairBytesMeta);
    }
    if (data.containsKey('server_endpoint')) {
      context.handle(
        _serverEndpointMeta,
        serverEndpoint.isAcceptableOrUnknown(
          data['server_endpoint']!,
          _serverEndpointMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_serverEndpointMeta);
    }
    if (data.containsKey('expires_at')) {
      context.handle(
        _expiresAtMeta,
        expiresAt.isAcceptableOrUnknown(data['expires_at']!, _expiresAtMeta),
      );
    } else if (isInserting) {
      context.missing(_expiresAtMeta);
    }
    if (data.containsKey('channel_id')) {
      context.handle(
        _conversationIdMeta,
        conversationId.isAcceptableOrUnknown(
          data['channel_id']!,
          _conversationIdMeta,
        ),
      );
    }
    if (data.containsKey('last_cursor')) {
      context.handle(
        _lastCursorMeta,
        lastCursor.isAcceptableOrUnknown(data['last_cursor']!, _lastCursorMeta),
      );
    }
    if (data.containsKey('failed_over_at')) {
      context.handle(
        _failedOverAtMeta,
        failedOverAt.isAcceptableOrUnknown(
          data['failed_over_at']!,
          _failedOverAtMeta,
        ),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  OutboundHandle map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return OutboundHandle(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}id'],
      )!,
      ohId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}oh_id'],
      )!,
      keypairBytes: attachedDatabase.typeMapping.read(
        DriftSqlType.blob,
        data['${effectivePrefix}keypair_bytes'],
      )!,
      serverEndpoint: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}server_endpoint'],
      )!,
      expiresAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}expires_at'],
      )!,
      conversationId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}channel_id'],
      ),
      lastCursor: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}last_cursor'],
      )!,
      failedOverAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}failed_over_at'],
      ),
    );
  }

  @override
  $OutboundHandlesTable createAlias(String alias) {
    return $OutboundHandlesTable(attachedDatabase, alias);
  }
}

class OutboundHandle extends DataClass implements Insertable<OutboundHandle> {
  final int id;
  final String ohId;
  final Uint8List keypairBytes;
  final String serverEndpoint;
  final DateTime expiresAt;
  final String? conversationId;
  final int lastCursor;
  final DateTime? failedOverAt;
  const OutboundHandle({
    required this.id,
    required this.ohId,
    required this.keypairBytes,
    required this.serverEndpoint,
    required this.expiresAt,
    this.conversationId,
    required this.lastCursor,
    this.failedOverAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<int>(id);
    map['oh_id'] = Variable<String>(ohId);
    map['keypair_bytes'] = Variable<Uint8List>(keypairBytes);
    map['server_endpoint'] = Variable<String>(serverEndpoint);
    map['expires_at'] = Variable<DateTime>(expiresAt);
    if (!nullToAbsent || conversationId != null) {
      map['channel_id'] = Variable<String>(conversationId);
    }
    map['last_cursor'] = Variable<int>(lastCursor);
    if (!nullToAbsent || failedOverAt != null) {
      map['failed_over_at'] = Variable<DateTime>(failedOverAt);
    }
    return map;
  }

  OutboundHandlesCompanion toCompanion(bool nullToAbsent) {
    return OutboundHandlesCompanion(
      id: Value(id),
      ohId: Value(ohId),
      keypairBytes: Value(keypairBytes),
      serverEndpoint: Value(serverEndpoint),
      expiresAt: Value(expiresAt),
      conversationId: conversationId == null && nullToAbsent
          ? const Value.absent()
          : Value(conversationId),
      lastCursor: Value(lastCursor),
      failedOverAt: failedOverAt == null && nullToAbsent
          ? const Value.absent()
          : Value(failedOverAt),
    );
  }

  factory OutboundHandle.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return OutboundHandle(
      id: serializer.fromJson<int>(json['id']),
      ohId: serializer.fromJson<String>(json['ohId']),
      keypairBytes: serializer.fromJson<Uint8List>(json['keypairBytes']),
      serverEndpoint: serializer.fromJson<String>(json['serverEndpoint']),
      expiresAt: serializer.fromJson<DateTime>(json['expiresAt']),
      conversationId: serializer.fromJson<String?>(json['conversationId']),
      lastCursor: serializer.fromJson<int>(json['lastCursor']),
      failedOverAt: serializer.fromJson<DateTime?>(json['failedOverAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<int>(id),
      'ohId': serializer.toJson<String>(ohId),
      'keypairBytes': serializer.toJson<Uint8List>(keypairBytes),
      'serverEndpoint': serializer.toJson<String>(serverEndpoint),
      'expiresAt': serializer.toJson<DateTime>(expiresAt),
      'conversationId': serializer.toJson<String?>(conversationId),
      'lastCursor': serializer.toJson<int>(lastCursor),
      'failedOverAt': serializer.toJson<DateTime?>(failedOverAt),
    };
  }

  OutboundHandle copyWith({
    int? id,
    String? ohId,
    Uint8List? keypairBytes,
    String? serverEndpoint,
    DateTime? expiresAt,
    Value<String?> conversationId = const Value.absent(),
    int? lastCursor,
    Value<DateTime?> failedOverAt = const Value.absent(),
  }) => OutboundHandle(
    id: id ?? this.id,
    ohId: ohId ?? this.ohId,
    keypairBytes: keypairBytes ?? this.keypairBytes,
    serverEndpoint: serverEndpoint ?? this.serverEndpoint,
    expiresAt: expiresAt ?? this.expiresAt,
    conversationId: conversationId.present
        ? conversationId.value
        : this.conversationId,
    lastCursor: lastCursor ?? this.lastCursor,
    failedOverAt: failedOverAt.present ? failedOverAt.value : this.failedOverAt,
  );
  OutboundHandle copyWithCompanion(OutboundHandlesCompanion data) {
    return OutboundHandle(
      id: data.id.present ? data.id.value : this.id,
      ohId: data.ohId.present ? data.ohId.value : this.ohId,
      keypairBytes: data.keypairBytes.present
          ? data.keypairBytes.value
          : this.keypairBytes,
      serverEndpoint: data.serverEndpoint.present
          ? data.serverEndpoint.value
          : this.serverEndpoint,
      expiresAt: data.expiresAt.present ? data.expiresAt.value : this.expiresAt,
      conversationId: data.conversationId.present
          ? data.conversationId.value
          : this.conversationId,
      lastCursor: data.lastCursor.present
          ? data.lastCursor.value
          : this.lastCursor,
      failedOverAt: data.failedOverAt.present
          ? data.failedOverAt.value
          : this.failedOverAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('OutboundHandle(')
          ..write('id: $id, ')
          ..write('ohId: $ohId, ')
          ..write('keypairBytes: $keypairBytes, ')
          ..write('serverEndpoint: $serverEndpoint, ')
          ..write('expiresAt: $expiresAt, ')
          ..write('conversationId: $conversationId, ')
          ..write('lastCursor: $lastCursor, ')
          ..write('failedOverAt: $failedOverAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    id,
    ohId,
    $driftBlobEquality.hash(keypairBytes),
    serverEndpoint,
    expiresAt,
    conversationId,
    lastCursor,
    failedOverAt,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is OutboundHandle &&
          other.id == this.id &&
          other.ohId == this.ohId &&
          $driftBlobEquality.equals(other.keypairBytes, this.keypairBytes) &&
          other.serverEndpoint == this.serverEndpoint &&
          other.expiresAt == this.expiresAt &&
          other.conversationId == this.conversationId &&
          other.lastCursor == this.lastCursor &&
          other.failedOverAt == this.failedOverAt);
}

class OutboundHandlesCompanion extends UpdateCompanion<OutboundHandle> {
  final Value<int> id;
  final Value<String> ohId;
  final Value<Uint8List> keypairBytes;
  final Value<String> serverEndpoint;
  final Value<DateTime> expiresAt;
  final Value<String?> conversationId;
  final Value<int> lastCursor;
  final Value<DateTime?> failedOverAt;
  const OutboundHandlesCompanion({
    this.id = const Value.absent(),
    this.ohId = const Value.absent(),
    this.keypairBytes = const Value.absent(),
    this.serverEndpoint = const Value.absent(),
    this.expiresAt = const Value.absent(),
    this.conversationId = const Value.absent(),
    this.lastCursor = const Value.absent(),
    this.failedOverAt = const Value.absent(),
  });
  OutboundHandlesCompanion.insert({
    this.id = const Value.absent(),
    required String ohId,
    required Uint8List keypairBytes,
    required String serverEndpoint,
    required DateTime expiresAt,
    this.conversationId = const Value.absent(),
    this.lastCursor = const Value.absent(),
    this.failedOverAt = const Value.absent(),
  }) : ohId = Value(ohId),
       keypairBytes = Value(keypairBytes),
       serverEndpoint = Value(serverEndpoint),
       expiresAt = Value(expiresAt);
  static Insertable<OutboundHandle> custom({
    Expression<int>? id,
    Expression<String>? ohId,
    Expression<Uint8List>? keypairBytes,
    Expression<String>? serverEndpoint,
    Expression<DateTime>? expiresAt,
    Expression<String>? conversationId,
    Expression<int>? lastCursor,
    Expression<DateTime>? failedOverAt,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (ohId != null) 'oh_id': ohId,
      if (keypairBytes != null) 'keypair_bytes': keypairBytes,
      if (serverEndpoint != null) 'server_endpoint': serverEndpoint,
      if (expiresAt != null) 'expires_at': expiresAt,
      if (conversationId != null) 'channel_id': conversationId,
      if (lastCursor != null) 'last_cursor': lastCursor,
      if (failedOverAt != null) 'failed_over_at': failedOverAt,
    });
  }

  OutboundHandlesCompanion copyWith({
    Value<int>? id,
    Value<String>? ohId,
    Value<Uint8List>? keypairBytes,
    Value<String>? serverEndpoint,
    Value<DateTime>? expiresAt,
    Value<String?>? conversationId,
    Value<int>? lastCursor,
    Value<DateTime?>? failedOverAt,
  }) {
    return OutboundHandlesCompanion(
      id: id ?? this.id,
      ohId: ohId ?? this.ohId,
      keypairBytes: keypairBytes ?? this.keypairBytes,
      serverEndpoint: serverEndpoint ?? this.serverEndpoint,
      expiresAt: expiresAt ?? this.expiresAt,
      conversationId: conversationId ?? this.conversationId,
      lastCursor: lastCursor ?? this.lastCursor,
      failedOverAt: failedOverAt ?? this.failedOverAt,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<int>(id.value);
    }
    if (ohId.present) {
      map['oh_id'] = Variable<String>(ohId.value);
    }
    if (keypairBytes.present) {
      map['keypair_bytes'] = Variable<Uint8List>(keypairBytes.value);
    }
    if (serverEndpoint.present) {
      map['server_endpoint'] = Variable<String>(serverEndpoint.value);
    }
    if (expiresAt.present) {
      map['expires_at'] = Variable<DateTime>(expiresAt.value);
    }
    if (conversationId.present) {
      map['channel_id'] = Variable<String>(conversationId.value);
    }
    if (lastCursor.present) {
      map['last_cursor'] = Variable<int>(lastCursor.value);
    }
    if (failedOverAt.present) {
      map['failed_over_at'] = Variable<DateTime>(failedOverAt.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('OutboundHandlesCompanion(')
          ..write('id: $id, ')
          ..write('ohId: $ohId, ')
          ..write('keypairBytes: $keypairBytes, ')
          ..write('serverEndpoint: $serverEndpoint, ')
          ..write('expiresAt: $expiresAt, ')
          ..write('conversationId: $conversationId, ')
          ..write('lastCursor: $lastCursor, ')
          ..write('failedOverAt: $failedOverAt')
          ..write(')'))
        .toString();
  }
}

class $SessionTagsTable extends SessionTags
    with TableInfo<$SessionTagsTable, SessionTag> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $SessionTagsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _tagMeta = const VerificationMeta('tag');
  @override
  late final GeneratedColumn<String> tag = GeneratedColumn<String>(
    'tag',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _conversationIdMeta = const VerificationMeta(
    'conversationId',
  );
  @override
  late final GeneratedColumn<String> conversationId = GeneratedColumn<String>(
    'channel_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'REFERENCES channels (uuid)',
    ),
  );
  static const VerificationMeta _createdAtMeta = const VerificationMeta(
    'createdAt',
  );
  @override
  late final GeneratedColumn<DateTime> createdAt = GeneratedColumn<DateTime>(
    'created_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [tag, conversationId, createdAt];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'session_tags';
  @override
  VerificationContext validateIntegrity(
    Insertable<SessionTag> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('tag')) {
      context.handle(
        _tagMeta,
        tag.isAcceptableOrUnknown(data['tag']!, _tagMeta),
      );
    } else if (isInserting) {
      context.missing(_tagMeta);
    }
    if (data.containsKey('channel_id')) {
      context.handle(
        _conversationIdMeta,
        conversationId.isAcceptableOrUnknown(
          data['channel_id']!,
          _conversationIdMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_conversationIdMeta);
    }
    if (data.containsKey('created_at')) {
      context.handle(
        _createdAtMeta,
        createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta),
      );
    } else if (isInserting) {
      context.missing(_createdAtMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {tag};
  @override
  SessionTag map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return SessionTag(
      tag: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}tag'],
      )!,
      conversationId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}channel_id'],
      )!,
      createdAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}created_at'],
      )!,
    );
  }

  @override
  $SessionTagsTable createAlias(String alias) {
    return $SessionTagsTable(attachedDatabase, alias);
  }
}

class SessionTag extends DataClass implements Insertable<SessionTag> {
  final String tag;
  final String conversationId;
  final DateTime createdAt;
  const SessionTag({
    required this.tag,
    required this.conversationId,
    required this.createdAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['tag'] = Variable<String>(tag);
    map['channel_id'] = Variable<String>(conversationId);
    map['created_at'] = Variable<DateTime>(createdAt);
    return map;
  }

  SessionTagsCompanion toCompanion(bool nullToAbsent) {
    return SessionTagsCompanion(
      tag: Value(tag),
      conversationId: Value(conversationId),
      createdAt: Value(createdAt),
    );
  }

  factory SessionTag.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return SessionTag(
      tag: serializer.fromJson<String>(json['tag']),
      conversationId: serializer.fromJson<String>(json['conversationId']),
      createdAt: serializer.fromJson<DateTime>(json['createdAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'tag': serializer.toJson<String>(tag),
      'conversationId': serializer.toJson<String>(conversationId),
      'createdAt': serializer.toJson<DateTime>(createdAt),
    };
  }

  SessionTag copyWith({
    String? tag,
    String? conversationId,
    DateTime? createdAt,
  }) => SessionTag(
    tag: tag ?? this.tag,
    conversationId: conversationId ?? this.conversationId,
    createdAt: createdAt ?? this.createdAt,
  );
  SessionTag copyWithCompanion(SessionTagsCompanion data) {
    return SessionTag(
      tag: data.tag.present ? data.tag.value : this.tag,
      conversationId: data.conversationId.present
          ? data.conversationId.value
          : this.conversationId,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('SessionTag(')
          ..write('tag: $tag, ')
          ..write('conversationId: $conversationId, ')
          ..write('createdAt: $createdAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(tag, conversationId, createdAt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is SessionTag &&
          other.tag == this.tag &&
          other.conversationId == this.conversationId &&
          other.createdAt == this.createdAt);
}

class SessionTagsCompanion extends UpdateCompanion<SessionTag> {
  final Value<String> tag;
  final Value<String> conversationId;
  final Value<DateTime> createdAt;
  final Value<int> rowid;
  const SessionTagsCompanion({
    this.tag = const Value.absent(),
    this.conversationId = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  SessionTagsCompanion.insert({
    required String tag,
    required String conversationId,
    required DateTime createdAt,
    this.rowid = const Value.absent(),
  }) : tag = Value(tag),
       conversationId = Value(conversationId),
       createdAt = Value(createdAt);
  static Insertable<SessionTag> custom({
    Expression<String>? tag,
    Expression<String>? conversationId,
    Expression<DateTime>? createdAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (tag != null) 'tag': tag,
      if (conversationId != null) 'channel_id': conversationId,
      if (createdAt != null) 'created_at': createdAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  SessionTagsCompanion copyWith({
    Value<String>? tag,
    Value<String>? conversationId,
    Value<DateTime>? createdAt,
    Value<int>? rowid,
  }) {
    return SessionTagsCompanion(
      tag: tag ?? this.tag,
      conversationId: conversationId ?? this.conversationId,
      createdAt: createdAt ?? this.createdAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (tag.present) {
      map['tag'] = Variable<String>(tag.value);
    }
    if (conversationId.present) {
      map['channel_id'] = Variable<String>(conversationId.value);
    }
    if (createdAt.present) {
      map['created_at'] = Variable<DateTime>(createdAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('SessionTagsCompanion(')
          ..write('tag: $tag, ')
          ..write('conversationId: $conversationId, ')
          ..write('createdAt: $createdAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $NodeScoresTable extends NodeScores
    with TableInfo<$NodeScoresTable, NodeScoreRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $NodeScoresTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _nodeIdMeta = const VerificationMeta('nodeId');
  @override
  late final GeneratedColumn<String> nodeId = GeneratedColumn<String>(
    'node_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _successCountMeta = const VerificationMeta(
    'successCount',
  );
  @override
  late final GeneratedColumn<int> successCount = GeneratedColumn<int>(
    'success_count',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _failureCountMeta = const VerificationMeta(
    'failureCount',
  );
  @override
  late final GeneratedColumn<int> failureCount = GeneratedColumn<int>(
    'failure_count',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _avgLatencyMsMeta = const VerificationMeta(
    'avgLatencyMs',
  );
  @override
  late final GeneratedColumn<int> avgLatencyMs = GeneratedColumn<int>(
    'avg_latency_ms',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _lastUpdatedMeta = const VerificationMeta(
    'lastUpdated',
  );
  @override
  late final GeneratedColumn<DateTime> lastUpdated = GeneratedColumn<DateTime>(
    'last_updated',
    aliasedName,
    true,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: false,
  );
  @override
  List<GeneratedColumn> get $columns => [
    nodeId,
    successCount,
    failureCount,
    avgLatencyMs,
    lastUpdated,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'node_scores';
  @override
  VerificationContext validateIntegrity(
    Insertable<NodeScoreRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('node_id')) {
      context.handle(
        _nodeIdMeta,
        nodeId.isAcceptableOrUnknown(data['node_id']!, _nodeIdMeta),
      );
    } else if (isInserting) {
      context.missing(_nodeIdMeta);
    }
    if (data.containsKey('success_count')) {
      context.handle(
        _successCountMeta,
        successCount.isAcceptableOrUnknown(
          data['success_count']!,
          _successCountMeta,
        ),
      );
    }
    if (data.containsKey('failure_count')) {
      context.handle(
        _failureCountMeta,
        failureCount.isAcceptableOrUnknown(
          data['failure_count']!,
          _failureCountMeta,
        ),
      );
    }
    if (data.containsKey('avg_latency_ms')) {
      context.handle(
        _avgLatencyMsMeta,
        avgLatencyMs.isAcceptableOrUnknown(
          data['avg_latency_ms']!,
          _avgLatencyMsMeta,
        ),
      );
    }
    if (data.containsKey('last_updated')) {
      context.handle(
        _lastUpdatedMeta,
        lastUpdated.isAcceptableOrUnknown(
          data['last_updated']!,
          _lastUpdatedMeta,
        ),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {nodeId};
  @override
  NodeScoreRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return NodeScoreRow(
      nodeId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}node_id'],
      )!,
      successCount: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}success_count'],
      )!,
      failureCount: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}failure_count'],
      )!,
      avgLatencyMs: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}avg_latency_ms'],
      )!,
      lastUpdated: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}last_updated'],
      ),
    );
  }

  @override
  $NodeScoresTable createAlias(String alias) {
    return $NodeScoresTable(attachedDatabase, alias);
  }
}

class NodeScoreRow extends DataClass implements Insertable<NodeScoreRow> {
  final String nodeId;
  final int successCount;
  final int failureCount;
  final int avgLatencyMs;
  final DateTime? lastUpdated;
  const NodeScoreRow({
    required this.nodeId,
    required this.successCount,
    required this.failureCount,
    required this.avgLatencyMs,
    this.lastUpdated,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['node_id'] = Variable<String>(nodeId);
    map['success_count'] = Variable<int>(successCount);
    map['failure_count'] = Variable<int>(failureCount);
    map['avg_latency_ms'] = Variable<int>(avgLatencyMs);
    if (!nullToAbsent || lastUpdated != null) {
      map['last_updated'] = Variable<DateTime>(lastUpdated);
    }
    return map;
  }

  NodeScoresCompanion toCompanion(bool nullToAbsent) {
    return NodeScoresCompanion(
      nodeId: Value(nodeId),
      successCount: Value(successCount),
      failureCount: Value(failureCount),
      avgLatencyMs: Value(avgLatencyMs),
      lastUpdated: lastUpdated == null && nullToAbsent
          ? const Value.absent()
          : Value(lastUpdated),
    );
  }

  factory NodeScoreRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return NodeScoreRow(
      nodeId: serializer.fromJson<String>(json['nodeId']),
      successCount: serializer.fromJson<int>(json['successCount']),
      failureCount: serializer.fromJson<int>(json['failureCount']),
      avgLatencyMs: serializer.fromJson<int>(json['avgLatencyMs']),
      lastUpdated: serializer.fromJson<DateTime?>(json['lastUpdated']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'nodeId': serializer.toJson<String>(nodeId),
      'successCount': serializer.toJson<int>(successCount),
      'failureCount': serializer.toJson<int>(failureCount),
      'avgLatencyMs': serializer.toJson<int>(avgLatencyMs),
      'lastUpdated': serializer.toJson<DateTime?>(lastUpdated),
    };
  }

  NodeScoreRow copyWith({
    String? nodeId,
    int? successCount,
    int? failureCount,
    int? avgLatencyMs,
    Value<DateTime?> lastUpdated = const Value.absent(),
  }) => NodeScoreRow(
    nodeId: nodeId ?? this.nodeId,
    successCount: successCount ?? this.successCount,
    failureCount: failureCount ?? this.failureCount,
    avgLatencyMs: avgLatencyMs ?? this.avgLatencyMs,
    lastUpdated: lastUpdated.present ? lastUpdated.value : this.lastUpdated,
  );
  NodeScoreRow copyWithCompanion(NodeScoresCompanion data) {
    return NodeScoreRow(
      nodeId: data.nodeId.present ? data.nodeId.value : this.nodeId,
      successCount: data.successCount.present
          ? data.successCount.value
          : this.successCount,
      failureCount: data.failureCount.present
          ? data.failureCount.value
          : this.failureCount,
      avgLatencyMs: data.avgLatencyMs.present
          ? data.avgLatencyMs.value
          : this.avgLatencyMs,
      lastUpdated: data.lastUpdated.present
          ? data.lastUpdated.value
          : this.lastUpdated,
    );
  }

  @override
  String toString() {
    return (StringBuffer('NodeScoreRow(')
          ..write('nodeId: $nodeId, ')
          ..write('successCount: $successCount, ')
          ..write('failureCount: $failureCount, ')
          ..write('avgLatencyMs: $avgLatencyMs, ')
          ..write('lastUpdated: $lastUpdated')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    nodeId,
    successCount,
    failureCount,
    avgLatencyMs,
    lastUpdated,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is NodeScoreRow &&
          other.nodeId == this.nodeId &&
          other.successCount == this.successCount &&
          other.failureCount == this.failureCount &&
          other.avgLatencyMs == this.avgLatencyMs &&
          other.lastUpdated == this.lastUpdated);
}

class NodeScoresCompanion extends UpdateCompanion<NodeScoreRow> {
  final Value<String> nodeId;
  final Value<int> successCount;
  final Value<int> failureCount;
  final Value<int> avgLatencyMs;
  final Value<DateTime?> lastUpdated;
  final Value<int> rowid;
  const NodeScoresCompanion({
    this.nodeId = const Value.absent(),
    this.successCount = const Value.absent(),
    this.failureCount = const Value.absent(),
    this.avgLatencyMs = const Value.absent(),
    this.lastUpdated = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  NodeScoresCompanion.insert({
    required String nodeId,
    this.successCount = const Value.absent(),
    this.failureCount = const Value.absent(),
    this.avgLatencyMs = const Value.absent(),
    this.lastUpdated = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : nodeId = Value(nodeId);
  static Insertable<NodeScoreRow> custom({
    Expression<String>? nodeId,
    Expression<int>? successCount,
    Expression<int>? failureCount,
    Expression<int>? avgLatencyMs,
    Expression<DateTime>? lastUpdated,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (nodeId != null) 'node_id': nodeId,
      if (successCount != null) 'success_count': successCount,
      if (failureCount != null) 'failure_count': failureCount,
      if (avgLatencyMs != null) 'avg_latency_ms': avgLatencyMs,
      if (lastUpdated != null) 'last_updated': lastUpdated,
      if (rowid != null) 'rowid': rowid,
    });
  }

  NodeScoresCompanion copyWith({
    Value<String>? nodeId,
    Value<int>? successCount,
    Value<int>? failureCount,
    Value<int>? avgLatencyMs,
    Value<DateTime?>? lastUpdated,
    Value<int>? rowid,
  }) {
    return NodeScoresCompanion(
      nodeId: nodeId ?? this.nodeId,
      successCount: successCount ?? this.successCount,
      failureCount: failureCount ?? this.failureCount,
      avgLatencyMs: avgLatencyMs ?? this.avgLatencyMs,
      lastUpdated: lastUpdated ?? this.lastUpdated,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (nodeId.present) {
      map['node_id'] = Variable<String>(nodeId.value);
    }
    if (successCount.present) {
      map['success_count'] = Variable<int>(successCount.value);
    }
    if (failureCount.present) {
      map['failure_count'] = Variable<int>(failureCount.value);
    }
    if (avgLatencyMs.present) {
      map['avg_latency_ms'] = Variable<int>(avgLatencyMs.value);
    }
    if (lastUpdated.present) {
      map['last_updated'] = Variable<DateTime>(lastUpdated.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('NodeScoresCompanion(')
          ..write('nodeId: $nodeId, ')
          ..write('successCount: $successCount, ')
          ..write('failureCount: $failureCount, ')
          ..write('avgLatencyMs: $avgLatencyMs, ')
          ..write('lastUpdated: $lastUpdated, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $GroupChannelsTable extends GroupChannels
    with TableInfo<$GroupChannelsTable, GroupChannelRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $GroupChannelsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _groupIdMeta = const VerificationMeta(
    'groupId',
  );
  @override
  late final GeneratedColumn<String> groupId = GeneratedColumn<String>(
    'group_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _labelMeta = const VerificationMeta('label');
  @override
  late final GeneratedColumn<String> label = GeneratedColumn<String>(
    'label',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _isAdminMeta = const VerificationMeta(
    'isAdmin',
  );
  @override
  late final GeneratedColumn<bool> isAdmin = GeneratedColumn<bool>(
    'is_admin',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("is_admin" IN (0, 1))',
    ),
    defaultValue: const Constant(false),
  );
  static const VerificationMeta _myMemberIdMeta = const VerificationMeta(
    'myMemberId',
  );
  @override
  late final GeneratedColumn<String> myMemberId = GeneratedColumn<String>(
    'my_member_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _mySignSeedMeta = const VerificationMeta(
    'mySignSeed',
  );
  @override
  late final GeneratedColumn<String> mySignSeed = GeneratedColumn<String>(
    'my_sign_seed',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _myX25519PrivMeta = const VerificationMeta(
    'myX25519Priv',
  );
  @override
  late final GeneratedColumn<String> myX25519Priv = GeneratedColumn<String>(
    'my_x25519_priv',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _keyEpochMeta = const VerificationMeta(
    'keyEpoch',
  );
  @override
  late final GeneratedColumn<int> keyEpoch = GeneratedColumn<int>(
    'key_epoch',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _cryptoStateMeta = const VerificationMeta(
    'cryptoState',
  );
  @override
  late final GeneratedColumn<String> cryptoState = GeneratedColumn<String>(
    'crypto_state',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _pendingRotationsMeta = const VerificationMeta(
    'pendingRotations',
  );
  @override
  late final GeneratedColumn<String> pendingRotations = GeneratedColumn<String>(
    'pending_rotations',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _createdAtMeta = const VerificationMeta(
    'createdAt',
  );
  @override
  late final GeneratedColumn<DateTime> createdAt = GeneratedColumn<DateTime>(
    'created_at',
    aliasedName,
    true,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _secondAdminSuggestedMeta =
      const VerificationMeta('secondAdminSuggested');
  @override
  late final GeneratedColumn<bool> secondAdminSuggested = GeneratedColumn<bool>(
    'second_admin_suggested',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("second_admin_suggested" IN (0, 1))',
    ),
    defaultValue: const Constant(false),
  );
  static const VerificationMeta _isOutMeta = const VerificationMeta('isOut');
  @override
  late final GeneratedColumn<bool> isOut = GeneratedColumn<bool>(
    'is_out',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("is_out" IN (0, 1))',
    ),
    defaultValue: const Constant(false),
  );
  static const VerificationMeta _hasQueuedMeta = const VerificationMeta(
    'hasQueued',
  );
  @override
  late final GeneratedColumn<bool> hasQueued = GeneratedColumn<bool>(
    'has_queued',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("has_queued" IN (0, 1))',
    ),
    defaultValue: const Constant(false),
  );
  static const VerificationMeta _behindMeta = const VerificationMeta('behind');
  @override
  late final GeneratedColumn<String> behind = GeneratedColumn<String>(
    'behind',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _inviterIdMeta = const VerificationMeta(
    'inviterId',
  );
  @override
  late final GeneratedColumn<String> inviterId = GeneratedColumn<String>(
    'inviter_id',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _inviterChannelMeta = const VerificationMeta(
    'inviterChannel',
  );
  @override
  late final GeneratedColumn<String> inviterChannel = GeneratedColumn<String>(
    'inviter_channel',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  @override
  List<GeneratedColumn> get $columns => [
    groupId,
    label,
    isAdmin,
    myMemberId,
    mySignSeed,
    myX25519Priv,
    keyEpoch,
    cryptoState,
    pendingRotations,
    createdAt,
    secondAdminSuggested,
    isOut,
    hasQueued,
    behind,
    inviterId,
    inviterChannel,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'group_channels';
  @override
  VerificationContext validateIntegrity(
    Insertable<GroupChannelRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('group_id')) {
      context.handle(
        _groupIdMeta,
        groupId.isAcceptableOrUnknown(data['group_id']!, _groupIdMeta),
      );
    } else if (isInserting) {
      context.missing(_groupIdMeta);
    }
    if (data.containsKey('label')) {
      context.handle(
        _labelMeta,
        label.isAcceptableOrUnknown(data['label']!, _labelMeta),
      );
    } else if (isInserting) {
      context.missing(_labelMeta);
    }
    if (data.containsKey('is_admin')) {
      context.handle(
        _isAdminMeta,
        isAdmin.isAcceptableOrUnknown(data['is_admin']!, _isAdminMeta),
      );
    }
    if (data.containsKey('my_member_id')) {
      context.handle(
        _myMemberIdMeta,
        myMemberId.isAcceptableOrUnknown(
          data['my_member_id']!,
          _myMemberIdMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_myMemberIdMeta);
    }
    if (data.containsKey('my_sign_seed')) {
      context.handle(
        _mySignSeedMeta,
        mySignSeed.isAcceptableOrUnknown(
          data['my_sign_seed']!,
          _mySignSeedMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_mySignSeedMeta);
    }
    if (data.containsKey('my_x25519_priv')) {
      context.handle(
        _myX25519PrivMeta,
        myX25519Priv.isAcceptableOrUnknown(
          data['my_x25519_priv']!,
          _myX25519PrivMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_myX25519PrivMeta);
    }
    if (data.containsKey('key_epoch')) {
      context.handle(
        _keyEpochMeta,
        keyEpoch.isAcceptableOrUnknown(data['key_epoch']!, _keyEpochMeta),
      );
    }
    if (data.containsKey('crypto_state')) {
      context.handle(
        _cryptoStateMeta,
        cryptoState.isAcceptableOrUnknown(
          data['crypto_state']!,
          _cryptoStateMeta,
        ),
      );
    }
    if (data.containsKey('pending_rotations')) {
      context.handle(
        _pendingRotationsMeta,
        pendingRotations.isAcceptableOrUnknown(
          data['pending_rotations']!,
          _pendingRotationsMeta,
        ),
      );
    }
    if (data.containsKey('created_at')) {
      context.handle(
        _createdAtMeta,
        createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta),
      );
    }
    if (data.containsKey('second_admin_suggested')) {
      context.handle(
        _secondAdminSuggestedMeta,
        secondAdminSuggested.isAcceptableOrUnknown(
          data['second_admin_suggested']!,
          _secondAdminSuggestedMeta,
        ),
      );
    }
    if (data.containsKey('is_out')) {
      context.handle(
        _isOutMeta,
        isOut.isAcceptableOrUnknown(data['is_out']!, _isOutMeta),
      );
    }
    if (data.containsKey('has_queued')) {
      context.handle(
        _hasQueuedMeta,
        hasQueued.isAcceptableOrUnknown(data['has_queued']!, _hasQueuedMeta),
      );
    }
    if (data.containsKey('behind')) {
      context.handle(
        _behindMeta,
        behind.isAcceptableOrUnknown(data['behind']!, _behindMeta),
      );
    }
    if (data.containsKey('inviter_id')) {
      context.handle(
        _inviterIdMeta,
        inviterId.isAcceptableOrUnknown(data['inviter_id']!, _inviterIdMeta),
      );
    }
    if (data.containsKey('inviter_channel')) {
      context.handle(
        _inviterChannelMeta,
        inviterChannel.isAcceptableOrUnknown(
          data['inviter_channel']!,
          _inviterChannelMeta,
        ),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {groupId};
  @override
  GroupChannelRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return GroupChannelRow(
      groupId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}group_id'],
      )!,
      label: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}label'],
      )!,
      isAdmin: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}is_admin'],
      )!,
      myMemberId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}my_member_id'],
      )!,
      mySignSeed: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}my_sign_seed'],
      )!,
      myX25519Priv: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}my_x25519_priv'],
      )!,
      keyEpoch: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}key_epoch'],
      )!,
      cryptoState: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}crypto_state'],
      ),
      pendingRotations: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}pending_rotations'],
      ),
      createdAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}created_at'],
      ),
      secondAdminSuggested: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}second_admin_suggested'],
      )!,
      isOut: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}is_out'],
      )!,
      hasQueued: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}has_queued'],
      )!,
      behind: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}behind'],
      ),
      inviterId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}inviter_id'],
      ),
      inviterChannel: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}inviter_channel'],
      ),
    );
  }

  @override
  $GroupChannelsTable createAlias(String alias) {
    return $GroupChannelsTable(attachedDatabase, alias);
  }
}

class GroupChannelRow extends DataClass implements Insertable<GroupChannelRow> {
  final String groupId;
  final String label;
  final bool isAdmin;
  final String myMemberId;
  final String mySignSeed;
  final String myX25519Priv;
  final int keyEpoch;
  final String? cryptoState;
  final String? pendingRotations;
  final DateTime? createdAt;
  final bool secondAdminSuggested;
  final bool isOut;
  final bool hasQueued;
  final String? behind;
  final String? inviterId;
  final String? inviterChannel;
  const GroupChannelRow({
    required this.groupId,
    required this.label,
    required this.isAdmin,
    required this.myMemberId,
    required this.mySignSeed,
    required this.myX25519Priv,
    required this.keyEpoch,
    this.cryptoState,
    this.pendingRotations,
    this.createdAt,
    required this.secondAdminSuggested,
    required this.isOut,
    required this.hasQueued,
    this.behind,
    this.inviterId,
    this.inviterChannel,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['group_id'] = Variable<String>(groupId);
    map['label'] = Variable<String>(label);
    map['is_admin'] = Variable<bool>(isAdmin);
    map['my_member_id'] = Variable<String>(myMemberId);
    map['my_sign_seed'] = Variable<String>(mySignSeed);
    map['my_x25519_priv'] = Variable<String>(myX25519Priv);
    map['key_epoch'] = Variable<int>(keyEpoch);
    if (!nullToAbsent || cryptoState != null) {
      map['crypto_state'] = Variable<String>(cryptoState);
    }
    if (!nullToAbsent || pendingRotations != null) {
      map['pending_rotations'] = Variable<String>(pendingRotations);
    }
    if (!nullToAbsent || createdAt != null) {
      map['created_at'] = Variable<DateTime>(createdAt);
    }
    map['second_admin_suggested'] = Variable<bool>(secondAdminSuggested);
    map['is_out'] = Variable<bool>(isOut);
    map['has_queued'] = Variable<bool>(hasQueued);
    if (!nullToAbsent || behind != null) {
      map['behind'] = Variable<String>(behind);
    }
    if (!nullToAbsent || inviterId != null) {
      map['inviter_id'] = Variable<String>(inviterId);
    }
    if (!nullToAbsent || inviterChannel != null) {
      map['inviter_channel'] = Variable<String>(inviterChannel);
    }
    return map;
  }

  GroupChannelsCompanion toCompanion(bool nullToAbsent) {
    return GroupChannelsCompanion(
      groupId: Value(groupId),
      label: Value(label),
      isAdmin: Value(isAdmin),
      myMemberId: Value(myMemberId),
      mySignSeed: Value(mySignSeed),
      myX25519Priv: Value(myX25519Priv),
      keyEpoch: Value(keyEpoch),
      cryptoState: cryptoState == null && nullToAbsent
          ? const Value.absent()
          : Value(cryptoState),
      pendingRotations: pendingRotations == null && nullToAbsent
          ? const Value.absent()
          : Value(pendingRotations),
      createdAt: createdAt == null && nullToAbsent
          ? const Value.absent()
          : Value(createdAt),
      secondAdminSuggested: Value(secondAdminSuggested),
      isOut: Value(isOut),
      hasQueued: Value(hasQueued),
      behind: behind == null && nullToAbsent
          ? const Value.absent()
          : Value(behind),
      inviterId: inviterId == null && nullToAbsent
          ? const Value.absent()
          : Value(inviterId),
      inviterChannel: inviterChannel == null && nullToAbsent
          ? const Value.absent()
          : Value(inviterChannel),
    );
  }

  factory GroupChannelRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return GroupChannelRow(
      groupId: serializer.fromJson<String>(json['groupId']),
      label: serializer.fromJson<String>(json['label']),
      isAdmin: serializer.fromJson<bool>(json['isAdmin']),
      myMemberId: serializer.fromJson<String>(json['myMemberId']),
      mySignSeed: serializer.fromJson<String>(json['mySignSeed']),
      myX25519Priv: serializer.fromJson<String>(json['myX25519Priv']),
      keyEpoch: serializer.fromJson<int>(json['keyEpoch']),
      cryptoState: serializer.fromJson<String?>(json['cryptoState']),
      pendingRotations: serializer.fromJson<String?>(json['pendingRotations']),
      createdAt: serializer.fromJson<DateTime?>(json['createdAt']),
      secondAdminSuggested: serializer.fromJson<bool>(
        json['secondAdminSuggested'],
      ),
      isOut: serializer.fromJson<bool>(json['isOut']),
      hasQueued: serializer.fromJson<bool>(json['hasQueued']),
      behind: serializer.fromJson<String?>(json['behind']),
      inviterId: serializer.fromJson<String?>(json['inviterId']),
      inviterChannel: serializer.fromJson<String?>(json['inviterChannel']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'groupId': serializer.toJson<String>(groupId),
      'label': serializer.toJson<String>(label),
      'isAdmin': serializer.toJson<bool>(isAdmin),
      'myMemberId': serializer.toJson<String>(myMemberId),
      'mySignSeed': serializer.toJson<String>(mySignSeed),
      'myX25519Priv': serializer.toJson<String>(myX25519Priv),
      'keyEpoch': serializer.toJson<int>(keyEpoch),
      'cryptoState': serializer.toJson<String?>(cryptoState),
      'pendingRotations': serializer.toJson<String?>(pendingRotations),
      'createdAt': serializer.toJson<DateTime?>(createdAt),
      'secondAdminSuggested': serializer.toJson<bool>(secondAdminSuggested),
      'isOut': serializer.toJson<bool>(isOut),
      'hasQueued': serializer.toJson<bool>(hasQueued),
      'behind': serializer.toJson<String?>(behind),
      'inviterId': serializer.toJson<String?>(inviterId),
      'inviterChannel': serializer.toJson<String?>(inviterChannel),
    };
  }

  GroupChannelRow copyWith({
    String? groupId,
    String? label,
    bool? isAdmin,
    String? myMemberId,
    String? mySignSeed,
    String? myX25519Priv,
    int? keyEpoch,
    Value<String?> cryptoState = const Value.absent(),
    Value<String?> pendingRotations = const Value.absent(),
    Value<DateTime?> createdAt = const Value.absent(),
    bool? secondAdminSuggested,
    bool? isOut,
    bool? hasQueued,
    Value<String?> behind = const Value.absent(),
    Value<String?> inviterId = const Value.absent(),
    Value<String?> inviterChannel = const Value.absent(),
  }) => GroupChannelRow(
    groupId: groupId ?? this.groupId,
    label: label ?? this.label,
    isAdmin: isAdmin ?? this.isAdmin,
    myMemberId: myMemberId ?? this.myMemberId,
    mySignSeed: mySignSeed ?? this.mySignSeed,
    myX25519Priv: myX25519Priv ?? this.myX25519Priv,
    keyEpoch: keyEpoch ?? this.keyEpoch,
    cryptoState: cryptoState.present ? cryptoState.value : this.cryptoState,
    pendingRotations: pendingRotations.present
        ? pendingRotations.value
        : this.pendingRotations,
    createdAt: createdAt.present ? createdAt.value : this.createdAt,
    secondAdminSuggested: secondAdminSuggested ?? this.secondAdminSuggested,
    isOut: isOut ?? this.isOut,
    hasQueued: hasQueued ?? this.hasQueued,
    behind: behind.present ? behind.value : this.behind,
    inviterId: inviterId.present ? inviterId.value : this.inviterId,
    inviterChannel: inviterChannel.present
        ? inviterChannel.value
        : this.inviterChannel,
  );
  GroupChannelRow copyWithCompanion(GroupChannelsCompanion data) {
    return GroupChannelRow(
      groupId: data.groupId.present ? data.groupId.value : this.groupId,
      label: data.label.present ? data.label.value : this.label,
      isAdmin: data.isAdmin.present ? data.isAdmin.value : this.isAdmin,
      myMemberId: data.myMemberId.present
          ? data.myMemberId.value
          : this.myMemberId,
      mySignSeed: data.mySignSeed.present
          ? data.mySignSeed.value
          : this.mySignSeed,
      myX25519Priv: data.myX25519Priv.present
          ? data.myX25519Priv.value
          : this.myX25519Priv,
      keyEpoch: data.keyEpoch.present ? data.keyEpoch.value : this.keyEpoch,
      cryptoState: data.cryptoState.present
          ? data.cryptoState.value
          : this.cryptoState,
      pendingRotations: data.pendingRotations.present
          ? data.pendingRotations.value
          : this.pendingRotations,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
      secondAdminSuggested: data.secondAdminSuggested.present
          ? data.secondAdminSuggested.value
          : this.secondAdminSuggested,
      isOut: data.isOut.present ? data.isOut.value : this.isOut,
      hasQueued: data.hasQueued.present ? data.hasQueued.value : this.hasQueued,
      behind: data.behind.present ? data.behind.value : this.behind,
      inviterId: data.inviterId.present ? data.inviterId.value : this.inviterId,
      inviterChannel: data.inviterChannel.present
          ? data.inviterChannel.value
          : this.inviterChannel,
    );
  }

  @override
  String toString() {
    return (StringBuffer('GroupChannelRow(')
          ..write('groupId: $groupId, ')
          ..write('label: $label, ')
          ..write('isAdmin: $isAdmin, ')
          ..write('myMemberId: $myMemberId, ')
          ..write('mySignSeed: $mySignSeed, ')
          ..write('myX25519Priv: $myX25519Priv, ')
          ..write('keyEpoch: $keyEpoch, ')
          ..write('cryptoState: $cryptoState, ')
          ..write('pendingRotations: $pendingRotations, ')
          ..write('createdAt: $createdAt, ')
          ..write('secondAdminSuggested: $secondAdminSuggested, ')
          ..write('isOut: $isOut, ')
          ..write('hasQueued: $hasQueued, ')
          ..write('behind: $behind, ')
          ..write('inviterId: $inviterId, ')
          ..write('inviterChannel: $inviterChannel')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    groupId,
    label,
    isAdmin,
    myMemberId,
    mySignSeed,
    myX25519Priv,
    keyEpoch,
    cryptoState,
    pendingRotations,
    createdAt,
    secondAdminSuggested,
    isOut,
    hasQueued,
    behind,
    inviterId,
    inviterChannel,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is GroupChannelRow &&
          other.groupId == this.groupId &&
          other.label == this.label &&
          other.isAdmin == this.isAdmin &&
          other.myMemberId == this.myMemberId &&
          other.mySignSeed == this.mySignSeed &&
          other.myX25519Priv == this.myX25519Priv &&
          other.keyEpoch == this.keyEpoch &&
          other.cryptoState == this.cryptoState &&
          other.pendingRotations == this.pendingRotations &&
          other.createdAt == this.createdAt &&
          other.secondAdminSuggested == this.secondAdminSuggested &&
          other.isOut == this.isOut &&
          other.hasQueued == this.hasQueued &&
          other.behind == this.behind &&
          other.inviterId == this.inviterId &&
          other.inviterChannel == this.inviterChannel);
}

class GroupChannelsCompanion extends UpdateCompanion<GroupChannelRow> {
  final Value<String> groupId;
  final Value<String> label;
  final Value<bool> isAdmin;
  final Value<String> myMemberId;
  final Value<String> mySignSeed;
  final Value<String> myX25519Priv;
  final Value<int> keyEpoch;
  final Value<String?> cryptoState;
  final Value<String?> pendingRotations;
  final Value<DateTime?> createdAt;
  final Value<bool> secondAdminSuggested;
  final Value<bool> isOut;
  final Value<bool> hasQueued;
  final Value<String?> behind;
  final Value<String?> inviterId;
  final Value<String?> inviterChannel;
  final Value<int> rowid;
  const GroupChannelsCompanion({
    this.groupId = const Value.absent(),
    this.label = const Value.absent(),
    this.isAdmin = const Value.absent(),
    this.myMemberId = const Value.absent(),
    this.mySignSeed = const Value.absent(),
    this.myX25519Priv = const Value.absent(),
    this.keyEpoch = const Value.absent(),
    this.cryptoState = const Value.absent(),
    this.pendingRotations = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.secondAdminSuggested = const Value.absent(),
    this.isOut = const Value.absent(),
    this.hasQueued = const Value.absent(),
    this.behind = const Value.absent(),
    this.inviterId = const Value.absent(),
    this.inviterChannel = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  GroupChannelsCompanion.insert({
    required String groupId,
    required String label,
    this.isAdmin = const Value.absent(),
    required String myMemberId,
    required String mySignSeed,
    required String myX25519Priv,
    this.keyEpoch = const Value.absent(),
    this.cryptoState = const Value.absent(),
    this.pendingRotations = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.secondAdminSuggested = const Value.absent(),
    this.isOut = const Value.absent(),
    this.hasQueued = const Value.absent(),
    this.behind = const Value.absent(),
    this.inviterId = const Value.absent(),
    this.inviterChannel = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : groupId = Value(groupId),
       label = Value(label),
       myMemberId = Value(myMemberId),
       mySignSeed = Value(mySignSeed),
       myX25519Priv = Value(myX25519Priv);
  static Insertable<GroupChannelRow> custom({
    Expression<String>? groupId,
    Expression<String>? label,
    Expression<bool>? isAdmin,
    Expression<String>? myMemberId,
    Expression<String>? mySignSeed,
    Expression<String>? myX25519Priv,
    Expression<int>? keyEpoch,
    Expression<String>? cryptoState,
    Expression<String>? pendingRotations,
    Expression<DateTime>? createdAt,
    Expression<bool>? secondAdminSuggested,
    Expression<bool>? isOut,
    Expression<bool>? hasQueued,
    Expression<String>? behind,
    Expression<String>? inviterId,
    Expression<String>? inviterChannel,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (groupId != null) 'group_id': groupId,
      if (label != null) 'label': label,
      if (isAdmin != null) 'is_admin': isAdmin,
      if (myMemberId != null) 'my_member_id': myMemberId,
      if (mySignSeed != null) 'my_sign_seed': mySignSeed,
      if (myX25519Priv != null) 'my_x25519_priv': myX25519Priv,
      if (keyEpoch != null) 'key_epoch': keyEpoch,
      if (cryptoState != null) 'crypto_state': cryptoState,
      if (pendingRotations != null) 'pending_rotations': pendingRotations,
      if (createdAt != null) 'created_at': createdAt,
      if (secondAdminSuggested != null)
        'second_admin_suggested': secondAdminSuggested,
      if (isOut != null) 'is_out': isOut,
      if (hasQueued != null) 'has_queued': hasQueued,
      if (behind != null) 'behind': behind,
      if (inviterId != null) 'inviter_id': inviterId,
      if (inviterChannel != null) 'inviter_channel': inviterChannel,
      if (rowid != null) 'rowid': rowid,
    });
  }

  GroupChannelsCompanion copyWith({
    Value<String>? groupId,
    Value<String>? label,
    Value<bool>? isAdmin,
    Value<String>? myMemberId,
    Value<String>? mySignSeed,
    Value<String>? myX25519Priv,
    Value<int>? keyEpoch,
    Value<String?>? cryptoState,
    Value<String?>? pendingRotations,
    Value<DateTime?>? createdAt,
    Value<bool>? secondAdminSuggested,
    Value<bool>? isOut,
    Value<bool>? hasQueued,
    Value<String?>? behind,
    Value<String?>? inviterId,
    Value<String?>? inviterChannel,
    Value<int>? rowid,
  }) {
    return GroupChannelsCompanion(
      groupId: groupId ?? this.groupId,
      label: label ?? this.label,
      isAdmin: isAdmin ?? this.isAdmin,
      myMemberId: myMemberId ?? this.myMemberId,
      mySignSeed: mySignSeed ?? this.mySignSeed,
      myX25519Priv: myX25519Priv ?? this.myX25519Priv,
      keyEpoch: keyEpoch ?? this.keyEpoch,
      cryptoState: cryptoState ?? this.cryptoState,
      pendingRotations: pendingRotations ?? this.pendingRotations,
      createdAt: createdAt ?? this.createdAt,
      secondAdminSuggested: secondAdminSuggested ?? this.secondAdminSuggested,
      isOut: isOut ?? this.isOut,
      hasQueued: hasQueued ?? this.hasQueued,
      behind: behind ?? this.behind,
      inviterId: inviterId ?? this.inviterId,
      inviterChannel: inviterChannel ?? this.inviterChannel,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (groupId.present) {
      map['group_id'] = Variable<String>(groupId.value);
    }
    if (label.present) {
      map['label'] = Variable<String>(label.value);
    }
    if (isAdmin.present) {
      map['is_admin'] = Variable<bool>(isAdmin.value);
    }
    if (myMemberId.present) {
      map['my_member_id'] = Variable<String>(myMemberId.value);
    }
    if (mySignSeed.present) {
      map['my_sign_seed'] = Variable<String>(mySignSeed.value);
    }
    if (myX25519Priv.present) {
      map['my_x25519_priv'] = Variable<String>(myX25519Priv.value);
    }
    if (keyEpoch.present) {
      map['key_epoch'] = Variable<int>(keyEpoch.value);
    }
    if (cryptoState.present) {
      map['crypto_state'] = Variable<String>(cryptoState.value);
    }
    if (pendingRotations.present) {
      map['pending_rotations'] = Variable<String>(pendingRotations.value);
    }
    if (createdAt.present) {
      map['created_at'] = Variable<DateTime>(createdAt.value);
    }
    if (secondAdminSuggested.present) {
      map['second_admin_suggested'] = Variable<bool>(
        secondAdminSuggested.value,
      );
    }
    if (isOut.present) {
      map['is_out'] = Variable<bool>(isOut.value);
    }
    if (hasQueued.present) {
      map['has_queued'] = Variable<bool>(hasQueued.value);
    }
    if (behind.present) {
      map['behind'] = Variable<String>(behind.value);
    }
    if (inviterId.present) {
      map['inviter_id'] = Variable<String>(inviterId.value);
    }
    if (inviterChannel.present) {
      map['inviter_channel'] = Variable<String>(inviterChannel.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('GroupChannelsCompanion(')
          ..write('groupId: $groupId, ')
          ..write('label: $label, ')
          ..write('isAdmin: $isAdmin, ')
          ..write('myMemberId: $myMemberId, ')
          ..write('mySignSeed: $mySignSeed, ')
          ..write('myX25519Priv: $myX25519Priv, ')
          ..write('keyEpoch: $keyEpoch, ')
          ..write('cryptoState: $cryptoState, ')
          ..write('pendingRotations: $pendingRotations, ')
          ..write('createdAt: $createdAt, ')
          ..write('secondAdminSuggested: $secondAdminSuggested, ')
          ..write('isOut: $isOut, ')
          ..write('hasQueued: $hasQueued, ')
          ..write('behind: $behind, ')
          ..write('inviterId: $inviterId, ')
          ..write('inviterChannel: $inviterChannel, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $GroupMembersTable extends GroupMembers
    with TableInfo<$GroupMembersTable, GroupMemberRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $GroupMembersTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _groupIdMeta = const VerificationMeta(
    'groupId',
  );
  @override
  late final GeneratedColumn<String> groupId = GeneratedColumn<String>(
    'group_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'REFERENCES group_channels (group_id)',
    ),
  );
  static const VerificationMeta _memberIdMeta = const VerificationMeta(
    'memberId',
  );
  @override
  late final GeneratedColumn<String> memberId = GeneratedColumn<String>(
    'member_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _displayNameMeta = const VerificationMeta(
    'displayName',
  );
  @override
  late final GeneratedColumn<String> displayName = GeneratedColumn<String>(
    'display_name',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _ohIdMeta = const VerificationMeta('ohId');
  @override
  late final GeneratedColumn<String> ohId = GeneratedColumn<String>(
    'oh_id',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _ohEndpointMeta = const VerificationMeta(
    'ohEndpoint',
  );
  @override
  late final GeneratedColumn<String> ohEndpoint = GeneratedColumn<String>(
    'oh_endpoint',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _x25519PubMeta = const VerificationMeta(
    'x25519Pub',
  );
  @override
  late final GeneratedColumn<String> x25519Pub = GeneratedColumn<String>(
    'x25519_pub',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _roleMeta = const VerificationMeta('role');
  @override
  late final GeneratedColumn<int> role = GeneratedColumn<int>(
    'role',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [
    groupId,
    memberId,
    displayName,
    ohId,
    ohEndpoint,
    x25519Pub,
    role,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'group_members';
  @override
  VerificationContext validateIntegrity(
    Insertable<GroupMemberRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('group_id')) {
      context.handle(
        _groupIdMeta,
        groupId.isAcceptableOrUnknown(data['group_id']!, _groupIdMeta),
      );
    } else if (isInserting) {
      context.missing(_groupIdMeta);
    }
    if (data.containsKey('member_id')) {
      context.handle(
        _memberIdMeta,
        memberId.isAcceptableOrUnknown(data['member_id']!, _memberIdMeta),
      );
    } else if (isInserting) {
      context.missing(_memberIdMeta);
    }
    if (data.containsKey('display_name')) {
      context.handle(
        _displayNameMeta,
        displayName.isAcceptableOrUnknown(
          data['display_name']!,
          _displayNameMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_displayNameMeta);
    }
    if (data.containsKey('oh_id')) {
      context.handle(
        _ohIdMeta,
        ohId.isAcceptableOrUnknown(data['oh_id']!, _ohIdMeta),
      );
    }
    if (data.containsKey('oh_endpoint')) {
      context.handle(
        _ohEndpointMeta,
        ohEndpoint.isAcceptableOrUnknown(data['oh_endpoint']!, _ohEndpointMeta),
      );
    }
    if (data.containsKey('x25519_pub')) {
      context.handle(
        _x25519PubMeta,
        x25519Pub.isAcceptableOrUnknown(data['x25519_pub']!, _x25519PubMeta),
      );
    } else if (isInserting) {
      context.missing(_x25519PubMeta);
    }
    if (data.containsKey('role')) {
      context.handle(
        _roleMeta,
        role.isAcceptableOrUnknown(data['role']!, _roleMeta),
      );
    } else if (isInserting) {
      context.missing(_roleMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {groupId, memberId};
  @override
  GroupMemberRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return GroupMemberRow(
      groupId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}group_id'],
      )!,
      memberId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}member_id'],
      )!,
      displayName: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}display_name'],
      )!,
      ohId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}oh_id'],
      ),
      ohEndpoint: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}oh_endpoint'],
      ),
      x25519Pub: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}x25519_pub'],
      )!,
      role: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}role'],
      )!,
    );
  }

  @override
  $GroupMembersTable createAlias(String alias) {
    return $GroupMembersTable(attachedDatabase, alias);
  }
}

class GroupMemberRow extends DataClass implements Insertable<GroupMemberRow> {
  final String groupId;
  final String memberId;
  final String displayName;
  final String? ohId;
  final String? ohEndpoint;
  final String x25519Pub;
  final int role;
  const GroupMemberRow({
    required this.groupId,
    required this.memberId,
    required this.displayName,
    this.ohId,
    this.ohEndpoint,
    required this.x25519Pub,
    required this.role,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['group_id'] = Variable<String>(groupId);
    map['member_id'] = Variable<String>(memberId);
    map['display_name'] = Variable<String>(displayName);
    if (!nullToAbsent || ohId != null) {
      map['oh_id'] = Variable<String>(ohId);
    }
    if (!nullToAbsent || ohEndpoint != null) {
      map['oh_endpoint'] = Variable<String>(ohEndpoint);
    }
    map['x25519_pub'] = Variable<String>(x25519Pub);
    map['role'] = Variable<int>(role);
    return map;
  }

  GroupMembersCompanion toCompanion(bool nullToAbsent) {
    return GroupMembersCompanion(
      groupId: Value(groupId),
      memberId: Value(memberId),
      displayName: Value(displayName),
      ohId: ohId == null && nullToAbsent ? const Value.absent() : Value(ohId),
      ohEndpoint: ohEndpoint == null && nullToAbsent
          ? const Value.absent()
          : Value(ohEndpoint),
      x25519Pub: Value(x25519Pub),
      role: Value(role),
    );
  }

  factory GroupMemberRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return GroupMemberRow(
      groupId: serializer.fromJson<String>(json['groupId']),
      memberId: serializer.fromJson<String>(json['memberId']),
      displayName: serializer.fromJson<String>(json['displayName']),
      ohId: serializer.fromJson<String?>(json['ohId']),
      ohEndpoint: serializer.fromJson<String?>(json['ohEndpoint']),
      x25519Pub: serializer.fromJson<String>(json['x25519Pub']),
      role: serializer.fromJson<int>(json['role']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'groupId': serializer.toJson<String>(groupId),
      'memberId': serializer.toJson<String>(memberId),
      'displayName': serializer.toJson<String>(displayName),
      'ohId': serializer.toJson<String?>(ohId),
      'ohEndpoint': serializer.toJson<String?>(ohEndpoint),
      'x25519Pub': serializer.toJson<String>(x25519Pub),
      'role': serializer.toJson<int>(role),
    };
  }

  GroupMemberRow copyWith({
    String? groupId,
    String? memberId,
    String? displayName,
    Value<String?> ohId = const Value.absent(),
    Value<String?> ohEndpoint = const Value.absent(),
    String? x25519Pub,
    int? role,
  }) => GroupMemberRow(
    groupId: groupId ?? this.groupId,
    memberId: memberId ?? this.memberId,
    displayName: displayName ?? this.displayName,
    ohId: ohId.present ? ohId.value : this.ohId,
    ohEndpoint: ohEndpoint.present ? ohEndpoint.value : this.ohEndpoint,
    x25519Pub: x25519Pub ?? this.x25519Pub,
    role: role ?? this.role,
  );
  GroupMemberRow copyWithCompanion(GroupMembersCompanion data) {
    return GroupMemberRow(
      groupId: data.groupId.present ? data.groupId.value : this.groupId,
      memberId: data.memberId.present ? data.memberId.value : this.memberId,
      displayName: data.displayName.present
          ? data.displayName.value
          : this.displayName,
      ohId: data.ohId.present ? data.ohId.value : this.ohId,
      ohEndpoint: data.ohEndpoint.present
          ? data.ohEndpoint.value
          : this.ohEndpoint,
      x25519Pub: data.x25519Pub.present ? data.x25519Pub.value : this.x25519Pub,
      role: data.role.present ? data.role.value : this.role,
    );
  }

  @override
  String toString() {
    return (StringBuffer('GroupMemberRow(')
          ..write('groupId: $groupId, ')
          ..write('memberId: $memberId, ')
          ..write('displayName: $displayName, ')
          ..write('ohId: $ohId, ')
          ..write('ohEndpoint: $ohEndpoint, ')
          ..write('x25519Pub: $x25519Pub, ')
          ..write('role: $role')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    groupId,
    memberId,
    displayName,
    ohId,
    ohEndpoint,
    x25519Pub,
    role,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is GroupMemberRow &&
          other.groupId == this.groupId &&
          other.memberId == this.memberId &&
          other.displayName == this.displayName &&
          other.ohId == this.ohId &&
          other.ohEndpoint == this.ohEndpoint &&
          other.x25519Pub == this.x25519Pub &&
          other.role == this.role);
}

class GroupMembersCompanion extends UpdateCompanion<GroupMemberRow> {
  final Value<String> groupId;
  final Value<String> memberId;
  final Value<String> displayName;
  final Value<String?> ohId;
  final Value<String?> ohEndpoint;
  final Value<String> x25519Pub;
  final Value<int> role;
  final Value<int> rowid;
  const GroupMembersCompanion({
    this.groupId = const Value.absent(),
    this.memberId = const Value.absent(),
    this.displayName = const Value.absent(),
    this.ohId = const Value.absent(),
    this.ohEndpoint = const Value.absent(),
    this.x25519Pub = const Value.absent(),
    this.role = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  GroupMembersCompanion.insert({
    required String groupId,
    required String memberId,
    required String displayName,
    this.ohId = const Value.absent(),
    this.ohEndpoint = const Value.absent(),
    required String x25519Pub,
    required int role,
    this.rowid = const Value.absent(),
  }) : groupId = Value(groupId),
       memberId = Value(memberId),
       displayName = Value(displayName),
       x25519Pub = Value(x25519Pub),
       role = Value(role);
  static Insertable<GroupMemberRow> custom({
    Expression<String>? groupId,
    Expression<String>? memberId,
    Expression<String>? displayName,
    Expression<String>? ohId,
    Expression<String>? ohEndpoint,
    Expression<String>? x25519Pub,
    Expression<int>? role,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (groupId != null) 'group_id': groupId,
      if (memberId != null) 'member_id': memberId,
      if (displayName != null) 'display_name': displayName,
      if (ohId != null) 'oh_id': ohId,
      if (ohEndpoint != null) 'oh_endpoint': ohEndpoint,
      if (x25519Pub != null) 'x25519_pub': x25519Pub,
      if (role != null) 'role': role,
      if (rowid != null) 'rowid': rowid,
    });
  }

  GroupMembersCompanion copyWith({
    Value<String>? groupId,
    Value<String>? memberId,
    Value<String>? displayName,
    Value<String?>? ohId,
    Value<String?>? ohEndpoint,
    Value<String>? x25519Pub,
    Value<int>? role,
    Value<int>? rowid,
  }) {
    return GroupMembersCompanion(
      groupId: groupId ?? this.groupId,
      memberId: memberId ?? this.memberId,
      displayName: displayName ?? this.displayName,
      ohId: ohId ?? this.ohId,
      ohEndpoint: ohEndpoint ?? this.ohEndpoint,
      x25519Pub: x25519Pub ?? this.x25519Pub,
      role: role ?? this.role,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (groupId.present) {
      map['group_id'] = Variable<String>(groupId.value);
    }
    if (memberId.present) {
      map['member_id'] = Variable<String>(memberId.value);
    }
    if (displayName.present) {
      map['display_name'] = Variable<String>(displayName.value);
    }
    if (ohId.present) {
      map['oh_id'] = Variable<String>(ohId.value);
    }
    if (ohEndpoint.present) {
      map['oh_endpoint'] = Variable<String>(ohEndpoint.value);
    }
    if (x25519Pub.present) {
      map['x25519_pub'] = Variable<String>(x25519Pub.value);
    }
    if (role.present) {
      map['role'] = Variable<int>(role.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('GroupMembersCompanion(')
          ..write('groupId: $groupId, ')
          ..write('memberId: $memberId, ')
          ..write('displayName: $displayName, ')
          ..write('ohId: $ohId, ')
          ..write('ohEndpoint: $ohEndpoint, ')
          ..write('x25519Pub: $x25519Pub, ')
          ..write('role: $role, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $GroupPendingItemsTable extends GroupPendingItems
    with TableInfo<$GroupPendingItemsTable, GroupPendingItemRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $GroupPendingItemsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<int> id = GeneratedColumn<int>(
    'id',
    aliasedName,
    false,
    hasAutoIncrement: true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'PRIMARY KEY AUTOINCREMENT',
    ),
  );
  static const VerificationMeta _groupIdMeta = const VerificationMeta(
    'groupId',
  );
  @override
  late final GeneratedColumn<String> groupId = GeneratedColumn<String>(
    'group_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'REFERENCES group_channels (group_id)',
    ),
  );
  static const VerificationMeta _payloadMeta = const VerificationMeta(
    'payload',
  );
  @override
  late final GeneratedColumn<Uint8List> payload = GeneratedColumn<Uint8List>(
    'payload',
    aliasedName,
    false,
    type: DriftSqlType.blob,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _receivedAtMeta = const VerificationMeta(
    'receivedAt',
  );
  @override
  late final GeneratedColumn<DateTime> receivedAt = GeneratedColumn<DateTime>(
    'received_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [id, groupId, payload, receivedAt];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'group_pending_items';
  @override
  VerificationContext validateIntegrity(
    Insertable<GroupPendingItemRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    }
    if (data.containsKey('group_id')) {
      context.handle(
        _groupIdMeta,
        groupId.isAcceptableOrUnknown(data['group_id']!, _groupIdMeta),
      );
    } else if (isInserting) {
      context.missing(_groupIdMeta);
    }
    if (data.containsKey('payload')) {
      context.handle(
        _payloadMeta,
        payload.isAcceptableOrUnknown(data['payload']!, _payloadMeta),
      );
    } else if (isInserting) {
      context.missing(_payloadMeta);
    }
    if (data.containsKey('received_at')) {
      context.handle(
        _receivedAtMeta,
        receivedAt.isAcceptableOrUnknown(data['received_at']!, _receivedAtMeta),
      );
    } else if (isInserting) {
      context.missing(_receivedAtMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  GroupPendingItemRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return GroupPendingItemRow(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}id'],
      )!,
      groupId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}group_id'],
      )!,
      payload: attachedDatabase.typeMapping.read(
        DriftSqlType.blob,
        data['${effectivePrefix}payload'],
      )!,
      receivedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}received_at'],
      )!,
    );
  }

  @override
  $GroupPendingItemsTable createAlias(String alias) {
    return $GroupPendingItemsTable(attachedDatabase, alias);
  }
}

class GroupPendingItemRow extends DataClass
    implements Insertable<GroupPendingItemRow> {
  final int id;
  final String groupId;
  final Uint8List payload;
  final DateTime receivedAt;
  const GroupPendingItemRow({
    required this.id,
    required this.groupId,
    required this.payload,
    required this.receivedAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<int>(id);
    map['group_id'] = Variable<String>(groupId);
    map['payload'] = Variable<Uint8List>(payload);
    map['received_at'] = Variable<DateTime>(receivedAt);
    return map;
  }

  GroupPendingItemsCompanion toCompanion(bool nullToAbsent) {
    return GroupPendingItemsCompanion(
      id: Value(id),
      groupId: Value(groupId),
      payload: Value(payload),
      receivedAt: Value(receivedAt),
    );
  }

  factory GroupPendingItemRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return GroupPendingItemRow(
      id: serializer.fromJson<int>(json['id']),
      groupId: serializer.fromJson<String>(json['groupId']),
      payload: serializer.fromJson<Uint8List>(json['payload']),
      receivedAt: serializer.fromJson<DateTime>(json['receivedAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<int>(id),
      'groupId': serializer.toJson<String>(groupId),
      'payload': serializer.toJson<Uint8List>(payload),
      'receivedAt': serializer.toJson<DateTime>(receivedAt),
    };
  }

  GroupPendingItemRow copyWith({
    int? id,
    String? groupId,
    Uint8List? payload,
    DateTime? receivedAt,
  }) => GroupPendingItemRow(
    id: id ?? this.id,
    groupId: groupId ?? this.groupId,
    payload: payload ?? this.payload,
    receivedAt: receivedAt ?? this.receivedAt,
  );
  GroupPendingItemRow copyWithCompanion(GroupPendingItemsCompanion data) {
    return GroupPendingItemRow(
      id: data.id.present ? data.id.value : this.id,
      groupId: data.groupId.present ? data.groupId.value : this.groupId,
      payload: data.payload.present ? data.payload.value : this.payload,
      receivedAt: data.receivedAt.present
          ? data.receivedAt.value
          : this.receivedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('GroupPendingItemRow(')
          ..write('id: $id, ')
          ..write('groupId: $groupId, ')
          ..write('payload: $payload, ')
          ..write('receivedAt: $receivedAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode =>
      Object.hash(id, groupId, $driftBlobEquality.hash(payload), receivedAt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is GroupPendingItemRow &&
          other.id == this.id &&
          other.groupId == this.groupId &&
          $driftBlobEquality.equals(other.payload, this.payload) &&
          other.receivedAt == this.receivedAt);
}

class GroupPendingItemsCompanion extends UpdateCompanion<GroupPendingItemRow> {
  final Value<int> id;
  final Value<String> groupId;
  final Value<Uint8List> payload;
  final Value<DateTime> receivedAt;
  const GroupPendingItemsCompanion({
    this.id = const Value.absent(),
    this.groupId = const Value.absent(),
    this.payload = const Value.absent(),
    this.receivedAt = const Value.absent(),
  });
  GroupPendingItemsCompanion.insert({
    this.id = const Value.absent(),
    required String groupId,
    required Uint8List payload,
    required DateTime receivedAt,
  }) : groupId = Value(groupId),
       payload = Value(payload),
       receivedAt = Value(receivedAt);
  static Insertable<GroupPendingItemRow> custom({
    Expression<int>? id,
    Expression<String>? groupId,
    Expression<Uint8List>? payload,
    Expression<DateTime>? receivedAt,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (groupId != null) 'group_id': groupId,
      if (payload != null) 'payload': payload,
      if (receivedAt != null) 'received_at': receivedAt,
    });
  }

  GroupPendingItemsCompanion copyWith({
    Value<int>? id,
    Value<String>? groupId,
    Value<Uint8List>? payload,
    Value<DateTime>? receivedAt,
  }) {
    return GroupPendingItemsCompanion(
      id: id ?? this.id,
      groupId: groupId ?? this.groupId,
      payload: payload ?? this.payload,
      receivedAt: receivedAt ?? this.receivedAt,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<int>(id.value);
    }
    if (groupId.present) {
      map['group_id'] = Variable<String>(groupId.value);
    }
    if (payload.present) {
      map['payload'] = Variable<Uint8List>(payload.value);
    }
    if (receivedAt.present) {
      map['received_at'] = Variable<DateTime>(receivedAt.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('GroupPendingItemsCompanion(')
          ..write('id: $id, ')
          ..write('groupId: $groupId, ')
          ..write('payload: $payload, ')
          ..write('receivedAt: $receivedAt')
          ..write(')'))
        .toString();
  }
}

class $GroupInvitesTable extends GroupInvites
    with TableInfo<$GroupInvitesTable, GroupInviteRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $GroupInvitesTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _groupIdMeta = const VerificationMeta(
    'groupId',
  );
  @override
  late final GeneratedColumn<String> groupId = GeneratedColumn<String>(
    'group_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _groupNameMeta = const VerificationMeta(
    'groupName',
  );
  @override
  late final GeneratedColumn<String> groupName = GeneratedColumn<String>(
    'group_name',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _adminMemberIdMeta = const VerificationMeta(
    'adminMemberId',
  );
  @override
  late final GeneratedColumn<String> adminMemberId = GeneratedColumn<String>(
    'admin_member_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _conversationIdMeta = const VerificationMeta(
    'conversationId',
  );
  @override
  late final GeneratedColumn<String> conversationId = GeneratedColumn<String>(
    'channel_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _receivedAtMeta = const VerificationMeta(
    'receivedAt',
  );
  @override
  late final GeneratedColumn<DateTime> receivedAt = GeneratedColumn<DateTime>(
    'received_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [
    groupId,
    groupName,
    adminMemberId,
    conversationId,
    receivedAt,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'group_invites';
  @override
  VerificationContext validateIntegrity(
    Insertable<GroupInviteRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('group_id')) {
      context.handle(
        _groupIdMeta,
        groupId.isAcceptableOrUnknown(data['group_id']!, _groupIdMeta),
      );
    } else if (isInserting) {
      context.missing(_groupIdMeta);
    }
    if (data.containsKey('group_name')) {
      context.handle(
        _groupNameMeta,
        groupName.isAcceptableOrUnknown(data['group_name']!, _groupNameMeta),
      );
    } else if (isInserting) {
      context.missing(_groupNameMeta);
    }
    if (data.containsKey('admin_member_id')) {
      context.handle(
        _adminMemberIdMeta,
        adminMemberId.isAcceptableOrUnknown(
          data['admin_member_id']!,
          _adminMemberIdMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_adminMemberIdMeta);
    }
    if (data.containsKey('channel_id')) {
      context.handle(
        _conversationIdMeta,
        conversationId.isAcceptableOrUnknown(
          data['channel_id']!,
          _conversationIdMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_conversationIdMeta);
    }
    if (data.containsKey('received_at')) {
      context.handle(
        _receivedAtMeta,
        receivedAt.isAcceptableOrUnknown(data['received_at']!, _receivedAtMeta),
      );
    } else if (isInserting) {
      context.missing(_receivedAtMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {groupId};
  @override
  GroupInviteRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return GroupInviteRow(
      groupId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}group_id'],
      )!,
      groupName: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}group_name'],
      )!,
      adminMemberId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}admin_member_id'],
      )!,
      conversationId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}channel_id'],
      )!,
      receivedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}received_at'],
      )!,
    );
  }

  @override
  $GroupInvitesTable createAlias(String alias) {
    return $GroupInvitesTable(attachedDatabase, alias);
  }
}

class GroupInviteRow extends DataClass implements Insertable<GroupInviteRow> {
  final String groupId;
  final String groupName;
  final String adminMemberId;
  final String conversationId;
  final DateTime receivedAt;
  const GroupInviteRow({
    required this.groupId,
    required this.groupName,
    required this.adminMemberId,
    required this.conversationId,
    required this.receivedAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['group_id'] = Variable<String>(groupId);
    map['group_name'] = Variable<String>(groupName);
    map['admin_member_id'] = Variable<String>(adminMemberId);
    map['channel_id'] = Variable<String>(conversationId);
    map['received_at'] = Variable<DateTime>(receivedAt);
    return map;
  }

  GroupInvitesCompanion toCompanion(bool nullToAbsent) {
    return GroupInvitesCompanion(
      groupId: Value(groupId),
      groupName: Value(groupName),
      adminMemberId: Value(adminMemberId),
      conversationId: Value(conversationId),
      receivedAt: Value(receivedAt),
    );
  }

  factory GroupInviteRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return GroupInviteRow(
      groupId: serializer.fromJson<String>(json['groupId']),
      groupName: serializer.fromJson<String>(json['groupName']),
      adminMemberId: serializer.fromJson<String>(json['adminMemberId']),
      conversationId: serializer.fromJson<String>(json['conversationId']),
      receivedAt: serializer.fromJson<DateTime>(json['receivedAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'groupId': serializer.toJson<String>(groupId),
      'groupName': serializer.toJson<String>(groupName),
      'adminMemberId': serializer.toJson<String>(adminMemberId),
      'conversationId': serializer.toJson<String>(conversationId),
      'receivedAt': serializer.toJson<DateTime>(receivedAt),
    };
  }

  GroupInviteRow copyWith({
    String? groupId,
    String? groupName,
    String? adminMemberId,
    String? conversationId,
    DateTime? receivedAt,
  }) => GroupInviteRow(
    groupId: groupId ?? this.groupId,
    groupName: groupName ?? this.groupName,
    adminMemberId: adminMemberId ?? this.adminMemberId,
    conversationId: conversationId ?? this.conversationId,
    receivedAt: receivedAt ?? this.receivedAt,
  );
  GroupInviteRow copyWithCompanion(GroupInvitesCompanion data) {
    return GroupInviteRow(
      groupId: data.groupId.present ? data.groupId.value : this.groupId,
      groupName: data.groupName.present ? data.groupName.value : this.groupName,
      adminMemberId: data.adminMemberId.present
          ? data.adminMemberId.value
          : this.adminMemberId,
      conversationId: data.conversationId.present
          ? data.conversationId.value
          : this.conversationId,
      receivedAt: data.receivedAt.present
          ? data.receivedAt.value
          : this.receivedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('GroupInviteRow(')
          ..write('groupId: $groupId, ')
          ..write('groupName: $groupName, ')
          ..write('adminMemberId: $adminMemberId, ')
          ..write('conversationId: $conversationId, ')
          ..write('receivedAt: $receivedAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    groupId,
    groupName,
    adminMemberId,
    conversationId,
    receivedAt,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is GroupInviteRow &&
          other.groupId == this.groupId &&
          other.groupName == this.groupName &&
          other.adminMemberId == this.adminMemberId &&
          other.conversationId == this.conversationId &&
          other.receivedAt == this.receivedAt);
}

class GroupInvitesCompanion extends UpdateCompanion<GroupInviteRow> {
  final Value<String> groupId;
  final Value<String> groupName;
  final Value<String> adminMemberId;
  final Value<String> conversationId;
  final Value<DateTime> receivedAt;
  final Value<int> rowid;
  const GroupInvitesCompanion({
    this.groupId = const Value.absent(),
    this.groupName = const Value.absent(),
    this.adminMemberId = const Value.absent(),
    this.conversationId = const Value.absent(),
    this.receivedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  GroupInvitesCompanion.insert({
    required String groupId,
    required String groupName,
    required String adminMemberId,
    required String conversationId,
    required DateTime receivedAt,
    this.rowid = const Value.absent(),
  }) : groupId = Value(groupId),
       groupName = Value(groupName),
       adminMemberId = Value(adminMemberId),
       conversationId = Value(conversationId),
       receivedAt = Value(receivedAt);
  static Insertable<GroupInviteRow> custom({
    Expression<String>? groupId,
    Expression<String>? groupName,
    Expression<String>? adminMemberId,
    Expression<String>? conversationId,
    Expression<DateTime>? receivedAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (groupId != null) 'group_id': groupId,
      if (groupName != null) 'group_name': groupName,
      if (adminMemberId != null) 'admin_member_id': adminMemberId,
      if (conversationId != null) 'channel_id': conversationId,
      if (receivedAt != null) 'received_at': receivedAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  GroupInvitesCompanion copyWith({
    Value<String>? groupId,
    Value<String>? groupName,
    Value<String>? adminMemberId,
    Value<String>? conversationId,
    Value<DateTime>? receivedAt,
    Value<int>? rowid,
  }) {
    return GroupInvitesCompanion(
      groupId: groupId ?? this.groupId,
      groupName: groupName ?? this.groupName,
      adminMemberId: adminMemberId ?? this.adminMemberId,
      conversationId: conversationId ?? this.conversationId,
      receivedAt: receivedAt ?? this.receivedAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (groupId.present) {
      map['group_id'] = Variable<String>(groupId.value);
    }
    if (groupName.present) {
      map['group_name'] = Variable<String>(groupName.value);
    }
    if (adminMemberId.present) {
      map['admin_member_id'] = Variable<String>(adminMemberId.value);
    }
    if (conversationId.present) {
      map['channel_id'] = Variable<String>(conversationId.value);
    }
    if (receivedAt.present) {
      map['received_at'] = Variable<DateTime>(receivedAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('GroupInvitesCompanion(')
          ..write('groupId: $groupId, ')
          ..write('groupName: $groupName, ')
          ..write('adminMemberId: $adminMemberId, ')
          ..write('conversationId: $conversationId, ')
          ..write('receivedAt: $receivedAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $JoinAnswersTable extends JoinAnswers
    with TableInfo<$JoinAnswersTable, JoinAnswerRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $JoinAnswersTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _groupIdMeta = const VerificationMeta(
    'groupId',
  );
  @override
  late final GeneratedColumn<String> groupId = GeneratedColumn<String>(
    'group_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _memberIdMeta = const VerificationMeta(
    'memberId',
  );
  @override
  late final GeneratedColumn<String> memberId = GeneratedColumn<String>(
    'member_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _conversationIdMeta = const VerificationMeta(
    'conversationId',
  );
  @override
  late final GeneratedColumn<String> conversationId = GeneratedColumn<String>(
    'conversation_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _handshakeMeta = const VerificationMeta(
    'handshake',
  );
  @override
  late final GeneratedColumn<Uint8List> handshake = GeneratedColumn<Uint8List>(
    'handshake',
    aliasedName,
    false,
    type: DriftSqlType.blob,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _receivedAtMeta = const VerificationMeta(
    'receivedAt',
  );
  @override
  late final GeneratedColumn<DateTime> receivedAt = GeneratedColumn<DateTime>(
    'received_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [
    groupId,
    memberId,
    conversationId,
    handshake,
    receivedAt,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'join_answers';
  @override
  VerificationContext validateIntegrity(
    Insertable<JoinAnswerRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('group_id')) {
      context.handle(
        _groupIdMeta,
        groupId.isAcceptableOrUnknown(data['group_id']!, _groupIdMeta),
      );
    } else if (isInserting) {
      context.missing(_groupIdMeta);
    }
    if (data.containsKey('member_id')) {
      context.handle(
        _memberIdMeta,
        memberId.isAcceptableOrUnknown(data['member_id']!, _memberIdMeta),
      );
    } else if (isInserting) {
      context.missing(_memberIdMeta);
    }
    if (data.containsKey('conversation_id')) {
      context.handle(
        _conversationIdMeta,
        conversationId.isAcceptableOrUnknown(
          data['conversation_id']!,
          _conversationIdMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_conversationIdMeta);
    }
    if (data.containsKey('handshake')) {
      context.handle(
        _handshakeMeta,
        handshake.isAcceptableOrUnknown(data['handshake']!, _handshakeMeta),
      );
    } else if (isInserting) {
      context.missing(_handshakeMeta);
    }
    if (data.containsKey('received_at')) {
      context.handle(
        _receivedAtMeta,
        receivedAt.isAcceptableOrUnknown(data['received_at']!, _receivedAtMeta),
      );
    } else if (isInserting) {
      context.missing(_receivedAtMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {groupId, memberId};
  @override
  JoinAnswerRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return JoinAnswerRow(
      groupId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}group_id'],
      )!,
      memberId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}member_id'],
      )!,
      conversationId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}conversation_id'],
      )!,
      handshake: attachedDatabase.typeMapping.read(
        DriftSqlType.blob,
        data['${effectivePrefix}handshake'],
      )!,
      receivedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}received_at'],
      )!,
    );
  }

  @override
  $JoinAnswersTable createAlias(String alias) {
    return $JoinAnswersTable(attachedDatabase, alias);
  }
}

class JoinAnswerRow extends DataClass implements Insertable<JoinAnswerRow> {
  final String groupId;
  final String memberId;
  final String conversationId;
  final Uint8List handshake;
  final DateTime receivedAt;
  const JoinAnswerRow({
    required this.groupId,
    required this.memberId,
    required this.conversationId,
    required this.handshake,
    required this.receivedAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['group_id'] = Variable<String>(groupId);
    map['member_id'] = Variable<String>(memberId);
    map['conversation_id'] = Variable<String>(conversationId);
    map['handshake'] = Variable<Uint8List>(handshake);
    map['received_at'] = Variable<DateTime>(receivedAt);
    return map;
  }

  JoinAnswersCompanion toCompanion(bool nullToAbsent) {
    return JoinAnswersCompanion(
      groupId: Value(groupId),
      memberId: Value(memberId),
      conversationId: Value(conversationId),
      handshake: Value(handshake),
      receivedAt: Value(receivedAt),
    );
  }

  factory JoinAnswerRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return JoinAnswerRow(
      groupId: serializer.fromJson<String>(json['groupId']),
      memberId: serializer.fromJson<String>(json['memberId']),
      conversationId: serializer.fromJson<String>(json['conversationId']),
      handshake: serializer.fromJson<Uint8List>(json['handshake']),
      receivedAt: serializer.fromJson<DateTime>(json['receivedAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'groupId': serializer.toJson<String>(groupId),
      'memberId': serializer.toJson<String>(memberId),
      'conversationId': serializer.toJson<String>(conversationId),
      'handshake': serializer.toJson<Uint8List>(handshake),
      'receivedAt': serializer.toJson<DateTime>(receivedAt),
    };
  }

  JoinAnswerRow copyWith({
    String? groupId,
    String? memberId,
    String? conversationId,
    Uint8List? handshake,
    DateTime? receivedAt,
  }) => JoinAnswerRow(
    groupId: groupId ?? this.groupId,
    memberId: memberId ?? this.memberId,
    conversationId: conversationId ?? this.conversationId,
    handshake: handshake ?? this.handshake,
    receivedAt: receivedAt ?? this.receivedAt,
  );
  JoinAnswerRow copyWithCompanion(JoinAnswersCompanion data) {
    return JoinAnswerRow(
      groupId: data.groupId.present ? data.groupId.value : this.groupId,
      memberId: data.memberId.present ? data.memberId.value : this.memberId,
      conversationId: data.conversationId.present
          ? data.conversationId.value
          : this.conversationId,
      handshake: data.handshake.present ? data.handshake.value : this.handshake,
      receivedAt: data.receivedAt.present
          ? data.receivedAt.value
          : this.receivedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('JoinAnswerRow(')
          ..write('groupId: $groupId, ')
          ..write('memberId: $memberId, ')
          ..write('conversationId: $conversationId, ')
          ..write('handshake: $handshake, ')
          ..write('receivedAt: $receivedAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    groupId,
    memberId,
    conversationId,
    $driftBlobEquality.hash(handshake),
    receivedAt,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is JoinAnswerRow &&
          other.groupId == this.groupId &&
          other.memberId == this.memberId &&
          other.conversationId == this.conversationId &&
          $driftBlobEquality.equals(other.handshake, this.handshake) &&
          other.receivedAt == this.receivedAt);
}

class JoinAnswersCompanion extends UpdateCompanion<JoinAnswerRow> {
  final Value<String> groupId;
  final Value<String> memberId;
  final Value<String> conversationId;
  final Value<Uint8List> handshake;
  final Value<DateTime> receivedAt;
  final Value<int> rowid;
  const JoinAnswersCompanion({
    this.groupId = const Value.absent(),
    this.memberId = const Value.absent(),
    this.conversationId = const Value.absent(),
    this.handshake = const Value.absent(),
    this.receivedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  JoinAnswersCompanion.insert({
    required String groupId,
    required String memberId,
    required String conversationId,
    required Uint8List handshake,
    required DateTime receivedAt,
    this.rowid = const Value.absent(),
  }) : groupId = Value(groupId),
       memberId = Value(memberId),
       conversationId = Value(conversationId),
       handshake = Value(handshake),
       receivedAt = Value(receivedAt);
  static Insertable<JoinAnswerRow> custom({
    Expression<String>? groupId,
    Expression<String>? memberId,
    Expression<String>? conversationId,
    Expression<Uint8List>? handshake,
    Expression<DateTime>? receivedAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (groupId != null) 'group_id': groupId,
      if (memberId != null) 'member_id': memberId,
      if (conversationId != null) 'conversation_id': conversationId,
      if (handshake != null) 'handshake': handshake,
      if (receivedAt != null) 'received_at': receivedAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  JoinAnswersCompanion copyWith({
    Value<String>? groupId,
    Value<String>? memberId,
    Value<String>? conversationId,
    Value<Uint8List>? handshake,
    Value<DateTime>? receivedAt,
    Value<int>? rowid,
  }) {
    return JoinAnswersCompanion(
      groupId: groupId ?? this.groupId,
      memberId: memberId ?? this.memberId,
      conversationId: conversationId ?? this.conversationId,
      handshake: handshake ?? this.handshake,
      receivedAt: receivedAt ?? this.receivedAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (groupId.present) {
      map['group_id'] = Variable<String>(groupId.value);
    }
    if (memberId.present) {
      map['member_id'] = Variable<String>(memberId.value);
    }
    if (conversationId.present) {
      map['conversation_id'] = Variable<String>(conversationId.value);
    }
    if (handshake.present) {
      map['handshake'] = Variable<Uint8List>(handshake.value);
    }
    if (receivedAt.present) {
      map['received_at'] = Variable<DateTime>(receivedAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('JoinAnswersCompanion(')
          ..write('groupId: $groupId, ')
          ..write('memberId: $memberId, ')
          ..write('conversationId: $conversationId, ')
          ..write('handshake: $handshake, ')
          ..write('receivedAt: $receivedAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $MessageReceiptsTable extends MessageReceipts
    with TableInfo<$MessageReceiptsTable, MessageReceiptRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $MessageReceiptsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _conversationIdMeta = const VerificationMeta(
    'conversationId',
  );
  @override
  late final GeneratedColumn<String> conversationId = GeneratedColumn<String>(
    'conversation_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _messageIdMeta = const VerificationMeta(
    'messageId',
  );
  @override
  late final GeneratedColumn<String> messageId = GeneratedColumn<String>(
    'message_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _memberIdMeta = const VerificationMeta(
    'memberId',
  );
  @override
  late final GeneratedColumn<String> memberId = GeneratedColumn<String>(
    'member_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _routedMeta = const VerificationMeta('routed');
  @override
  late final GeneratedColumn<bool> routed = GeneratedColumn<bool>(
    'routed',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("routed" IN (0, 1))',
    ),
    defaultValue: const Constant(false),
  );
  static const VerificationMeta _deliveredMeta = const VerificationMeta(
    'delivered',
  );
  @override
  late final GeneratedColumn<bool> delivered = GeneratedColumn<bool>(
    'delivered',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("delivered" IN (0, 1))',
    ),
    defaultValue: const Constant(false),
  );
  @override
  List<GeneratedColumn> get $columns => [
    conversationId,
    messageId,
    memberId,
    routed,
    delivered,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'message_receipts';
  @override
  VerificationContext validateIntegrity(
    Insertable<MessageReceiptRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('conversation_id')) {
      context.handle(
        _conversationIdMeta,
        conversationId.isAcceptableOrUnknown(
          data['conversation_id']!,
          _conversationIdMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_conversationIdMeta);
    }
    if (data.containsKey('message_id')) {
      context.handle(
        _messageIdMeta,
        messageId.isAcceptableOrUnknown(data['message_id']!, _messageIdMeta),
      );
    } else if (isInserting) {
      context.missing(_messageIdMeta);
    }
    if (data.containsKey('member_id')) {
      context.handle(
        _memberIdMeta,
        memberId.isAcceptableOrUnknown(data['member_id']!, _memberIdMeta),
      );
    } else if (isInserting) {
      context.missing(_memberIdMeta);
    }
    if (data.containsKey('routed')) {
      context.handle(
        _routedMeta,
        routed.isAcceptableOrUnknown(data['routed']!, _routedMeta),
      );
    }
    if (data.containsKey('delivered')) {
      context.handle(
        _deliveredMeta,
        delivered.isAcceptableOrUnknown(data['delivered']!, _deliveredMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {conversationId, messageId, memberId};
  @override
  MessageReceiptRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return MessageReceiptRow(
      conversationId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}conversation_id'],
      )!,
      messageId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}message_id'],
      )!,
      memberId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}member_id'],
      )!,
      routed: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}routed'],
      )!,
      delivered: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}delivered'],
      )!,
    );
  }

  @override
  $MessageReceiptsTable createAlias(String alias) {
    return $MessageReceiptsTable(attachedDatabase, alias);
  }
}

class MessageReceiptRow extends DataClass
    implements Insertable<MessageReceiptRow> {
  final String conversationId;
  final String messageId;
  final String memberId;
  final bool routed;
  final bool delivered;
  const MessageReceiptRow({
    required this.conversationId,
    required this.messageId,
    required this.memberId,
    required this.routed,
    required this.delivered,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['conversation_id'] = Variable<String>(conversationId);
    map['message_id'] = Variable<String>(messageId);
    map['member_id'] = Variable<String>(memberId);
    map['routed'] = Variable<bool>(routed);
    map['delivered'] = Variable<bool>(delivered);
    return map;
  }

  MessageReceiptsCompanion toCompanion(bool nullToAbsent) {
    return MessageReceiptsCompanion(
      conversationId: Value(conversationId),
      messageId: Value(messageId),
      memberId: Value(memberId),
      routed: Value(routed),
      delivered: Value(delivered),
    );
  }

  factory MessageReceiptRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return MessageReceiptRow(
      conversationId: serializer.fromJson<String>(json['conversationId']),
      messageId: serializer.fromJson<String>(json['messageId']),
      memberId: serializer.fromJson<String>(json['memberId']),
      routed: serializer.fromJson<bool>(json['routed']),
      delivered: serializer.fromJson<bool>(json['delivered']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'conversationId': serializer.toJson<String>(conversationId),
      'messageId': serializer.toJson<String>(messageId),
      'memberId': serializer.toJson<String>(memberId),
      'routed': serializer.toJson<bool>(routed),
      'delivered': serializer.toJson<bool>(delivered),
    };
  }

  MessageReceiptRow copyWith({
    String? conversationId,
    String? messageId,
    String? memberId,
    bool? routed,
    bool? delivered,
  }) => MessageReceiptRow(
    conversationId: conversationId ?? this.conversationId,
    messageId: messageId ?? this.messageId,
    memberId: memberId ?? this.memberId,
    routed: routed ?? this.routed,
    delivered: delivered ?? this.delivered,
  );
  MessageReceiptRow copyWithCompanion(MessageReceiptsCompanion data) {
    return MessageReceiptRow(
      conversationId: data.conversationId.present
          ? data.conversationId.value
          : this.conversationId,
      messageId: data.messageId.present ? data.messageId.value : this.messageId,
      memberId: data.memberId.present ? data.memberId.value : this.memberId,
      routed: data.routed.present ? data.routed.value : this.routed,
      delivered: data.delivered.present ? data.delivered.value : this.delivered,
    );
  }

  @override
  String toString() {
    return (StringBuffer('MessageReceiptRow(')
          ..write('conversationId: $conversationId, ')
          ..write('messageId: $messageId, ')
          ..write('memberId: $memberId, ')
          ..write('routed: $routed, ')
          ..write('delivered: $delivered')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode =>
      Object.hash(conversationId, messageId, memberId, routed, delivered);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is MessageReceiptRow &&
          other.conversationId == this.conversationId &&
          other.messageId == this.messageId &&
          other.memberId == this.memberId &&
          other.routed == this.routed &&
          other.delivered == this.delivered);
}

class MessageReceiptsCompanion extends UpdateCompanion<MessageReceiptRow> {
  final Value<String> conversationId;
  final Value<String> messageId;
  final Value<String> memberId;
  final Value<bool> routed;
  final Value<bool> delivered;
  final Value<int> rowid;
  const MessageReceiptsCompanion({
    this.conversationId = const Value.absent(),
    this.messageId = const Value.absent(),
    this.memberId = const Value.absent(),
    this.routed = const Value.absent(),
    this.delivered = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  MessageReceiptsCompanion.insert({
    required String conversationId,
    required String messageId,
    required String memberId,
    this.routed = const Value.absent(),
    this.delivered = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : conversationId = Value(conversationId),
       messageId = Value(messageId),
       memberId = Value(memberId);
  static Insertable<MessageReceiptRow> custom({
    Expression<String>? conversationId,
    Expression<String>? messageId,
    Expression<String>? memberId,
    Expression<bool>? routed,
    Expression<bool>? delivered,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (conversationId != null) 'conversation_id': conversationId,
      if (messageId != null) 'message_id': messageId,
      if (memberId != null) 'member_id': memberId,
      if (routed != null) 'routed': routed,
      if (delivered != null) 'delivered': delivered,
      if (rowid != null) 'rowid': rowid,
    });
  }

  MessageReceiptsCompanion copyWith({
    Value<String>? conversationId,
    Value<String>? messageId,
    Value<String>? memberId,
    Value<bool>? routed,
    Value<bool>? delivered,
    Value<int>? rowid,
  }) {
    return MessageReceiptsCompanion(
      conversationId: conversationId ?? this.conversationId,
      messageId: messageId ?? this.messageId,
      memberId: memberId ?? this.memberId,
      routed: routed ?? this.routed,
      delivered: delivered ?? this.delivered,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (conversationId.present) {
      map['conversation_id'] = Variable<String>(conversationId.value);
    }
    if (messageId.present) {
      map['message_id'] = Variable<String>(messageId.value);
    }
    if (memberId.present) {
      map['member_id'] = Variable<String>(memberId.value);
    }
    if (routed.present) {
      map['routed'] = Variable<bool>(routed.value);
    }
    if (delivered.present) {
      map['delivered'] = Variable<bool>(delivered.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('MessageReceiptsCompanion(')
          ..write('conversationId: $conversationId, ')
          ..write('messageId: $messageId, ')
          ..write('memberId: $memberId, ')
          ..write('routed: $routed, ')
          ..write('delivered: $delivered, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $StoredPoliciesTable extends StoredPolicies
    with TableInfo<$StoredPoliciesTable, StoredPolicyRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $StoredPoliciesTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<int> id = GeneratedColumn<int>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _signedPolicyMeta = const VerificationMeta(
    'signedPolicy',
  );
  @override
  late final GeneratedColumn<Uint8List> signedPolicy =
      GeneratedColumn<Uint8List>(
        'signed_policy',
        aliasedName,
        false,
        type: DriftSqlType.blob,
        requiredDuringInsert: true,
      );
  @override
  List<GeneratedColumn> get $columns => [id, signedPolicy];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'stored_policies';
  @override
  VerificationContext validateIntegrity(
    Insertable<StoredPolicyRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    }
    if (data.containsKey('signed_policy')) {
      context.handle(
        _signedPolicyMeta,
        signedPolicy.isAcceptableOrUnknown(
          data['signed_policy']!,
          _signedPolicyMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_signedPolicyMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  StoredPolicyRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return StoredPolicyRow(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}id'],
      )!,
      signedPolicy: attachedDatabase.typeMapping.read(
        DriftSqlType.blob,
        data['${effectivePrefix}signed_policy'],
      )!,
    );
  }

  @override
  $StoredPoliciesTable createAlias(String alias) {
    return $StoredPoliciesTable(attachedDatabase, alias);
  }
}

class StoredPolicyRow extends DataClass implements Insertable<StoredPolicyRow> {
  /// Always 0.
  final int id;
  final Uint8List signedPolicy;
  const StoredPolicyRow({required this.id, required this.signedPolicy});
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<int>(id);
    map['signed_policy'] = Variable<Uint8List>(signedPolicy);
    return map;
  }

  StoredPoliciesCompanion toCompanion(bool nullToAbsent) {
    return StoredPoliciesCompanion(
      id: Value(id),
      signedPolicy: Value(signedPolicy),
    );
  }

  factory StoredPolicyRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return StoredPolicyRow(
      id: serializer.fromJson<int>(json['id']),
      signedPolicy: serializer.fromJson<Uint8List>(json['signedPolicy']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<int>(id),
      'signedPolicy': serializer.toJson<Uint8List>(signedPolicy),
    };
  }

  StoredPolicyRow copyWith({int? id, Uint8List? signedPolicy}) =>
      StoredPolicyRow(
        id: id ?? this.id,
        signedPolicy: signedPolicy ?? this.signedPolicy,
      );
  StoredPolicyRow copyWithCompanion(StoredPoliciesCompanion data) {
    return StoredPolicyRow(
      id: data.id.present ? data.id.value : this.id,
      signedPolicy: data.signedPolicy.present
          ? data.signedPolicy.value
          : this.signedPolicy,
    );
  }

  @override
  String toString() {
    return (StringBuffer('StoredPolicyRow(')
          ..write('id: $id, ')
          ..write('signedPolicy: $signedPolicy')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(id, $driftBlobEquality.hash(signedPolicy));
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is StoredPolicyRow &&
          other.id == this.id &&
          $driftBlobEquality.equals(other.signedPolicy, this.signedPolicy));
}

class StoredPoliciesCompanion extends UpdateCompanion<StoredPolicyRow> {
  final Value<int> id;
  final Value<Uint8List> signedPolicy;
  const StoredPoliciesCompanion({
    this.id = const Value.absent(),
    this.signedPolicy = const Value.absent(),
  });
  StoredPoliciesCompanion.insert({
    this.id = const Value.absent(),
    required Uint8List signedPolicy,
  }) : signedPolicy = Value(signedPolicy);
  static Insertable<StoredPolicyRow> custom({
    Expression<int>? id,
    Expression<Uint8List>? signedPolicy,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (signedPolicy != null) 'signed_policy': signedPolicy,
    });
  }

  StoredPoliciesCompanion copyWith({
    Value<int>? id,
    Value<Uint8List>? signedPolicy,
  }) {
    return StoredPoliciesCompanion(
      id: id ?? this.id,
      signedPolicy: signedPolicy ?? this.signedPolicy,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<int>(id.value);
    }
    if (signedPolicy.present) {
      map['signed_policy'] = Variable<Uint8List>(signedPolicy.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('StoredPoliciesCompanion(')
          ..write('id: $id, ')
          ..write('signedPolicy: $signedPolicy')
          ..write(')'))
        .toString();
  }
}

class $KeyBundlesTable extends KeyBundles
    with TableInfo<$KeyBundlesTable, KeyBundleRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $KeyBundlesTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _fingerprintMeta = const VerificationMeta(
    'fingerprint',
  );
  @override
  late final GeneratedColumn<Uint8List> fingerprint =
      GeneratedColumn<Uint8List>(
        'fingerprint',
        aliasedName,
        false,
        type: DriftSqlType.blob,
        requiredDuringInsert: true,
      );
  static const VerificationMeta _seqMeta = const VerificationMeta('seq');
  @override
  late final GeneratedColumn<int> seq = GeneratedColumn<int>(
    'seq',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _bundleHashMeta = const VerificationMeta(
    'bundleHash',
  );
  @override
  late final GeneratedColumn<Uint8List> bundleHash = GeneratedColumn<Uint8List>(
    'bundle_hash',
    aliasedName,
    false,
    type: DriftSqlType.blob,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _keepUntilMeta = const VerificationMeta(
    'keepUntil',
  );
  @override
  late final GeneratedColumn<int> keepUntil = GeneratedColumn<int>(
    'keep_until',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _signedBundleMeta = const VerificationMeta(
    'signedBundle',
  );
  @override
  late final GeneratedColumn<Uint8List> signedBundle =
      GeneratedColumn<Uint8List>(
        'signed_bundle',
        aliasedName,
        true,
        type: DriftSqlType.blob,
        requiredDuringInsert: false,
      );
  static const VerificationMeta _updatedAtMeta = const VerificationMeta(
    'updatedAt',
  );
  @override
  late final GeneratedColumn<int> updatedAt = GeneratedColumn<int>(
    'updated_at',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [
    fingerprint,
    seq,
    bundleHash,
    keepUntil,
    signedBundle,
    updatedAt,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'key_bundles';
  @override
  VerificationContext validateIntegrity(
    Insertable<KeyBundleRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('fingerprint')) {
      context.handle(
        _fingerprintMeta,
        fingerprint.isAcceptableOrUnknown(
          data['fingerprint']!,
          _fingerprintMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_fingerprintMeta);
    }
    if (data.containsKey('seq')) {
      context.handle(
        _seqMeta,
        seq.isAcceptableOrUnknown(data['seq']!, _seqMeta),
      );
    } else if (isInserting) {
      context.missing(_seqMeta);
    }
    if (data.containsKey('bundle_hash')) {
      context.handle(
        _bundleHashMeta,
        bundleHash.isAcceptableOrUnknown(data['bundle_hash']!, _bundleHashMeta),
      );
    } else if (isInserting) {
      context.missing(_bundleHashMeta);
    }
    if (data.containsKey('keep_until')) {
      context.handle(
        _keepUntilMeta,
        keepUntil.isAcceptableOrUnknown(data['keep_until']!, _keepUntilMeta),
      );
    } else if (isInserting) {
      context.missing(_keepUntilMeta);
    }
    if (data.containsKey('signed_bundle')) {
      context.handle(
        _signedBundleMeta,
        signedBundle.isAcceptableOrUnknown(
          data['signed_bundle']!,
          _signedBundleMeta,
        ),
      );
    }
    if (data.containsKey('updated_at')) {
      context.handle(
        _updatedAtMeta,
        updatedAt.isAcceptableOrUnknown(data['updated_at']!, _updatedAtMeta),
      );
    } else if (isInserting) {
      context.missing(_updatedAtMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {fingerprint};
  @override
  KeyBundleRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return KeyBundleRow(
      fingerprint: attachedDatabase.typeMapping.read(
        DriftSqlType.blob,
        data['${effectivePrefix}fingerprint'],
      )!,
      seq: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}seq'],
      )!,
      bundleHash: attachedDatabase.typeMapping.read(
        DriftSqlType.blob,
        data['${effectivePrefix}bundle_hash'],
      )!,
      keepUntil: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}keep_until'],
      )!,
      signedBundle: attachedDatabase.typeMapping.read(
        DriftSqlType.blob,
        data['${effectivePrefix}signed_bundle'],
      ),
      updatedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}updated_at'],
      )!,
    );
  }

  @override
  $KeyBundlesTable createAlias(String alias) {
    return $KeyBundlesTable(attachedDatabase, alias);
  }
}

class KeyBundleRow extends DataClass implements Insertable<KeyBundleRow> {
  final Uint8List fingerprint;
  final int seq;
  final Uint8List bundleHash;

  /// Unix seconds.
  final int keepUntil;
  final Uint8List? signedBundle;

  /// Milliseconds since the epoch of the last change; rows are handed back in
  /// this order.
  final int updatedAt;
  const KeyBundleRow({
    required this.fingerprint,
    required this.seq,
    required this.bundleHash,
    required this.keepUntil,
    this.signedBundle,
    required this.updatedAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['fingerprint'] = Variable<Uint8List>(fingerprint);
    map['seq'] = Variable<int>(seq);
    map['bundle_hash'] = Variable<Uint8List>(bundleHash);
    map['keep_until'] = Variable<int>(keepUntil);
    if (!nullToAbsent || signedBundle != null) {
      map['signed_bundle'] = Variable<Uint8List>(signedBundle);
    }
    map['updated_at'] = Variable<int>(updatedAt);
    return map;
  }

  KeyBundlesCompanion toCompanion(bool nullToAbsent) {
    return KeyBundlesCompanion(
      fingerprint: Value(fingerprint),
      seq: Value(seq),
      bundleHash: Value(bundleHash),
      keepUntil: Value(keepUntil),
      signedBundle: signedBundle == null && nullToAbsent
          ? const Value.absent()
          : Value(signedBundle),
      updatedAt: Value(updatedAt),
    );
  }

  factory KeyBundleRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return KeyBundleRow(
      fingerprint: serializer.fromJson<Uint8List>(json['fingerprint']),
      seq: serializer.fromJson<int>(json['seq']),
      bundleHash: serializer.fromJson<Uint8List>(json['bundleHash']),
      keepUntil: serializer.fromJson<int>(json['keepUntil']),
      signedBundle: serializer.fromJson<Uint8List?>(json['signedBundle']),
      updatedAt: serializer.fromJson<int>(json['updatedAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'fingerprint': serializer.toJson<Uint8List>(fingerprint),
      'seq': serializer.toJson<int>(seq),
      'bundleHash': serializer.toJson<Uint8List>(bundleHash),
      'keepUntil': serializer.toJson<int>(keepUntil),
      'signedBundle': serializer.toJson<Uint8List?>(signedBundle),
      'updatedAt': serializer.toJson<int>(updatedAt),
    };
  }

  KeyBundleRow copyWith({
    Uint8List? fingerprint,
    int? seq,
    Uint8List? bundleHash,
    int? keepUntil,
    Value<Uint8List?> signedBundle = const Value.absent(),
    int? updatedAt,
  }) => KeyBundleRow(
    fingerprint: fingerprint ?? this.fingerprint,
    seq: seq ?? this.seq,
    bundleHash: bundleHash ?? this.bundleHash,
    keepUntil: keepUntil ?? this.keepUntil,
    signedBundle: signedBundle.present ? signedBundle.value : this.signedBundle,
    updatedAt: updatedAt ?? this.updatedAt,
  );
  KeyBundleRow copyWithCompanion(KeyBundlesCompanion data) {
    return KeyBundleRow(
      fingerprint: data.fingerprint.present
          ? data.fingerprint.value
          : this.fingerprint,
      seq: data.seq.present ? data.seq.value : this.seq,
      bundleHash: data.bundleHash.present
          ? data.bundleHash.value
          : this.bundleHash,
      keepUntil: data.keepUntil.present ? data.keepUntil.value : this.keepUntil,
      signedBundle: data.signedBundle.present
          ? data.signedBundle.value
          : this.signedBundle,
      updatedAt: data.updatedAt.present ? data.updatedAt.value : this.updatedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('KeyBundleRow(')
          ..write('fingerprint: $fingerprint, ')
          ..write('seq: $seq, ')
          ..write('bundleHash: $bundleHash, ')
          ..write('keepUntil: $keepUntil, ')
          ..write('signedBundle: $signedBundle, ')
          ..write('updatedAt: $updatedAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    $driftBlobEquality.hash(fingerprint),
    seq,
    $driftBlobEquality.hash(bundleHash),
    keepUntil,
    $driftBlobEquality.hash(signedBundle),
    updatedAt,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is KeyBundleRow &&
          $driftBlobEquality.equals(other.fingerprint, this.fingerprint) &&
          other.seq == this.seq &&
          $driftBlobEquality.equals(other.bundleHash, this.bundleHash) &&
          other.keepUntil == this.keepUntil &&
          $driftBlobEquality.equals(other.signedBundle, this.signedBundle) &&
          other.updatedAt == this.updatedAt);
}

class KeyBundlesCompanion extends UpdateCompanion<KeyBundleRow> {
  final Value<Uint8List> fingerprint;
  final Value<int> seq;
  final Value<Uint8List> bundleHash;
  final Value<int> keepUntil;
  final Value<Uint8List?> signedBundle;
  final Value<int> updatedAt;
  final Value<int> rowid;
  const KeyBundlesCompanion({
    this.fingerprint = const Value.absent(),
    this.seq = const Value.absent(),
    this.bundleHash = const Value.absent(),
    this.keepUntil = const Value.absent(),
    this.signedBundle = const Value.absent(),
    this.updatedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  KeyBundlesCompanion.insert({
    required Uint8List fingerprint,
    required int seq,
    required Uint8List bundleHash,
    required int keepUntil,
    this.signedBundle = const Value.absent(),
    required int updatedAt,
    this.rowid = const Value.absent(),
  }) : fingerprint = Value(fingerprint),
       seq = Value(seq),
       bundleHash = Value(bundleHash),
       keepUntil = Value(keepUntil),
       updatedAt = Value(updatedAt);
  static Insertable<KeyBundleRow> custom({
    Expression<Uint8List>? fingerprint,
    Expression<int>? seq,
    Expression<Uint8List>? bundleHash,
    Expression<int>? keepUntil,
    Expression<Uint8List>? signedBundle,
    Expression<int>? updatedAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (fingerprint != null) 'fingerprint': fingerprint,
      if (seq != null) 'seq': seq,
      if (bundleHash != null) 'bundle_hash': bundleHash,
      if (keepUntil != null) 'keep_until': keepUntil,
      if (signedBundle != null) 'signed_bundle': signedBundle,
      if (updatedAt != null) 'updated_at': updatedAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  KeyBundlesCompanion copyWith({
    Value<Uint8List>? fingerprint,
    Value<int>? seq,
    Value<Uint8List>? bundleHash,
    Value<int>? keepUntil,
    Value<Uint8List?>? signedBundle,
    Value<int>? updatedAt,
    Value<int>? rowid,
  }) {
    return KeyBundlesCompanion(
      fingerprint: fingerprint ?? this.fingerprint,
      seq: seq ?? this.seq,
      bundleHash: bundleHash ?? this.bundleHash,
      keepUntil: keepUntil ?? this.keepUntil,
      signedBundle: signedBundle ?? this.signedBundle,
      updatedAt: updatedAt ?? this.updatedAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (fingerprint.present) {
      map['fingerprint'] = Variable<Uint8List>(fingerprint.value);
    }
    if (seq.present) {
      map['seq'] = Variable<int>(seq.value);
    }
    if (bundleHash.present) {
      map['bundle_hash'] = Variable<Uint8List>(bundleHash.value);
    }
    if (keepUntil.present) {
      map['keep_until'] = Variable<int>(keepUntil.value);
    }
    if (signedBundle.present) {
      map['signed_bundle'] = Variable<Uint8List>(signedBundle.value);
    }
    if (updatedAt.present) {
      map['updated_at'] = Variable<int>(updatedAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('KeyBundlesCompanion(')
          ..write('fingerprint: $fingerprint, ')
          ..write('seq: $seq, ')
          ..write('bundleHash: $bundleHash, ')
          ..write('keepUntil: $keepUntil, ')
          ..write('signedBundle: $signedBundle, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $UnsentInvitesTable extends UnsentInvites
    with TableInfo<$UnsentInvitesTable, UnsentInviteRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $UnsentInvitesTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _groupIdMeta = const VerificationMeta(
    'groupId',
  );
  @override
  late final GeneratedColumn<String> groupId = GeneratedColumn<String>(
    'group_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _conversationIdMeta = const VerificationMeta(
    'conversationId',
  );
  @override
  late final GeneratedColumn<String> conversationId = GeneratedColumn<String>(
    'conversation_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [groupId, conversationId];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'unsent_invites';
  @override
  VerificationContext validateIntegrity(
    Insertable<UnsentInviteRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('group_id')) {
      context.handle(
        _groupIdMeta,
        groupId.isAcceptableOrUnknown(data['group_id']!, _groupIdMeta),
      );
    } else if (isInserting) {
      context.missing(_groupIdMeta);
    }
    if (data.containsKey('conversation_id')) {
      context.handle(
        _conversationIdMeta,
        conversationId.isAcceptableOrUnknown(
          data['conversation_id']!,
          _conversationIdMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_conversationIdMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {groupId, conversationId};
  @override
  UnsentInviteRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return UnsentInviteRow(
      groupId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}group_id'],
      )!,
      conversationId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}conversation_id'],
      )!,
    );
  }

  @override
  $UnsentInvitesTable createAlias(String alias) {
    return $UnsentInvitesTable(attachedDatabase, alias);
  }
}

class UnsentInviteRow extends DataClass implements Insertable<UnsentInviteRow> {
  final String groupId;
  final String conversationId;
  const UnsentInviteRow({required this.groupId, required this.conversationId});
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['group_id'] = Variable<String>(groupId);
    map['conversation_id'] = Variable<String>(conversationId);
    return map;
  }

  UnsentInvitesCompanion toCompanion(bool nullToAbsent) {
    return UnsentInvitesCompanion(
      groupId: Value(groupId),
      conversationId: Value(conversationId),
    );
  }

  factory UnsentInviteRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return UnsentInviteRow(
      groupId: serializer.fromJson<String>(json['groupId']),
      conversationId: serializer.fromJson<String>(json['conversationId']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'groupId': serializer.toJson<String>(groupId),
      'conversationId': serializer.toJson<String>(conversationId),
    };
  }

  UnsentInviteRow copyWith({String? groupId, String? conversationId}) =>
      UnsentInviteRow(
        groupId: groupId ?? this.groupId,
        conversationId: conversationId ?? this.conversationId,
      );
  UnsentInviteRow copyWithCompanion(UnsentInvitesCompanion data) {
    return UnsentInviteRow(
      groupId: data.groupId.present ? data.groupId.value : this.groupId,
      conversationId: data.conversationId.present
          ? data.conversationId.value
          : this.conversationId,
    );
  }

  @override
  String toString() {
    return (StringBuffer('UnsentInviteRow(')
          ..write('groupId: $groupId, ')
          ..write('conversationId: $conversationId')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(groupId, conversationId);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is UnsentInviteRow &&
          other.groupId == this.groupId &&
          other.conversationId == this.conversationId);
}

class UnsentInvitesCompanion extends UpdateCompanion<UnsentInviteRow> {
  final Value<String> groupId;
  final Value<String> conversationId;
  final Value<int> rowid;
  const UnsentInvitesCompanion({
    this.groupId = const Value.absent(),
    this.conversationId = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  UnsentInvitesCompanion.insert({
    required String groupId,
    required String conversationId,
    this.rowid = const Value.absent(),
  }) : groupId = Value(groupId),
       conversationId = Value(conversationId);
  static Insertable<UnsentInviteRow> custom({
    Expression<String>? groupId,
    Expression<String>? conversationId,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (groupId != null) 'group_id': groupId,
      if (conversationId != null) 'conversation_id': conversationId,
      if (rowid != null) 'rowid': rowid,
    });
  }

  UnsentInvitesCompanion copyWith({
    Value<String>? groupId,
    Value<String>? conversationId,
    Value<int>? rowid,
  }) {
    return UnsentInvitesCompanion(
      groupId: groupId ?? this.groupId,
      conversationId: conversationId ?? this.conversationId,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (groupId.present) {
      map['group_id'] = Variable<String>(groupId.value);
    }
    if (conversationId.present) {
      map['conversation_id'] = Variable<String>(conversationId.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('UnsentInvitesCompanion(')
          ..write('groupId: $groupId, ')
          ..write('conversationId: $conversationId, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $ChatStatesTable extends ChatStates
    with TableInfo<$ChatStatesTable, ChatStateRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $ChatStatesTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _conversationIdMeta = const VerificationMeta(
    'conversationId',
  );
  @override
  late final GeneratedColumn<String> conversationId = GeneratedColumn<String>(
    'conversation_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _readUpToMeta = const VerificationMeta(
    'readUpTo',
  );
  @override
  late final GeneratedColumn<int> readUpTo = GeneratedColumn<int>(
    'read_up_to',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _draftMeta = const VerificationMeta('draft');
  @override
  late final GeneratedColumn<String> draft = GeneratedColumn<String>(
    'draft',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  @override
  List<GeneratedColumn> get $columns => [conversationId, readUpTo, draft];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'chat_states';
  @override
  VerificationContext validateIntegrity(
    Insertable<ChatStateRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('conversation_id')) {
      context.handle(
        _conversationIdMeta,
        conversationId.isAcceptableOrUnknown(
          data['conversation_id']!,
          _conversationIdMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_conversationIdMeta);
    }
    if (data.containsKey('read_up_to')) {
      context.handle(
        _readUpToMeta,
        readUpTo.isAcceptableOrUnknown(data['read_up_to']!, _readUpToMeta),
      );
    }
    if (data.containsKey('draft')) {
      context.handle(
        _draftMeta,
        draft.isAcceptableOrUnknown(data['draft']!, _draftMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {conversationId};
  @override
  ChatStateRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return ChatStateRow(
      conversationId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}conversation_id'],
      )!,
      readUpTo: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}read_up_to'],
      )!,
      draft: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}draft'],
      ),
    );
  }

  @override
  $ChatStatesTable createAlias(String alias) {
    return $ChatStatesTable(attachedDatabase, alias);
  }
}

class ChatStateRow extends DataClass implements Insertable<ChatStateRow> {
  final String conversationId;

  /// Row id of the newest message that has been read.
  final int readUpTo;

  /// Text typed but not sent.
  final String? draft;
  const ChatStateRow({
    required this.conversationId,
    required this.readUpTo,
    this.draft,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['conversation_id'] = Variable<String>(conversationId);
    map['read_up_to'] = Variable<int>(readUpTo);
    if (!nullToAbsent || draft != null) {
      map['draft'] = Variable<String>(draft);
    }
    return map;
  }

  ChatStatesCompanion toCompanion(bool nullToAbsent) {
    return ChatStatesCompanion(
      conversationId: Value(conversationId),
      readUpTo: Value(readUpTo),
      draft: draft == null && nullToAbsent
          ? const Value.absent()
          : Value(draft),
    );
  }

  factory ChatStateRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return ChatStateRow(
      conversationId: serializer.fromJson<String>(json['conversationId']),
      readUpTo: serializer.fromJson<int>(json['readUpTo']),
      draft: serializer.fromJson<String?>(json['draft']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'conversationId': serializer.toJson<String>(conversationId),
      'readUpTo': serializer.toJson<int>(readUpTo),
      'draft': serializer.toJson<String?>(draft),
    };
  }

  ChatStateRow copyWith({
    String? conversationId,
    int? readUpTo,
    Value<String?> draft = const Value.absent(),
  }) => ChatStateRow(
    conversationId: conversationId ?? this.conversationId,
    readUpTo: readUpTo ?? this.readUpTo,
    draft: draft.present ? draft.value : this.draft,
  );
  ChatStateRow copyWithCompanion(ChatStatesCompanion data) {
    return ChatStateRow(
      conversationId: data.conversationId.present
          ? data.conversationId.value
          : this.conversationId,
      readUpTo: data.readUpTo.present ? data.readUpTo.value : this.readUpTo,
      draft: data.draft.present ? data.draft.value : this.draft,
    );
  }

  @override
  String toString() {
    return (StringBuffer('ChatStateRow(')
          ..write('conversationId: $conversationId, ')
          ..write('readUpTo: $readUpTo, ')
          ..write('draft: $draft')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(conversationId, readUpTo, draft);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is ChatStateRow &&
          other.conversationId == this.conversationId &&
          other.readUpTo == this.readUpTo &&
          other.draft == this.draft);
}

class ChatStatesCompanion extends UpdateCompanion<ChatStateRow> {
  final Value<String> conversationId;
  final Value<int> readUpTo;
  final Value<String?> draft;
  final Value<int> rowid;
  const ChatStatesCompanion({
    this.conversationId = const Value.absent(),
    this.readUpTo = const Value.absent(),
    this.draft = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  ChatStatesCompanion.insert({
    required String conversationId,
    this.readUpTo = const Value.absent(),
    this.draft = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : conversationId = Value(conversationId);
  static Insertable<ChatStateRow> custom({
    Expression<String>? conversationId,
    Expression<int>? readUpTo,
    Expression<String>? draft,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (conversationId != null) 'conversation_id': conversationId,
      if (readUpTo != null) 'read_up_to': readUpTo,
      if (draft != null) 'draft': draft,
      if (rowid != null) 'rowid': rowid,
    });
  }

  ChatStatesCompanion copyWith({
    Value<String>? conversationId,
    Value<int>? readUpTo,
    Value<String?>? draft,
    Value<int>? rowid,
  }) {
    return ChatStatesCompanion(
      conversationId: conversationId ?? this.conversationId,
      readUpTo: readUpTo ?? this.readUpTo,
      draft: draft ?? this.draft,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (conversationId.present) {
      map['conversation_id'] = Variable<String>(conversationId.value);
    }
    if (readUpTo.present) {
      map['read_up_to'] = Variable<int>(readUpTo.value);
    }
    if (draft.present) {
      map['draft'] = Variable<String>(draft.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('ChatStatesCompanion(')
          ..write('conversationId: $conversationId, ')
          ..write('readUpTo: $readUpTo, ')
          ..write('draft: $draft, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $ContactSignsTable extends ContactSigns
    with TableInfo<$ContactSignsTable, ContactSignRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $ContactSignsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _conversationIdMeta = const VerificationMeta(
    'conversationId',
  );
  @override
  late final GeneratedColumn<String> conversationId = GeneratedColumn<String>(
    'conversation_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _lastOnlineAtMeta = const VerificationMeta(
    'lastOnlineAt',
  );
  @override
  late final GeneratedColumn<int> lastOnlineAt = GeneratedColumn<int>(
    'last_online_at',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _askedAtMeta = const VerificationMeta(
    'askedAt',
  );
  @override
  late final GeneratedColumn<int> askedAt = GeneratedColumn<int>(
    'asked_at',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _toldAtMeta = const VerificationMeta('toldAt');
  @override
  late final GeneratedColumn<int> toldAt = GeneratedColumn<int>(
    'told_at',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _releasedAtMeta = const VerificationMeta(
    'releasedAt',
  );
  @override
  late final GeneratedColumn<int> releasedAt = GeneratedColumn<int>(
    'released_at',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _unansweredMeta = const VerificationMeta(
    'unanswered',
  );
  @override
  late final GeneratedColumn<int> unanswered = GeneratedColumn<int>(
    'unanswered',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _memoryMeta = const VerificationMeta('memory');
  @override
  late final GeneratedColumn<String> memory = GeneratedColumn<String>(
    'memory',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  @override
  List<GeneratedColumn> get $columns => [
    conversationId,
    lastOnlineAt,
    askedAt,
    toldAt,
    releasedAt,
    unanswered,
    memory,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'contact_signs';
  @override
  VerificationContext validateIntegrity(
    Insertable<ContactSignRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('conversation_id')) {
      context.handle(
        _conversationIdMeta,
        conversationId.isAcceptableOrUnknown(
          data['conversation_id']!,
          _conversationIdMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_conversationIdMeta);
    }
    if (data.containsKey('last_online_at')) {
      context.handle(
        _lastOnlineAtMeta,
        lastOnlineAt.isAcceptableOrUnknown(
          data['last_online_at']!,
          _lastOnlineAtMeta,
        ),
      );
    }
    if (data.containsKey('asked_at')) {
      context.handle(
        _askedAtMeta,
        askedAt.isAcceptableOrUnknown(data['asked_at']!, _askedAtMeta),
      );
    }
    if (data.containsKey('told_at')) {
      context.handle(
        _toldAtMeta,
        toldAt.isAcceptableOrUnknown(data['told_at']!, _toldAtMeta),
      );
    }
    if (data.containsKey('released_at')) {
      context.handle(
        _releasedAtMeta,
        releasedAt.isAcceptableOrUnknown(data['released_at']!, _releasedAtMeta),
      );
    }
    if (data.containsKey('unanswered')) {
      context.handle(
        _unansweredMeta,
        unanswered.isAcceptableOrUnknown(data['unanswered']!, _unansweredMeta),
      );
    }
    if (data.containsKey('memory')) {
      context.handle(
        _memoryMeta,
        memory.isAcceptableOrUnknown(data['memory']!, _memoryMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {conversationId};
  @override
  ContactSignRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return ContactSignRow(
      conversationId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}conversation_id'],
      )!,
      lastOnlineAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}last_online_at'],
      ),
      askedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}asked_at'],
      ),
      toldAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}told_at'],
      ),
      releasedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}released_at'],
      ),
      unanswered: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}unanswered'],
      )!,
      memory: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}memory'],
      ),
    );
  }

  @override
  $ContactSignsTable createAlias(String alias) {
    return $ContactSignsTable(attachedDatabase, alias);
  }
}

class ContactSignRow extends DataClass implements Insertable<ContactSignRow> {
  final String conversationId;
  final int? lastOnlineAt;
  final int? askedAt;
  final int? toldAt;
  final int? releasedAt;
  final int unanswered;
  final String? memory;
  const ContactSignRow({
    required this.conversationId,
    this.lastOnlineAt,
    this.askedAt,
    this.toldAt,
    this.releasedAt,
    required this.unanswered,
    this.memory,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['conversation_id'] = Variable<String>(conversationId);
    if (!nullToAbsent || lastOnlineAt != null) {
      map['last_online_at'] = Variable<int>(lastOnlineAt);
    }
    if (!nullToAbsent || askedAt != null) {
      map['asked_at'] = Variable<int>(askedAt);
    }
    if (!nullToAbsent || toldAt != null) {
      map['told_at'] = Variable<int>(toldAt);
    }
    if (!nullToAbsent || releasedAt != null) {
      map['released_at'] = Variable<int>(releasedAt);
    }
    map['unanswered'] = Variable<int>(unanswered);
    if (!nullToAbsent || memory != null) {
      map['memory'] = Variable<String>(memory);
    }
    return map;
  }

  ContactSignsCompanion toCompanion(bool nullToAbsent) {
    return ContactSignsCompanion(
      conversationId: Value(conversationId),
      lastOnlineAt: lastOnlineAt == null && nullToAbsent
          ? const Value.absent()
          : Value(lastOnlineAt),
      askedAt: askedAt == null && nullToAbsent
          ? const Value.absent()
          : Value(askedAt),
      toldAt: toldAt == null && nullToAbsent
          ? const Value.absent()
          : Value(toldAt),
      releasedAt: releasedAt == null && nullToAbsent
          ? const Value.absent()
          : Value(releasedAt),
      unanswered: Value(unanswered),
      memory: memory == null && nullToAbsent
          ? const Value.absent()
          : Value(memory),
    );
  }

  factory ContactSignRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return ContactSignRow(
      conversationId: serializer.fromJson<String>(json['conversationId']),
      lastOnlineAt: serializer.fromJson<int?>(json['lastOnlineAt']),
      askedAt: serializer.fromJson<int?>(json['askedAt']),
      toldAt: serializer.fromJson<int?>(json['toldAt']),
      releasedAt: serializer.fromJson<int?>(json['releasedAt']),
      unanswered: serializer.fromJson<int>(json['unanswered']),
      memory: serializer.fromJson<String?>(json['memory']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'conversationId': serializer.toJson<String>(conversationId),
      'lastOnlineAt': serializer.toJson<int?>(lastOnlineAt),
      'askedAt': serializer.toJson<int?>(askedAt),
      'toldAt': serializer.toJson<int?>(toldAt),
      'releasedAt': serializer.toJson<int?>(releasedAt),
      'unanswered': serializer.toJson<int>(unanswered),
      'memory': serializer.toJson<String?>(memory),
    };
  }

  ContactSignRow copyWith({
    String? conversationId,
    Value<int?> lastOnlineAt = const Value.absent(),
    Value<int?> askedAt = const Value.absent(),
    Value<int?> toldAt = const Value.absent(),
    Value<int?> releasedAt = const Value.absent(),
    int? unanswered,
    Value<String?> memory = const Value.absent(),
  }) => ContactSignRow(
    conversationId: conversationId ?? this.conversationId,
    lastOnlineAt: lastOnlineAt.present ? lastOnlineAt.value : this.lastOnlineAt,
    askedAt: askedAt.present ? askedAt.value : this.askedAt,
    toldAt: toldAt.present ? toldAt.value : this.toldAt,
    releasedAt: releasedAt.present ? releasedAt.value : this.releasedAt,
    unanswered: unanswered ?? this.unanswered,
    memory: memory.present ? memory.value : this.memory,
  );
  ContactSignRow copyWithCompanion(ContactSignsCompanion data) {
    return ContactSignRow(
      conversationId: data.conversationId.present
          ? data.conversationId.value
          : this.conversationId,
      lastOnlineAt: data.lastOnlineAt.present
          ? data.lastOnlineAt.value
          : this.lastOnlineAt,
      askedAt: data.askedAt.present ? data.askedAt.value : this.askedAt,
      toldAt: data.toldAt.present ? data.toldAt.value : this.toldAt,
      releasedAt: data.releasedAt.present
          ? data.releasedAt.value
          : this.releasedAt,
      unanswered: data.unanswered.present
          ? data.unanswered.value
          : this.unanswered,
      memory: data.memory.present ? data.memory.value : this.memory,
    );
  }

  @override
  String toString() {
    return (StringBuffer('ContactSignRow(')
          ..write('conversationId: $conversationId, ')
          ..write('lastOnlineAt: $lastOnlineAt, ')
          ..write('askedAt: $askedAt, ')
          ..write('toldAt: $toldAt, ')
          ..write('releasedAt: $releasedAt, ')
          ..write('unanswered: $unanswered, ')
          ..write('memory: $memory')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    conversationId,
    lastOnlineAt,
    askedAt,
    toldAt,
    releasedAt,
    unanswered,
    memory,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is ContactSignRow &&
          other.conversationId == this.conversationId &&
          other.lastOnlineAt == this.lastOnlineAt &&
          other.askedAt == this.askedAt &&
          other.toldAt == this.toldAt &&
          other.releasedAt == this.releasedAt &&
          other.unanswered == this.unanswered &&
          other.memory == this.memory);
}

class ContactSignsCompanion extends UpdateCompanion<ContactSignRow> {
  final Value<String> conversationId;
  final Value<int?> lastOnlineAt;
  final Value<int?> askedAt;
  final Value<int?> toldAt;
  final Value<int?> releasedAt;
  final Value<int> unanswered;
  final Value<String?> memory;
  final Value<int> rowid;
  const ContactSignsCompanion({
    this.conversationId = const Value.absent(),
    this.lastOnlineAt = const Value.absent(),
    this.askedAt = const Value.absent(),
    this.toldAt = const Value.absent(),
    this.releasedAt = const Value.absent(),
    this.unanswered = const Value.absent(),
    this.memory = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  ContactSignsCompanion.insert({
    required String conversationId,
    this.lastOnlineAt = const Value.absent(),
    this.askedAt = const Value.absent(),
    this.toldAt = const Value.absent(),
    this.releasedAt = const Value.absent(),
    this.unanswered = const Value.absent(),
    this.memory = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : conversationId = Value(conversationId);
  static Insertable<ContactSignRow> custom({
    Expression<String>? conversationId,
    Expression<int>? lastOnlineAt,
    Expression<int>? askedAt,
    Expression<int>? toldAt,
    Expression<int>? releasedAt,
    Expression<int>? unanswered,
    Expression<String>? memory,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (conversationId != null) 'conversation_id': conversationId,
      if (lastOnlineAt != null) 'last_online_at': lastOnlineAt,
      if (askedAt != null) 'asked_at': askedAt,
      if (toldAt != null) 'told_at': toldAt,
      if (releasedAt != null) 'released_at': releasedAt,
      if (unanswered != null) 'unanswered': unanswered,
      if (memory != null) 'memory': memory,
      if (rowid != null) 'rowid': rowid,
    });
  }

  ContactSignsCompanion copyWith({
    Value<String>? conversationId,
    Value<int?>? lastOnlineAt,
    Value<int?>? askedAt,
    Value<int?>? toldAt,
    Value<int?>? releasedAt,
    Value<int>? unanswered,
    Value<String?>? memory,
    Value<int>? rowid,
  }) {
    return ContactSignsCompanion(
      conversationId: conversationId ?? this.conversationId,
      lastOnlineAt: lastOnlineAt ?? this.lastOnlineAt,
      askedAt: askedAt ?? this.askedAt,
      toldAt: toldAt ?? this.toldAt,
      releasedAt: releasedAt ?? this.releasedAt,
      unanswered: unanswered ?? this.unanswered,
      memory: memory ?? this.memory,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (conversationId.present) {
      map['conversation_id'] = Variable<String>(conversationId.value);
    }
    if (lastOnlineAt.present) {
      map['last_online_at'] = Variable<int>(lastOnlineAt.value);
    }
    if (askedAt.present) {
      map['asked_at'] = Variable<int>(askedAt.value);
    }
    if (toldAt.present) {
      map['told_at'] = Variable<int>(toldAt.value);
    }
    if (releasedAt.present) {
      map['released_at'] = Variable<int>(releasedAt.value);
    }
    if (unanswered.present) {
      map['unanswered'] = Variable<int>(unanswered.value);
    }
    if (memory.present) {
      map['memory'] = Variable<String>(memory.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('ContactSignsCompanion(')
          ..write('conversationId: $conversationId, ')
          ..write('lastOnlineAt: $lastOnlineAt, ')
          ..write('askedAt: $askedAt, ')
          ..write('toldAt: $toldAt, ')
          ..write('releasedAt: $releasedAt, ')
          ..write('unanswered: $unanswered, ')
          ..write('memory: $memory, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $PicturesTable extends Pictures
    with TableInfo<$PicturesTable, PictureRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $PicturesTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _conversationIdMeta = const VerificationMeta(
    'conversationId',
  );
  @override
  late final GeneratedColumn<String> conversationId = GeneratedColumn<String>(
    'conversation_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _outgoingMeta = const VerificationMeta(
    'outgoing',
  );
  @override
  late final GeneratedColumn<bool> outgoing = GeneratedColumn<bool>(
    'outgoing',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: true,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("outgoing" IN (0, 1))',
    ),
  );
  static const VerificationMeta _messageIdMeta = const VerificationMeta(
    'messageId',
  );
  @override
  late final GeneratedColumn<String> messageId = GeneratedColumn<String>(
    'message_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _keyMeta = const VerificationMeta('key');
  @override
  late final GeneratedColumn<Uint8List> key = GeneratedColumn<Uint8List>(
    'key',
    aliasedName,
    true,
    type: DriftSqlType.blob,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _sizeMeta = const VerificationMeta('size');
  @override
  late final GeneratedColumn<int> size = GeneratedColumn<int>(
    'size',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _pieceCountMeta = const VerificationMeta(
    'pieceCount',
  );
  @override
  late final GeneratedColumn<int> pieceCount = GeneratedColumn<int>(
    'piece_count',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _pieceSizeMeta = const VerificationMeta(
    'pieceSize',
  );
  @override
  late final GeneratedColumn<int> pieceSize = GeneratedColumn<int>(
    'piece_size',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _sha256Meta = const VerificationMeta('sha256');
  @override
  late final GeneratedColumn<Uint8List> sha256 = GeneratedColumn<Uint8List>(
    'sha256',
    aliasedName,
    false,
    type: DriftSqlType.blob,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _stateMeta = const VerificationMeta('state');
  @override
  late final GeneratedColumn<int> state = GeneratedColumn<int>(
    'state',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _piecesMeta = const VerificationMeta('pieces');
  @override
  late final GeneratedColumn<Uint8List> pieces = GeneratedColumn<Uint8List>(
    'pieces',
    aliasedName,
    false,
    type: DriftSqlType.blob,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _lastAtMeta = const VerificationMeta('lastAt');
  @override
  late final GeneratedColumn<int> lastAt = GeneratedColumn<int>(
    'last_at',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _stepMeta = const VerificationMeta('step');
  @override
  late final GeneratedColumn<int> step = GeneratedColumn<int>(
    'step',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _createdAtMeta = const VerificationMeta(
    'createdAt',
  );
  @override
  late final GeneratedColumn<int> createdAt = GeneratedColumn<int>(
    'created_at',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _tellMeta = const VerificationMeta('tell');
  @override
  late final GeneratedColumn<int> tell = GeneratedColumn<int>(
    'tell',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _waitedMeta = const VerificationMeta('waited');
  @override
  late final GeneratedColumn<int> waited = GeneratedColumn<int>(
    'waited',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _turnMeta = const VerificationMeta('turn');
  @override
  late final GeneratedColumn<int> turn = GeneratedColumn<int>(
    'turn',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _sentMeta = const VerificationMeta('sent');
  @override
  late final GeneratedColumn<int> sent = GeneratedColumn<int>(
    'sent',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _stalledMeta = const VerificationMeta(
    'stalled',
  );
  @override
  late final GeneratedColumn<int> stalled = GeneratedColumn<int>(
    'stalled',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _fewestMeta = const VerificationMeta('fewest');
  @override
  late final GeneratedColumn<int> fewest = GeneratedColumn<int>(
    'fewest',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _singleMeta = const VerificationMeta('single');
  @override
  late final GeneratedColumn<bool> single = GeneratedColumn<bool>(
    'single',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("single" IN (0, 1))',
    ),
    defaultValue: const Constant(false),
  );
  static const VerificationMeta _nudgesMeta = const VerificationMeta('nudges');
  @override
  late final GeneratedColumn<int> nudges = GeneratedColumn<int>(
    'nudges',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _nudgedAtMeta = const VerificationMeta(
    'nudgedAt',
  );
  @override
  late final GeneratedColumn<int> nudgedAt = GeneratedColumn<int>(
    'nudged_at',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  @override
  List<GeneratedColumn> get $columns => [
    conversationId,
    id,
    outgoing,
    messageId,
    key,
    size,
    pieceCount,
    pieceSize,
    sha256,
    state,
    pieces,
    lastAt,
    step,
    createdAt,
    tell,
    waited,
    turn,
    sent,
    stalled,
    fewest,
    single,
    nudges,
    nudgedAt,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'pictures';
  @override
  VerificationContext validateIntegrity(
    Insertable<PictureRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('conversation_id')) {
      context.handle(
        _conversationIdMeta,
        conversationId.isAcceptableOrUnknown(
          data['conversation_id']!,
          _conversationIdMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_conversationIdMeta);
    }
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('outgoing')) {
      context.handle(
        _outgoingMeta,
        outgoing.isAcceptableOrUnknown(data['outgoing']!, _outgoingMeta),
      );
    } else if (isInserting) {
      context.missing(_outgoingMeta);
    }
    if (data.containsKey('message_id')) {
      context.handle(
        _messageIdMeta,
        messageId.isAcceptableOrUnknown(data['message_id']!, _messageIdMeta),
      );
    } else if (isInserting) {
      context.missing(_messageIdMeta);
    }
    if (data.containsKey('key')) {
      context.handle(
        _keyMeta,
        key.isAcceptableOrUnknown(data['key']!, _keyMeta),
      );
    }
    if (data.containsKey('size')) {
      context.handle(
        _sizeMeta,
        size.isAcceptableOrUnknown(data['size']!, _sizeMeta),
      );
    } else if (isInserting) {
      context.missing(_sizeMeta);
    }
    if (data.containsKey('piece_count')) {
      context.handle(
        _pieceCountMeta,
        pieceCount.isAcceptableOrUnknown(data['piece_count']!, _pieceCountMeta),
      );
    } else if (isInserting) {
      context.missing(_pieceCountMeta);
    }
    if (data.containsKey('piece_size')) {
      context.handle(
        _pieceSizeMeta,
        pieceSize.isAcceptableOrUnknown(data['piece_size']!, _pieceSizeMeta),
      );
    } else if (isInserting) {
      context.missing(_pieceSizeMeta);
    }
    if (data.containsKey('sha256')) {
      context.handle(
        _sha256Meta,
        sha256.isAcceptableOrUnknown(data['sha256']!, _sha256Meta),
      );
    } else if (isInserting) {
      context.missing(_sha256Meta);
    }
    if (data.containsKey('state')) {
      context.handle(
        _stateMeta,
        state.isAcceptableOrUnknown(data['state']!, _stateMeta),
      );
    } else if (isInserting) {
      context.missing(_stateMeta);
    }
    if (data.containsKey('pieces')) {
      context.handle(
        _piecesMeta,
        pieces.isAcceptableOrUnknown(data['pieces']!, _piecesMeta),
      );
    } else if (isInserting) {
      context.missing(_piecesMeta);
    }
    if (data.containsKey('last_at')) {
      context.handle(
        _lastAtMeta,
        lastAt.isAcceptableOrUnknown(data['last_at']!, _lastAtMeta),
      );
    } else if (isInserting) {
      context.missing(_lastAtMeta);
    }
    if (data.containsKey('step')) {
      context.handle(
        _stepMeta,
        step.isAcceptableOrUnknown(data['step']!, _stepMeta),
      );
    }
    if (data.containsKey('created_at')) {
      context.handle(
        _createdAtMeta,
        createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta),
      );
    } else if (isInserting) {
      context.missing(_createdAtMeta);
    }
    if (data.containsKey('tell')) {
      context.handle(
        _tellMeta,
        tell.isAcceptableOrUnknown(data['tell']!, _tellMeta),
      );
    }
    if (data.containsKey('waited')) {
      context.handle(
        _waitedMeta,
        waited.isAcceptableOrUnknown(data['waited']!, _waitedMeta),
      );
    }
    if (data.containsKey('turn')) {
      context.handle(
        _turnMeta,
        turn.isAcceptableOrUnknown(data['turn']!, _turnMeta),
      );
    }
    if (data.containsKey('sent')) {
      context.handle(
        _sentMeta,
        sent.isAcceptableOrUnknown(data['sent']!, _sentMeta),
      );
    }
    if (data.containsKey('stalled')) {
      context.handle(
        _stalledMeta,
        stalled.isAcceptableOrUnknown(data['stalled']!, _stalledMeta),
      );
    }
    if (data.containsKey('fewest')) {
      context.handle(
        _fewestMeta,
        fewest.isAcceptableOrUnknown(data['fewest']!, _fewestMeta),
      );
    }
    if (data.containsKey('single')) {
      context.handle(
        _singleMeta,
        single.isAcceptableOrUnknown(data['single']!, _singleMeta),
      );
    }
    if (data.containsKey('nudges')) {
      context.handle(
        _nudgesMeta,
        nudges.isAcceptableOrUnknown(data['nudges']!, _nudgesMeta),
      );
    }
    if (data.containsKey('nudged_at')) {
      context.handle(
        _nudgedAtMeta,
        nudgedAt.isAcceptableOrUnknown(data['nudged_at']!, _nudgedAtMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {conversationId, id, outgoing};
  @override
  PictureRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return PictureRow(
      conversationId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}conversation_id'],
      )!,
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}id'],
      )!,
      outgoing: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}outgoing'],
      )!,
      messageId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}message_id'],
      )!,
      key: attachedDatabase.typeMapping.read(
        DriftSqlType.blob,
        data['${effectivePrefix}key'],
      ),
      size: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}size'],
      )!,
      pieceCount: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}piece_count'],
      )!,
      pieceSize: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}piece_size'],
      )!,
      sha256: attachedDatabase.typeMapping.read(
        DriftSqlType.blob,
        data['${effectivePrefix}sha256'],
      )!,
      state: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}state'],
      )!,
      pieces: attachedDatabase.typeMapping.read(
        DriftSqlType.blob,
        data['${effectivePrefix}pieces'],
      )!,
      lastAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}last_at'],
      )!,
      step: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}step'],
      )!,
      createdAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}created_at'],
      )!,
      tell: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}tell'],
      )!,
      waited: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}waited'],
      )!,
      turn: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}turn'],
      )!,
      sent: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}sent'],
      )!,
      stalled: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}stalled'],
      )!,
      fewest: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}fewest'],
      )!,
      single: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}single'],
      )!,
      nudges: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}nudges'],
      )!,
      nudgedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}nudged_at'],
      )!,
    );
  }

  @override
  $PicturesTable createAlias(String alias) {
    return $PicturesTable(attachedDatabase, alias);
  }
}

class PictureRow extends DataClass implements Insertable<PictureRow> {
  final String conversationId;
  final String id;
  final bool outgoing;
  final String messageId;
  final Uint8List? key;
  final int size;
  final int pieceCount;
  final int pieceSize;
  final Uint8List sha256;
  final int state;
  final Uint8List pieces;
  final int lastAt;
  final int step;
  final int createdAt;
  final int tell;
  final int waited;
  final int turn;
  final int sent;
  final int stalled;
  final int fewest;
  final bool single;
  final int nudges;
  final int nudgedAt;
  const PictureRow({
    required this.conversationId,
    required this.id,
    required this.outgoing,
    required this.messageId,
    this.key,
    required this.size,
    required this.pieceCount,
    required this.pieceSize,
    required this.sha256,
    required this.state,
    required this.pieces,
    required this.lastAt,
    required this.step,
    required this.createdAt,
    required this.tell,
    required this.waited,
    required this.turn,
    required this.sent,
    required this.stalled,
    required this.fewest,
    required this.single,
    required this.nudges,
    required this.nudgedAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['conversation_id'] = Variable<String>(conversationId);
    map['id'] = Variable<String>(id);
    map['outgoing'] = Variable<bool>(outgoing);
    map['message_id'] = Variable<String>(messageId);
    if (!nullToAbsent || key != null) {
      map['key'] = Variable<Uint8List>(key);
    }
    map['size'] = Variable<int>(size);
    map['piece_count'] = Variable<int>(pieceCount);
    map['piece_size'] = Variable<int>(pieceSize);
    map['sha256'] = Variable<Uint8List>(sha256);
    map['state'] = Variable<int>(state);
    map['pieces'] = Variable<Uint8List>(pieces);
    map['last_at'] = Variable<int>(lastAt);
    map['step'] = Variable<int>(step);
    map['created_at'] = Variable<int>(createdAt);
    map['tell'] = Variable<int>(tell);
    map['waited'] = Variable<int>(waited);
    map['turn'] = Variable<int>(turn);
    map['sent'] = Variable<int>(sent);
    map['stalled'] = Variable<int>(stalled);
    map['fewest'] = Variable<int>(fewest);
    map['single'] = Variable<bool>(single);
    map['nudges'] = Variable<int>(nudges);
    map['nudged_at'] = Variable<int>(nudgedAt);
    return map;
  }

  PicturesCompanion toCompanion(bool nullToAbsent) {
    return PicturesCompanion(
      conversationId: Value(conversationId),
      id: Value(id),
      outgoing: Value(outgoing),
      messageId: Value(messageId),
      key: key == null && nullToAbsent ? const Value.absent() : Value(key),
      size: Value(size),
      pieceCount: Value(pieceCount),
      pieceSize: Value(pieceSize),
      sha256: Value(sha256),
      state: Value(state),
      pieces: Value(pieces),
      lastAt: Value(lastAt),
      step: Value(step),
      createdAt: Value(createdAt),
      tell: Value(tell),
      waited: Value(waited),
      turn: Value(turn),
      sent: Value(sent),
      stalled: Value(stalled),
      fewest: Value(fewest),
      single: Value(single),
      nudges: Value(nudges),
      nudgedAt: Value(nudgedAt),
    );
  }

  factory PictureRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return PictureRow(
      conversationId: serializer.fromJson<String>(json['conversationId']),
      id: serializer.fromJson<String>(json['id']),
      outgoing: serializer.fromJson<bool>(json['outgoing']),
      messageId: serializer.fromJson<String>(json['messageId']),
      key: serializer.fromJson<Uint8List?>(json['key']),
      size: serializer.fromJson<int>(json['size']),
      pieceCount: serializer.fromJson<int>(json['pieceCount']),
      pieceSize: serializer.fromJson<int>(json['pieceSize']),
      sha256: serializer.fromJson<Uint8List>(json['sha256']),
      state: serializer.fromJson<int>(json['state']),
      pieces: serializer.fromJson<Uint8List>(json['pieces']),
      lastAt: serializer.fromJson<int>(json['lastAt']),
      step: serializer.fromJson<int>(json['step']),
      createdAt: serializer.fromJson<int>(json['createdAt']),
      tell: serializer.fromJson<int>(json['tell']),
      waited: serializer.fromJson<int>(json['waited']),
      turn: serializer.fromJson<int>(json['turn']),
      sent: serializer.fromJson<int>(json['sent']),
      stalled: serializer.fromJson<int>(json['stalled']),
      fewest: serializer.fromJson<int>(json['fewest']),
      single: serializer.fromJson<bool>(json['single']),
      nudges: serializer.fromJson<int>(json['nudges']),
      nudgedAt: serializer.fromJson<int>(json['nudgedAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'conversationId': serializer.toJson<String>(conversationId),
      'id': serializer.toJson<String>(id),
      'outgoing': serializer.toJson<bool>(outgoing),
      'messageId': serializer.toJson<String>(messageId),
      'key': serializer.toJson<Uint8List?>(key),
      'size': serializer.toJson<int>(size),
      'pieceCount': serializer.toJson<int>(pieceCount),
      'pieceSize': serializer.toJson<int>(pieceSize),
      'sha256': serializer.toJson<Uint8List>(sha256),
      'state': serializer.toJson<int>(state),
      'pieces': serializer.toJson<Uint8List>(pieces),
      'lastAt': serializer.toJson<int>(lastAt),
      'step': serializer.toJson<int>(step),
      'createdAt': serializer.toJson<int>(createdAt),
      'tell': serializer.toJson<int>(tell),
      'waited': serializer.toJson<int>(waited),
      'turn': serializer.toJson<int>(turn),
      'sent': serializer.toJson<int>(sent),
      'stalled': serializer.toJson<int>(stalled),
      'fewest': serializer.toJson<int>(fewest),
      'single': serializer.toJson<bool>(single),
      'nudges': serializer.toJson<int>(nudges),
      'nudgedAt': serializer.toJson<int>(nudgedAt),
    };
  }

  PictureRow copyWith({
    String? conversationId,
    String? id,
    bool? outgoing,
    String? messageId,
    Value<Uint8List?> key = const Value.absent(),
    int? size,
    int? pieceCount,
    int? pieceSize,
    Uint8List? sha256,
    int? state,
    Uint8List? pieces,
    int? lastAt,
    int? step,
    int? createdAt,
    int? tell,
    int? waited,
    int? turn,
    int? sent,
    int? stalled,
    int? fewest,
    bool? single,
    int? nudges,
    int? nudgedAt,
  }) => PictureRow(
    conversationId: conversationId ?? this.conversationId,
    id: id ?? this.id,
    outgoing: outgoing ?? this.outgoing,
    messageId: messageId ?? this.messageId,
    key: key.present ? key.value : this.key,
    size: size ?? this.size,
    pieceCount: pieceCount ?? this.pieceCount,
    pieceSize: pieceSize ?? this.pieceSize,
    sha256: sha256 ?? this.sha256,
    state: state ?? this.state,
    pieces: pieces ?? this.pieces,
    lastAt: lastAt ?? this.lastAt,
    step: step ?? this.step,
    createdAt: createdAt ?? this.createdAt,
    tell: tell ?? this.tell,
    waited: waited ?? this.waited,
    turn: turn ?? this.turn,
    sent: sent ?? this.sent,
    stalled: stalled ?? this.stalled,
    fewest: fewest ?? this.fewest,
    single: single ?? this.single,
    nudges: nudges ?? this.nudges,
    nudgedAt: nudgedAt ?? this.nudgedAt,
  );
  PictureRow copyWithCompanion(PicturesCompanion data) {
    return PictureRow(
      conversationId: data.conversationId.present
          ? data.conversationId.value
          : this.conversationId,
      id: data.id.present ? data.id.value : this.id,
      outgoing: data.outgoing.present ? data.outgoing.value : this.outgoing,
      messageId: data.messageId.present ? data.messageId.value : this.messageId,
      key: data.key.present ? data.key.value : this.key,
      size: data.size.present ? data.size.value : this.size,
      pieceCount: data.pieceCount.present
          ? data.pieceCount.value
          : this.pieceCount,
      pieceSize: data.pieceSize.present ? data.pieceSize.value : this.pieceSize,
      sha256: data.sha256.present ? data.sha256.value : this.sha256,
      state: data.state.present ? data.state.value : this.state,
      pieces: data.pieces.present ? data.pieces.value : this.pieces,
      lastAt: data.lastAt.present ? data.lastAt.value : this.lastAt,
      step: data.step.present ? data.step.value : this.step,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
      tell: data.tell.present ? data.tell.value : this.tell,
      waited: data.waited.present ? data.waited.value : this.waited,
      turn: data.turn.present ? data.turn.value : this.turn,
      sent: data.sent.present ? data.sent.value : this.sent,
      stalled: data.stalled.present ? data.stalled.value : this.stalled,
      fewest: data.fewest.present ? data.fewest.value : this.fewest,
      single: data.single.present ? data.single.value : this.single,
      nudges: data.nudges.present ? data.nudges.value : this.nudges,
      nudgedAt: data.nudgedAt.present ? data.nudgedAt.value : this.nudgedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('PictureRow(')
          ..write('conversationId: $conversationId, ')
          ..write('id: $id, ')
          ..write('outgoing: $outgoing, ')
          ..write('messageId: $messageId, ')
          ..write('key: $key, ')
          ..write('size: $size, ')
          ..write('pieceCount: $pieceCount, ')
          ..write('pieceSize: $pieceSize, ')
          ..write('sha256: $sha256, ')
          ..write('state: $state, ')
          ..write('pieces: $pieces, ')
          ..write('lastAt: $lastAt, ')
          ..write('step: $step, ')
          ..write('createdAt: $createdAt, ')
          ..write('tell: $tell, ')
          ..write('waited: $waited, ')
          ..write('turn: $turn, ')
          ..write('sent: $sent, ')
          ..write('stalled: $stalled, ')
          ..write('fewest: $fewest, ')
          ..write('single: $single, ')
          ..write('nudges: $nudges, ')
          ..write('nudgedAt: $nudgedAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hashAll([
    conversationId,
    id,
    outgoing,
    messageId,
    $driftBlobEquality.hash(key),
    size,
    pieceCount,
    pieceSize,
    $driftBlobEquality.hash(sha256),
    state,
    $driftBlobEquality.hash(pieces),
    lastAt,
    step,
    createdAt,
    tell,
    waited,
    turn,
    sent,
    stalled,
    fewest,
    single,
    nudges,
    nudgedAt,
  ]);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is PictureRow &&
          other.conversationId == this.conversationId &&
          other.id == this.id &&
          other.outgoing == this.outgoing &&
          other.messageId == this.messageId &&
          $driftBlobEquality.equals(other.key, this.key) &&
          other.size == this.size &&
          other.pieceCount == this.pieceCount &&
          other.pieceSize == this.pieceSize &&
          $driftBlobEquality.equals(other.sha256, this.sha256) &&
          other.state == this.state &&
          $driftBlobEquality.equals(other.pieces, this.pieces) &&
          other.lastAt == this.lastAt &&
          other.step == this.step &&
          other.createdAt == this.createdAt &&
          other.tell == this.tell &&
          other.waited == this.waited &&
          other.turn == this.turn &&
          other.sent == this.sent &&
          other.stalled == this.stalled &&
          other.fewest == this.fewest &&
          other.single == this.single &&
          other.nudges == this.nudges &&
          other.nudgedAt == this.nudgedAt);
}

class PicturesCompanion extends UpdateCompanion<PictureRow> {
  final Value<String> conversationId;
  final Value<String> id;
  final Value<bool> outgoing;
  final Value<String> messageId;
  final Value<Uint8List?> key;
  final Value<int> size;
  final Value<int> pieceCount;
  final Value<int> pieceSize;
  final Value<Uint8List> sha256;
  final Value<int> state;
  final Value<Uint8List> pieces;
  final Value<int> lastAt;
  final Value<int> step;
  final Value<int> createdAt;
  final Value<int> tell;
  final Value<int> waited;
  final Value<int> turn;
  final Value<int> sent;
  final Value<int> stalled;
  final Value<int> fewest;
  final Value<bool> single;
  final Value<int> nudges;
  final Value<int> nudgedAt;
  final Value<int> rowid;
  const PicturesCompanion({
    this.conversationId = const Value.absent(),
    this.id = const Value.absent(),
    this.outgoing = const Value.absent(),
    this.messageId = const Value.absent(),
    this.key = const Value.absent(),
    this.size = const Value.absent(),
    this.pieceCount = const Value.absent(),
    this.pieceSize = const Value.absent(),
    this.sha256 = const Value.absent(),
    this.state = const Value.absent(),
    this.pieces = const Value.absent(),
    this.lastAt = const Value.absent(),
    this.step = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.tell = const Value.absent(),
    this.waited = const Value.absent(),
    this.turn = const Value.absent(),
    this.sent = const Value.absent(),
    this.stalled = const Value.absent(),
    this.fewest = const Value.absent(),
    this.single = const Value.absent(),
    this.nudges = const Value.absent(),
    this.nudgedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  PicturesCompanion.insert({
    required String conversationId,
    required String id,
    required bool outgoing,
    required String messageId,
    this.key = const Value.absent(),
    required int size,
    required int pieceCount,
    required int pieceSize,
    required Uint8List sha256,
    required int state,
    required Uint8List pieces,
    required int lastAt,
    this.step = const Value.absent(),
    required int createdAt,
    this.tell = const Value.absent(),
    this.waited = const Value.absent(),
    this.turn = const Value.absent(),
    this.sent = const Value.absent(),
    this.stalled = const Value.absent(),
    this.fewest = const Value.absent(),
    this.single = const Value.absent(),
    this.nudges = const Value.absent(),
    this.nudgedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : conversationId = Value(conversationId),
       id = Value(id),
       outgoing = Value(outgoing),
       messageId = Value(messageId),
       size = Value(size),
       pieceCount = Value(pieceCount),
       pieceSize = Value(pieceSize),
       sha256 = Value(sha256),
       state = Value(state),
       pieces = Value(pieces),
       lastAt = Value(lastAt),
       createdAt = Value(createdAt);
  static Insertable<PictureRow> custom({
    Expression<String>? conversationId,
    Expression<String>? id,
    Expression<bool>? outgoing,
    Expression<String>? messageId,
    Expression<Uint8List>? key,
    Expression<int>? size,
    Expression<int>? pieceCount,
    Expression<int>? pieceSize,
    Expression<Uint8List>? sha256,
    Expression<int>? state,
    Expression<Uint8List>? pieces,
    Expression<int>? lastAt,
    Expression<int>? step,
    Expression<int>? createdAt,
    Expression<int>? tell,
    Expression<int>? waited,
    Expression<int>? turn,
    Expression<int>? sent,
    Expression<int>? stalled,
    Expression<int>? fewest,
    Expression<bool>? single,
    Expression<int>? nudges,
    Expression<int>? nudgedAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (conversationId != null) 'conversation_id': conversationId,
      if (id != null) 'id': id,
      if (outgoing != null) 'outgoing': outgoing,
      if (messageId != null) 'message_id': messageId,
      if (key != null) 'key': key,
      if (size != null) 'size': size,
      if (pieceCount != null) 'piece_count': pieceCount,
      if (pieceSize != null) 'piece_size': pieceSize,
      if (sha256 != null) 'sha256': sha256,
      if (state != null) 'state': state,
      if (pieces != null) 'pieces': pieces,
      if (lastAt != null) 'last_at': lastAt,
      if (step != null) 'step': step,
      if (createdAt != null) 'created_at': createdAt,
      if (tell != null) 'tell': tell,
      if (waited != null) 'waited': waited,
      if (turn != null) 'turn': turn,
      if (sent != null) 'sent': sent,
      if (stalled != null) 'stalled': stalled,
      if (fewest != null) 'fewest': fewest,
      if (single != null) 'single': single,
      if (nudges != null) 'nudges': nudges,
      if (nudgedAt != null) 'nudged_at': nudgedAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  PicturesCompanion copyWith({
    Value<String>? conversationId,
    Value<String>? id,
    Value<bool>? outgoing,
    Value<String>? messageId,
    Value<Uint8List?>? key,
    Value<int>? size,
    Value<int>? pieceCount,
    Value<int>? pieceSize,
    Value<Uint8List>? sha256,
    Value<int>? state,
    Value<Uint8List>? pieces,
    Value<int>? lastAt,
    Value<int>? step,
    Value<int>? createdAt,
    Value<int>? tell,
    Value<int>? waited,
    Value<int>? turn,
    Value<int>? sent,
    Value<int>? stalled,
    Value<int>? fewest,
    Value<bool>? single,
    Value<int>? nudges,
    Value<int>? nudgedAt,
    Value<int>? rowid,
  }) {
    return PicturesCompanion(
      conversationId: conversationId ?? this.conversationId,
      id: id ?? this.id,
      outgoing: outgoing ?? this.outgoing,
      messageId: messageId ?? this.messageId,
      key: key ?? this.key,
      size: size ?? this.size,
      pieceCount: pieceCount ?? this.pieceCount,
      pieceSize: pieceSize ?? this.pieceSize,
      sha256: sha256 ?? this.sha256,
      state: state ?? this.state,
      pieces: pieces ?? this.pieces,
      lastAt: lastAt ?? this.lastAt,
      step: step ?? this.step,
      createdAt: createdAt ?? this.createdAt,
      tell: tell ?? this.tell,
      waited: waited ?? this.waited,
      turn: turn ?? this.turn,
      sent: sent ?? this.sent,
      stalled: stalled ?? this.stalled,
      fewest: fewest ?? this.fewest,
      single: single ?? this.single,
      nudges: nudges ?? this.nudges,
      nudgedAt: nudgedAt ?? this.nudgedAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (conversationId.present) {
      map['conversation_id'] = Variable<String>(conversationId.value);
    }
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (outgoing.present) {
      map['outgoing'] = Variable<bool>(outgoing.value);
    }
    if (messageId.present) {
      map['message_id'] = Variable<String>(messageId.value);
    }
    if (key.present) {
      map['key'] = Variable<Uint8List>(key.value);
    }
    if (size.present) {
      map['size'] = Variable<int>(size.value);
    }
    if (pieceCount.present) {
      map['piece_count'] = Variable<int>(pieceCount.value);
    }
    if (pieceSize.present) {
      map['piece_size'] = Variable<int>(pieceSize.value);
    }
    if (sha256.present) {
      map['sha256'] = Variable<Uint8List>(sha256.value);
    }
    if (state.present) {
      map['state'] = Variable<int>(state.value);
    }
    if (pieces.present) {
      map['pieces'] = Variable<Uint8List>(pieces.value);
    }
    if (lastAt.present) {
      map['last_at'] = Variable<int>(lastAt.value);
    }
    if (step.present) {
      map['step'] = Variable<int>(step.value);
    }
    if (createdAt.present) {
      map['created_at'] = Variable<int>(createdAt.value);
    }
    if (tell.present) {
      map['tell'] = Variable<int>(tell.value);
    }
    if (waited.present) {
      map['waited'] = Variable<int>(waited.value);
    }
    if (turn.present) {
      map['turn'] = Variable<int>(turn.value);
    }
    if (sent.present) {
      map['sent'] = Variable<int>(sent.value);
    }
    if (stalled.present) {
      map['stalled'] = Variable<int>(stalled.value);
    }
    if (fewest.present) {
      map['fewest'] = Variable<int>(fewest.value);
    }
    if (single.present) {
      map['single'] = Variable<bool>(single.value);
    }
    if (nudges.present) {
      map['nudges'] = Variable<int>(nudges.value);
    }
    if (nudgedAt.present) {
      map['nudged_at'] = Variable<int>(nudgedAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('PicturesCompanion(')
          ..write('conversationId: $conversationId, ')
          ..write('id: $id, ')
          ..write('outgoing: $outgoing, ')
          ..write('messageId: $messageId, ')
          ..write('key: $key, ')
          ..write('size: $size, ')
          ..write('pieceCount: $pieceCount, ')
          ..write('pieceSize: $pieceSize, ')
          ..write('sha256: $sha256, ')
          ..write('state: $state, ')
          ..write('pieces: $pieces, ')
          ..write('lastAt: $lastAt, ')
          ..write('step: $step, ')
          ..write('createdAt: $createdAt, ')
          ..write('tell: $tell, ')
          ..write('waited: $waited, ')
          ..write('turn: $turn, ')
          ..write('sent: $sent, ')
          ..write('stalled: $stalled, ')
          ..write('fewest: $fewest, ')
          ..write('single: $single, ')
          ..write('nudges: $nudges, ')
          ..write('nudgedAt: $nudgedAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $StoredPiecesTable extends StoredPieces
    with TableInfo<$StoredPiecesTable, StoredPiece> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $StoredPiecesTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<int> id = GeneratedColumn<int>(
    'id',
    aliasedName,
    false,
    hasAutoIncrement: true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'PRIMARY KEY AUTOINCREMENT',
    ),
  );
  static const VerificationMeta _conversationIdMeta = const VerificationMeta(
    'conversationId',
  );
  @override
  late final GeneratedColumn<String> conversationId = GeneratedColumn<String>(
    'conversation_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _pictureIdMeta = const VerificationMeta(
    'pictureId',
  );
  @override
  late final GeneratedColumn<String> pictureId = GeneratedColumn<String>(
    'picture_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _pieceIndexMeta = const VerificationMeta(
    'pieceIndex',
  );
  @override
  late final GeneratedColumn<int> pieceIndex = GeneratedColumn<int>(
    'piece_index',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _sealedMeta = const VerificationMeta('sealed');
  @override
  late final GeneratedColumn<Uint8List> sealed = GeneratedColumn<Uint8List>(
    'sealed',
    aliasedName,
    false,
    type: DriftSqlType.blob,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _receivedAtMeta = const VerificationMeta(
    'receivedAt',
  );
  @override
  late final GeneratedColumn<int> receivedAt = GeneratedColumn<int>(
    'received_at',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    conversationId,
    pictureId,
    pieceIndex,
    sealed,
    receivedAt,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'picture_pieces';
  @override
  VerificationContext validateIntegrity(
    Insertable<StoredPiece> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    }
    if (data.containsKey('conversation_id')) {
      context.handle(
        _conversationIdMeta,
        conversationId.isAcceptableOrUnknown(
          data['conversation_id']!,
          _conversationIdMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_conversationIdMeta);
    }
    if (data.containsKey('picture_id')) {
      context.handle(
        _pictureIdMeta,
        pictureId.isAcceptableOrUnknown(data['picture_id']!, _pictureIdMeta),
      );
    } else if (isInserting) {
      context.missing(_pictureIdMeta);
    }
    if (data.containsKey('piece_index')) {
      context.handle(
        _pieceIndexMeta,
        pieceIndex.isAcceptableOrUnknown(data['piece_index']!, _pieceIndexMeta),
      );
    }
    if (data.containsKey('sealed')) {
      context.handle(
        _sealedMeta,
        sealed.isAcceptableOrUnknown(data['sealed']!, _sealedMeta),
      );
    } else if (isInserting) {
      context.missing(_sealedMeta);
    }
    if (data.containsKey('received_at')) {
      context.handle(
        _receivedAtMeta,
        receivedAt.isAcceptableOrUnknown(data['received_at']!, _receivedAtMeta),
      );
    } else if (isInserting) {
      context.missing(_receivedAtMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  StoredPiece map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return StoredPiece(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}id'],
      )!,
      conversationId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}conversation_id'],
      )!,
      pictureId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}picture_id'],
      )!,
      pieceIndex: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}piece_index'],
      ),
      sealed: attachedDatabase.typeMapping.read(
        DriftSqlType.blob,
        data['${effectivePrefix}sealed'],
      )!,
      receivedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}received_at'],
      )!,
    );
  }

  @override
  $StoredPiecesTable createAlias(String alias) {
    return $StoredPiecesTable(attachedDatabase, alias);
  }
}

class StoredPiece extends DataClass implements Insertable<StoredPiece> {
  final int id;
  final String conversationId;
  final String pictureId;
  final int? pieceIndex;
  final Uint8List sealed;
  final int receivedAt;
  const StoredPiece({
    required this.id,
    required this.conversationId,
    required this.pictureId,
    this.pieceIndex,
    required this.sealed,
    required this.receivedAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<int>(id);
    map['conversation_id'] = Variable<String>(conversationId);
    map['picture_id'] = Variable<String>(pictureId);
    if (!nullToAbsent || pieceIndex != null) {
      map['piece_index'] = Variable<int>(pieceIndex);
    }
    map['sealed'] = Variable<Uint8List>(sealed);
    map['received_at'] = Variable<int>(receivedAt);
    return map;
  }

  StoredPiecesCompanion toCompanion(bool nullToAbsent) {
    return StoredPiecesCompanion(
      id: Value(id),
      conversationId: Value(conversationId),
      pictureId: Value(pictureId),
      pieceIndex: pieceIndex == null && nullToAbsent
          ? const Value.absent()
          : Value(pieceIndex),
      sealed: Value(sealed),
      receivedAt: Value(receivedAt),
    );
  }

  factory StoredPiece.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return StoredPiece(
      id: serializer.fromJson<int>(json['id']),
      conversationId: serializer.fromJson<String>(json['conversationId']),
      pictureId: serializer.fromJson<String>(json['pictureId']),
      pieceIndex: serializer.fromJson<int?>(json['pieceIndex']),
      sealed: serializer.fromJson<Uint8List>(json['sealed']),
      receivedAt: serializer.fromJson<int>(json['receivedAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<int>(id),
      'conversationId': serializer.toJson<String>(conversationId),
      'pictureId': serializer.toJson<String>(pictureId),
      'pieceIndex': serializer.toJson<int?>(pieceIndex),
      'sealed': serializer.toJson<Uint8List>(sealed),
      'receivedAt': serializer.toJson<int>(receivedAt),
    };
  }

  StoredPiece copyWith({
    int? id,
    String? conversationId,
    String? pictureId,
    Value<int?> pieceIndex = const Value.absent(),
    Uint8List? sealed,
    int? receivedAt,
  }) => StoredPiece(
    id: id ?? this.id,
    conversationId: conversationId ?? this.conversationId,
    pictureId: pictureId ?? this.pictureId,
    pieceIndex: pieceIndex.present ? pieceIndex.value : this.pieceIndex,
    sealed: sealed ?? this.sealed,
    receivedAt: receivedAt ?? this.receivedAt,
  );
  StoredPiece copyWithCompanion(StoredPiecesCompanion data) {
    return StoredPiece(
      id: data.id.present ? data.id.value : this.id,
      conversationId: data.conversationId.present
          ? data.conversationId.value
          : this.conversationId,
      pictureId: data.pictureId.present ? data.pictureId.value : this.pictureId,
      pieceIndex: data.pieceIndex.present
          ? data.pieceIndex.value
          : this.pieceIndex,
      sealed: data.sealed.present ? data.sealed.value : this.sealed,
      receivedAt: data.receivedAt.present
          ? data.receivedAt.value
          : this.receivedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('StoredPiece(')
          ..write('id: $id, ')
          ..write('conversationId: $conversationId, ')
          ..write('pictureId: $pictureId, ')
          ..write('pieceIndex: $pieceIndex, ')
          ..write('sealed: $sealed, ')
          ..write('receivedAt: $receivedAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    id,
    conversationId,
    pictureId,
    pieceIndex,
    $driftBlobEquality.hash(sealed),
    receivedAt,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is StoredPiece &&
          other.id == this.id &&
          other.conversationId == this.conversationId &&
          other.pictureId == this.pictureId &&
          other.pieceIndex == this.pieceIndex &&
          $driftBlobEquality.equals(other.sealed, this.sealed) &&
          other.receivedAt == this.receivedAt);
}

class StoredPiecesCompanion extends UpdateCompanion<StoredPiece> {
  final Value<int> id;
  final Value<String> conversationId;
  final Value<String> pictureId;
  final Value<int?> pieceIndex;
  final Value<Uint8List> sealed;
  final Value<int> receivedAt;
  const StoredPiecesCompanion({
    this.id = const Value.absent(),
    this.conversationId = const Value.absent(),
    this.pictureId = const Value.absent(),
    this.pieceIndex = const Value.absent(),
    this.sealed = const Value.absent(),
    this.receivedAt = const Value.absent(),
  });
  StoredPiecesCompanion.insert({
    this.id = const Value.absent(),
    required String conversationId,
    required String pictureId,
    this.pieceIndex = const Value.absent(),
    required Uint8List sealed,
    required int receivedAt,
  }) : conversationId = Value(conversationId),
       pictureId = Value(pictureId),
       sealed = Value(sealed),
       receivedAt = Value(receivedAt);
  static Insertable<StoredPiece> custom({
    Expression<int>? id,
    Expression<String>? conversationId,
    Expression<String>? pictureId,
    Expression<int>? pieceIndex,
    Expression<Uint8List>? sealed,
    Expression<int>? receivedAt,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (conversationId != null) 'conversation_id': conversationId,
      if (pictureId != null) 'picture_id': pictureId,
      if (pieceIndex != null) 'piece_index': pieceIndex,
      if (sealed != null) 'sealed': sealed,
      if (receivedAt != null) 'received_at': receivedAt,
    });
  }

  StoredPiecesCompanion copyWith({
    Value<int>? id,
    Value<String>? conversationId,
    Value<String>? pictureId,
    Value<int?>? pieceIndex,
    Value<Uint8List>? sealed,
    Value<int>? receivedAt,
  }) {
    return StoredPiecesCompanion(
      id: id ?? this.id,
      conversationId: conversationId ?? this.conversationId,
      pictureId: pictureId ?? this.pictureId,
      pieceIndex: pieceIndex ?? this.pieceIndex,
      sealed: sealed ?? this.sealed,
      receivedAt: receivedAt ?? this.receivedAt,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<int>(id.value);
    }
    if (conversationId.present) {
      map['conversation_id'] = Variable<String>(conversationId.value);
    }
    if (pictureId.present) {
      map['picture_id'] = Variable<String>(pictureId.value);
    }
    if (pieceIndex.present) {
      map['piece_index'] = Variable<int>(pieceIndex.value);
    }
    if (sealed.present) {
      map['sealed'] = Variable<Uint8List>(sealed.value);
    }
    if (receivedAt.present) {
      map['received_at'] = Variable<int>(receivedAt.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('StoredPiecesCompanion(')
          ..write('id: $id, ')
          ..write('conversationId: $conversationId, ')
          ..write('pictureId: $pictureId, ')
          ..write('pieceIndex: $pieceIndex, ')
          ..write('sealed: $sealed, ')
          ..write('receivedAt: $receivedAt')
          ..write(')'))
        .toString();
  }
}

class $ChainCountersTable extends ChainCounters
    with TableInfo<$ChainCountersTable, ChainCounterRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $ChainCountersTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _conversationIdMeta = const VerificationMeta(
    'conversationId',
  );
  @override
  late final GeneratedColumn<String> conversationId = GeneratedColumn<String>(
    'conversation_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _memberIdMeta = const VerificationMeta(
    'memberId',
  );
  @override
  late final GeneratedColumn<String> memberId = GeneratedColumn<String>(
    'member_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _resendsMeta = const VerificationMeta(
    'resends',
  );
  @override
  late final GeneratedColumn<int> resends = GeneratedColumn<int>(
    'resends',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _heardAtMeta = const VerificationMeta(
    'heardAt',
  );
  @override
  late final GeneratedColumn<int> heardAt = GeneratedColumn<int>(
    'heard_at',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  @override
  List<GeneratedColumn> get $columns => [
    conversationId,
    memberId,
    resends,
    heardAt,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'chain_counters';
  @override
  VerificationContext validateIntegrity(
    Insertable<ChainCounterRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('conversation_id')) {
      context.handle(
        _conversationIdMeta,
        conversationId.isAcceptableOrUnknown(
          data['conversation_id']!,
          _conversationIdMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_conversationIdMeta);
    }
    if (data.containsKey('member_id')) {
      context.handle(
        _memberIdMeta,
        memberId.isAcceptableOrUnknown(data['member_id']!, _memberIdMeta),
      );
    } else if (isInserting) {
      context.missing(_memberIdMeta);
    }
    if (data.containsKey('resends')) {
      context.handle(
        _resendsMeta,
        resends.isAcceptableOrUnknown(data['resends']!, _resendsMeta),
      );
    }
    if (data.containsKey('heard_at')) {
      context.handle(
        _heardAtMeta,
        heardAt.isAcceptableOrUnknown(data['heard_at']!, _heardAtMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {conversationId, memberId};
  @override
  ChainCounterRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return ChainCounterRow(
      conversationId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}conversation_id'],
      )!,
      memberId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}member_id'],
      )!,
      resends: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}resends'],
      )!,
      heardAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}heard_at'],
      ),
    );
  }

  @override
  $ChainCountersTable createAlias(String alias) {
    return $ChainCountersTable(attachedDatabase, alias);
  }
}

class ChainCounterRow extends DataClass implements Insertable<ChainCounterRow> {
  final String conversationId;

  /// '' in a 1:1 chat.
  final String memberId;

  /// Encryptions for waiting messages since the member last confirmed one.
  final int resends;

  /// When the member was last heard from, in milliseconds since the epoch.
  final int? heardAt;
  const ChainCounterRow({
    required this.conversationId,
    required this.memberId,
    required this.resends,
    this.heardAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['conversation_id'] = Variable<String>(conversationId);
    map['member_id'] = Variable<String>(memberId);
    map['resends'] = Variable<int>(resends);
    if (!nullToAbsent || heardAt != null) {
      map['heard_at'] = Variable<int>(heardAt);
    }
    return map;
  }

  ChainCountersCompanion toCompanion(bool nullToAbsent) {
    return ChainCountersCompanion(
      conversationId: Value(conversationId),
      memberId: Value(memberId),
      resends: Value(resends),
      heardAt: heardAt == null && nullToAbsent
          ? const Value.absent()
          : Value(heardAt),
    );
  }

  factory ChainCounterRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return ChainCounterRow(
      conversationId: serializer.fromJson<String>(json['conversationId']),
      memberId: serializer.fromJson<String>(json['memberId']),
      resends: serializer.fromJson<int>(json['resends']),
      heardAt: serializer.fromJson<int?>(json['heardAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'conversationId': serializer.toJson<String>(conversationId),
      'memberId': serializer.toJson<String>(memberId),
      'resends': serializer.toJson<int>(resends),
      'heardAt': serializer.toJson<int?>(heardAt),
    };
  }

  ChainCounterRow copyWith({
    String? conversationId,
    String? memberId,
    int? resends,
    Value<int?> heardAt = const Value.absent(),
  }) => ChainCounterRow(
    conversationId: conversationId ?? this.conversationId,
    memberId: memberId ?? this.memberId,
    resends: resends ?? this.resends,
    heardAt: heardAt.present ? heardAt.value : this.heardAt,
  );
  ChainCounterRow copyWithCompanion(ChainCountersCompanion data) {
    return ChainCounterRow(
      conversationId: data.conversationId.present
          ? data.conversationId.value
          : this.conversationId,
      memberId: data.memberId.present ? data.memberId.value : this.memberId,
      resends: data.resends.present ? data.resends.value : this.resends,
      heardAt: data.heardAt.present ? data.heardAt.value : this.heardAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('ChainCounterRow(')
          ..write('conversationId: $conversationId, ')
          ..write('memberId: $memberId, ')
          ..write('resends: $resends, ')
          ..write('heardAt: $heardAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(conversationId, memberId, resends, heardAt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is ChainCounterRow &&
          other.conversationId == this.conversationId &&
          other.memberId == this.memberId &&
          other.resends == this.resends &&
          other.heardAt == this.heardAt);
}

class ChainCountersCompanion extends UpdateCompanion<ChainCounterRow> {
  final Value<String> conversationId;
  final Value<String> memberId;
  final Value<int> resends;
  final Value<int?> heardAt;
  final Value<int> rowid;
  const ChainCountersCompanion({
    this.conversationId = const Value.absent(),
    this.memberId = const Value.absent(),
    this.resends = const Value.absent(),
    this.heardAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  ChainCountersCompanion.insert({
    required String conversationId,
    required String memberId,
    this.resends = const Value.absent(),
    this.heardAt = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : conversationId = Value(conversationId),
       memberId = Value(memberId);
  static Insertable<ChainCounterRow> custom({
    Expression<String>? conversationId,
    Expression<String>? memberId,
    Expression<int>? resends,
    Expression<int>? heardAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (conversationId != null) 'conversation_id': conversationId,
      if (memberId != null) 'member_id': memberId,
      if (resends != null) 'resends': resends,
      if (heardAt != null) 'heard_at': heardAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  ChainCountersCompanion copyWith({
    Value<String>? conversationId,
    Value<String>? memberId,
    Value<int>? resends,
    Value<int?>? heardAt,
    Value<int>? rowid,
  }) {
    return ChainCountersCompanion(
      conversationId: conversationId ?? this.conversationId,
      memberId: memberId ?? this.memberId,
      resends: resends ?? this.resends,
      heardAt: heardAt ?? this.heardAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (conversationId.present) {
      map['conversation_id'] = Variable<String>(conversationId.value);
    }
    if (memberId.present) {
      map['member_id'] = Variable<String>(memberId.value);
    }
    if (resends.present) {
      map['resends'] = Variable<int>(resends.value);
    }
    if (heardAt.present) {
      map['heard_at'] = Variable<int>(heardAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('ChainCountersCompanion(')
          ..write('conversationId: $conversationId, ')
          ..write('memberId: $memberId, ')
          ..write('resends: $resends, ')
          ..write('heardAt: $heardAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $ReactionsTable extends Reactions
    with TableInfo<$ReactionsTable, ReactionRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $ReactionsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _conversationIdMeta = const VerificationMeta(
    'conversationId',
  );
  @override
  late final GeneratedColumn<String> conversationId = GeneratedColumn<String>(
    'conversation_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _targetIdMeta = const VerificationMeta(
    'targetId',
  );
  @override
  late final GeneratedColumn<String> targetId = GeneratedColumn<String>(
    'target_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _memberIdMeta = const VerificationMeta(
    'memberId',
  );
  @override
  late final GeneratedColumn<String> memberId = GeneratedColumn<String>(
    'member_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _kindMeta = const VerificationMeta('kind');
  @override
  late final GeneratedColumn<int> kind = GeneratedColumn<int>(
    'kind',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _sentAtMsMeta = const VerificationMeta(
    'sentAtMs',
  );
  @override
  late final GeneratedColumn<int> sentAtMs = GeneratedColumn<int>(
    'sent_at_ms',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _reactionIdMeta = const VerificationMeta(
    'reactionId',
  );
  @override
  late final GeneratedColumn<String> reactionId = GeneratedColumn<String>(
    'reaction_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _arrivedAtMeta = const VerificationMeta(
    'arrivedAt',
  );
  @override
  late final GeneratedColumn<DateTime> arrivedAt = GeneratedColumn<DateTime>(
    'arrived_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [
    conversationId,
    targetId,
    memberId,
    kind,
    sentAtMs,
    reactionId,
    arrivedAt,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'reactions';
  @override
  VerificationContext validateIntegrity(
    Insertable<ReactionRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('conversation_id')) {
      context.handle(
        _conversationIdMeta,
        conversationId.isAcceptableOrUnknown(
          data['conversation_id']!,
          _conversationIdMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_conversationIdMeta);
    }
    if (data.containsKey('target_id')) {
      context.handle(
        _targetIdMeta,
        targetId.isAcceptableOrUnknown(data['target_id']!, _targetIdMeta),
      );
    } else if (isInserting) {
      context.missing(_targetIdMeta);
    }
    if (data.containsKey('member_id')) {
      context.handle(
        _memberIdMeta,
        memberId.isAcceptableOrUnknown(data['member_id']!, _memberIdMeta),
      );
    } else if (isInserting) {
      context.missing(_memberIdMeta);
    }
    if (data.containsKey('kind')) {
      context.handle(
        _kindMeta,
        kind.isAcceptableOrUnknown(data['kind']!, _kindMeta),
      );
    } else if (isInserting) {
      context.missing(_kindMeta);
    }
    if (data.containsKey('sent_at_ms')) {
      context.handle(
        _sentAtMsMeta,
        sentAtMs.isAcceptableOrUnknown(data['sent_at_ms']!, _sentAtMsMeta),
      );
    } else if (isInserting) {
      context.missing(_sentAtMsMeta);
    }
    if (data.containsKey('reaction_id')) {
      context.handle(
        _reactionIdMeta,
        reactionId.isAcceptableOrUnknown(data['reaction_id']!, _reactionIdMeta),
      );
    } else if (isInserting) {
      context.missing(_reactionIdMeta);
    }
    if (data.containsKey('arrived_at')) {
      context.handle(
        _arrivedAtMeta,
        arrivedAt.isAcceptableOrUnknown(data['arrived_at']!, _arrivedAtMeta),
      );
    } else if (isInserting) {
      context.missing(_arrivedAtMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {conversationId, targetId, memberId};
  @override
  ReactionRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return ReactionRow(
      conversationId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}conversation_id'],
      )!,
      targetId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}target_id'],
      )!,
      memberId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}member_id'],
      )!,
      kind: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}kind'],
      )!,
      sentAtMs: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}sent_at_ms'],
      )!,
      reactionId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}reaction_id'],
      )!,
      arrivedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}arrived_at'],
      )!,
    );
  }

  @override
  $ReactionsTable createAlias(String alias) {
    return $ReactionsTable(attachedDatabase, alias);
  }
}

class ReactionRow extends DataClass implements Insertable<ReactionRow> {
  final String conversationId;
  final String targetId;
  final String memberId;
  final int kind;
  final int sentAtMs;
  final String reactionId;
  final DateTime arrivedAt;
  const ReactionRow({
    required this.conversationId,
    required this.targetId,
    required this.memberId,
    required this.kind,
    required this.sentAtMs,
    required this.reactionId,
    required this.arrivedAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['conversation_id'] = Variable<String>(conversationId);
    map['target_id'] = Variable<String>(targetId);
    map['member_id'] = Variable<String>(memberId);
    map['kind'] = Variable<int>(kind);
    map['sent_at_ms'] = Variable<int>(sentAtMs);
    map['reaction_id'] = Variable<String>(reactionId);
    map['arrived_at'] = Variable<DateTime>(arrivedAt);
    return map;
  }

  ReactionsCompanion toCompanion(bool nullToAbsent) {
    return ReactionsCompanion(
      conversationId: Value(conversationId),
      targetId: Value(targetId),
      memberId: Value(memberId),
      kind: Value(kind),
      sentAtMs: Value(sentAtMs),
      reactionId: Value(reactionId),
      arrivedAt: Value(arrivedAt),
    );
  }

  factory ReactionRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return ReactionRow(
      conversationId: serializer.fromJson<String>(json['conversationId']),
      targetId: serializer.fromJson<String>(json['targetId']),
      memberId: serializer.fromJson<String>(json['memberId']),
      kind: serializer.fromJson<int>(json['kind']),
      sentAtMs: serializer.fromJson<int>(json['sentAtMs']),
      reactionId: serializer.fromJson<String>(json['reactionId']),
      arrivedAt: serializer.fromJson<DateTime>(json['arrivedAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'conversationId': serializer.toJson<String>(conversationId),
      'targetId': serializer.toJson<String>(targetId),
      'memberId': serializer.toJson<String>(memberId),
      'kind': serializer.toJson<int>(kind),
      'sentAtMs': serializer.toJson<int>(sentAtMs),
      'reactionId': serializer.toJson<String>(reactionId),
      'arrivedAt': serializer.toJson<DateTime>(arrivedAt),
    };
  }

  ReactionRow copyWith({
    String? conversationId,
    String? targetId,
    String? memberId,
    int? kind,
    int? sentAtMs,
    String? reactionId,
    DateTime? arrivedAt,
  }) => ReactionRow(
    conversationId: conversationId ?? this.conversationId,
    targetId: targetId ?? this.targetId,
    memberId: memberId ?? this.memberId,
    kind: kind ?? this.kind,
    sentAtMs: sentAtMs ?? this.sentAtMs,
    reactionId: reactionId ?? this.reactionId,
    arrivedAt: arrivedAt ?? this.arrivedAt,
  );
  ReactionRow copyWithCompanion(ReactionsCompanion data) {
    return ReactionRow(
      conversationId: data.conversationId.present
          ? data.conversationId.value
          : this.conversationId,
      targetId: data.targetId.present ? data.targetId.value : this.targetId,
      memberId: data.memberId.present ? data.memberId.value : this.memberId,
      kind: data.kind.present ? data.kind.value : this.kind,
      sentAtMs: data.sentAtMs.present ? data.sentAtMs.value : this.sentAtMs,
      reactionId: data.reactionId.present
          ? data.reactionId.value
          : this.reactionId,
      arrivedAt: data.arrivedAt.present ? data.arrivedAt.value : this.arrivedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('ReactionRow(')
          ..write('conversationId: $conversationId, ')
          ..write('targetId: $targetId, ')
          ..write('memberId: $memberId, ')
          ..write('kind: $kind, ')
          ..write('sentAtMs: $sentAtMs, ')
          ..write('reactionId: $reactionId, ')
          ..write('arrivedAt: $arrivedAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    conversationId,
    targetId,
    memberId,
    kind,
    sentAtMs,
    reactionId,
    arrivedAt,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is ReactionRow &&
          other.conversationId == this.conversationId &&
          other.targetId == this.targetId &&
          other.memberId == this.memberId &&
          other.kind == this.kind &&
          other.sentAtMs == this.sentAtMs &&
          other.reactionId == this.reactionId &&
          other.arrivedAt == this.arrivedAt);
}

class ReactionsCompanion extends UpdateCompanion<ReactionRow> {
  final Value<String> conversationId;
  final Value<String> targetId;
  final Value<String> memberId;
  final Value<int> kind;
  final Value<int> sentAtMs;
  final Value<String> reactionId;
  final Value<DateTime> arrivedAt;
  final Value<int> rowid;
  const ReactionsCompanion({
    this.conversationId = const Value.absent(),
    this.targetId = const Value.absent(),
    this.memberId = const Value.absent(),
    this.kind = const Value.absent(),
    this.sentAtMs = const Value.absent(),
    this.reactionId = const Value.absent(),
    this.arrivedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  ReactionsCompanion.insert({
    required String conversationId,
    required String targetId,
    required String memberId,
    required int kind,
    required int sentAtMs,
    required String reactionId,
    required DateTime arrivedAt,
    this.rowid = const Value.absent(),
  }) : conversationId = Value(conversationId),
       targetId = Value(targetId),
       memberId = Value(memberId),
       kind = Value(kind),
       sentAtMs = Value(sentAtMs),
       reactionId = Value(reactionId),
       arrivedAt = Value(arrivedAt);
  static Insertable<ReactionRow> custom({
    Expression<String>? conversationId,
    Expression<String>? targetId,
    Expression<String>? memberId,
    Expression<int>? kind,
    Expression<int>? sentAtMs,
    Expression<String>? reactionId,
    Expression<DateTime>? arrivedAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (conversationId != null) 'conversation_id': conversationId,
      if (targetId != null) 'target_id': targetId,
      if (memberId != null) 'member_id': memberId,
      if (kind != null) 'kind': kind,
      if (sentAtMs != null) 'sent_at_ms': sentAtMs,
      if (reactionId != null) 'reaction_id': reactionId,
      if (arrivedAt != null) 'arrived_at': arrivedAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  ReactionsCompanion copyWith({
    Value<String>? conversationId,
    Value<String>? targetId,
    Value<String>? memberId,
    Value<int>? kind,
    Value<int>? sentAtMs,
    Value<String>? reactionId,
    Value<DateTime>? arrivedAt,
    Value<int>? rowid,
  }) {
    return ReactionsCompanion(
      conversationId: conversationId ?? this.conversationId,
      targetId: targetId ?? this.targetId,
      memberId: memberId ?? this.memberId,
      kind: kind ?? this.kind,
      sentAtMs: sentAtMs ?? this.sentAtMs,
      reactionId: reactionId ?? this.reactionId,
      arrivedAt: arrivedAt ?? this.arrivedAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (conversationId.present) {
      map['conversation_id'] = Variable<String>(conversationId.value);
    }
    if (targetId.present) {
      map['target_id'] = Variable<String>(targetId.value);
    }
    if (memberId.present) {
      map['member_id'] = Variable<String>(memberId.value);
    }
    if (kind.present) {
      map['kind'] = Variable<int>(kind.value);
    }
    if (sentAtMs.present) {
      map['sent_at_ms'] = Variable<int>(sentAtMs.value);
    }
    if (reactionId.present) {
      map['reaction_id'] = Variable<String>(reactionId.value);
    }
    if (arrivedAt.present) {
      map['arrived_at'] = Variable<DateTime>(arrivedAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('ReactionsCompanion(')
          ..write('conversationId: $conversationId, ')
          ..write('targetId: $targetId, ')
          ..write('memberId: $memberId, ')
          ..write('kind: $kind, ')
          ..write('sentAtMs: $sentAtMs, ')
          ..write('reactionId: $reactionId, ')
          ..write('arrivedAt: $arrivedAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $MessageWaysTable extends MessageWays
    with TableInfo<$MessageWaysTable, MessageWayRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $MessageWaysTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<int> id = GeneratedColumn<int>(
    'id',
    aliasedName,
    false,
    hasAutoIncrement: true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'PRIMARY KEY AUTOINCREMENT',
    ),
  );
  static const VerificationMeta _conversationIdMeta = const VerificationMeta(
    'conversationId',
  );
  @override
  late final GeneratedColumn<String> conversationId = GeneratedColumn<String>(
    'conversation_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _messageIdMeta = const VerificationMeta(
    'messageId',
  );
  @override
  late final GeneratedColumn<String> messageId = GeneratedColumn<String>(
    'message_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _attemptIdMeta = const VerificationMeta(
    'attemptId',
  );
  @override
  late final GeneratedColumn<String> attemptId = GeneratedColumn<String>(
    'attempt_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _wayMeta = const VerificationMeta('way');
  @override
  late final GeneratedColumn<int> way = GeneratedColumn<int>(
    'way',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _handedOverAtMeta = const VerificationMeta(
    'handedOverAt',
  );
  @override
  late final GeneratedColumn<int> handedOverAt = GeneratedColumn<int>(
    'handed_over_at',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _entryIdMeta = const VerificationMeta(
    'entryId',
  );
  @override
  late final GeneratedColumn<String> entryId = GeneratedColumn<String>(
    'entry_id',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _stationIdsMeta = const VerificationMeta(
    'stationIds',
  );
  @override
  late final GeneratedColumn<String> stationIds = GeneratedColumn<String>(
    'station_ids',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _mailboxIdMeta = const VerificationMeta(
    'mailboxId',
  );
  @override
  late final GeneratedColumn<String> mailboxId = GeneratedColumn<String>(
    'mailbox_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _hostIdMeta = const VerificationMeta('hostId');
  @override
  late final GeneratedColumn<String> hostId = GeneratedColumn<String>(
    'host_id',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _endsAtHostMeta = const VerificationMeta(
    'endsAtHost',
  );
  @override
  late final GeneratedColumn<bool> endsAtHost = GeneratedColumn<bool>(
    'ends_at_host',
    aliasedName,
    true,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("ends_at_host" IN (0, 1))',
    ),
  );
  static const VerificationMeta _asksReceiptMeta = const VerificationMeta(
    'asksReceipt',
  );
  @override
  late final GeneratedColumn<bool> asksReceipt = GeneratedColumn<bool>(
    'asks_receipt',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: true,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("asks_receipt" IN (0, 1))',
    ),
  );
  static const VerificationMeta _viaReplyPathMeta = const VerificationMeta(
    'viaReplyPath',
  );
  @override
  late final GeneratedColumn<bool> viaReplyPath = GeneratedColumn<bool>(
    'via_reply_path',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: true,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("via_reply_path" IN (0, 1))',
    ),
  );
  static const VerificationMeta _statusMeta = const VerificationMeta('status');
  @override
  late final GeneratedColumn<int> status = GeneratedColumn<int>(
    'status',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _serverTimeMsMeta = const VerificationMeta(
    'serverTimeMs',
  );
  @override
  late final GeneratedColumn<int> serverTimeMs = GeneratedColumn<int>(
    'server_time_ms',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _answeredAtMeta = const VerificationMeta(
    'answeredAt',
  );
  @override
  late final GeneratedColumn<int> answeredAt = GeneratedColumn<int>(
    'answered_at',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _pickedUpAtMeta = const VerificationMeta(
    'pickedUpAt',
  );
  @override
  late final GeneratedColumn<int> pickedUpAt = GeneratedColumn<int>(
    'picked_up_at',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _pickedUpBoundedMeta = const VerificationMeta(
    'pickedUpBounded',
  );
  @override
  late final GeneratedColumn<bool> pickedUpBounded = GeneratedColumn<bool>(
    'picked_up_bounded',
    aliasedName,
    true,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("picked_up_bounded" IN (0, 1))',
    ),
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    conversationId,
    messageId,
    attemptId,
    way,
    handedOverAt,
    entryId,
    stationIds,
    mailboxId,
    hostId,
    endsAtHost,
    asksReceipt,
    viaReplyPath,
    status,
    serverTimeMs,
    answeredAt,
    pickedUpAt,
    pickedUpBounded,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'message_ways';
  @override
  VerificationContext validateIntegrity(
    Insertable<MessageWayRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    }
    if (data.containsKey('conversation_id')) {
      context.handle(
        _conversationIdMeta,
        conversationId.isAcceptableOrUnknown(
          data['conversation_id']!,
          _conversationIdMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_conversationIdMeta);
    }
    if (data.containsKey('message_id')) {
      context.handle(
        _messageIdMeta,
        messageId.isAcceptableOrUnknown(data['message_id']!, _messageIdMeta),
      );
    } else if (isInserting) {
      context.missing(_messageIdMeta);
    }
    if (data.containsKey('attempt_id')) {
      context.handle(
        _attemptIdMeta,
        attemptId.isAcceptableOrUnknown(data['attempt_id']!, _attemptIdMeta),
      );
    } else if (isInserting) {
      context.missing(_attemptIdMeta);
    }
    if (data.containsKey('way')) {
      context.handle(
        _wayMeta,
        way.isAcceptableOrUnknown(data['way']!, _wayMeta),
      );
    } else if (isInserting) {
      context.missing(_wayMeta);
    }
    if (data.containsKey('handed_over_at')) {
      context.handle(
        _handedOverAtMeta,
        handedOverAt.isAcceptableOrUnknown(
          data['handed_over_at']!,
          _handedOverAtMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_handedOverAtMeta);
    }
    if (data.containsKey('entry_id')) {
      context.handle(
        _entryIdMeta,
        entryId.isAcceptableOrUnknown(data['entry_id']!, _entryIdMeta),
      );
    }
    if (data.containsKey('station_ids')) {
      context.handle(
        _stationIdsMeta,
        stationIds.isAcceptableOrUnknown(data['station_ids']!, _stationIdsMeta),
      );
    } else if (isInserting) {
      context.missing(_stationIdsMeta);
    }
    if (data.containsKey('mailbox_id')) {
      context.handle(
        _mailboxIdMeta,
        mailboxId.isAcceptableOrUnknown(data['mailbox_id']!, _mailboxIdMeta),
      );
    } else if (isInserting) {
      context.missing(_mailboxIdMeta);
    }
    if (data.containsKey('host_id')) {
      context.handle(
        _hostIdMeta,
        hostId.isAcceptableOrUnknown(data['host_id']!, _hostIdMeta),
      );
    }
    if (data.containsKey('ends_at_host')) {
      context.handle(
        _endsAtHostMeta,
        endsAtHost.isAcceptableOrUnknown(
          data['ends_at_host']!,
          _endsAtHostMeta,
        ),
      );
    }
    if (data.containsKey('asks_receipt')) {
      context.handle(
        _asksReceiptMeta,
        asksReceipt.isAcceptableOrUnknown(
          data['asks_receipt']!,
          _asksReceiptMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_asksReceiptMeta);
    }
    if (data.containsKey('via_reply_path')) {
      context.handle(
        _viaReplyPathMeta,
        viaReplyPath.isAcceptableOrUnknown(
          data['via_reply_path']!,
          _viaReplyPathMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_viaReplyPathMeta);
    }
    if (data.containsKey('status')) {
      context.handle(
        _statusMeta,
        status.isAcceptableOrUnknown(data['status']!, _statusMeta),
      );
    }
    if (data.containsKey('server_time_ms')) {
      context.handle(
        _serverTimeMsMeta,
        serverTimeMs.isAcceptableOrUnknown(
          data['server_time_ms']!,
          _serverTimeMsMeta,
        ),
      );
    }
    if (data.containsKey('answered_at')) {
      context.handle(
        _answeredAtMeta,
        answeredAt.isAcceptableOrUnknown(data['answered_at']!, _answeredAtMeta),
      );
    }
    if (data.containsKey('picked_up_at')) {
      context.handle(
        _pickedUpAtMeta,
        pickedUpAt.isAcceptableOrUnknown(
          data['picked_up_at']!,
          _pickedUpAtMeta,
        ),
      );
    }
    if (data.containsKey('picked_up_bounded')) {
      context.handle(
        _pickedUpBoundedMeta,
        pickedUpBounded.isAcceptableOrUnknown(
          data['picked_up_bounded']!,
          _pickedUpBoundedMeta,
        ),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  List<Set<GeneratedColumn>> get uniqueKeys => [
    {conversationId, messageId, attemptId, way},
  ];
  @override
  MessageWayRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return MessageWayRow(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}id'],
      )!,
      conversationId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}conversation_id'],
      )!,
      messageId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}message_id'],
      )!,
      attemptId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}attempt_id'],
      )!,
      way: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}way'],
      )!,
      handedOverAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}handed_over_at'],
      )!,
      entryId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}entry_id'],
      ),
      stationIds: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}station_ids'],
      )!,
      mailboxId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}mailbox_id'],
      )!,
      hostId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}host_id'],
      ),
      endsAtHost: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}ends_at_host'],
      ),
      asksReceipt: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}asks_receipt'],
      )!,
      viaReplyPath: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}via_reply_path'],
      )!,
      status: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}status'],
      ),
      serverTimeMs: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}server_time_ms'],
      ),
      answeredAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}answered_at'],
      ),
      pickedUpAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}picked_up_at'],
      ),
      pickedUpBounded: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}picked_up_bounded'],
      ),
    );
  }

  @override
  $MessageWaysTable createAlias(String alias) {
    return $MessageWaysTable(attachedDatabase, alias);
  }
}

class MessageWayRow extends DataClass implements Insertable<MessageWayRow> {
  final int id;
  final String conversationId;
  final String messageId;
  final String attemptId;
  final int way;
  final int handedOverAt;
  final String? entryId;
  final String stationIds;
  final String mailboxId;
  final String? hostId;
  final bool? endsAtHost;
  final bool asksReceipt;
  final bool viaReplyPath;
  final int? status;
  final int? serverTimeMs;
  final int? answeredAt;
  final int? pickedUpAt;
  final bool? pickedUpBounded;
  const MessageWayRow({
    required this.id,
    required this.conversationId,
    required this.messageId,
    required this.attemptId,
    required this.way,
    required this.handedOverAt,
    this.entryId,
    required this.stationIds,
    required this.mailboxId,
    this.hostId,
    this.endsAtHost,
    required this.asksReceipt,
    required this.viaReplyPath,
    this.status,
    this.serverTimeMs,
    this.answeredAt,
    this.pickedUpAt,
    this.pickedUpBounded,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<int>(id);
    map['conversation_id'] = Variable<String>(conversationId);
    map['message_id'] = Variable<String>(messageId);
    map['attempt_id'] = Variable<String>(attemptId);
    map['way'] = Variable<int>(way);
    map['handed_over_at'] = Variable<int>(handedOverAt);
    if (!nullToAbsent || entryId != null) {
      map['entry_id'] = Variable<String>(entryId);
    }
    map['station_ids'] = Variable<String>(stationIds);
    map['mailbox_id'] = Variable<String>(mailboxId);
    if (!nullToAbsent || hostId != null) {
      map['host_id'] = Variable<String>(hostId);
    }
    if (!nullToAbsent || endsAtHost != null) {
      map['ends_at_host'] = Variable<bool>(endsAtHost);
    }
    map['asks_receipt'] = Variable<bool>(asksReceipt);
    map['via_reply_path'] = Variable<bool>(viaReplyPath);
    if (!nullToAbsent || status != null) {
      map['status'] = Variable<int>(status);
    }
    if (!nullToAbsent || serverTimeMs != null) {
      map['server_time_ms'] = Variable<int>(serverTimeMs);
    }
    if (!nullToAbsent || answeredAt != null) {
      map['answered_at'] = Variable<int>(answeredAt);
    }
    if (!nullToAbsent || pickedUpAt != null) {
      map['picked_up_at'] = Variable<int>(pickedUpAt);
    }
    if (!nullToAbsent || pickedUpBounded != null) {
      map['picked_up_bounded'] = Variable<bool>(pickedUpBounded);
    }
    return map;
  }

  MessageWaysCompanion toCompanion(bool nullToAbsent) {
    return MessageWaysCompanion(
      id: Value(id),
      conversationId: Value(conversationId),
      messageId: Value(messageId),
      attemptId: Value(attemptId),
      way: Value(way),
      handedOverAt: Value(handedOverAt),
      entryId: entryId == null && nullToAbsent
          ? const Value.absent()
          : Value(entryId),
      stationIds: Value(stationIds),
      mailboxId: Value(mailboxId),
      hostId: hostId == null && nullToAbsent
          ? const Value.absent()
          : Value(hostId),
      endsAtHost: endsAtHost == null && nullToAbsent
          ? const Value.absent()
          : Value(endsAtHost),
      asksReceipt: Value(asksReceipt),
      viaReplyPath: Value(viaReplyPath),
      status: status == null && nullToAbsent
          ? const Value.absent()
          : Value(status),
      serverTimeMs: serverTimeMs == null && nullToAbsent
          ? const Value.absent()
          : Value(serverTimeMs),
      answeredAt: answeredAt == null && nullToAbsent
          ? const Value.absent()
          : Value(answeredAt),
      pickedUpAt: pickedUpAt == null && nullToAbsent
          ? const Value.absent()
          : Value(pickedUpAt),
      pickedUpBounded: pickedUpBounded == null && nullToAbsent
          ? const Value.absent()
          : Value(pickedUpBounded),
    );
  }

  factory MessageWayRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return MessageWayRow(
      id: serializer.fromJson<int>(json['id']),
      conversationId: serializer.fromJson<String>(json['conversationId']),
      messageId: serializer.fromJson<String>(json['messageId']),
      attemptId: serializer.fromJson<String>(json['attemptId']),
      way: serializer.fromJson<int>(json['way']),
      handedOverAt: serializer.fromJson<int>(json['handedOverAt']),
      entryId: serializer.fromJson<String?>(json['entryId']),
      stationIds: serializer.fromJson<String>(json['stationIds']),
      mailboxId: serializer.fromJson<String>(json['mailboxId']),
      hostId: serializer.fromJson<String?>(json['hostId']),
      endsAtHost: serializer.fromJson<bool?>(json['endsAtHost']),
      asksReceipt: serializer.fromJson<bool>(json['asksReceipt']),
      viaReplyPath: serializer.fromJson<bool>(json['viaReplyPath']),
      status: serializer.fromJson<int?>(json['status']),
      serverTimeMs: serializer.fromJson<int?>(json['serverTimeMs']),
      answeredAt: serializer.fromJson<int?>(json['answeredAt']),
      pickedUpAt: serializer.fromJson<int?>(json['pickedUpAt']),
      pickedUpBounded: serializer.fromJson<bool?>(json['pickedUpBounded']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<int>(id),
      'conversationId': serializer.toJson<String>(conversationId),
      'messageId': serializer.toJson<String>(messageId),
      'attemptId': serializer.toJson<String>(attemptId),
      'way': serializer.toJson<int>(way),
      'handedOverAt': serializer.toJson<int>(handedOverAt),
      'entryId': serializer.toJson<String?>(entryId),
      'stationIds': serializer.toJson<String>(stationIds),
      'mailboxId': serializer.toJson<String>(mailboxId),
      'hostId': serializer.toJson<String?>(hostId),
      'endsAtHost': serializer.toJson<bool?>(endsAtHost),
      'asksReceipt': serializer.toJson<bool>(asksReceipt),
      'viaReplyPath': serializer.toJson<bool>(viaReplyPath),
      'status': serializer.toJson<int?>(status),
      'serverTimeMs': serializer.toJson<int?>(serverTimeMs),
      'answeredAt': serializer.toJson<int?>(answeredAt),
      'pickedUpAt': serializer.toJson<int?>(pickedUpAt),
      'pickedUpBounded': serializer.toJson<bool?>(pickedUpBounded),
    };
  }

  MessageWayRow copyWith({
    int? id,
    String? conversationId,
    String? messageId,
    String? attemptId,
    int? way,
    int? handedOverAt,
    Value<String?> entryId = const Value.absent(),
    String? stationIds,
    String? mailboxId,
    Value<String?> hostId = const Value.absent(),
    Value<bool?> endsAtHost = const Value.absent(),
    bool? asksReceipt,
    bool? viaReplyPath,
    Value<int?> status = const Value.absent(),
    Value<int?> serverTimeMs = const Value.absent(),
    Value<int?> answeredAt = const Value.absent(),
    Value<int?> pickedUpAt = const Value.absent(),
    Value<bool?> pickedUpBounded = const Value.absent(),
  }) => MessageWayRow(
    id: id ?? this.id,
    conversationId: conversationId ?? this.conversationId,
    messageId: messageId ?? this.messageId,
    attemptId: attemptId ?? this.attemptId,
    way: way ?? this.way,
    handedOverAt: handedOverAt ?? this.handedOverAt,
    entryId: entryId.present ? entryId.value : this.entryId,
    stationIds: stationIds ?? this.stationIds,
    mailboxId: mailboxId ?? this.mailboxId,
    hostId: hostId.present ? hostId.value : this.hostId,
    endsAtHost: endsAtHost.present ? endsAtHost.value : this.endsAtHost,
    asksReceipt: asksReceipt ?? this.asksReceipt,
    viaReplyPath: viaReplyPath ?? this.viaReplyPath,
    status: status.present ? status.value : this.status,
    serverTimeMs: serverTimeMs.present ? serverTimeMs.value : this.serverTimeMs,
    answeredAt: answeredAt.present ? answeredAt.value : this.answeredAt,
    pickedUpAt: pickedUpAt.present ? pickedUpAt.value : this.pickedUpAt,
    pickedUpBounded: pickedUpBounded.present
        ? pickedUpBounded.value
        : this.pickedUpBounded,
  );
  MessageWayRow copyWithCompanion(MessageWaysCompanion data) {
    return MessageWayRow(
      id: data.id.present ? data.id.value : this.id,
      conversationId: data.conversationId.present
          ? data.conversationId.value
          : this.conversationId,
      messageId: data.messageId.present ? data.messageId.value : this.messageId,
      attemptId: data.attemptId.present ? data.attemptId.value : this.attemptId,
      way: data.way.present ? data.way.value : this.way,
      handedOverAt: data.handedOverAt.present
          ? data.handedOverAt.value
          : this.handedOverAt,
      entryId: data.entryId.present ? data.entryId.value : this.entryId,
      stationIds: data.stationIds.present
          ? data.stationIds.value
          : this.stationIds,
      mailboxId: data.mailboxId.present ? data.mailboxId.value : this.mailboxId,
      hostId: data.hostId.present ? data.hostId.value : this.hostId,
      endsAtHost: data.endsAtHost.present
          ? data.endsAtHost.value
          : this.endsAtHost,
      asksReceipt: data.asksReceipt.present
          ? data.asksReceipt.value
          : this.asksReceipt,
      viaReplyPath: data.viaReplyPath.present
          ? data.viaReplyPath.value
          : this.viaReplyPath,
      status: data.status.present ? data.status.value : this.status,
      serverTimeMs: data.serverTimeMs.present
          ? data.serverTimeMs.value
          : this.serverTimeMs,
      answeredAt: data.answeredAt.present
          ? data.answeredAt.value
          : this.answeredAt,
      pickedUpAt: data.pickedUpAt.present
          ? data.pickedUpAt.value
          : this.pickedUpAt,
      pickedUpBounded: data.pickedUpBounded.present
          ? data.pickedUpBounded.value
          : this.pickedUpBounded,
    );
  }

  @override
  String toString() {
    return (StringBuffer('MessageWayRow(')
          ..write('id: $id, ')
          ..write('conversationId: $conversationId, ')
          ..write('messageId: $messageId, ')
          ..write('attemptId: $attemptId, ')
          ..write('way: $way, ')
          ..write('handedOverAt: $handedOverAt, ')
          ..write('entryId: $entryId, ')
          ..write('stationIds: $stationIds, ')
          ..write('mailboxId: $mailboxId, ')
          ..write('hostId: $hostId, ')
          ..write('endsAtHost: $endsAtHost, ')
          ..write('asksReceipt: $asksReceipt, ')
          ..write('viaReplyPath: $viaReplyPath, ')
          ..write('status: $status, ')
          ..write('serverTimeMs: $serverTimeMs, ')
          ..write('answeredAt: $answeredAt, ')
          ..write('pickedUpAt: $pickedUpAt, ')
          ..write('pickedUpBounded: $pickedUpBounded')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    id,
    conversationId,
    messageId,
    attemptId,
    way,
    handedOverAt,
    entryId,
    stationIds,
    mailboxId,
    hostId,
    endsAtHost,
    asksReceipt,
    viaReplyPath,
    status,
    serverTimeMs,
    answeredAt,
    pickedUpAt,
    pickedUpBounded,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is MessageWayRow &&
          other.id == this.id &&
          other.conversationId == this.conversationId &&
          other.messageId == this.messageId &&
          other.attemptId == this.attemptId &&
          other.way == this.way &&
          other.handedOverAt == this.handedOverAt &&
          other.entryId == this.entryId &&
          other.stationIds == this.stationIds &&
          other.mailboxId == this.mailboxId &&
          other.hostId == this.hostId &&
          other.endsAtHost == this.endsAtHost &&
          other.asksReceipt == this.asksReceipt &&
          other.viaReplyPath == this.viaReplyPath &&
          other.status == this.status &&
          other.serverTimeMs == this.serverTimeMs &&
          other.answeredAt == this.answeredAt &&
          other.pickedUpAt == this.pickedUpAt &&
          other.pickedUpBounded == this.pickedUpBounded);
}

class MessageWaysCompanion extends UpdateCompanion<MessageWayRow> {
  final Value<int> id;
  final Value<String> conversationId;
  final Value<String> messageId;
  final Value<String> attemptId;
  final Value<int> way;
  final Value<int> handedOverAt;
  final Value<String?> entryId;
  final Value<String> stationIds;
  final Value<String> mailboxId;
  final Value<String?> hostId;
  final Value<bool?> endsAtHost;
  final Value<bool> asksReceipt;
  final Value<bool> viaReplyPath;
  final Value<int?> status;
  final Value<int?> serverTimeMs;
  final Value<int?> answeredAt;
  final Value<int?> pickedUpAt;
  final Value<bool?> pickedUpBounded;
  const MessageWaysCompanion({
    this.id = const Value.absent(),
    this.conversationId = const Value.absent(),
    this.messageId = const Value.absent(),
    this.attemptId = const Value.absent(),
    this.way = const Value.absent(),
    this.handedOverAt = const Value.absent(),
    this.entryId = const Value.absent(),
    this.stationIds = const Value.absent(),
    this.mailboxId = const Value.absent(),
    this.hostId = const Value.absent(),
    this.endsAtHost = const Value.absent(),
    this.asksReceipt = const Value.absent(),
    this.viaReplyPath = const Value.absent(),
    this.status = const Value.absent(),
    this.serverTimeMs = const Value.absent(),
    this.answeredAt = const Value.absent(),
    this.pickedUpAt = const Value.absent(),
    this.pickedUpBounded = const Value.absent(),
  });
  MessageWaysCompanion.insert({
    this.id = const Value.absent(),
    required String conversationId,
    required String messageId,
    required String attemptId,
    required int way,
    required int handedOverAt,
    this.entryId = const Value.absent(),
    required String stationIds,
    required String mailboxId,
    this.hostId = const Value.absent(),
    this.endsAtHost = const Value.absent(),
    required bool asksReceipt,
    required bool viaReplyPath,
    this.status = const Value.absent(),
    this.serverTimeMs = const Value.absent(),
    this.answeredAt = const Value.absent(),
    this.pickedUpAt = const Value.absent(),
    this.pickedUpBounded = const Value.absent(),
  }) : conversationId = Value(conversationId),
       messageId = Value(messageId),
       attemptId = Value(attemptId),
       way = Value(way),
       handedOverAt = Value(handedOverAt),
       stationIds = Value(stationIds),
       mailboxId = Value(mailboxId),
       asksReceipt = Value(asksReceipt),
       viaReplyPath = Value(viaReplyPath);
  static Insertable<MessageWayRow> custom({
    Expression<int>? id,
    Expression<String>? conversationId,
    Expression<String>? messageId,
    Expression<String>? attemptId,
    Expression<int>? way,
    Expression<int>? handedOverAt,
    Expression<String>? entryId,
    Expression<String>? stationIds,
    Expression<String>? mailboxId,
    Expression<String>? hostId,
    Expression<bool>? endsAtHost,
    Expression<bool>? asksReceipt,
    Expression<bool>? viaReplyPath,
    Expression<int>? status,
    Expression<int>? serverTimeMs,
    Expression<int>? answeredAt,
    Expression<int>? pickedUpAt,
    Expression<bool>? pickedUpBounded,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (conversationId != null) 'conversation_id': conversationId,
      if (messageId != null) 'message_id': messageId,
      if (attemptId != null) 'attempt_id': attemptId,
      if (way != null) 'way': way,
      if (handedOverAt != null) 'handed_over_at': handedOverAt,
      if (entryId != null) 'entry_id': entryId,
      if (stationIds != null) 'station_ids': stationIds,
      if (mailboxId != null) 'mailbox_id': mailboxId,
      if (hostId != null) 'host_id': hostId,
      if (endsAtHost != null) 'ends_at_host': endsAtHost,
      if (asksReceipt != null) 'asks_receipt': asksReceipt,
      if (viaReplyPath != null) 'via_reply_path': viaReplyPath,
      if (status != null) 'status': status,
      if (serverTimeMs != null) 'server_time_ms': serverTimeMs,
      if (answeredAt != null) 'answered_at': answeredAt,
      if (pickedUpAt != null) 'picked_up_at': pickedUpAt,
      if (pickedUpBounded != null) 'picked_up_bounded': pickedUpBounded,
    });
  }

  MessageWaysCompanion copyWith({
    Value<int>? id,
    Value<String>? conversationId,
    Value<String>? messageId,
    Value<String>? attemptId,
    Value<int>? way,
    Value<int>? handedOverAt,
    Value<String?>? entryId,
    Value<String>? stationIds,
    Value<String>? mailboxId,
    Value<String?>? hostId,
    Value<bool?>? endsAtHost,
    Value<bool>? asksReceipt,
    Value<bool>? viaReplyPath,
    Value<int?>? status,
    Value<int?>? serverTimeMs,
    Value<int?>? answeredAt,
    Value<int?>? pickedUpAt,
    Value<bool?>? pickedUpBounded,
  }) {
    return MessageWaysCompanion(
      id: id ?? this.id,
      conversationId: conversationId ?? this.conversationId,
      messageId: messageId ?? this.messageId,
      attemptId: attemptId ?? this.attemptId,
      way: way ?? this.way,
      handedOverAt: handedOverAt ?? this.handedOverAt,
      entryId: entryId ?? this.entryId,
      stationIds: stationIds ?? this.stationIds,
      mailboxId: mailboxId ?? this.mailboxId,
      hostId: hostId ?? this.hostId,
      endsAtHost: endsAtHost ?? this.endsAtHost,
      asksReceipt: asksReceipt ?? this.asksReceipt,
      viaReplyPath: viaReplyPath ?? this.viaReplyPath,
      status: status ?? this.status,
      serverTimeMs: serverTimeMs ?? this.serverTimeMs,
      answeredAt: answeredAt ?? this.answeredAt,
      pickedUpAt: pickedUpAt ?? this.pickedUpAt,
      pickedUpBounded: pickedUpBounded ?? this.pickedUpBounded,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<int>(id.value);
    }
    if (conversationId.present) {
      map['conversation_id'] = Variable<String>(conversationId.value);
    }
    if (messageId.present) {
      map['message_id'] = Variable<String>(messageId.value);
    }
    if (attemptId.present) {
      map['attempt_id'] = Variable<String>(attemptId.value);
    }
    if (way.present) {
      map['way'] = Variable<int>(way.value);
    }
    if (handedOverAt.present) {
      map['handed_over_at'] = Variable<int>(handedOverAt.value);
    }
    if (entryId.present) {
      map['entry_id'] = Variable<String>(entryId.value);
    }
    if (stationIds.present) {
      map['station_ids'] = Variable<String>(stationIds.value);
    }
    if (mailboxId.present) {
      map['mailbox_id'] = Variable<String>(mailboxId.value);
    }
    if (hostId.present) {
      map['host_id'] = Variable<String>(hostId.value);
    }
    if (endsAtHost.present) {
      map['ends_at_host'] = Variable<bool>(endsAtHost.value);
    }
    if (asksReceipt.present) {
      map['asks_receipt'] = Variable<bool>(asksReceipt.value);
    }
    if (viaReplyPath.present) {
      map['via_reply_path'] = Variable<bool>(viaReplyPath.value);
    }
    if (status.present) {
      map['status'] = Variable<int>(status.value);
    }
    if (serverTimeMs.present) {
      map['server_time_ms'] = Variable<int>(serverTimeMs.value);
    }
    if (answeredAt.present) {
      map['answered_at'] = Variable<int>(answeredAt.value);
    }
    if (pickedUpAt.present) {
      map['picked_up_at'] = Variable<int>(pickedUpAt.value);
    }
    if (pickedUpBounded.present) {
      map['picked_up_bounded'] = Variable<bool>(pickedUpBounded.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('MessageWaysCompanion(')
          ..write('id: $id, ')
          ..write('conversationId: $conversationId, ')
          ..write('messageId: $messageId, ')
          ..write('attemptId: $attemptId, ')
          ..write('way: $way, ')
          ..write('handedOverAt: $handedOverAt, ')
          ..write('entryId: $entryId, ')
          ..write('stationIds: $stationIds, ')
          ..write('mailboxId: $mailboxId, ')
          ..write('hostId: $hostId, ')
          ..write('endsAtHost: $endsAtHost, ')
          ..write('asksReceipt: $asksReceipt, ')
          ..write('viaReplyPath: $viaReplyPath, ')
          ..write('status: $status, ')
          ..write('serverTimeMs: $serverTimeMs, ')
          ..write('answeredAt: $answeredAt, ')
          ..write('pickedUpAt: $pickedUpAt, ')
          ..write('pickedUpBounded: $pickedUpBounded')
          ..write(')'))
        .toString();
  }
}

abstract class _$AppDatabase extends GeneratedDatabase {
  _$AppDatabase(QueryExecutor e) : super(e);
  $AppDatabaseManager get managers => $AppDatabaseManager(this);
  late final $UsersTable users = $UsersTable(this);
  late final $ChannelsTable channels = $ChannelsTable(this);
  late final $MessagesTable messages = $MessagesTable(this);
  late final $PeersTable peers = $PeersTable(this);
  late final $OutboundHandlesTable outboundHandles = $OutboundHandlesTable(
    this,
  );
  late final $SessionTagsTable sessionTags = $SessionTagsTable(this);
  late final $NodeScoresTable nodeScores = $NodeScoresTable(this);
  late final $GroupChannelsTable groupChannels = $GroupChannelsTable(this);
  late final $GroupMembersTable groupMembers = $GroupMembersTable(this);
  late final $GroupPendingItemsTable groupPendingItems =
      $GroupPendingItemsTable(this);
  late final $GroupInvitesTable groupInvites = $GroupInvitesTable(this);
  late final $JoinAnswersTable joinAnswers = $JoinAnswersTable(this);
  late final $MessageReceiptsTable messageReceipts = $MessageReceiptsTable(
    this,
  );
  late final $StoredPoliciesTable storedPolicies = $StoredPoliciesTable(this);
  late final $KeyBundlesTable keyBundles = $KeyBundlesTable(this);
  late final $UnsentInvitesTable unsentInvites = $UnsentInvitesTable(this);
  late final $ChatStatesTable chatStates = $ChatStatesTable(this);
  late final $ContactSignsTable contactSigns = $ContactSignsTable(this);
  late final $PicturesTable pictures = $PicturesTable(this);
  late final $StoredPiecesTable storedPieces = $StoredPiecesTable(this);
  late final $ChainCountersTable chainCounters = $ChainCountersTable(this);
  late final $ReactionsTable reactions = $ReactionsTable(this);
  late final $MessageWaysTable messageWays = $MessageWaysTable(this);
  late final Index idxMessagesConvMessageId = Index(
    'idx_messages_conv_message_id',
    'CREATE UNIQUE INDEX idx_messages_conv_message_id ON messages (conversation_id, message_id)',
  );
  late final Index idxMessagesConversationId = Index(
    'idx_messages_conversation_id',
    'CREATE INDEX idx_messages_conversation_id ON messages (conversation_id)',
  );
  late final Index idxMessagesStatus = Index(
    'idx_messages_status',
    'CREATE INDEX idx_messages_status ON messages (status)',
  );
  late final Index idxPicturePiecesPicture = Index(
    'idx_picture_pieces_picture',
    'CREATE INDEX idx_picture_pieces_picture ON picture_pieces (conversation_id, picture_id)',
  );
  @override
  Iterable<TableInfo<Table, Object?>> get allTables =>
      allSchemaEntities.whereType<TableInfo<Table, Object?>>();
  @override
  List<DatabaseSchemaEntity> get allSchemaEntities => [
    users,
    channels,
    messages,
    peers,
    outboundHandles,
    sessionTags,
    nodeScores,
    groupChannels,
    groupMembers,
    groupPendingItems,
    groupInvites,
    joinAnswers,
    messageReceipts,
    storedPolicies,
    keyBundles,
    unsentInvites,
    chatStates,
    contactSigns,
    pictures,
    storedPieces,
    chainCounters,
    reactions,
    messageWays,
    idxMessagesConvMessageId,
    idxMessagesConversationId,
    idxMessagesStatus,
    idxPicturePiecesPicture,
  ];
}

typedef $$UsersTableCreateCompanionBuilder =
    UsersCompanion Function({
      required String uuid,
      required String username,
      Value<String?> avatarUrl,
      Value<String?> publicKey,
      Value<int> rowid,
    });
typedef $$UsersTableUpdateCompanionBuilder =
    UsersCompanion Function({
      Value<String> uuid,
      Value<String> username,
      Value<String?> avatarUrl,
      Value<String?> publicKey,
      Value<int> rowid,
    });

class $$UsersTableFilterComposer extends Composer<_$AppDatabase, $UsersTable> {
  $$UsersTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get uuid => $composableBuilder(
    column: $table.uuid,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get username => $composableBuilder(
    column: $table.username,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get avatarUrl => $composableBuilder(
    column: $table.avatarUrl,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get publicKey => $composableBuilder(
    column: $table.publicKey,
    builder: (column) => ColumnFilters(column),
  );
}

class $$UsersTableOrderingComposer
    extends Composer<_$AppDatabase, $UsersTable> {
  $$UsersTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get uuid => $composableBuilder(
    column: $table.uuid,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get username => $composableBuilder(
    column: $table.username,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get avatarUrl => $composableBuilder(
    column: $table.avatarUrl,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get publicKey => $composableBuilder(
    column: $table.publicKey,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$UsersTableAnnotationComposer
    extends Composer<_$AppDatabase, $UsersTable> {
  $$UsersTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get uuid =>
      $composableBuilder(column: $table.uuid, builder: (column) => column);

  GeneratedColumn<String> get username =>
      $composableBuilder(column: $table.username, builder: (column) => column);

  GeneratedColumn<String> get avatarUrl =>
      $composableBuilder(column: $table.avatarUrl, builder: (column) => column);

  GeneratedColumn<String> get publicKey =>
      $composableBuilder(column: $table.publicKey, builder: (column) => column);
}

class $$UsersTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $UsersTable,
          User,
          $$UsersTableFilterComposer,
          $$UsersTableOrderingComposer,
          $$UsersTableAnnotationComposer,
          $$UsersTableCreateCompanionBuilder,
          $$UsersTableUpdateCompanionBuilder,
          (User, BaseReferences<_$AppDatabase, $UsersTable, User>),
          User,
          PrefetchHooks Function()
        > {
  $$UsersTableTableManager(_$AppDatabase db, $UsersTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$UsersTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$UsersTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$UsersTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> uuid = const Value.absent(),
                Value<String> username = const Value.absent(),
                Value<String?> avatarUrl = const Value.absent(),
                Value<String?> publicKey = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => UsersCompanion(
                uuid: uuid,
                username: username,
                avatarUrl: avatarUrl,
                publicKey: publicKey,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String uuid,
                required String username,
                Value<String?> avatarUrl = const Value.absent(),
                Value<String?> publicKey = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => UsersCompanion.insert(
                uuid: uuid,
                username: username,
                avatarUrl: avatarUrl,
                publicKey: publicKey,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map((e) => (e.readTable(table), BaseReferences(db, table, e)))
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$UsersTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $UsersTable,
      User,
      $$UsersTableFilterComposer,
      $$UsersTableOrderingComposer,
      $$UsersTableAnnotationComposer,
      $$UsersTableCreateCompanionBuilder,
      $$UsersTableUpdateCompanionBuilder,
      (User, BaseReferences<_$AppDatabase, $UsersTable, User>),
      User,
      PrefetchHooks Function()
    >;
typedef $$ChannelsTableCreateCompanionBuilder =
    ChannelsCompanion Function({
      required String conversationId,
      required String label,
      required String encryptionKey,
      Value<String?> channelSecret,
      Value<String?> authPrivateKey,
      required String authPublicKey,
      Value<String?> counterpartOhEndpoint,
      Value<String?> counterpartOhId,
      Value<String?> counterpartOhPublicKey,
      Value<String?> counterpartOhSet,
      Value<DateTime?> lastSeen,
      Value<String?> ratchetState,
      Value<String?> pendingRgb,
      Value<bool> openCode,
      Value<bool> nameByHand,
      Value<String?> pairing,
      Value<int> rowid,
    });
typedef $$ChannelsTableUpdateCompanionBuilder =
    ChannelsCompanion Function({
      Value<String> conversationId,
      Value<String> label,
      Value<String> encryptionKey,
      Value<String?> channelSecret,
      Value<String?> authPrivateKey,
      Value<String> authPublicKey,
      Value<String?> counterpartOhEndpoint,
      Value<String?> counterpartOhId,
      Value<String?> counterpartOhPublicKey,
      Value<String?> counterpartOhSet,
      Value<DateTime?> lastSeen,
      Value<String?> ratchetState,
      Value<String?> pendingRgb,
      Value<bool> openCode,
      Value<bool> nameByHand,
      Value<String?> pairing,
      Value<int> rowid,
    });

final class $$ChannelsTableReferences
    extends BaseReferences<_$AppDatabase, $ChannelsTable, ChannelRow> {
  $$ChannelsTableReferences(super.$_db, super.$_table, super.$_typedResult);

  static MultiTypedResultKey<$MessagesTable, List<Message>> _messagesRefsTable(
    _$AppDatabase db,
  ) => MultiTypedResultKey.fromTable(
    db.messages,
    aliasName: $_aliasNameGenerator(
      db.channels.conversationId,
      db.messages.conversationId,
    ),
  );

  $$MessagesTableProcessedTableManager get messagesRefs {
    final manager = $$MessagesTableTableManager($_db, $_db.messages).filter(
      (f) => f.conversationId.conversationId.sqlEquals(
        $_itemColumn<String>('uuid')!,
      ),
    );

    final cache = $_typedResult.readTableOrNull(_messagesRefsTable($_db));
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: cache),
    );
  }

  static MultiTypedResultKey<$SessionTagsTable, List<SessionTag>>
  _sessionTagsRefsTable(_$AppDatabase db) => MultiTypedResultKey.fromTable(
    db.sessionTags,
    aliasName: $_aliasNameGenerator(
      db.channels.conversationId,
      db.sessionTags.conversationId,
    ),
  );

  $$SessionTagsTableProcessedTableManager get sessionTagsRefs {
    final manager = $$SessionTagsTableTableManager($_db, $_db.sessionTags)
        .filter(
          (f) => f.conversationId.conversationId.sqlEquals(
            $_itemColumn<String>('uuid')!,
          ),
        );

    final cache = $_typedResult.readTableOrNull(_sessionTagsRefsTable($_db));
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: cache),
    );
  }
}

class $$ChannelsTableFilterComposer
    extends Composer<_$AppDatabase, $ChannelsTable> {
  $$ChannelsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get conversationId => $composableBuilder(
    column: $table.conversationId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get label => $composableBuilder(
    column: $table.label,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get encryptionKey => $composableBuilder(
    column: $table.encryptionKey,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get channelSecret => $composableBuilder(
    column: $table.channelSecret,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get authPrivateKey => $composableBuilder(
    column: $table.authPrivateKey,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get authPublicKey => $composableBuilder(
    column: $table.authPublicKey,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get counterpartOhEndpoint => $composableBuilder(
    column: $table.counterpartOhEndpoint,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get counterpartOhId => $composableBuilder(
    column: $table.counterpartOhId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get counterpartOhPublicKey => $composableBuilder(
    column: $table.counterpartOhPublicKey,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get counterpartOhSet => $composableBuilder(
    column: $table.counterpartOhSet,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get lastSeen => $composableBuilder(
    column: $table.lastSeen,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get ratchetState => $composableBuilder(
    column: $table.ratchetState,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get pendingRgb => $composableBuilder(
    column: $table.pendingRgb,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get openCode => $composableBuilder(
    column: $table.openCode,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get nameByHand => $composableBuilder(
    column: $table.nameByHand,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get pairing => $composableBuilder(
    column: $table.pairing,
    builder: (column) => ColumnFilters(column),
  );

  Expression<bool> messagesRefs(
    Expression<bool> Function($$MessagesTableFilterComposer f) f,
  ) {
    final $$MessagesTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.conversationId,
      referencedTable: $db.messages,
      getReferencedColumn: (t) => t.conversationId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$MessagesTableFilterComposer(
            $db: $db,
            $table: $db.messages,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }

  Expression<bool> sessionTagsRefs(
    Expression<bool> Function($$SessionTagsTableFilterComposer f) f,
  ) {
    final $$SessionTagsTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.conversationId,
      referencedTable: $db.sessionTags,
      getReferencedColumn: (t) => t.conversationId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$SessionTagsTableFilterComposer(
            $db: $db,
            $table: $db.sessionTags,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }
}

class $$ChannelsTableOrderingComposer
    extends Composer<_$AppDatabase, $ChannelsTable> {
  $$ChannelsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get conversationId => $composableBuilder(
    column: $table.conversationId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get label => $composableBuilder(
    column: $table.label,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get encryptionKey => $composableBuilder(
    column: $table.encryptionKey,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get channelSecret => $composableBuilder(
    column: $table.channelSecret,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get authPrivateKey => $composableBuilder(
    column: $table.authPrivateKey,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get authPublicKey => $composableBuilder(
    column: $table.authPublicKey,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get counterpartOhEndpoint => $composableBuilder(
    column: $table.counterpartOhEndpoint,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get counterpartOhId => $composableBuilder(
    column: $table.counterpartOhId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get counterpartOhPublicKey => $composableBuilder(
    column: $table.counterpartOhPublicKey,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get counterpartOhSet => $composableBuilder(
    column: $table.counterpartOhSet,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get lastSeen => $composableBuilder(
    column: $table.lastSeen,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get ratchetState => $composableBuilder(
    column: $table.ratchetState,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get pendingRgb => $composableBuilder(
    column: $table.pendingRgb,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get openCode => $composableBuilder(
    column: $table.openCode,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get nameByHand => $composableBuilder(
    column: $table.nameByHand,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get pairing => $composableBuilder(
    column: $table.pairing,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$ChannelsTableAnnotationComposer
    extends Composer<_$AppDatabase, $ChannelsTable> {
  $$ChannelsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get conversationId => $composableBuilder(
    column: $table.conversationId,
    builder: (column) => column,
  );

  GeneratedColumn<String> get label =>
      $composableBuilder(column: $table.label, builder: (column) => column);

  GeneratedColumn<String> get encryptionKey => $composableBuilder(
    column: $table.encryptionKey,
    builder: (column) => column,
  );

  GeneratedColumn<String> get channelSecret => $composableBuilder(
    column: $table.channelSecret,
    builder: (column) => column,
  );

  GeneratedColumn<String> get authPrivateKey => $composableBuilder(
    column: $table.authPrivateKey,
    builder: (column) => column,
  );

  GeneratedColumn<String> get authPublicKey => $composableBuilder(
    column: $table.authPublicKey,
    builder: (column) => column,
  );

  GeneratedColumn<String> get counterpartOhEndpoint => $composableBuilder(
    column: $table.counterpartOhEndpoint,
    builder: (column) => column,
  );

  GeneratedColumn<String> get counterpartOhId => $composableBuilder(
    column: $table.counterpartOhId,
    builder: (column) => column,
  );

  GeneratedColumn<String> get counterpartOhPublicKey => $composableBuilder(
    column: $table.counterpartOhPublicKey,
    builder: (column) => column,
  );

  GeneratedColumn<String> get counterpartOhSet => $composableBuilder(
    column: $table.counterpartOhSet,
    builder: (column) => column,
  );

  GeneratedColumn<DateTime> get lastSeen =>
      $composableBuilder(column: $table.lastSeen, builder: (column) => column);

  GeneratedColumn<String> get ratchetState => $composableBuilder(
    column: $table.ratchetState,
    builder: (column) => column,
  );

  GeneratedColumn<String> get pendingRgb => $composableBuilder(
    column: $table.pendingRgb,
    builder: (column) => column,
  );

  GeneratedColumn<bool> get openCode =>
      $composableBuilder(column: $table.openCode, builder: (column) => column);

  GeneratedColumn<bool> get nameByHand => $composableBuilder(
    column: $table.nameByHand,
    builder: (column) => column,
  );

  GeneratedColumn<String> get pairing =>
      $composableBuilder(column: $table.pairing, builder: (column) => column);

  Expression<T> messagesRefs<T extends Object>(
    Expression<T> Function($$MessagesTableAnnotationComposer a) f,
  ) {
    final $$MessagesTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.conversationId,
      referencedTable: $db.messages,
      getReferencedColumn: (t) => t.conversationId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$MessagesTableAnnotationComposer(
            $db: $db,
            $table: $db.messages,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }

  Expression<T> sessionTagsRefs<T extends Object>(
    Expression<T> Function($$SessionTagsTableAnnotationComposer a) f,
  ) {
    final $$SessionTagsTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.conversationId,
      referencedTable: $db.sessionTags,
      getReferencedColumn: (t) => t.conversationId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$SessionTagsTableAnnotationComposer(
            $db: $db,
            $table: $db.sessionTags,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }
}

class $$ChannelsTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $ChannelsTable,
          ChannelRow,
          $$ChannelsTableFilterComposer,
          $$ChannelsTableOrderingComposer,
          $$ChannelsTableAnnotationComposer,
          $$ChannelsTableCreateCompanionBuilder,
          $$ChannelsTableUpdateCompanionBuilder,
          (ChannelRow, $$ChannelsTableReferences),
          ChannelRow,
          PrefetchHooks Function({bool messagesRefs, bool sessionTagsRefs})
        > {
  $$ChannelsTableTableManager(_$AppDatabase db, $ChannelsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$ChannelsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$ChannelsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$ChannelsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> conversationId = const Value.absent(),
                Value<String> label = const Value.absent(),
                Value<String> encryptionKey = const Value.absent(),
                Value<String?> channelSecret = const Value.absent(),
                Value<String?> authPrivateKey = const Value.absent(),
                Value<String> authPublicKey = const Value.absent(),
                Value<String?> counterpartOhEndpoint = const Value.absent(),
                Value<String?> counterpartOhId = const Value.absent(),
                Value<String?> counterpartOhPublicKey = const Value.absent(),
                Value<String?> counterpartOhSet = const Value.absent(),
                Value<DateTime?> lastSeen = const Value.absent(),
                Value<String?> ratchetState = const Value.absent(),
                Value<String?> pendingRgb = const Value.absent(),
                Value<bool> openCode = const Value.absent(),
                Value<bool> nameByHand = const Value.absent(),
                Value<String?> pairing = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => ChannelsCompanion(
                conversationId: conversationId,
                label: label,
                encryptionKey: encryptionKey,
                channelSecret: channelSecret,
                authPrivateKey: authPrivateKey,
                authPublicKey: authPublicKey,
                counterpartOhEndpoint: counterpartOhEndpoint,
                counterpartOhId: counterpartOhId,
                counterpartOhPublicKey: counterpartOhPublicKey,
                counterpartOhSet: counterpartOhSet,
                lastSeen: lastSeen,
                ratchetState: ratchetState,
                pendingRgb: pendingRgb,
                openCode: openCode,
                nameByHand: nameByHand,
                pairing: pairing,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String conversationId,
                required String label,
                required String encryptionKey,
                Value<String?> channelSecret = const Value.absent(),
                Value<String?> authPrivateKey = const Value.absent(),
                required String authPublicKey,
                Value<String?> counterpartOhEndpoint = const Value.absent(),
                Value<String?> counterpartOhId = const Value.absent(),
                Value<String?> counterpartOhPublicKey = const Value.absent(),
                Value<String?> counterpartOhSet = const Value.absent(),
                Value<DateTime?> lastSeen = const Value.absent(),
                Value<String?> ratchetState = const Value.absent(),
                Value<String?> pendingRgb = const Value.absent(),
                Value<bool> openCode = const Value.absent(),
                Value<bool> nameByHand = const Value.absent(),
                Value<String?> pairing = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => ChannelsCompanion.insert(
                conversationId: conversationId,
                label: label,
                encryptionKey: encryptionKey,
                channelSecret: channelSecret,
                authPrivateKey: authPrivateKey,
                authPublicKey: authPublicKey,
                counterpartOhEndpoint: counterpartOhEndpoint,
                counterpartOhId: counterpartOhId,
                counterpartOhPublicKey: counterpartOhPublicKey,
                counterpartOhSet: counterpartOhSet,
                lastSeen: lastSeen,
                ratchetState: ratchetState,
                pendingRgb: pendingRgb,
                openCode: openCode,
                nameByHand: nameByHand,
                pairing: pairing,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable(table),
                  $$ChannelsTableReferences(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback:
              ({messagesRefs = false, sessionTagsRefs = false}) {
                return PrefetchHooks(
                  db: db,
                  explicitlyWatchedTables: [
                    if (messagesRefs) db.messages,
                    if (sessionTagsRefs) db.sessionTags,
                  ],
                  addJoins: null,
                  getPrefetchedDataCallback: (items) async {
                    return [
                      if (messagesRefs)
                        await $_getPrefetchedData<
                          ChannelRow,
                          $ChannelsTable,
                          Message
                        >(
                          currentTable: table,
                          referencedTable: $$ChannelsTableReferences
                              ._messagesRefsTable(db),
                          managerFromTypedResult: (p0) =>
                              $$ChannelsTableReferences(
                                db,
                                table,
                                p0,
                              ).messagesRefs,
                          referencedItemsForCurrentItem:
                              (item, referencedItems) => referencedItems.where(
                                (e) => e.conversationId == item.conversationId,
                              ),
                          typedResults: items,
                        ),
                      if (sessionTagsRefs)
                        await $_getPrefetchedData<
                          ChannelRow,
                          $ChannelsTable,
                          SessionTag
                        >(
                          currentTable: table,
                          referencedTable: $$ChannelsTableReferences
                              ._sessionTagsRefsTable(db),
                          managerFromTypedResult: (p0) =>
                              $$ChannelsTableReferences(
                                db,
                                table,
                                p0,
                              ).sessionTagsRefs,
                          referencedItemsForCurrentItem:
                              (item, referencedItems) => referencedItems.where(
                                (e) => e.conversationId == item.conversationId,
                              ),
                          typedResults: items,
                        ),
                    ];
                  },
                );
              },
        ),
      );
}

typedef $$ChannelsTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $ChannelsTable,
      ChannelRow,
      $$ChannelsTableFilterComposer,
      $$ChannelsTableOrderingComposer,
      $$ChannelsTableAnnotationComposer,
      $$ChannelsTableCreateCompanionBuilder,
      $$ChannelsTableUpdateCompanionBuilder,
      (ChannelRow, $$ChannelsTableReferences),
      ChannelRow,
      PrefetchHooks Function({bool messagesRefs, bool sessionTagsRefs})
    >;
typedef $$MessagesTableCreateCompanionBuilder =
    MessagesCompanion Function({
      Value<int> id,
      required String conversationId,
      required String content,
      required DateTime timestamp,
      required int status,
      required int type,
      Value<String?> messageId,
      Value<int> retryCount,
      Value<DateTime?> lastRetryAt,
      Value<String?> senderMemberId,
      Value<int> direction,
      Value<DateTime?> arrivedAt,
      Value<int> readState,
      Value<String?> replyTo,
      Value<DateTime?> routedAt,
      Value<DateTime?> deliveredAt,
      Value<DateTime?> readAt,
    });
typedef $$MessagesTableUpdateCompanionBuilder =
    MessagesCompanion Function({
      Value<int> id,
      Value<String> conversationId,
      Value<String> content,
      Value<DateTime> timestamp,
      Value<int> status,
      Value<int> type,
      Value<String?> messageId,
      Value<int> retryCount,
      Value<DateTime?> lastRetryAt,
      Value<String?> senderMemberId,
      Value<int> direction,
      Value<DateTime?> arrivedAt,
      Value<int> readState,
      Value<String?> replyTo,
      Value<DateTime?> routedAt,
      Value<DateTime?> deliveredAt,
      Value<DateTime?> readAt,
    });

final class $$MessagesTableReferences
    extends BaseReferences<_$AppDatabase, $MessagesTable, Message> {
  $$MessagesTableReferences(super.$_db, super.$_table, super.$_typedResult);

  static $ChannelsTable _conversationIdTable(_$AppDatabase db) =>
      db.channels.createAlias(
        $_aliasNameGenerator(
          db.messages.conversationId,
          db.channels.conversationId,
        ),
      );

  $$ChannelsTableProcessedTableManager get conversationId {
    final $_column = $_itemColumn<String>('conversation_id')!;

    final manager = $$ChannelsTableTableManager(
      $_db,
      $_db.channels,
    ).filter((f) => f.conversationId.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_conversationIdTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: [item]),
    );
  }
}

class $$MessagesTableFilterComposer
    extends Composer<_$AppDatabase, $MessagesTable> {
  $$MessagesTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<int> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get content => $composableBuilder(
    column: $table.content,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get timestamp => $composableBuilder(
    column: $table.timestamp,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get status => $composableBuilder(
    column: $table.status,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get type => $composableBuilder(
    column: $table.type,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get messageId => $composableBuilder(
    column: $table.messageId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get retryCount => $composableBuilder(
    column: $table.retryCount,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get lastRetryAt => $composableBuilder(
    column: $table.lastRetryAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get senderMemberId => $composableBuilder(
    column: $table.senderMemberId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get direction => $composableBuilder(
    column: $table.direction,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get arrivedAt => $composableBuilder(
    column: $table.arrivedAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get readState => $composableBuilder(
    column: $table.readState,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get replyTo => $composableBuilder(
    column: $table.replyTo,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get routedAt => $composableBuilder(
    column: $table.routedAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get deliveredAt => $composableBuilder(
    column: $table.deliveredAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get readAt => $composableBuilder(
    column: $table.readAt,
    builder: (column) => ColumnFilters(column),
  );

  $$ChannelsTableFilterComposer get conversationId {
    final $$ChannelsTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.conversationId,
      referencedTable: $db.channels,
      getReferencedColumn: (t) => t.conversationId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$ChannelsTableFilterComposer(
            $db: $db,
            $table: $db.channels,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$MessagesTableOrderingComposer
    extends Composer<_$AppDatabase, $MessagesTable> {
  $$MessagesTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<int> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get content => $composableBuilder(
    column: $table.content,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get timestamp => $composableBuilder(
    column: $table.timestamp,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get status => $composableBuilder(
    column: $table.status,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get type => $composableBuilder(
    column: $table.type,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get messageId => $composableBuilder(
    column: $table.messageId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get retryCount => $composableBuilder(
    column: $table.retryCount,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get lastRetryAt => $composableBuilder(
    column: $table.lastRetryAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get senderMemberId => $composableBuilder(
    column: $table.senderMemberId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get direction => $composableBuilder(
    column: $table.direction,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get arrivedAt => $composableBuilder(
    column: $table.arrivedAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get readState => $composableBuilder(
    column: $table.readState,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get replyTo => $composableBuilder(
    column: $table.replyTo,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get routedAt => $composableBuilder(
    column: $table.routedAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get deliveredAt => $composableBuilder(
    column: $table.deliveredAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get readAt => $composableBuilder(
    column: $table.readAt,
    builder: (column) => ColumnOrderings(column),
  );

  $$ChannelsTableOrderingComposer get conversationId {
    final $$ChannelsTableOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.conversationId,
      referencedTable: $db.channels,
      getReferencedColumn: (t) => t.conversationId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$ChannelsTableOrderingComposer(
            $db: $db,
            $table: $db.channels,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$MessagesTableAnnotationComposer
    extends Composer<_$AppDatabase, $MessagesTable> {
  $$MessagesTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<int> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get content =>
      $composableBuilder(column: $table.content, builder: (column) => column);

  GeneratedColumn<DateTime> get timestamp =>
      $composableBuilder(column: $table.timestamp, builder: (column) => column);

  GeneratedColumn<int> get status =>
      $composableBuilder(column: $table.status, builder: (column) => column);

  GeneratedColumn<int> get type =>
      $composableBuilder(column: $table.type, builder: (column) => column);

  GeneratedColumn<String> get messageId =>
      $composableBuilder(column: $table.messageId, builder: (column) => column);

  GeneratedColumn<int> get retryCount => $composableBuilder(
    column: $table.retryCount,
    builder: (column) => column,
  );

  GeneratedColumn<DateTime> get lastRetryAt => $composableBuilder(
    column: $table.lastRetryAt,
    builder: (column) => column,
  );

  GeneratedColumn<String> get senderMemberId => $composableBuilder(
    column: $table.senderMemberId,
    builder: (column) => column,
  );

  GeneratedColumn<int> get direction =>
      $composableBuilder(column: $table.direction, builder: (column) => column);

  GeneratedColumn<DateTime> get arrivedAt =>
      $composableBuilder(column: $table.arrivedAt, builder: (column) => column);

  GeneratedColumn<int> get readState =>
      $composableBuilder(column: $table.readState, builder: (column) => column);

  GeneratedColumn<String> get replyTo =>
      $composableBuilder(column: $table.replyTo, builder: (column) => column);

  GeneratedColumn<DateTime> get routedAt =>
      $composableBuilder(column: $table.routedAt, builder: (column) => column);

  GeneratedColumn<DateTime> get deliveredAt => $composableBuilder(
    column: $table.deliveredAt,
    builder: (column) => column,
  );

  GeneratedColumn<DateTime> get readAt =>
      $composableBuilder(column: $table.readAt, builder: (column) => column);

  $$ChannelsTableAnnotationComposer get conversationId {
    final $$ChannelsTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.conversationId,
      referencedTable: $db.channels,
      getReferencedColumn: (t) => t.conversationId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$ChannelsTableAnnotationComposer(
            $db: $db,
            $table: $db.channels,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$MessagesTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $MessagesTable,
          Message,
          $$MessagesTableFilterComposer,
          $$MessagesTableOrderingComposer,
          $$MessagesTableAnnotationComposer,
          $$MessagesTableCreateCompanionBuilder,
          $$MessagesTableUpdateCompanionBuilder,
          (Message, $$MessagesTableReferences),
          Message,
          PrefetchHooks Function({bool conversationId})
        > {
  $$MessagesTableTableManager(_$AppDatabase db, $MessagesTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$MessagesTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$MessagesTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$MessagesTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                Value<String> conversationId = const Value.absent(),
                Value<String> content = const Value.absent(),
                Value<DateTime> timestamp = const Value.absent(),
                Value<int> status = const Value.absent(),
                Value<int> type = const Value.absent(),
                Value<String?> messageId = const Value.absent(),
                Value<int> retryCount = const Value.absent(),
                Value<DateTime?> lastRetryAt = const Value.absent(),
                Value<String?> senderMemberId = const Value.absent(),
                Value<int> direction = const Value.absent(),
                Value<DateTime?> arrivedAt = const Value.absent(),
                Value<int> readState = const Value.absent(),
                Value<String?> replyTo = const Value.absent(),
                Value<DateTime?> routedAt = const Value.absent(),
                Value<DateTime?> deliveredAt = const Value.absent(),
                Value<DateTime?> readAt = const Value.absent(),
              }) => MessagesCompanion(
                id: id,
                conversationId: conversationId,
                content: content,
                timestamp: timestamp,
                status: status,
                type: type,
                messageId: messageId,
                retryCount: retryCount,
                lastRetryAt: lastRetryAt,
                senderMemberId: senderMemberId,
                direction: direction,
                arrivedAt: arrivedAt,
                readState: readState,
                replyTo: replyTo,
                routedAt: routedAt,
                deliveredAt: deliveredAt,
                readAt: readAt,
              ),
          createCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                required String conversationId,
                required String content,
                required DateTime timestamp,
                required int status,
                required int type,
                Value<String?> messageId = const Value.absent(),
                Value<int> retryCount = const Value.absent(),
                Value<DateTime?> lastRetryAt = const Value.absent(),
                Value<String?> senderMemberId = const Value.absent(),
                Value<int> direction = const Value.absent(),
                Value<DateTime?> arrivedAt = const Value.absent(),
                Value<int> readState = const Value.absent(),
                Value<String?> replyTo = const Value.absent(),
                Value<DateTime?> routedAt = const Value.absent(),
                Value<DateTime?> deliveredAt = const Value.absent(),
                Value<DateTime?> readAt = const Value.absent(),
              }) => MessagesCompanion.insert(
                id: id,
                conversationId: conversationId,
                content: content,
                timestamp: timestamp,
                status: status,
                type: type,
                messageId: messageId,
                retryCount: retryCount,
                lastRetryAt: lastRetryAt,
                senderMemberId: senderMemberId,
                direction: direction,
                arrivedAt: arrivedAt,
                readState: readState,
                replyTo: replyTo,
                routedAt: routedAt,
                deliveredAt: deliveredAt,
                readAt: readAt,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable(table),
                  $$MessagesTableReferences(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: ({conversationId = false}) {
            return PrefetchHooks(
              db: db,
              explicitlyWatchedTables: [],
              addJoins:
                  <
                    T extends TableManagerState<
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic
                    >
                  >(state) {
                    if (conversationId) {
                      state =
                          state.withJoin(
                                currentTable: table,
                                currentColumn: table.conversationId,
                                referencedTable: $$MessagesTableReferences
                                    ._conversationIdTable(db),
                                referencedColumn: $$MessagesTableReferences
                                    ._conversationIdTable(db)
                                    .conversationId,
                              )
                              as T;
                    }

                    return state;
                  },
              getPrefetchedDataCallback: (items) async {
                return [];
              },
            );
          },
        ),
      );
}

typedef $$MessagesTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $MessagesTable,
      Message,
      $$MessagesTableFilterComposer,
      $$MessagesTableOrderingComposer,
      $$MessagesTableAnnotationComposer,
      $$MessagesTableCreateCompanionBuilder,
      $$MessagesTableUpdateCompanionBuilder,
      (Message, $$MessagesTableReferences),
      Message,
      PrefetchHooks Function({bool conversationId})
    >;
typedef $$PeersTableCreateCompanionBuilder =
    PeersCompanion Function({
      required String address,
      Value<String?> nodeId,
      Value<String?> encryptionPublicKey,
      Value<int> averageLatencyMs,
      Value<int> successCount,
      Value<int> failureCount,
      Value<DateTime?> lastSeen,
      Value<int> rowid,
    });
typedef $$PeersTableUpdateCompanionBuilder =
    PeersCompanion Function({
      Value<String> address,
      Value<String?> nodeId,
      Value<String?> encryptionPublicKey,
      Value<int> averageLatencyMs,
      Value<int> successCount,
      Value<int> failureCount,
      Value<DateTime?> lastSeen,
      Value<int> rowid,
    });

class $$PeersTableFilterComposer extends Composer<_$AppDatabase, $PeersTable> {
  $$PeersTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get address => $composableBuilder(
    column: $table.address,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get nodeId => $composableBuilder(
    column: $table.nodeId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get encryptionPublicKey => $composableBuilder(
    column: $table.encryptionPublicKey,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get averageLatencyMs => $composableBuilder(
    column: $table.averageLatencyMs,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get successCount => $composableBuilder(
    column: $table.successCount,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get failureCount => $composableBuilder(
    column: $table.failureCount,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get lastSeen => $composableBuilder(
    column: $table.lastSeen,
    builder: (column) => ColumnFilters(column),
  );
}

class $$PeersTableOrderingComposer
    extends Composer<_$AppDatabase, $PeersTable> {
  $$PeersTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get address => $composableBuilder(
    column: $table.address,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get nodeId => $composableBuilder(
    column: $table.nodeId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get encryptionPublicKey => $composableBuilder(
    column: $table.encryptionPublicKey,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get averageLatencyMs => $composableBuilder(
    column: $table.averageLatencyMs,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get successCount => $composableBuilder(
    column: $table.successCount,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get failureCount => $composableBuilder(
    column: $table.failureCount,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get lastSeen => $composableBuilder(
    column: $table.lastSeen,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$PeersTableAnnotationComposer
    extends Composer<_$AppDatabase, $PeersTable> {
  $$PeersTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get address =>
      $composableBuilder(column: $table.address, builder: (column) => column);

  GeneratedColumn<String> get nodeId =>
      $composableBuilder(column: $table.nodeId, builder: (column) => column);

  GeneratedColumn<String> get encryptionPublicKey => $composableBuilder(
    column: $table.encryptionPublicKey,
    builder: (column) => column,
  );

  GeneratedColumn<int> get averageLatencyMs => $composableBuilder(
    column: $table.averageLatencyMs,
    builder: (column) => column,
  );

  GeneratedColumn<int> get successCount => $composableBuilder(
    column: $table.successCount,
    builder: (column) => column,
  );

  GeneratedColumn<int> get failureCount => $composableBuilder(
    column: $table.failureCount,
    builder: (column) => column,
  );

  GeneratedColumn<DateTime> get lastSeen =>
      $composableBuilder(column: $table.lastSeen, builder: (column) => column);
}

class $$PeersTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $PeersTable,
          Peer,
          $$PeersTableFilterComposer,
          $$PeersTableOrderingComposer,
          $$PeersTableAnnotationComposer,
          $$PeersTableCreateCompanionBuilder,
          $$PeersTableUpdateCompanionBuilder,
          (Peer, BaseReferences<_$AppDatabase, $PeersTable, Peer>),
          Peer,
          PrefetchHooks Function()
        > {
  $$PeersTableTableManager(_$AppDatabase db, $PeersTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$PeersTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$PeersTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$PeersTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> address = const Value.absent(),
                Value<String?> nodeId = const Value.absent(),
                Value<String?> encryptionPublicKey = const Value.absent(),
                Value<int> averageLatencyMs = const Value.absent(),
                Value<int> successCount = const Value.absent(),
                Value<int> failureCount = const Value.absent(),
                Value<DateTime?> lastSeen = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => PeersCompanion(
                address: address,
                nodeId: nodeId,
                encryptionPublicKey: encryptionPublicKey,
                averageLatencyMs: averageLatencyMs,
                successCount: successCount,
                failureCount: failureCount,
                lastSeen: lastSeen,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String address,
                Value<String?> nodeId = const Value.absent(),
                Value<String?> encryptionPublicKey = const Value.absent(),
                Value<int> averageLatencyMs = const Value.absent(),
                Value<int> successCount = const Value.absent(),
                Value<int> failureCount = const Value.absent(),
                Value<DateTime?> lastSeen = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => PeersCompanion.insert(
                address: address,
                nodeId: nodeId,
                encryptionPublicKey: encryptionPublicKey,
                averageLatencyMs: averageLatencyMs,
                successCount: successCount,
                failureCount: failureCount,
                lastSeen: lastSeen,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map((e) => (e.readTable(table), BaseReferences(db, table, e)))
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$PeersTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $PeersTable,
      Peer,
      $$PeersTableFilterComposer,
      $$PeersTableOrderingComposer,
      $$PeersTableAnnotationComposer,
      $$PeersTableCreateCompanionBuilder,
      $$PeersTableUpdateCompanionBuilder,
      (Peer, BaseReferences<_$AppDatabase, $PeersTable, Peer>),
      Peer,
      PrefetchHooks Function()
    >;
typedef $$OutboundHandlesTableCreateCompanionBuilder =
    OutboundHandlesCompanion Function({
      Value<int> id,
      required String ohId,
      required Uint8List keypairBytes,
      required String serverEndpoint,
      required DateTime expiresAt,
      Value<String?> conversationId,
      Value<int> lastCursor,
      Value<DateTime?> failedOverAt,
    });
typedef $$OutboundHandlesTableUpdateCompanionBuilder =
    OutboundHandlesCompanion Function({
      Value<int> id,
      Value<String> ohId,
      Value<Uint8List> keypairBytes,
      Value<String> serverEndpoint,
      Value<DateTime> expiresAt,
      Value<String?> conversationId,
      Value<int> lastCursor,
      Value<DateTime?> failedOverAt,
    });

class $$OutboundHandlesTableFilterComposer
    extends Composer<_$AppDatabase, $OutboundHandlesTable> {
  $$OutboundHandlesTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<int> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get ohId => $composableBuilder(
    column: $table.ohId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<Uint8List> get keypairBytes => $composableBuilder(
    column: $table.keypairBytes,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get serverEndpoint => $composableBuilder(
    column: $table.serverEndpoint,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get expiresAt => $composableBuilder(
    column: $table.expiresAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get conversationId => $composableBuilder(
    column: $table.conversationId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get lastCursor => $composableBuilder(
    column: $table.lastCursor,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get failedOverAt => $composableBuilder(
    column: $table.failedOverAt,
    builder: (column) => ColumnFilters(column),
  );
}

class $$OutboundHandlesTableOrderingComposer
    extends Composer<_$AppDatabase, $OutboundHandlesTable> {
  $$OutboundHandlesTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<int> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get ohId => $composableBuilder(
    column: $table.ohId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<Uint8List> get keypairBytes => $composableBuilder(
    column: $table.keypairBytes,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get serverEndpoint => $composableBuilder(
    column: $table.serverEndpoint,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get expiresAt => $composableBuilder(
    column: $table.expiresAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get conversationId => $composableBuilder(
    column: $table.conversationId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get lastCursor => $composableBuilder(
    column: $table.lastCursor,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get failedOverAt => $composableBuilder(
    column: $table.failedOverAt,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$OutboundHandlesTableAnnotationComposer
    extends Composer<_$AppDatabase, $OutboundHandlesTable> {
  $$OutboundHandlesTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<int> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get ohId =>
      $composableBuilder(column: $table.ohId, builder: (column) => column);

  GeneratedColumn<Uint8List> get keypairBytes => $composableBuilder(
    column: $table.keypairBytes,
    builder: (column) => column,
  );

  GeneratedColumn<String> get serverEndpoint => $composableBuilder(
    column: $table.serverEndpoint,
    builder: (column) => column,
  );

  GeneratedColumn<DateTime> get expiresAt =>
      $composableBuilder(column: $table.expiresAt, builder: (column) => column);

  GeneratedColumn<String> get conversationId => $composableBuilder(
    column: $table.conversationId,
    builder: (column) => column,
  );

  GeneratedColumn<int> get lastCursor => $composableBuilder(
    column: $table.lastCursor,
    builder: (column) => column,
  );

  GeneratedColumn<DateTime> get failedOverAt => $composableBuilder(
    column: $table.failedOverAt,
    builder: (column) => column,
  );
}

class $$OutboundHandlesTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $OutboundHandlesTable,
          OutboundHandle,
          $$OutboundHandlesTableFilterComposer,
          $$OutboundHandlesTableOrderingComposer,
          $$OutboundHandlesTableAnnotationComposer,
          $$OutboundHandlesTableCreateCompanionBuilder,
          $$OutboundHandlesTableUpdateCompanionBuilder,
          (
            OutboundHandle,
            BaseReferences<
              _$AppDatabase,
              $OutboundHandlesTable,
              OutboundHandle
            >,
          ),
          OutboundHandle,
          PrefetchHooks Function()
        > {
  $$OutboundHandlesTableTableManager(
    _$AppDatabase db,
    $OutboundHandlesTable table,
  ) : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$OutboundHandlesTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$OutboundHandlesTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$OutboundHandlesTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                Value<String> ohId = const Value.absent(),
                Value<Uint8List> keypairBytes = const Value.absent(),
                Value<String> serverEndpoint = const Value.absent(),
                Value<DateTime> expiresAt = const Value.absent(),
                Value<String?> conversationId = const Value.absent(),
                Value<int> lastCursor = const Value.absent(),
                Value<DateTime?> failedOverAt = const Value.absent(),
              }) => OutboundHandlesCompanion(
                id: id,
                ohId: ohId,
                keypairBytes: keypairBytes,
                serverEndpoint: serverEndpoint,
                expiresAt: expiresAt,
                conversationId: conversationId,
                lastCursor: lastCursor,
                failedOverAt: failedOverAt,
              ),
          createCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                required String ohId,
                required Uint8List keypairBytes,
                required String serverEndpoint,
                required DateTime expiresAt,
                Value<String?> conversationId = const Value.absent(),
                Value<int> lastCursor = const Value.absent(),
                Value<DateTime?> failedOverAt = const Value.absent(),
              }) => OutboundHandlesCompanion.insert(
                id: id,
                ohId: ohId,
                keypairBytes: keypairBytes,
                serverEndpoint: serverEndpoint,
                expiresAt: expiresAt,
                conversationId: conversationId,
                lastCursor: lastCursor,
                failedOverAt: failedOverAt,
              ),
          withReferenceMapper: (p0) => p0
              .map((e) => (e.readTable(table), BaseReferences(db, table, e)))
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$OutboundHandlesTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $OutboundHandlesTable,
      OutboundHandle,
      $$OutboundHandlesTableFilterComposer,
      $$OutboundHandlesTableOrderingComposer,
      $$OutboundHandlesTableAnnotationComposer,
      $$OutboundHandlesTableCreateCompanionBuilder,
      $$OutboundHandlesTableUpdateCompanionBuilder,
      (
        OutboundHandle,
        BaseReferences<_$AppDatabase, $OutboundHandlesTable, OutboundHandle>,
      ),
      OutboundHandle,
      PrefetchHooks Function()
    >;
typedef $$SessionTagsTableCreateCompanionBuilder =
    SessionTagsCompanion Function({
      required String tag,
      required String conversationId,
      required DateTime createdAt,
      Value<int> rowid,
    });
typedef $$SessionTagsTableUpdateCompanionBuilder =
    SessionTagsCompanion Function({
      Value<String> tag,
      Value<String> conversationId,
      Value<DateTime> createdAt,
      Value<int> rowid,
    });

final class $$SessionTagsTableReferences
    extends BaseReferences<_$AppDatabase, $SessionTagsTable, SessionTag> {
  $$SessionTagsTableReferences(super.$_db, super.$_table, super.$_typedResult);

  static $ChannelsTable _conversationIdTable(_$AppDatabase db) =>
      db.channels.createAlias(
        $_aliasNameGenerator(
          db.sessionTags.conversationId,
          db.channels.conversationId,
        ),
      );

  $$ChannelsTableProcessedTableManager get conversationId {
    final $_column = $_itemColumn<String>('channel_id')!;

    final manager = $$ChannelsTableTableManager(
      $_db,
      $_db.channels,
    ).filter((f) => f.conversationId.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_conversationIdTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: [item]),
    );
  }
}

class $$SessionTagsTableFilterComposer
    extends Composer<_$AppDatabase, $SessionTagsTable> {
  $$SessionTagsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get tag => $composableBuilder(
    column: $table.tag,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get createdAt => $composableBuilder(
    column: $table.createdAt,
    builder: (column) => ColumnFilters(column),
  );

  $$ChannelsTableFilterComposer get conversationId {
    final $$ChannelsTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.conversationId,
      referencedTable: $db.channels,
      getReferencedColumn: (t) => t.conversationId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$ChannelsTableFilterComposer(
            $db: $db,
            $table: $db.channels,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$SessionTagsTableOrderingComposer
    extends Composer<_$AppDatabase, $SessionTagsTable> {
  $$SessionTagsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get tag => $composableBuilder(
    column: $table.tag,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get createdAt => $composableBuilder(
    column: $table.createdAt,
    builder: (column) => ColumnOrderings(column),
  );

  $$ChannelsTableOrderingComposer get conversationId {
    final $$ChannelsTableOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.conversationId,
      referencedTable: $db.channels,
      getReferencedColumn: (t) => t.conversationId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$ChannelsTableOrderingComposer(
            $db: $db,
            $table: $db.channels,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$SessionTagsTableAnnotationComposer
    extends Composer<_$AppDatabase, $SessionTagsTable> {
  $$SessionTagsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get tag =>
      $composableBuilder(column: $table.tag, builder: (column) => column);

  GeneratedColumn<DateTime> get createdAt =>
      $composableBuilder(column: $table.createdAt, builder: (column) => column);

  $$ChannelsTableAnnotationComposer get conversationId {
    final $$ChannelsTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.conversationId,
      referencedTable: $db.channels,
      getReferencedColumn: (t) => t.conversationId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$ChannelsTableAnnotationComposer(
            $db: $db,
            $table: $db.channels,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$SessionTagsTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $SessionTagsTable,
          SessionTag,
          $$SessionTagsTableFilterComposer,
          $$SessionTagsTableOrderingComposer,
          $$SessionTagsTableAnnotationComposer,
          $$SessionTagsTableCreateCompanionBuilder,
          $$SessionTagsTableUpdateCompanionBuilder,
          (SessionTag, $$SessionTagsTableReferences),
          SessionTag,
          PrefetchHooks Function({bool conversationId})
        > {
  $$SessionTagsTableTableManager(_$AppDatabase db, $SessionTagsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$SessionTagsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$SessionTagsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$SessionTagsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> tag = const Value.absent(),
                Value<String> conversationId = const Value.absent(),
                Value<DateTime> createdAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => SessionTagsCompanion(
                tag: tag,
                conversationId: conversationId,
                createdAt: createdAt,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String tag,
                required String conversationId,
                required DateTime createdAt,
                Value<int> rowid = const Value.absent(),
              }) => SessionTagsCompanion.insert(
                tag: tag,
                conversationId: conversationId,
                createdAt: createdAt,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable(table),
                  $$SessionTagsTableReferences(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: ({conversationId = false}) {
            return PrefetchHooks(
              db: db,
              explicitlyWatchedTables: [],
              addJoins:
                  <
                    T extends TableManagerState<
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic
                    >
                  >(state) {
                    if (conversationId) {
                      state =
                          state.withJoin(
                                currentTable: table,
                                currentColumn: table.conversationId,
                                referencedTable: $$SessionTagsTableReferences
                                    ._conversationIdTable(db),
                                referencedColumn: $$SessionTagsTableReferences
                                    ._conversationIdTable(db)
                                    .conversationId,
                              )
                              as T;
                    }

                    return state;
                  },
              getPrefetchedDataCallback: (items) async {
                return [];
              },
            );
          },
        ),
      );
}

typedef $$SessionTagsTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $SessionTagsTable,
      SessionTag,
      $$SessionTagsTableFilterComposer,
      $$SessionTagsTableOrderingComposer,
      $$SessionTagsTableAnnotationComposer,
      $$SessionTagsTableCreateCompanionBuilder,
      $$SessionTagsTableUpdateCompanionBuilder,
      (SessionTag, $$SessionTagsTableReferences),
      SessionTag,
      PrefetchHooks Function({bool conversationId})
    >;
typedef $$NodeScoresTableCreateCompanionBuilder =
    NodeScoresCompanion Function({
      required String nodeId,
      Value<int> successCount,
      Value<int> failureCount,
      Value<int> avgLatencyMs,
      Value<DateTime?> lastUpdated,
      Value<int> rowid,
    });
typedef $$NodeScoresTableUpdateCompanionBuilder =
    NodeScoresCompanion Function({
      Value<String> nodeId,
      Value<int> successCount,
      Value<int> failureCount,
      Value<int> avgLatencyMs,
      Value<DateTime?> lastUpdated,
      Value<int> rowid,
    });

class $$NodeScoresTableFilterComposer
    extends Composer<_$AppDatabase, $NodeScoresTable> {
  $$NodeScoresTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get nodeId => $composableBuilder(
    column: $table.nodeId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get successCount => $composableBuilder(
    column: $table.successCount,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get failureCount => $composableBuilder(
    column: $table.failureCount,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get avgLatencyMs => $composableBuilder(
    column: $table.avgLatencyMs,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get lastUpdated => $composableBuilder(
    column: $table.lastUpdated,
    builder: (column) => ColumnFilters(column),
  );
}

class $$NodeScoresTableOrderingComposer
    extends Composer<_$AppDatabase, $NodeScoresTable> {
  $$NodeScoresTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get nodeId => $composableBuilder(
    column: $table.nodeId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get successCount => $composableBuilder(
    column: $table.successCount,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get failureCount => $composableBuilder(
    column: $table.failureCount,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get avgLatencyMs => $composableBuilder(
    column: $table.avgLatencyMs,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get lastUpdated => $composableBuilder(
    column: $table.lastUpdated,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$NodeScoresTableAnnotationComposer
    extends Composer<_$AppDatabase, $NodeScoresTable> {
  $$NodeScoresTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get nodeId =>
      $composableBuilder(column: $table.nodeId, builder: (column) => column);

  GeneratedColumn<int> get successCount => $composableBuilder(
    column: $table.successCount,
    builder: (column) => column,
  );

  GeneratedColumn<int> get failureCount => $composableBuilder(
    column: $table.failureCount,
    builder: (column) => column,
  );

  GeneratedColumn<int> get avgLatencyMs => $composableBuilder(
    column: $table.avgLatencyMs,
    builder: (column) => column,
  );

  GeneratedColumn<DateTime> get lastUpdated => $composableBuilder(
    column: $table.lastUpdated,
    builder: (column) => column,
  );
}

class $$NodeScoresTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $NodeScoresTable,
          NodeScoreRow,
          $$NodeScoresTableFilterComposer,
          $$NodeScoresTableOrderingComposer,
          $$NodeScoresTableAnnotationComposer,
          $$NodeScoresTableCreateCompanionBuilder,
          $$NodeScoresTableUpdateCompanionBuilder,
          (
            NodeScoreRow,
            BaseReferences<_$AppDatabase, $NodeScoresTable, NodeScoreRow>,
          ),
          NodeScoreRow,
          PrefetchHooks Function()
        > {
  $$NodeScoresTableTableManager(_$AppDatabase db, $NodeScoresTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$NodeScoresTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$NodeScoresTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$NodeScoresTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> nodeId = const Value.absent(),
                Value<int> successCount = const Value.absent(),
                Value<int> failureCount = const Value.absent(),
                Value<int> avgLatencyMs = const Value.absent(),
                Value<DateTime?> lastUpdated = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => NodeScoresCompanion(
                nodeId: nodeId,
                successCount: successCount,
                failureCount: failureCount,
                avgLatencyMs: avgLatencyMs,
                lastUpdated: lastUpdated,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String nodeId,
                Value<int> successCount = const Value.absent(),
                Value<int> failureCount = const Value.absent(),
                Value<int> avgLatencyMs = const Value.absent(),
                Value<DateTime?> lastUpdated = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => NodeScoresCompanion.insert(
                nodeId: nodeId,
                successCount: successCount,
                failureCount: failureCount,
                avgLatencyMs: avgLatencyMs,
                lastUpdated: lastUpdated,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map((e) => (e.readTable(table), BaseReferences(db, table, e)))
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$NodeScoresTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $NodeScoresTable,
      NodeScoreRow,
      $$NodeScoresTableFilterComposer,
      $$NodeScoresTableOrderingComposer,
      $$NodeScoresTableAnnotationComposer,
      $$NodeScoresTableCreateCompanionBuilder,
      $$NodeScoresTableUpdateCompanionBuilder,
      (
        NodeScoreRow,
        BaseReferences<_$AppDatabase, $NodeScoresTable, NodeScoreRow>,
      ),
      NodeScoreRow,
      PrefetchHooks Function()
    >;
typedef $$GroupChannelsTableCreateCompanionBuilder =
    GroupChannelsCompanion Function({
      required String groupId,
      required String label,
      Value<bool> isAdmin,
      required String myMemberId,
      required String mySignSeed,
      required String myX25519Priv,
      Value<int> keyEpoch,
      Value<String?> cryptoState,
      Value<String?> pendingRotations,
      Value<DateTime?> createdAt,
      Value<bool> secondAdminSuggested,
      Value<bool> isOut,
      Value<bool> hasQueued,
      Value<String?> behind,
      Value<String?> inviterId,
      Value<String?> inviterChannel,
      Value<int> rowid,
    });
typedef $$GroupChannelsTableUpdateCompanionBuilder =
    GroupChannelsCompanion Function({
      Value<String> groupId,
      Value<String> label,
      Value<bool> isAdmin,
      Value<String> myMemberId,
      Value<String> mySignSeed,
      Value<String> myX25519Priv,
      Value<int> keyEpoch,
      Value<String?> cryptoState,
      Value<String?> pendingRotations,
      Value<DateTime?> createdAt,
      Value<bool> secondAdminSuggested,
      Value<bool> isOut,
      Value<bool> hasQueued,
      Value<String?> behind,
      Value<String?> inviterId,
      Value<String?> inviterChannel,
      Value<int> rowid,
    });

final class $$GroupChannelsTableReferences
    extends
        BaseReferences<_$AppDatabase, $GroupChannelsTable, GroupChannelRow> {
  $$GroupChannelsTableReferences(
    super.$_db,
    super.$_table,
    super.$_typedResult,
  );

  static MultiTypedResultKey<$GroupMembersTable, List<GroupMemberRow>>
  _groupMembersRefsTable(_$AppDatabase db) => MultiTypedResultKey.fromTable(
    db.groupMembers,
    aliasName: $_aliasNameGenerator(
      db.groupChannels.groupId,
      db.groupMembers.groupId,
    ),
  );

  $$GroupMembersTableProcessedTableManager get groupMembersRefs {
    final manager = $$GroupMembersTableTableManager($_db, $_db.groupMembers)
        .filter(
          (f) => f.groupId.groupId.sqlEquals($_itemColumn<String>('group_id')!),
        );

    final cache = $_typedResult.readTableOrNull(_groupMembersRefsTable($_db));
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: cache),
    );
  }

  static MultiTypedResultKey<$GroupPendingItemsTable, List<GroupPendingItemRow>>
  _groupPendingItemsRefsTable(_$AppDatabase db) =>
      MultiTypedResultKey.fromTable(
        db.groupPendingItems,
        aliasName: $_aliasNameGenerator(
          db.groupChannels.groupId,
          db.groupPendingItems.groupId,
        ),
      );

  $$GroupPendingItemsTableProcessedTableManager get groupPendingItemsRefs {
    final manager =
        $$GroupPendingItemsTableTableManager(
          $_db,
          $_db.groupPendingItems,
        ).filter(
          (f) => f.groupId.groupId.sqlEquals($_itemColumn<String>('group_id')!),
        );

    final cache = $_typedResult.readTableOrNull(
      _groupPendingItemsRefsTable($_db),
    );
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: cache),
    );
  }
}

class $$GroupChannelsTableFilterComposer
    extends Composer<_$AppDatabase, $GroupChannelsTable> {
  $$GroupChannelsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get groupId => $composableBuilder(
    column: $table.groupId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get label => $composableBuilder(
    column: $table.label,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get isAdmin => $composableBuilder(
    column: $table.isAdmin,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get myMemberId => $composableBuilder(
    column: $table.myMemberId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get mySignSeed => $composableBuilder(
    column: $table.mySignSeed,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get myX25519Priv => $composableBuilder(
    column: $table.myX25519Priv,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get keyEpoch => $composableBuilder(
    column: $table.keyEpoch,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get cryptoState => $composableBuilder(
    column: $table.cryptoState,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get pendingRotations => $composableBuilder(
    column: $table.pendingRotations,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get createdAt => $composableBuilder(
    column: $table.createdAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get secondAdminSuggested => $composableBuilder(
    column: $table.secondAdminSuggested,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get isOut => $composableBuilder(
    column: $table.isOut,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get hasQueued => $composableBuilder(
    column: $table.hasQueued,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get behind => $composableBuilder(
    column: $table.behind,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get inviterId => $composableBuilder(
    column: $table.inviterId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get inviterChannel => $composableBuilder(
    column: $table.inviterChannel,
    builder: (column) => ColumnFilters(column),
  );

  Expression<bool> groupMembersRefs(
    Expression<bool> Function($$GroupMembersTableFilterComposer f) f,
  ) {
    final $$GroupMembersTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.groupId,
      referencedTable: $db.groupMembers,
      getReferencedColumn: (t) => t.groupId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$GroupMembersTableFilterComposer(
            $db: $db,
            $table: $db.groupMembers,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }

  Expression<bool> groupPendingItemsRefs(
    Expression<bool> Function($$GroupPendingItemsTableFilterComposer f) f,
  ) {
    final $$GroupPendingItemsTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.groupId,
      referencedTable: $db.groupPendingItems,
      getReferencedColumn: (t) => t.groupId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$GroupPendingItemsTableFilterComposer(
            $db: $db,
            $table: $db.groupPendingItems,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }
}

class $$GroupChannelsTableOrderingComposer
    extends Composer<_$AppDatabase, $GroupChannelsTable> {
  $$GroupChannelsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get groupId => $composableBuilder(
    column: $table.groupId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get label => $composableBuilder(
    column: $table.label,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get isAdmin => $composableBuilder(
    column: $table.isAdmin,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get myMemberId => $composableBuilder(
    column: $table.myMemberId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get mySignSeed => $composableBuilder(
    column: $table.mySignSeed,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get myX25519Priv => $composableBuilder(
    column: $table.myX25519Priv,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get keyEpoch => $composableBuilder(
    column: $table.keyEpoch,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get cryptoState => $composableBuilder(
    column: $table.cryptoState,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get pendingRotations => $composableBuilder(
    column: $table.pendingRotations,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get createdAt => $composableBuilder(
    column: $table.createdAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get secondAdminSuggested => $composableBuilder(
    column: $table.secondAdminSuggested,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get isOut => $composableBuilder(
    column: $table.isOut,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get hasQueued => $composableBuilder(
    column: $table.hasQueued,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get behind => $composableBuilder(
    column: $table.behind,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get inviterId => $composableBuilder(
    column: $table.inviterId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get inviterChannel => $composableBuilder(
    column: $table.inviterChannel,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$GroupChannelsTableAnnotationComposer
    extends Composer<_$AppDatabase, $GroupChannelsTable> {
  $$GroupChannelsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get groupId =>
      $composableBuilder(column: $table.groupId, builder: (column) => column);

  GeneratedColumn<String> get label =>
      $composableBuilder(column: $table.label, builder: (column) => column);

  GeneratedColumn<bool> get isAdmin =>
      $composableBuilder(column: $table.isAdmin, builder: (column) => column);

  GeneratedColumn<String> get myMemberId => $composableBuilder(
    column: $table.myMemberId,
    builder: (column) => column,
  );

  GeneratedColumn<String> get mySignSeed => $composableBuilder(
    column: $table.mySignSeed,
    builder: (column) => column,
  );

  GeneratedColumn<String> get myX25519Priv => $composableBuilder(
    column: $table.myX25519Priv,
    builder: (column) => column,
  );

  GeneratedColumn<int> get keyEpoch =>
      $composableBuilder(column: $table.keyEpoch, builder: (column) => column);

  GeneratedColumn<String> get cryptoState => $composableBuilder(
    column: $table.cryptoState,
    builder: (column) => column,
  );

  GeneratedColumn<String> get pendingRotations => $composableBuilder(
    column: $table.pendingRotations,
    builder: (column) => column,
  );

  GeneratedColumn<DateTime> get createdAt =>
      $composableBuilder(column: $table.createdAt, builder: (column) => column);

  GeneratedColumn<bool> get secondAdminSuggested => $composableBuilder(
    column: $table.secondAdminSuggested,
    builder: (column) => column,
  );

  GeneratedColumn<bool> get isOut =>
      $composableBuilder(column: $table.isOut, builder: (column) => column);

  GeneratedColumn<bool> get hasQueued =>
      $composableBuilder(column: $table.hasQueued, builder: (column) => column);

  GeneratedColumn<String> get behind =>
      $composableBuilder(column: $table.behind, builder: (column) => column);

  GeneratedColumn<String> get inviterId =>
      $composableBuilder(column: $table.inviterId, builder: (column) => column);

  GeneratedColumn<String> get inviterChannel => $composableBuilder(
    column: $table.inviterChannel,
    builder: (column) => column,
  );

  Expression<T> groupMembersRefs<T extends Object>(
    Expression<T> Function($$GroupMembersTableAnnotationComposer a) f,
  ) {
    final $$GroupMembersTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.groupId,
      referencedTable: $db.groupMembers,
      getReferencedColumn: (t) => t.groupId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$GroupMembersTableAnnotationComposer(
            $db: $db,
            $table: $db.groupMembers,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }

  Expression<T> groupPendingItemsRefs<T extends Object>(
    Expression<T> Function($$GroupPendingItemsTableAnnotationComposer a) f,
  ) {
    final $$GroupPendingItemsTableAnnotationComposer composer =
        $composerBuilder(
          composer: this,
          getCurrentColumn: (t) => t.groupId,
          referencedTable: $db.groupPendingItems,
          getReferencedColumn: (t) => t.groupId,
          builder:
              (
                joinBuilder, {
                $addJoinBuilderToRootComposer,
                $removeJoinBuilderFromRootComposer,
              }) => $$GroupPendingItemsTableAnnotationComposer(
                $db: $db,
                $table: $db.groupPendingItems,
                $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
                joinBuilder: joinBuilder,
                $removeJoinBuilderFromRootComposer:
                    $removeJoinBuilderFromRootComposer,
              ),
        );
    return f(composer);
  }
}

class $$GroupChannelsTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $GroupChannelsTable,
          GroupChannelRow,
          $$GroupChannelsTableFilterComposer,
          $$GroupChannelsTableOrderingComposer,
          $$GroupChannelsTableAnnotationComposer,
          $$GroupChannelsTableCreateCompanionBuilder,
          $$GroupChannelsTableUpdateCompanionBuilder,
          (GroupChannelRow, $$GroupChannelsTableReferences),
          GroupChannelRow,
          PrefetchHooks Function({
            bool groupMembersRefs,
            bool groupPendingItemsRefs,
          })
        > {
  $$GroupChannelsTableTableManager(_$AppDatabase db, $GroupChannelsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$GroupChannelsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$GroupChannelsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$GroupChannelsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> groupId = const Value.absent(),
                Value<String> label = const Value.absent(),
                Value<bool> isAdmin = const Value.absent(),
                Value<String> myMemberId = const Value.absent(),
                Value<String> mySignSeed = const Value.absent(),
                Value<String> myX25519Priv = const Value.absent(),
                Value<int> keyEpoch = const Value.absent(),
                Value<String?> cryptoState = const Value.absent(),
                Value<String?> pendingRotations = const Value.absent(),
                Value<DateTime?> createdAt = const Value.absent(),
                Value<bool> secondAdminSuggested = const Value.absent(),
                Value<bool> isOut = const Value.absent(),
                Value<bool> hasQueued = const Value.absent(),
                Value<String?> behind = const Value.absent(),
                Value<String?> inviterId = const Value.absent(),
                Value<String?> inviterChannel = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => GroupChannelsCompanion(
                groupId: groupId,
                label: label,
                isAdmin: isAdmin,
                myMemberId: myMemberId,
                mySignSeed: mySignSeed,
                myX25519Priv: myX25519Priv,
                keyEpoch: keyEpoch,
                cryptoState: cryptoState,
                pendingRotations: pendingRotations,
                createdAt: createdAt,
                secondAdminSuggested: secondAdminSuggested,
                isOut: isOut,
                hasQueued: hasQueued,
                behind: behind,
                inviterId: inviterId,
                inviterChannel: inviterChannel,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String groupId,
                required String label,
                Value<bool> isAdmin = const Value.absent(),
                required String myMemberId,
                required String mySignSeed,
                required String myX25519Priv,
                Value<int> keyEpoch = const Value.absent(),
                Value<String?> cryptoState = const Value.absent(),
                Value<String?> pendingRotations = const Value.absent(),
                Value<DateTime?> createdAt = const Value.absent(),
                Value<bool> secondAdminSuggested = const Value.absent(),
                Value<bool> isOut = const Value.absent(),
                Value<bool> hasQueued = const Value.absent(),
                Value<String?> behind = const Value.absent(),
                Value<String?> inviterId = const Value.absent(),
                Value<String?> inviterChannel = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => GroupChannelsCompanion.insert(
                groupId: groupId,
                label: label,
                isAdmin: isAdmin,
                myMemberId: myMemberId,
                mySignSeed: mySignSeed,
                myX25519Priv: myX25519Priv,
                keyEpoch: keyEpoch,
                cryptoState: cryptoState,
                pendingRotations: pendingRotations,
                createdAt: createdAt,
                secondAdminSuggested: secondAdminSuggested,
                isOut: isOut,
                hasQueued: hasQueued,
                behind: behind,
                inviterId: inviterId,
                inviterChannel: inviterChannel,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable(table),
                  $$GroupChannelsTableReferences(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback:
              ({groupMembersRefs = false, groupPendingItemsRefs = false}) {
                return PrefetchHooks(
                  db: db,
                  explicitlyWatchedTables: [
                    if (groupMembersRefs) db.groupMembers,
                    if (groupPendingItemsRefs) db.groupPendingItems,
                  ],
                  addJoins: null,
                  getPrefetchedDataCallback: (items) async {
                    return [
                      if (groupMembersRefs)
                        await $_getPrefetchedData<
                          GroupChannelRow,
                          $GroupChannelsTable,
                          GroupMemberRow
                        >(
                          currentTable: table,
                          referencedTable: $$GroupChannelsTableReferences
                              ._groupMembersRefsTable(db),
                          managerFromTypedResult: (p0) =>
                              $$GroupChannelsTableReferences(
                                db,
                                table,
                                p0,
                              ).groupMembersRefs,
                          referencedItemsForCurrentItem:
                              (item, referencedItems) => referencedItems.where(
                                (e) => e.groupId == item.groupId,
                              ),
                          typedResults: items,
                        ),
                      if (groupPendingItemsRefs)
                        await $_getPrefetchedData<
                          GroupChannelRow,
                          $GroupChannelsTable,
                          GroupPendingItemRow
                        >(
                          currentTable: table,
                          referencedTable: $$GroupChannelsTableReferences
                              ._groupPendingItemsRefsTable(db),
                          managerFromTypedResult: (p0) =>
                              $$GroupChannelsTableReferences(
                                db,
                                table,
                                p0,
                              ).groupPendingItemsRefs,
                          referencedItemsForCurrentItem:
                              (item, referencedItems) => referencedItems.where(
                                (e) => e.groupId == item.groupId,
                              ),
                          typedResults: items,
                        ),
                    ];
                  },
                );
              },
        ),
      );
}

typedef $$GroupChannelsTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $GroupChannelsTable,
      GroupChannelRow,
      $$GroupChannelsTableFilterComposer,
      $$GroupChannelsTableOrderingComposer,
      $$GroupChannelsTableAnnotationComposer,
      $$GroupChannelsTableCreateCompanionBuilder,
      $$GroupChannelsTableUpdateCompanionBuilder,
      (GroupChannelRow, $$GroupChannelsTableReferences),
      GroupChannelRow,
      PrefetchHooks Function({
        bool groupMembersRefs,
        bool groupPendingItemsRefs,
      })
    >;
typedef $$GroupMembersTableCreateCompanionBuilder =
    GroupMembersCompanion Function({
      required String groupId,
      required String memberId,
      required String displayName,
      Value<String?> ohId,
      Value<String?> ohEndpoint,
      required String x25519Pub,
      required int role,
      Value<int> rowid,
    });
typedef $$GroupMembersTableUpdateCompanionBuilder =
    GroupMembersCompanion Function({
      Value<String> groupId,
      Value<String> memberId,
      Value<String> displayName,
      Value<String?> ohId,
      Value<String?> ohEndpoint,
      Value<String> x25519Pub,
      Value<int> role,
      Value<int> rowid,
    });

final class $$GroupMembersTableReferences
    extends BaseReferences<_$AppDatabase, $GroupMembersTable, GroupMemberRow> {
  $$GroupMembersTableReferences(super.$_db, super.$_table, super.$_typedResult);

  static $GroupChannelsTable _groupIdTable(_$AppDatabase db) =>
      db.groupChannels.createAlias(
        $_aliasNameGenerator(db.groupMembers.groupId, db.groupChannels.groupId),
      );

  $$GroupChannelsTableProcessedTableManager get groupId {
    final $_column = $_itemColumn<String>('group_id')!;

    final manager = $$GroupChannelsTableTableManager(
      $_db,
      $_db.groupChannels,
    ).filter((f) => f.groupId.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_groupIdTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: [item]),
    );
  }
}

class $$GroupMembersTableFilterComposer
    extends Composer<_$AppDatabase, $GroupMembersTable> {
  $$GroupMembersTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get memberId => $composableBuilder(
    column: $table.memberId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get displayName => $composableBuilder(
    column: $table.displayName,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get ohId => $composableBuilder(
    column: $table.ohId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get ohEndpoint => $composableBuilder(
    column: $table.ohEndpoint,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get x25519Pub => $composableBuilder(
    column: $table.x25519Pub,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get role => $composableBuilder(
    column: $table.role,
    builder: (column) => ColumnFilters(column),
  );

  $$GroupChannelsTableFilterComposer get groupId {
    final $$GroupChannelsTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.groupId,
      referencedTable: $db.groupChannels,
      getReferencedColumn: (t) => t.groupId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$GroupChannelsTableFilterComposer(
            $db: $db,
            $table: $db.groupChannels,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$GroupMembersTableOrderingComposer
    extends Composer<_$AppDatabase, $GroupMembersTable> {
  $$GroupMembersTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get memberId => $composableBuilder(
    column: $table.memberId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get displayName => $composableBuilder(
    column: $table.displayName,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get ohId => $composableBuilder(
    column: $table.ohId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get ohEndpoint => $composableBuilder(
    column: $table.ohEndpoint,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get x25519Pub => $composableBuilder(
    column: $table.x25519Pub,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get role => $composableBuilder(
    column: $table.role,
    builder: (column) => ColumnOrderings(column),
  );

  $$GroupChannelsTableOrderingComposer get groupId {
    final $$GroupChannelsTableOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.groupId,
      referencedTable: $db.groupChannels,
      getReferencedColumn: (t) => t.groupId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$GroupChannelsTableOrderingComposer(
            $db: $db,
            $table: $db.groupChannels,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$GroupMembersTableAnnotationComposer
    extends Composer<_$AppDatabase, $GroupMembersTable> {
  $$GroupMembersTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get memberId =>
      $composableBuilder(column: $table.memberId, builder: (column) => column);

  GeneratedColumn<String> get displayName => $composableBuilder(
    column: $table.displayName,
    builder: (column) => column,
  );

  GeneratedColumn<String> get ohId =>
      $composableBuilder(column: $table.ohId, builder: (column) => column);

  GeneratedColumn<String> get ohEndpoint => $composableBuilder(
    column: $table.ohEndpoint,
    builder: (column) => column,
  );

  GeneratedColumn<String> get x25519Pub =>
      $composableBuilder(column: $table.x25519Pub, builder: (column) => column);

  GeneratedColumn<int> get role =>
      $composableBuilder(column: $table.role, builder: (column) => column);

  $$GroupChannelsTableAnnotationComposer get groupId {
    final $$GroupChannelsTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.groupId,
      referencedTable: $db.groupChannels,
      getReferencedColumn: (t) => t.groupId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$GroupChannelsTableAnnotationComposer(
            $db: $db,
            $table: $db.groupChannels,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$GroupMembersTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $GroupMembersTable,
          GroupMemberRow,
          $$GroupMembersTableFilterComposer,
          $$GroupMembersTableOrderingComposer,
          $$GroupMembersTableAnnotationComposer,
          $$GroupMembersTableCreateCompanionBuilder,
          $$GroupMembersTableUpdateCompanionBuilder,
          (GroupMemberRow, $$GroupMembersTableReferences),
          GroupMemberRow,
          PrefetchHooks Function({bool groupId})
        > {
  $$GroupMembersTableTableManager(_$AppDatabase db, $GroupMembersTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$GroupMembersTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$GroupMembersTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$GroupMembersTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> groupId = const Value.absent(),
                Value<String> memberId = const Value.absent(),
                Value<String> displayName = const Value.absent(),
                Value<String?> ohId = const Value.absent(),
                Value<String?> ohEndpoint = const Value.absent(),
                Value<String> x25519Pub = const Value.absent(),
                Value<int> role = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => GroupMembersCompanion(
                groupId: groupId,
                memberId: memberId,
                displayName: displayName,
                ohId: ohId,
                ohEndpoint: ohEndpoint,
                x25519Pub: x25519Pub,
                role: role,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String groupId,
                required String memberId,
                required String displayName,
                Value<String?> ohId = const Value.absent(),
                Value<String?> ohEndpoint = const Value.absent(),
                required String x25519Pub,
                required int role,
                Value<int> rowid = const Value.absent(),
              }) => GroupMembersCompanion.insert(
                groupId: groupId,
                memberId: memberId,
                displayName: displayName,
                ohId: ohId,
                ohEndpoint: ohEndpoint,
                x25519Pub: x25519Pub,
                role: role,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable(table),
                  $$GroupMembersTableReferences(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: ({groupId = false}) {
            return PrefetchHooks(
              db: db,
              explicitlyWatchedTables: [],
              addJoins:
                  <
                    T extends TableManagerState<
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic
                    >
                  >(state) {
                    if (groupId) {
                      state =
                          state.withJoin(
                                currentTable: table,
                                currentColumn: table.groupId,
                                referencedTable: $$GroupMembersTableReferences
                                    ._groupIdTable(db),
                                referencedColumn: $$GroupMembersTableReferences
                                    ._groupIdTable(db)
                                    .groupId,
                              )
                              as T;
                    }

                    return state;
                  },
              getPrefetchedDataCallback: (items) async {
                return [];
              },
            );
          },
        ),
      );
}

typedef $$GroupMembersTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $GroupMembersTable,
      GroupMemberRow,
      $$GroupMembersTableFilterComposer,
      $$GroupMembersTableOrderingComposer,
      $$GroupMembersTableAnnotationComposer,
      $$GroupMembersTableCreateCompanionBuilder,
      $$GroupMembersTableUpdateCompanionBuilder,
      (GroupMemberRow, $$GroupMembersTableReferences),
      GroupMemberRow,
      PrefetchHooks Function({bool groupId})
    >;
typedef $$GroupPendingItemsTableCreateCompanionBuilder =
    GroupPendingItemsCompanion Function({
      Value<int> id,
      required String groupId,
      required Uint8List payload,
      required DateTime receivedAt,
    });
typedef $$GroupPendingItemsTableUpdateCompanionBuilder =
    GroupPendingItemsCompanion Function({
      Value<int> id,
      Value<String> groupId,
      Value<Uint8List> payload,
      Value<DateTime> receivedAt,
    });

final class $$GroupPendingItemsTableReferences
    extends
        BaseReferences<
          _$AppDatabase,
          $GroupPendingItemsTable,
          GroupPendingItemRow
        > {
  $$GroupPendingItemsTableReferences(
    super.$_db,
    super.$_table,
    super.$_typedResult,
  );

  static $GroupChannelsTable _groupIdTable(_$AppDatabase db) =>
      db.groupChannels.createAlias(
        $_aliasNameGenerator(
          db.groupPendingItems.groupId,
          db.groupChannels.groupId,
        ),
      );

  $$GroupChannelsTableProcessedTableManager get groupId {
    final $_column = $_itemColumn<String>('group_id')!;

    final manager = $$GroupChannelsTableTableManager(
      $_db,
      $_db.groupChannels,
    ).filter((f) => f.groupId.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_groupIdTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: [item]),
    );
  }
}

class $$GroupPendingItemsTableFilterComposer
    extends Composer<_$AppDatabase, $GroupPendingItemsTable> {
  $$GroupPendingItemsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<int> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<Uint8List> get payload => $composableBuilder(
    column: $table.payload,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get receivedAt => $composableBuilder(
    column: $table.receivedAt,
    builder: (column) => ColumnFilters(column),
  );

  $$GroupChannelsTableFilterComposer get groupId {
    final $$GroupChannelsTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.groupId,
      referencedTable: $db.groupChannels,
      getReferencedColumn: (t) => t.groupId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$GroupChannelsTableFilterComposer(
            $db: $db,
            $table: $db.groupChannels,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$GroupPendingItemsTableOrderingComposer
    extends Composer<_$AppDatabase, $GroupPendingItemsTable> {
  $$GroupPendingItemsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<int> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<Uint8List> get payload => $composableBuilder(
    column: $table.payload,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get receivedAt => $composableBuilder(
    column: $table.receivedAt,
    builder: (column) => ColumnOrderings(column),
  );

  $$GroupChannelsTableOrderingComposer get groupId {
    final $$GroupChannelsTableOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.groupId,
      referencedTable: $db.groupChannels,
      getReferencedColumn: (t) => t.groupId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$GroupChannelsTableOrderingComposer(
            $db: $db,
            $table: $db.groupChannels,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$GroupPendingItemsTableAnnotationComposer
    extends Composer<_$AppDatabase, $GroupPendingItemsTable> {
  $$GroupPendingItemsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<int> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<Uint8List> get payload =>
      $composableBuilder(column: $table.payload, builder: (column) => column);

  GeneratedColumn<DateTime> get receivedAt => $composableBuilder(
    column: $table.receivedAt,
    builder: (column) => column,
  );

  $$GroupChannelsTableAnnotationComposer get groupId {
    final $$GroupChannelsTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.groupId,
      referencedTable: $db.groupChannels,
      getReferencedColumn: (t) => t.groupId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$GroupChannelsTableAnnotationComposer(
            $db: $db,
            $table: $db.groupChannels,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$GroupPendingItemsTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $GroupPendingItemsTable,
          GroupPendingItemRow,
          $$GroupPendingItemsTableFilterComposer,
          $$GroupPendingItemsTableOrderingComposer,
          $$GroupPendingItemsTableAnnotationComposer,
          $$GroupPendingItemsTableCreateCompanionBuilder,
          $$GroupPendingItemsTableUpdateCompanionBuilder,
          (GroupPendingItemRow, $$GroupPendingItemsTableReferences),
          GroupPendingItemRow,
          PrefetchHooks Function({bool groupId})
        > {
  $$GroupPendingItemsTableTableManager(
    _$AppDatabase db,
    $GroupPendingItemsTable table,
  ) : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$GroupPendingItemsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$GroupPendingItemsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$GroupPendingItemsTableAnnotationComposer(
                $db: db,
                $table: table,
              ),
          updateCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                Value<String> groupId = const Value.absent(),
                Value<Uint8List> payload = const Value.absent(),
                Value<DateTime> receivedAt = const Value.absent(),
              }) => GroupPendingItemsCompanion(
                id: id,
                groupId: groupId,
                payload: payload,
                receivedAt: receivedAt,
              ),
          createCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                required String groupId,
                required Uint8List payload,
                required DateTime receivedAt,
              }) => GroupPendingItemsCompanion.insert(
                id: id,
                groupId: groupId,
                payload: payload,
                receivedAt: receivedAt,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable(table),
                  $$GroupPendingItemsTableReferences(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: ({groupId = false}) {
            return PrefetchHooks(
              db: db,
              explicitlyWatchedTables: [],
              addJoins:
                  <
                    T extends TableManagerState<
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic
                    >
                  >(state) {
                    if (groupId) {
                      state =
                          state.withJoin(
                                currentTable: table,
                                currentColumn: table.groupId,
                                referencedTable:
                                    $$GroupPendingItemsTableReferences
                                        ._groupIdTable(db),
                                referencedColumn:
                                    $$GroupPendingItemsTableReferences
                                        ._groupIdTable(db)
                                        .groupId,
                              )
                              as T;
                    }

                    return state;
                  },
              getPrefetchedDataCallback: (items) async {
                return [];
              },
            );
          },
        ),
      );
}

typedef $$GroupPendingItemsTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $GroupPendingItemsTable,
      GroupPendingItemRow,
      $$GroupPendingItemsTableFilterComposer,
      $$GroupPendingItemsTableOrderingComposer,
      $$GroupPendingItemsTableAnnotationComposer,
      $$GroupPendingItemsTableCreateCompanionBuilder,
      $$GroupPendingItemsTableUpdateCompanionBuilder,
      (GroupPendingItemRow, $$GroupPendingItemsTableReferences),
      GroupPendingItemRow,
      PrefetchHooks Function({bool groupId})
    >;
typedef $$GroupInvitesTableCreateCompanionBuilder =
    GroupInvitesCompanion Function({
      required String groupId,
      required String groupName,
      required String adminMemberId,
      required String conversationId,
      required DateTime receivedAt,
      Value<int> rowid,
    });
typedef $$GroupInvitesTableUpdateCompanionBuilder =
    GroupInvitesCompanion Function({
      Value<String> groupId,
      Value<String> groupName,
      Value<String> adminMemberId,
      Value<String> conversationId,
      Value<DateTime> receivedAt,
      Value<int> rowid,
    });

class $$GroupInvitesTableFilterComposer
    extends Composer<_$AppDatabase, $GroupInvitesTable> {
  $$GroupInvitesTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get groupId => $composableBuilder(
    column: $table.groupId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get groupName => $composableBuilder(
    column: $table.groupName,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get adminMemberId => $composableBuilder(
    column: $table.adminMemberId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get conversationId => $composableBuilder(
    column: $table.conversationId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get receivedAt => $composableBuilder(
    column: $table.receivedAt,
    builder: (column) => ColumnFilters(column),
  );
}

class $$GroupInvitesTableOrderingComposer
    extends Composer<_$AppDatabase, $GroupInvitesTable> {
  $$GroupInvitesTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get groupId => $composableBuilder(
    column: $table.groupId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get groupName => $composableBuilder(
    column: $table.groupName,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get adminMemberId => $composableBuilder(
    column: $table.adminMemberId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get conversationId => $composableBuilder(
    column: $table.conversationId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get receivedAt => $composableBuilder(
    column: $table.receivedAt,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$GroupInvitesTableAnnotationComposer
    extends Composer<_$AppDatabase, $GroupInvitesTable> {
  $$GroupInvitesTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get groupId =>
      $composableBuilder(column: $table.groupId, builder: (column) => column);

  GeneratedColumn<String> get groupName =>
      $composableBuilder(column: $table.groupName, builder: (column) => column);

  GeneratedColumn<String> get adminMemberId => $composableBuilder(
    column: $table.adminMemberId,
    builder: (column) => column,
  );

  GeneratedColumn<String> get conversationId => $composableBuilder(
    column: $table.conversationId,
    builder: (column) => column,
  );

  GeneratedColumn<DateTime> get receivedAt => $composableBuilder(
    column: $table.receivedAt,
    builder: (column) => column,
  );
}

class $$GroupInvitesTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $GroupInvitesTable,
          GroupInviteRow,
          $$GroupInvitesTableFilterComposer,
          $$GroupInvitesTableOrderingComposer,
          $$GroupInvitesTableAnnotationComposer,
          $$GroupInvitesTableCreateCompanionBuilder,
          $$GroupInvitesTableUpdateCompanionBuilder,
          (
            GroupInviteRow,
            BaseReferences<_$AppDatabase, $GroupInvitesTable, GroupInviteRow>,
          ),
          GroupInviteRow,
          PrefetchHooks Function()
        > {
  $$GroupInvitesTableTableManager(_$AppDatabase db, $GroupInvitesTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$GroupInvitesTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$GroupInvitesTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$GroupInvitesTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> groupId = const Value.absent(),
                Value<String> groupName = const Value.absent(),
                Value<String> adminMemberId = const Value.absent(),
                Value<String> conversationId = const Value.absent(),
                Value<DateTime> receivedAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => GroupInvitesCompanion(
                groupId: groupId,
                groupName: groupName,
                adminMemberId: adminMemberId,
                conversationId: conversationId,
                receivedAt: receivedAt,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String groupId,
                required String groupName,
                required String adminMemberId,
                required String conversationId,
                required DateTime receivedAt,
                Value<int> rowid = const Value.absent(),
              }) => GroupInvitesCompanion.insert(
                groupId: groupId,
                groupName: groupName,
                adminMemberId: adminMemberId,
                conversationId: conversationId,
                receivedAt: receivedAt,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map((e) => (e.readTable(table), BaseReferences(db, table, e)))
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$GroupInvitesTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $GroupInvitesTable,
      GroupInviteRow,
      $$GroupInvitesTableFilterComposer,
      $$GroupInvitesTableOrderingComposer,
      $$GroupInvitesTableAnnotationComposer,
      $$GroupInvitesTableCreateCompanionBuilder,
      $$GroupInvitesTableUpdateCompanionBuilder,
      (
        GroupInviteRow,
        BaseReferences<_$AppDatabase, $GroupInvitesTable, GroupInviteRow>,
      ),
      GroupInviteRow,
      PrefetchHooks Function()
    >;
typedef $$JoinAnswersTableCreateCompanionBuilder =
    JoinAnswersCompanion Function({
      required String groupId,
      required String memberId,
      required String conversationId,
      required Uint8List handshake,
      required DateTime receivedAt,
      Value<int> rowid,
    });
typedef $$JoinAnswersTableUpdateCompanionBuilder =
    JoinAnswersCompanion Function({
      Value<String> groupId,
      Value<String> memberId,
      Value<String> conversationId,
      Value<Uint8List> handshake,
      Value<DateTime> receivedAt,
      Value<int> rowid,
    });

class $$JoinAnswersTableFilterComposer
    extends Composer<_$AppDatabase, $JoinAnswersTable> {
  $$JoinAnswersTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get groupId => $composableBuilder(
    column: $table.groupId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get memberId => $composableBuilder(
    column: $table.memberId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get conversationId => $composableBuilder(
    column: $table.conversationId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<Uint8List> get handshake => $composableBuilder(
    column: $table.handshake,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get receivedAt => $composableBuilder(
    column: $table.receivedAt,
    builder: (column) => ColumnFilters(column),
  );
}

class $$JoinAnswersTableOrderingComposer
    extends Composer<_$AppDatabase, $JoinAnswersTable> {
  $$JoinAnswersTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get groupId => $composableBuilder(
    column: $table.groupId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get memberId => $composableBuilder(
    column: $table.memberId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get conversationId => $composableBuilder(
    column: $table.conversationId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<Uint8List> get handshake => $composableBuilder(
    column: $table.handshake,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get receivedAt => $composableBuilder(
    column: $table.receivedAt,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$JoinAnswersTableAnnotationComposer
    extends Composer<_$AppDatabase, $JoinAnswersTable> {
  $$JoinAnswersTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get groupId =>
      $composableBuilder(column: $table.groupId, builder: (column) => column);

  GeneratedColumn<String> get memberId =>
      $composableBuilder(column: $table.memberId, builder: (column) => column);

  GeneratedColumn<String> get conversationId => $composableBuilder(
    column: $table.conversationId,
    builder: (column) => column,
  );

  GeneratedColumn<Uint8List> get handshake =>
      $composableBuilder(column: $table.handshake, builder: (column) => column);

  GeneratedColumn<DateTime> get receivedAt => $composableBuilder(
    column: $table.receivedAt,
    builder: (column) => column,
  );
}

class $$JoinAnswersTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $JoinAnswersTable,
          JoinAnswerRow,
          $$JoinAnswersTableFilterComposer,
          $$JoinAnswersTableOrderingComposer,
          $$JoinAnswersTableAnnotationComposer,
          $$JoinAnswersTableCreateCompanionBuilder,
          $$JoinAnswersTableUpdateCompanionBuilder,
          (
            JoinAnswerRow,
            BaseReferences<_$AppDatabase, $JoinAnswersTable, JoinAnswerRow>,
          ),
          JoinAnswerRow,
          PrefetchHooks Function()
        > {
  $$JoinAnswersTableTableManager(_$AppDatabase db, $JoinAnswersTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$JoinAnswersTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$JoinAnswersTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$JoinAnswersTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> groupId = const Value.absent(),
                Value<String> memberId = const Value.absent(),
                Value<String> conversationId = const Value.absent(),
                Value<Uint8List> handshake = const Value.absent(),
                Value<DateTime> receivedAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => JoinAnswersCompanion(
                groupId: groupId,
                memberId: memberId,
                conversationId: conversationId,
                handshake: handshake,
                receivedAt: receivedAt,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String groupId,
                required String memberId,
                required String conversationId,
                required Uint8List handshake,
                required DateTime receivedAt,
                Value<int> rowid = const Value.absent(),
              }) => JoinAnswersCompanion.insert(
                groupId: groupId,
                memberId: memberId,
                conversationId: conversationId,
                handshake: handshake,
                receivedAt: receivedAt,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map((e) => (e.readTable(table), BaseReferences(db, table, e)))
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$JoinAnswersTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $JoinAnswersTable,
      JoinAnswerRow,
      $$JoinAnswersTableFilterComposer,
      $$JoinAnswersTableOrderingComposer,
      $$JoinAnswersTableAnnotationComposer,
      $$JoinAnswersTableCreateCompanionBuilder,
      $$JoinAnswersTableUpdateCompanionBuilder,
      (
        JoinAnswerRow,
        BaseReferences<_$AppDatabase, $JoinAnswersTable, JoinAnswerRow>,
      ),
      JoinAnswerRow,
      PrefetchHooks Function()
    >;
typedef $$MessageReceiptsTableCreateCompanionBuilder =
    MessageReceiptsCompanion Function({
      required String conversationId,
      required String messageId,
      required String memberId,
      Value<bool> routed,
      Value<bool> delivered,
      Value<int> rowid,
    });
typedef $$MessageReceiptsTableUpdateCompanionBuilder =
    MessageReceiptsCompanion Function({
      Value<String> conversationId,
      Value<String> messageId,
      Value<String> memberId,
      Value<bool> routed,
      Value<bool> delivered,
      Value<int> rowid,
    });

class $$MessageReceiptsTableFilterComposer
    extends Composer<_$AppDatabase, $MessageReceiptsTable> {
  $$MessageReceiptsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get conversationId => $composableBuilder(
    column: $table.conversationId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get messageId => $composableBuilder(
    column: $table.messageId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get memberId => $composableBuilder(
    column: $table.memberId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get routed => $composableBuilder(
    column: $table.routed,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get delivered => $composableBuilder(
    column: $table.delivered,
    builder: (column) => ColumnFilters(column),
  );
}

class $$MessageReceiptsTableOrderingComposer
    extends Composer<_$AppDatabase, $MessageReceiptsTable> {
  $$MessageReceiptsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get conversationId => $composableBuilder(
    column: $table.conversationId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get messageId => $composableBuilder(
    column: $table.messageId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get memberId => $composableBuilder(
    column: $table.memberId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get routed => $composableBuilder(
    column: $table.routed,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get delivered => $composableBuilder(
    column: $table.delivered,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$MessageReceiptsTableAnnotationComposer
    extends Composer<_$AppDatabase, $MessageReceiptsTable> {
  $$MessageReceiptsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get conversationId => $composableBuilder(
    column: $table.conversationId,
    builder: (column) => column,
  );

  GeneratedColumn<String> get messageId =>
      $composableBuilder(column: $table.messageId, builder: (column) => column);

  GeneratedColumn<String> get memberId =>
      $composableBuilder(column: $table.memberId, builder: (column) => column);

  GeneratedColumn<bool> get routed =>
      $composableBuilder(column: $table.routed, builder: (column) => column);

  GeneratedColumn<bool> get delivered =>
      $composableBuilder(column: $table.delivered, builder: (column) => column);
}

class $$MessageReceiptsTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $MessageReceiptsTable,
          MessageReceiptRow,
          $$MessageReceiptsTableFilterComposer,
          $$MessageReceiptsTableOrderingComposer,
          $$MessageReceiptsTableAnnotationComposer,
          $$MessageReceiptsTableCreateCompanionBuilder,
          $$MessageReceiptsTableUpdateCompanionBuilder,
          (
            MessageReceiptRow,
            BaseReferences<
              _$AppDatabase,
              $MessageReceiptsTable,
              MessageReceiptRow
            >,
          ),
          MessageReceiptRow,
          PrefetchHooks Function()
        > {
  $$MessageReceiptsTableTableManager(
    _$AppDatabase db,
    $MessageReceiptsTable table,
  ) : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$MessageReceiptsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$MessageReceiptsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$MessageReceiptsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> conversationId = const Value.absent(),
                Value<String> messageId = const Value.absent(),
                Value<String> memberId = const Value.absent(),
                Value<bool> routed = const Value.absent(),
                Value<bool> delivered = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => MessageReceiptsCompanion(
                conversationId: conversationId,
                messageId: messageId,
                memberId: memberId,
                routed: routed,
                delivered: delivered,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String conversationId,
                required String messageId,
                required String memberId,
                Value<bool> routed = const Value.absent(),
                Value<bool> delivered = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => MessageReceiptsCompanion.insert(
                conversationId: conversationId,
                messageId: messageId,
                memberId: memberId,
                routed: routed,
                delivered: delivered,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map((e) => (e.readTable(table), BaseReferences(db, table, e)))
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$MessageReceiptsTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $MessageReceiptsTable,
      MessageReceiptRow,
      $$MessageReceiptsTableFilterComposer,
      $$MessageReceiptsTableOrderingComposer,
      $$MessageReceiptsTableAnnotationComposer,
      $$MessageReceiptsTableCreateCompanionBuilder,
      $$MessageReceiptsTableUpdateCompanionBuilder,
      (
        MessageReceiptRow,
        BaseReferences<_$AppDatabase, $MessageReceiptsTable, MessageReceiptRow>,
      ),
      MessageReceiptRow,
      PrefetchHooks Function()
    >;
typedef $$StoredPoliciesTableCreateCompanionBuilder =
    StoredPoliciesCompanion Function({
      Value<int> id,
      required Uint8List signedPolicy,
    });
typedef $$StoredPoliciesTableUpdateCompanionBuilder =
    StoredPoliciesCompanion Function({
      Value<int> id,
      Value<Uint8List> signedPolicy,
    });

class $$StoredPoliciesTableFilterComposer
    extends Composer<_$AppDatabase, $StoredPoliciesTable> {
  $$StoredPoliciesTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<int> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<Uint8List> get signedPolicy => $composableBuilder(
    column: $table.signedPolicy,
    builder: (column) => ColumnFilters(column),
  );
}

class $$StoredPoliciesTableOrderingComposer
    extends Composer<_$AppDatabase, $StoredPoliciesTable> {
  $$StoredPoliciesTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<int> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<Uint8List> get signedPolicy => $composableBuilder(
    column: $table.signedPolicy,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$StoredPoliciesTableAnnotationComposer
    extends Composer<_$AppDatabase, $StoredPoliciesTable> {
  $$StoredPoliciesTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<int> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<Uint8List> get signedPolicy => $composableBuilder(
    column: $table.signedPolicy,
    builder: (column) => column,
  );
}

class $$StoredPoliciesTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $StoredPoliciesTable,
          StoredPolicyRow,
          $$StoredPoliciesTableFilterComposer,
          $$StoredPoliciesTableOrderingComposer,
          $$StoredPoliciesTableAnnotationComposer,
          $$StoredPoliciesTableCreateCompanionBuilder,
          $$StoredPoliciesTableUpdateCompanionBuilder,
          (
            StoredPolicyRow,
            BaseReferences<
              _$AppDatabase,
              $StoredPoliciesTable,
              StoredPolicyRow
            >,
          ),
          StoredPolicyRow,
          PrefetchHooks Function()
        > {
  $$StoredPoliciesTableTableManager(
    _$AppDatabase db,
    $StoredPoliciesTable table,
  ) : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$StoredPoliciesTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$StoredPoliciesTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$StoredPoliciesTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                Value<Uint8List> signedPolicy = const Value.absent(),
              }) => StoredPoliciesCompanion(id: id, signedPolicy: signedPolicy),
          createCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                required Uint8List signedPolicy,
              }) => StoredPoliciesCompanion.insert(
                id: id,
                signedPolicy: signedPolicy,
              ),
          withReferenceMapper: (p0) => p0
              .map((e) => (e.readTable(table), BaseReferences(db, table, e)))
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$StoredPoliciesTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $StoredPoliciesTable,
      StoredPolicyRow,
      $$StoredPoliciesTableFilterComposer,
      $$StoredPoliciesTableOrderingComposer,
      $$StoredPoliciesTableAnnotationComposer,
      $$StoredPoliciesTableCreateCompanionBuilder,
      $$StoredPoliciesTableUpdateCompanionBuilder,
      (
        StoredPolicyRow,
        BaseReferences<_$AppDatabase, $StoredPoliciesTable, StoredPolicyRow>,
      ),
      StoredPolicyRow,
      PrefetchHooks Function()
    >;
typedef $$KeyBundlesTableCreateCompanionBuilder =
    KeyBundlesCompanion Function({
      required Uint8List fingerprint,
      required int seq,
      required Uint8List bundleHash,
      required int keepUntil,
      Value<Uint8List?> signedBundle,
      required int updatedAt,
      Value<int> rowid,
    });
typedef $$KeyBundlesTableUpdateCompanionBuilder =
    KeyBundlesCompanion Function({
      Value<Uint8List> fingerprint,
      Value<int> seq,
      Value<Uint8List> bundleHash,
      Value<int> keepUntil,
      Value<Uint8List?> signedBundle,
      Value<int> updatedAt,
      Value<int> rowid,
    });

class $$KeyBundlesTableFilterComposer
    extends Composer<_$AppDatabase, $KeyBundlesTable> {
  $$KeyBundlesTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<Uint8List> get fingerprint => $composableBuilder(
    column: $table.fingerprint,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get seq => $composableBuilder(
    column: $table.seq,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<Uint8List> get bundleHash => $composableBuilder(
    column: $table.bundleHash,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get keepUntil => $composableBuilder(
    column: $table.keepUntil,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<Uint8List> get signedBundle => $composableBuilder(
    column: $table.signedBundle,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => ColumnFilters(column),
  );
}

class $$KeyBundlesTableOrderingComposer
    extends Composer<_$AppDatabase, $KeyBundlesTable> {
  $$KeyBundlesTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<Uint8List> get fingerprint => $composableBuilder(
    column: $table.fingerprint,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get seq => $composableBuilder(
    column: $table.seq,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<Uint8List> get bundleHash => $composableBuilder(
    column: $table.bundleHash,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get keepUntil => $composableBuilder(
    column: $table.keepUntil,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<Uint8List> get signedBundle => $composableBuilder(
    column: $table.signedBundle,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$KeyBundlesTableAnnotationComposer
    extends Composer<_$AppDatabase, $KeyBundlesTable> {
  $$KeyBundlesTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<Uint8List> get fingerprint => $composableBuilder(
    column: $table.fingerprint,
    builder: (column) => column,
  );

  GeneratedColumn<int> get seq =>
      $composableBuilder(column: $table.seq, builder: (column) => column);

  GeneratedColumn<Uint8List> get bundleHash => $composableBuilder(
    column: $table.bundleHash,
    builder: (column) => column,
  );

  GeneratedColumn<int> get keepUntil =>
      $composableBuilder(column: $table.keepUntil, builder: (column) => column);

  GeneratedColumn<Uint8List> get signedBundle => $composableBuilder(
    column: $table.signedBundle,
    builder: (column) => column,
  );

  GeneratedColumn<int> get updatedAt =>
      $composableBuilder(column: $table.updatedAt, builder: (column) => column);
}

class $$KeyBundlesTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $KeyBundlesTable,
          KeyBundleRow,
          $$KeyBundlesTableFilterComposer,
          $$KeyBundlesTableOrderingComposer,
          $$KeyBundlesTableAnnotationComposer,
          $$KeyBundlesTableCreateCompanionBuilder,
          $$KeyBundlesTableUpdateCompanionBuilder,
          (
            KeyBundleRow,
            BaseReferences<_$AppDatabase, $KeyBundlesTable, KeyBundleRow>,
          ),
          KeyBundleRow,
          PrefetchHooks Function()
        > {
  $$KeyBundlesTableTableManager(_$AppDatabase db, $KeyBundlesTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$KeyBundlesTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$KeyBundlesTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$KeyBundlesTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<Uint8List> fingerprint = const Value.absent(),
                Value<int> seq = const Value.absent(),
                Value<Uint8List> bundleHash = const Value.absent(),
                Value<int> keepUntil = const Value.absent(),
                Value<Uint8List?> signedBundle = const Value.absent(),
                Value<int> updatedAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => KeyBundlesCompanion(
                fingerprint: fingerprint,
                seq: seq,
                bundleHash: bundleHash,
                keepUntil: keepUntil,
                signedBundle: signedBundle,
                updatedAt: updatedAt,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required Uint8List fingerprint,
                required int seq,
                required Uint8List bundleHash,
                required int keepUntil,
                Value<Uint8List?> signedBundle = const Value.absent(),
                required int updatedAt,
                Value<int> rowid = const Value.absent(),
              }) => KeyBundlesCompanion.insert(
                fingerprint: fingerprint,
                seq: seq,
                bundleHash: bundleHash,
                keepUntil: keepUntil,
                signedBundle: signedBundle,
                updatedAt: updatedAt,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map((e) => (e.readTable(table), BaseReferences(db, table, e)))
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$KeyBundlesTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $KeyBundlesTable,
      KeyBundleRow,
      $$KeyBundlesTableFilterComposer,
      $$KeyBundlesTableOrderingComposer,
      $$KeyBundlesTableAnnotationComposer,
      $$KeyBundlesTableCreateCompanionBuilder,
      $$KeyBundlesTableUpdateCompanionBuilder,
      (
        KeyBundleRow,
        BaseReferences<_$AppDatabase, $KeyBundlesTable, KeyBundleRow>,
      ),
      KeyBundleRow,
      PrefetchHooks Function()
    >;
typedef $$UnsentInvitesTableCreateCompanionBuilder =
    UnsentInvitesCompanion Function({
      required String groupId,
      required String conversationId,
      Value<int> rowid,
    });
typedef $$UnsentInvitesTableUpdateCompanionBuilder =
    UnsentInvitesCompanion Function({
      Value<String> groupId,
      Value<String> conversationId,
      Value<int> rowid,
    });

class $$UnsentInvitesTableFilterComposer
    extends Composer<_$AppDatabase, $UnsentInvitesTable> {
  $$UnsentInvitesTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get groupId => $composableBuilder(
    column: $table.groupId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get conversationId => $composableBuilder(
    column: $table.conversationId,
    builder: (column) => ColumnFilters(column),
  );
}

class $$UnsentInvitesTableOrderingComposer
    extends Composer<_$AppDatabase, $UnsentInvitesTable> {
  $$UnsentInvitesTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get groupId => $composableBuilder(
    column: $table.groupId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get conversationId => $composableBuilder(
    column: $table.conversationId,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$UnsentInvitesTableAnnotationComposer
    extends Composer<_$AppDatabase, $UnsentInvitesTable> {
  $$UnsentInvitesTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get groupId =>
      $composableBuilder(column: $table.groupId, builder: (column) => column);

  GeneratedColumn<String> get conversationId => $composableBuilder(
    column: $table.conversationId,
    builder: (column) => column,
  );
}

class $$UnsentInvitesTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $UnsentInvitesTable,
          UnsentInviteRow,
          $$UnsentInvitesTableFilterComposer,
          $$UnsentInvitesTableOrderingComposer,
          $$UnsentInvitesTableAnnotationComposer,
          $$UnsentInvitesTableCreateCompanionBuilder,
          $$UnsentInvitesTableUpdateCompanionBuilder,
          (
            UnsentInviteRow,
            BaseReferences<_$AppDatabase, $UnsentInvitesTable, UnsentInviteRow>,
          ),
          UnsentInviteRow,
          PrefetchHooks Function()
        > {
  $$UnsentInvitesTableTableManager(_$AppDatabase db, $UnsentInvitesTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$UnsentInvitesTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$UnsentInvitesTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$UnsentInvitesTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> groupId = const Value.absent(),
                Value<String> conversationId = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => UnsentInvitesCompanion(
                groupId: groupId,
                conversationId: conversationId,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String groupId,
                required String conversationId,
                Value<int> rowid = const Value.absent(),
              }) => UnsentInvitesCompanion.insert(
                groupId: groupId,
                conversationId: conversationId,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map((e) => (e.readTable(table), BaseReferences(db, table, e)))
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$UnsentInvitesTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $UnsentInvitesTable,
      UnsentInviteRow,
      $$UnsentInvitesTableFilterComposer,
      $$UnsentInvitesTableOrderingComposer,
      $$UnsentInvitesTableAnnotationComposer,
      $$UnsentInvitesTableCreateCompanionBuilder,
      $$UnsentInvitesTableUpdateCompanionBuilder,
      (
        UnsentInviteRow,
        BaseReferences<_$AppDatabase, $UnsentInvitesTable, UnsentInviteRow>,
      ),
      UnsentInviteRow,
      PrefetchHooks Function()
    >;
typedef $$ChatStatesTableCreateCompanionBuilder =
    ChatStatesCompanion Function({
      required String conversationId,
      Value<int> readUpTo,
      Value<String?> draft,
      Value<int> rowid,
    });
typedef $$ChatStatesTableUpdateCompanionBuilder =
    ChatStatesCompanion Function({
      Value<String> conversationId,
      Value<int> readUpTo,
      Value<String?> draft,
      Value<int> rowid,
    });

class $$ChatStatesTableFilterComposer
    extends Composer<_$AppDatabase, $ChatStatesTable> {
  $$ChatStatesTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get conversationId => $composableBuilder(
    column: $table.conversationId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get readUpTo => $composableBuilder(
    column: $table.readUpTo,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get draft => $composableBuilder(
    column: $table.draft,
    builder: (column) => ColumnFilters(column),
  );
}

class $$ChatStatesTableOrderingComposer
    extends Composer<_$AppDatabase, $ChatStatesTable> {
  $$ChatStatesTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get conversationId => $composableBuilder(
    column: $table.conversationId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get readUpTo => $composableBuilder(
    column: $table.readUpTo,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get draft => $composableBuilder(
    column: $table.draft,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$ChatStatesTableAnnotationComposer
    extends Composer<_$AppDatabase, $ChatStatesTable> {
  $$ChatStatesTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get conversationId => $composableBuilder(
    column: $table.conversationId,
    builder: (column) => column,
  );

  GeneratedColumn<int> get readUpTo =>
      $composableBuilder(column: $table.readUpTo, builder: (column) => column);

  GeneratedColumn<String> get draft =>
      $composableBuilder(column: $table.draft, builder: (column) => column);
}

class $$ChatStatesTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $ChatStatesTable,
          ChatStateRow,
          $$ChatStatesTableFilterComposer,
          $$ChatStatesTableOrderingComposer,
          $$ChatStatesTableAnnotationComposer,
          $$ChatStatesTableCreateCompanionBuilder,
          $$ChatStatesTableUpdateCompanionBuilder,
          (
            ChatStateRow,
            BaseReferences<_$AppDatabase, $ChatStatesTable, ChatStateRow>,
          ),
          ChatStateRow,
          PrefetchHooks Function()
        > {
  $$ChatStatesTableTableManager(_$AppDatabase db, $ChatStatesTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$ChatStatesTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$ChatStatesTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$ChatStatesTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> conversationId = const Value.absent(),
                Value<int> readUpTo = const Value.absent(),
                Value<String?> draft = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => ChatStatesCompanion(
                conversationId: conversationId,
                readUpTo: readUpTo,
                draft: draft,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String conversationId,
                Value<int> readUpTo = const Value.absent(),
                Value<String?> draft = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => ChatStatesCompanion.insert(
                conversationId: conversationId,
                readUpTo: readUpTo,
                draft: draft,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map((e) => (e.readTable(table), BaseReferences(db, table, e)))
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$ChatStatesTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $ChatStatesTable,
      ChatStateRow,
      $$ChatStatesTableFilterComposer,
      $$ChatStatesTableOrderingComposer,
      $$ChatStatesTableAnnotationComposer,
      $$ChatStatesTableCreateCompanionBuilder,
      $$ChatStatesTableUpdateCompanionBuilder,
      (
        ChatStateRow,
        BaseReferences<_$AppDatabase, $ChatStatesTable, ChatStateRow>,
      ),
      ChatStateRow,
      PrefetchHooks Function()
    >;
typedef $$ContactSignsTableCreateCompanionBuilder =
    ContactSignsCompanion Function({
      required String conversationId,
      Value<int?> lastOnlineAt,
      Value<int?> askedAt,
      Value<int?> toldAt,
      Value<int?> releasedAt,
      Value<int> unanswered,
      Value<String?> memory,
      Value<int> rowid,
    });
typedef $$ContactSignsTableUpdateCompanionBuilder =
    ContactSignsCompanion Function({
      Value<String> conversationId,
      Value<int?> lastOnlineAt,
      Value<int?> askedAt,
      Value<int?> toldAt,
      Value<int?> releasedAt,
      Value<int> unanswered,
      Value<String?> memory,
      Value<int> rowid,
    });

class $$ContactSignsTableFilterComposer
    extends Composer<_$AppDatabase, $ContactSignsTable> {
  $$ContactSignsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get conversationId => $composableBuilder(
    column: $table.conversationId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get lastOnlineAt => $composableBuilder(
    column: $table.lastOnlineAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get askedAt => $composableBuilder(
    column: $table.askedAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get toldAt => $composableBuilder(
    column: $table.toldAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get releasedAt => $composableBuilder(
    column: $table.releasedAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get unanswered => $composableBuilder(
    column: $table.unanswered,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get memory => $composableBuilder(
    column: $table.memory,
    builder: (column) => ColumnFilters(column),
  );
}

class $$ContactSignsTableOrderingComposer
    extends Composer<_$AppDatabase, $ContactSignsTable> {
  $$ContactSignsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get conversationId => $composableBuilder(
    column: $table.conversationId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get lastOnlineAt => $composableBuilder(
    column: $table.lastOnlineAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get askedAt => $composableBuilder(
    column: $table.askedAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get toldAt => $composableBuilder(
    column: $table.toldAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get releasedAt => $composableBuilder(
    column: $table.releasedAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get unanswered => $composableBuilder(
    column: $table.unanswered,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get memory => $composableBuilder(
    column: $table.memory,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$ContactSignsTableAnnotationComposer
    extends Composer<_$AppDatabase, $ContactSignsTable> {
  $$ContactSignsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get conversationId => $composableBuilder(
    column: $table.conversationId,
    builder: (column) => column,
  );

  GeneratedColumn<int> get lastOnlineAt => $composableBuilder(
    column: $table.lastOnlineAt,
    builder: (column) => column,
  );

  GeneratedColumn<int> get askedAt =>
      $composableBuilder(column: $table.askedAt, builder: (column) => column);

  GeneratedColumn<int> get toldAt =>
      $composableBuilder(column: $table.toldAt, builder: (column) => column);

  GeneratedColumn<int> get releasedAt => $composableBuilder(
    column: $table.releasedAt,
    builder: (column) => column,
  );

  GeneratedColumn<int> get unanswered => $composableBuilder(
    column: $table.unanswered,
    builder: (column) => column,
  );

  GeneratedColumn<String> get memory =>
      $composableBuilder(column: $table.memory, builder: (column) => column);
}

class $$ContactSignsTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $ContactSignsTable,
          ContactSignRow,
          $$ContactSignsTableFilterComposer,
          $$ContactSignsTableOrderingComposer,
          $$ContactSignsTableAnnotationComposer,
          $$ContactSignsTableCreateCompanionBuilder,
          $$ContactSignsTableUpdateCompanionBuilder,
          (
            ContactSignRow,
            BaseReferences<_$AppDatabase, $ContactSignsTable, ContactSignRow>,
          ),
          ContactSignRow,
          PrefetchHooks Function()
        > {
  $$ContactSignsTableTableManager(_$AppDatabase db, $ContactSignsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$ContactSignsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$ContactSignsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$ContactSignsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> conversationId = const Value.absent(),
                Value<int?> lastOnlineAt = const Value.absent(),
                Value<int?> askedAt = const Value.absent(),
                Value<int?> toldAt = const Value.absent(),
                Value<int?> releasedAt = const Value.absent(),
                Value<int> unanswered = const Value.absent(),
                Value<String?> memory = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => ContactSignsCompanion(
                conversationId: conversationId,
                lastOnlineAt: lastOnlineAt,
                askedAt: askedAt,
                toldAt: toldAt,
                releasedAt: releasedAt,
                unanswered: unanswered,
                memory: memory,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String conversationId,
                Value<int?> lastOnlineAt = const Value.absent(),
                Value<int?> askedAt = const Value.absent(),
                Value<int?> toldAt = const Value.absent(),
                Value<int?> releasedAt = const Value.absent(),
                Value<int> unanswered = const Value.absent(),
                Value<String?> memory = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => ContactSignsCompanion.insert(
                conversationId: conversationId,
                lastOnlineAt: lastOnlineAt,
                askedAt: askedAt,
                toldAt: toldAt,
                releasedAt: releasedAt,
                unanswered: unanswered,
                memory: memory,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map((e) => (e.readTable(table), BaseReferences(db, table, e)))
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$ContactSignsTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $ContactSignsTable,
      ContactSignRow,
      $$ContactSignsTableFilterComposer,
      $$ContactSignsTableOrderingComposer,
      $$ContactSignsTableAnnotationComposer,
      $$ContactSignsTableCreateCompanionBuilder,
      $$ContactSignsTableUpdateCompanionBuilder,
      (
        ContactSignRow,
        BaseReferences<_$AppDatabase, $ContactSignsTable, ContactSignRow>,
      ),
      ContactSignRow,
      PrefetchHooks Function()
    >;
typedef $$PicturesTableCreateCompanionBuilder =
    PicturesCompanion Function({
      required String conversationId,
      required String id,
      required bool outgoing,
      required String messageId,
      Value<Uint8List?> key,
      required int size,
      required int pieceCount,
      required int pieceSize,
      required Uint8List sha256,
      required int state,
      required Uint8List pieces,
      required int lastAt,
      Value<int> step,
      required int createdAt,
      Value<int> tell,
      Value<int> waited,
      Value<int> turn,
      Value<int> sent,
      Value<int> stalled,
      Value<int> fewest,
      Value<bool> single,
      Value<int> nudges,
      Value<int> nudgedAt,
      Value<int> rowid,
    });
typedef $$PicturesTableUpdateCompanionBuilder =
    PicturesCompanion Function({
      Value<String> conversationId,
      Value<String> id,
      Value<bool> outgoing,
      Value<String> messageId,
      Value<Uint8List?> key,
      Value<int> size,
      Value<int> pieceCount,
      Value<int> pieceSize,
      Value<Uint8List> sha256,
      Value<int> state,
      Value<Uint8List> pieces,
      Value<int> lastAt,
      Value<int> step,
      Value<int> createdAt,
      Value<int> tell,
      Value<int> waited,
      Value<int> turn,
      Value<int> sent,
      Value<int> stalled,
      Value<int> fewest,
      Value<bool> single,
      Value<int> nudges,
      Value<int> nudgedAt,
      Value<int> rowid,
    });

class $$PicturesTableFilterComposer
    extends Composer<_$AppDatabase, $PicturesTable> {
  $$PicturesTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get conversationId => $composableBuilder(
    column: $table.conversationId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get outgoing => $composableBuilder(
    column: $table.outgoing,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get messageId => $composableBuilder(
    column: $table.messageId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<Uint8List> get key => $composableBuilder(
    column: $table.key,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get size => $composableBuilder(
    column: $table.size,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get pieceCount => $composableBuilder(
    column: $table.pieceCount,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get pieceSize => $composableBuilder(
    column: $table.pieceSize,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<Uint8List> get sha256 => $composableBuilder(
    column: $table.sha256,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get state => $composableBuilder(
    column: $table.state,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<Uint8List> get pieces => $composableBuilder(
    column: $table.pieces,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get lastAt => $composableBuilder(
    column: $table.lastAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get step => $composableBuilder(
    column: $table.step,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get createdAt => $composableBuilder(
    column: $table.createdAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get tell => $composableBuilder(
    column: $table.tell,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get waited => $composableBuilder(
    column: $table.waited,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get turn => $composableBuilder(
    column: $table.turn,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get sent => $composableBuilder(
    column: $table.sent,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get stalled => $composableBuilder(
    column: $table.stalled,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get fewest => $composableBuilder(
    column: $table.fewest,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get single => $composableBuilder(
    column: $table.single,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get nudges => $composableBuilder(
    column: $table.nudges,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get nudgedAt => $composableBuilder(
    column: $table.nudgedAt,
    builder: (column) => ColumnFilters(column),
  );
}

class $$PicturesTableOrderingComposer
    extends Composer<_$AppDatabase, $PicturesTable> {
  $$PicturesTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get conversationId => $composableBuilder(
    column: $table.conversationId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get outgoing => $composableBuilder(
    column: $table.outgoing,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get messageId => $composableBuilder(
    column: $table.messageId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<Uint8List> get key => $composableBuilder(
    column: $table.key,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get size => $composableBuilder(
    column: $table.size,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get pieceCount => $composableBuilder(
    column: $table.pieceCount,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get pieceSize => $composableBuilder(
    column: $table.pieceSize,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<Uint8List> get sha256 => $composableBuilder(
    column: $table.sha256,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get state => $composableBuilder(
    column: $table.state,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<Uint8List> get pieces => $composableBuilder(
    column: $table.pieces,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get lastAt => $composableBuilder(
    column: $table.lastAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get step => $composableBuilder(
    column: $table.step,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get createdAt => $composableBuilder(
    column: $table.createdAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get tell => $composableBuilder(
    column: $table.tell,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get waited => $composableBuilder(
    column: $table.waited,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get turn => $composableBuilder(
    column: $table.turn,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get sent => $composableBuilder(
    column: $table.sent,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get stalled => $composableBuilder(
    column: $table.stalled,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get fewest => $composableBuilder(
    column: $table.fewest,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get single => $composableBuilder(
    column: $table.single,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get nudges => $composableBuilder(
    column: $table.nudges,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get nudgedAt => $composableBuilder(
    column: $table.nudgedAt,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$PicturesTableAnnotationComposer
    extends Composer<_$AppDatabase, $PicturesTable> {
  $$PicturesTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get conversationId => $composableBuilder(
    column: $table.conversationId,
    builder: (column) => column,
  );

  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<bool> get outgoing =>
      $composableBuilder(column: $table.outgoing, builder: (column) => column);

  GeneratedColumn<String> get messageId =>
      $composableBuilder(column: $table.messageId, builder: (column) => column);

  GeneratedColumn<Uint8List> get key =>
      $composableBuilder(column: $table.key, builder: (column) => column);

  GeneratedColumn<int> get size =>
      $composableBuilder(column: $table.size, builder: (column) => column);

  GeneratedColumn<int> get pieceCount => $composableBuilder(
    column: $table.pieceCount,
    builder: (column) => column,
  );

  GeneratedColumn<int> get pieceSize =>
      $composableBuilder(column: $table.pieceSize, builder: (column) => column);

  GeneratedColumn<Uint8List> get sha256 =>
      $composableBuilder(column: $table.sha256, builder: (column) => column);

  GeneratedColumn<int> get state =>
      $composableBuilder(column: $table.state, builder: (column) => column);

  GeneratedColumn<Uint8List> get pieces =>
      $composableBuilder(column: $table.pieces, builder: (column) => column);

  GeneratedColumn<int> get lastAt =>
      $composableBuilder(column: $table.lastAt, builder: (column) => column);

  GeneratedColumn<int> get step =>
      $composableBuilder(column: $table.step, builder: (column) => column);

  GeneratedColumn<int> get createdAt =>
      $composableBuilder(column: $table.createdAt, builder: (column) => column);

  GeneratedColumn<int> get tell =>
      $composableBuilder(column: $table.tell, builder: (column) => column);

  GeneratedColumn<int> get waited =>
      $composableBuilder(column: $table.waited, builder: (column) => column);

  GeneratedColumn<int> get turn =>
      $composableBuilder(column: $table.turn, builder: (column) => column);

  GeneratedColumn<int> get sent =>
      $composableBuilder(column: $table.sent, builder: (column) => column);

  GeneratedColumn<int> get stalled =>
      $composableBuilder(column: $table.stalled, builder: (column) => column);

  GeneratedColumn<int> get fewest =>
      $composableBuilder(column: $table.fewest, builder: (column) => column);

  GeneratedColumn<bool> get single =>
      $composableBuilder(column: $table.single, builder: (column) => column);

  GeneratedColumn<int> get nudges =>
      $composableBuilder(column: $table.nudges, builder: (column) => column);

  GeneratedColumn<int> get nudgedAt =>
      $composableBuilder(column: $table.nudgedAt, builder: (column) => column);
}

class $$PicturesTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $PicturesTable,
          PictureRow,
          $$PicturesTableFilterComposer,
          $$PicturesTableOrderingComposer,
          $$PicturesTableAnnotationComposer,
          $$PicturesTableCreateCompanionBuilder,
          $$PicturesTableUpdateCompanionBuilder,
          (
            PictureRow,
            BaseReferences<_$AppDatabase, $PicturesTable, PictureRow>,
          ),
          PictureRow,
          PrefetchHooks Function()
        > {
  $$PicturesTableTableManager(_$AppDatabase db, $PicturesTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$PicturesTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$PicturesTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$PicturesTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> conversationId = const Value.absent(),
                Value<String> id = const Value.absent(),
                Value<bool> outgoing = const Value.absent(),
                Value<String> messageId = const Value.absent(),
                Value<Uint8List?> key = const Value.absent(),
                Value<int> size = const Value.absent(),
                Value<int> pieceCount = const Value.absent(),
                Value<int> pieceSize = const Value.absent(),
                Value<Uint8List> sha256 = const Value.absent(),
                Value<int> state = const Value.absent(),
                Value<Uint8List> pieces = const Value.absent(),
                Value<int> lastAt = const Value.absent(),
                Value<int> step = const Value.absent(),
                Value<int> createdAt = const Value.absent(),
                Value<int> tell = const Value.absent(),
                Value<int> waited = const Value.absent(),
                Value<int> turn = const Value.absent(),
                Value<int> sent = const Value.absent(),
                Value<int> stalled = const Value.absent(),
                Value<int> fewest = const Value.absent(),
                Value<bool> single = const Value.absent(),
                Value<int> nudges = const Value.absent(),
                Value<int> nudgedAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => PicturesCompanion(
                conversationId: conversationId,
                id: id,
                outgoing: outgoing,
                messageId: messageId,
                key: key,
                size: size,
                pieceCount: pieceCount,
                pieceSize: pieceSize,
                sha256: sha256,
                state: state,
                pieces: pieces,
                lastAt: lastAt,
                step: step,
                createdAt: createdAt,
                tell: tell,
                waited: waited,
                turn: turn,
                sent: sent,
                stalled: stalled,
                fewest: fewest,
                single: single,
                nudges: nudges,
                nudgedAt: nudgedAt,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String conversationId,
                required String id,
                required bool outgoing,
                required String messageId,
                Value<Uint8List?> key = const Value.absent(),
                required int size,
                required int pieceCount,
                required int pieceSize,
                required Uint8List sha256,
                required int state,
                required Uint8List pieces,
                required int lastAt,
                Value<int> step = const Value.absent(),
                required int createdAt,
                Value<int> tell = const Value.absent(),
                Value<int> waited = const Value.absent(),
                Value<int> turn = const Value.absent(),
                Value<int> sent = const Value.absent(),
                Value<int> stalled = const Value.absent(),
                Value<int> fewest = const Value.absent(),
                Value<bool> single = const Value.absent(),
                Value<int> nudges = const Value.absent(),
                Value<int> nudgedAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => PicturesCompanion.insert(
                conversationId: conversationId,
                id: id,
                outgoing: outgoing,
                messageId: messageId,
                key: key,
                size: size,
                pieceCount: pieceCount,
                pieceSize: pieceSize,
                sha256: sha256,
                state: state,
                pieces: pieces,
                lastAt: lastAt,
                step: step,
                createdAt: createdAt,
                tell: tell,
                waited: waited,
                turn: turn,
                sent: sent,
                stalled: stalled,
                fewest: fewest,
                single: single,
                nudges: nudges,
                nudgedAt: nudgedAt,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map((e) => (e.readTable(table), BaseReferences(db, table, e)))
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$PicturesTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $PicturesTable,
      PictureRow,
      $$PicturesTableFilterComposer,
      $$PicturesTableOrderingComposer,
      $$PicturesTableAnnotationComposer,
      $$PicturesTableCreateCompanionBuilder,
      $$PicturesTableUpdateCompanionBuilder,
      (PictureRow, BaseReferences<_$AppDatabase, $PicturesTable, PictureRow>),
      PictureRow,
      PrefetchHooks Function()
    >;
typedef $$StoredPiecesTableCreateCompanionBuilder =
    StoredPiecesCompanion Function({
      Value<int> id,
      required String conversationId,
      required String pictureId,
      Value<int?> pieceIndex,
      required Uint8List sealed,
      required int receivedAt,
    });
typedef $$StoredPiecesTableUpdateCompanionBuilder =
    StoredPiecesCompanion Function({
      Value<int> id,
      Value<String> conversationId,
      Value<String> pictureId,
      Value<int?> pieceIndex,
      Value<Uint8List> sealed,
      Value<int> receivedAt,
    });

class $$StoredPiecesTableFilterComposer
    extends Composer<_$AppDatabase, $StoredPiecesTable> {
  $$StoredPiecesTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<int> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get conversationId => $composableBuilder(
    column: $table.conversationId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get pictureId => $composableBuilder(
    column: $table.pictureId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get pieceIndex => $composableBuilder(
    column: $table.pieceIndex,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<Uint8List> get sealed => $composableBuilder(
    column: $table.sealed,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get receivedAt => $composableBuilder(
    column: $table.receivedAt,
    builder: (column) => ColumnFilters(column),
  );
}

class $$StoredPiecesTableOrderingComposer
    extends Composer<_$AppDatabase, $StoredPiecesTable> {
  $$StoredPiecesTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<int> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get conversationId => $composableBuilder(
    column: $table.conversationId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get pictureId => $composableBuilder(
    column: $table.pictureId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get pieceIndex => $composableBuilder(
    column: $table.pieceIndex,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<Uint8List> get sealed => $composableBuilder(
    column: $table.sealed,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get receivedAt => $composableBuilder(
    column: $table.receivedAt,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$StoredPiecesTableAnnotationComposer
    extends Composer<_$AppDatabase, $StoredPiecesTable> {
  $$StoredPiecesTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<int> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get conversationId => $composableBuilder(
    column: $table.conversationId,
    builder: (column) => column,
  );

  GeneratedColumn<String> get pictureId =>
      $composableBuilder(column: $table.pictureId, builder: (column) => column);

  GeneratedColumn<int> get pieceIndex => $composableBuilder(
    column: $table.pieceIndex,
    builder: (column) => column,
  );

  GeneratedColumn<Uint8List> get sealed =>
      $composableBuilder(column: $table.sealed, builder: (column) => column);

  GeneratedColumn<int> get receivedAt => $composableBuilder(
    column: $table.receivedAt,
    builder: (column) => column,
  );
}

class $$StoredPiecesTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $StoredPiecesTable,
          StoredPiece,
          $$StoredPiecesTableFilterComposer,
          $$StoredPiecesTableOrderingComposer,
          $$StoredPiecesTableAnnotationComposer,
          $$StoredPiecesTableCreateCompanionBuilder,
          $$StoredPiecesTableUpdateCompanionBuilder,
          (
            StoredPiece,
            BaseReferences<_$AppDatabase, $StoredPiecesTable, StoredPiece>,
          ),
          StoredPiece,
          PrefetchHooks Function()
        > {
  $$StoredPiecesTableTableManager(_$AppDatabase db, $StoredPiecesTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$StoredPiecesTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$StoredPiecesTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$StoredPiecesTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                Value<String> conversationId = const Value.absent(),
                Value<String> pictureId = const Value.absent(),
                Value<int?> pieceIndex = const Value.absent(),
                Value<Uint8List> sealed = const Value.absent(),
                Value<int> receivedAt = const Value.absent(),
              }) => StoredPiecesCompanion(
                id: id,
                conversationId: conversationId,
                pictureId: pictureId,
                pieceIndex: pieceIndex,
                sealed: sealed,
                receivedAt: receivedAt,
              ),
          createCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                required String conversationId,
                required String pictureId,
                Value<int?> pieceIndex = const Value.absent(),
                required Uint8List sealed,
                required int receivedAt,
              }) => StoredPiecesCompanion.insert(
                id: id,
                conversationId: conversationId,
                pictureId: pictureId,
                pieceIndex: pieceIndex,
                sealed: sealed,
                receivedAt: receivedAt,
              ),
          withReferenceMapper: (p0) => p0
              .map((e) => (e.readTable(table), BaseReferences(db, table, e)))
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$StoredPiecesTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $StoredPiecesTable,
      StoredPiece,
      $$StoredPiecesTableFilterComposer,
      $$StoredPiecesTableOrderingComposer,
      $$StoredPiecesTableAnnotationComposer,
      $$StoredPiecesTableCreateCompanionBuilder,
      $$StoredPiecesTableUpdateCompanionBuilder,
      (
        StoredPiece,
        BaseReferences<_$AppDatabase, $StoredPiecesTable, StoredPiece>,
      ),
      StoredPiece,
      PrefetchHooks Function()
    >;
typedef $$ChainCountersTableCreateCompanionBuilder =
    ChainCountersCompanion Function({
      required String conversationId,
      required String memberId,
      Value<int> resends,
      Value<int?> heardAt,
      Value<int> rowid,
    });
typedef $$ChainCountersTableUpdateCompanionBuilder =
    ChainCountersCompanion Function({
      Value<String> conversationId,
      Value<String> memberId,
      Value<int> resends,
      Value<int?> heardAt,
      Value<int> rowid,
    });

class $$ChainCountersTableFilterComposer
    extends Composer<_$AppDatabase, $ChainCountersTable> {
  $$ChainCountersTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get conversationId => $composableBuilder(
    column: $table.conversationId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get memberId => $composableBuilder(
    column: $table.memberId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get resends => $composableBuilder(
    column: $table.resends,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get heardAt => $composableBuilder(
    column: $table.heardAt,
    builder: (column) => ColumnFilters(column),
  );
}

class $$ChainCountersTableOrderingComposer
    extends Composer<_$AppDatabase, $ChainCountersTable> {
  $$ChainCountersTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get conversationId => $composableBuilder(
    column: $table.conversationId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get memberId => $composableBuilder(
    column: $table.memberId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get resends => $composableBuilder(
    column: $table.resends,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get heardAt => $composableBuilder(
    column: $table.heardAt,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$ChainCountersTableAnnotationComposer
    extends Composer<_$AppDatabase, $ChainCountersTable> {
  $$ChainCountersTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get conversationId => $composableBuilder(
    column: $table.conversationId,
    builder: (column) => column,
  );

  GeneratedColumn<String> get memberId =>
      $composableBuilder(column: $table.memberId, builder: (column) => column);

  GeneratedColumn<int> get resends =>
      $composableBuilder(column: $table.resends, builder: (column) => column);

  GeneratedColumn<int> get heardAt =>
      $composableBuilder(column: $table.heardAt, builder: (column) => column);
}

class $$ChainCountersTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $ChainCountersTable,
          ChainCounterRow,
          $$ChainCountersTableFilterComposer,
          $$ChainCountersTableOrderingComposer,
          $$ChainCountersTableAnnotationComposer,
          $$ChainCountersTableCreateCompanionBuilder,
          $$ChainCountersTableUpdateCompanionBuilder,
          (
            ChainCounterRow,
            BaseReferences<_$AppDatabase, $ChainCountersTable, ChainCounterRow>,
          ),
          ChainCounterRow,
          PrefetchHooks Function()
        > {
  $$ChainCountersTableTableManager(_$AppDatabase db, $ChainCountersTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$ChainCountersTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$ChainCountersTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$ChainCountersTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> conversationId = const Value.absent(),
                Value<String> memberId = const Value.absent(),
                Value<int> resends = const Value.absent(),
                Value<int?> heardAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => ChainCountersCompanion(
                conversationId: conversationId,
                memberId: memberId,
                resends: resends,
                heardAt: heardAt,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String conversationId,
                required String memberId,
                Value<int> resends = const Value.absent(),
                Value<int?> heardAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => ChainCountersCompanion.insert(
                conversationId: conversationId,
                memberId: memberId,
                resends: resends,
                heardAt: heardAt,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map((e) => (e.readTable(table), BaseReferences(db, table, e)))
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$ChainCountersTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $ChainCountersTable,
      ChainCounterRow,
      $$ChainCountersTableFilterComposer,
      $$ChainCountersTableOrderingComposer,
      $$ChainCountersTableAnnotationComposer,
      $$ChainCountersTableCreateCompanionBuilder,
      $$ChainCountersTableUpdateCompanionBuilder,
      (
        ChainCounterRow,
        BaseReferences<_$AppDatabase, $ChainCountersTable, ChainCounterRow>,
      ),
      ChainCounterRow,
      PrefetchHooks Function()
    >;
typedef $$ReactionsTableCreateCompanionBuilder =
    ReactionsCompanion Function({
      required String conversationId,
      required String targetId,
      required String memberId,
      required int kind,
      required int sentAtMs,
      required String reactionId,
      required DateTime arrivedAt,
      Value<int> rowid,
    });
typedef $$ReactionsTableUpdateCompanionBuilder =
    ReactionsCompanion Function({
      Value<String> conversationId,
      Value<String> targetId,
      Value<String> memberId,
      Value<int> kind,
      Value<int> sentAtMs,
      Value<String> reactionId,
      Value<DateTime> arrivedAt,
      Value<int> rowid,
    });

class $$ReactionsTableFilterComposer
    extends Composer<_$AppDatabase, $ReactionsTable> {
  $$ReactionsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get conversationId => $composableBuilder(
    column: $table.conversationId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get targetId => $composableBuilder(
    column: $table.targetId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get memberId => $composableBuilder(
    column: $table.memberId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get kind => $composableBuilder(
    column: $table.kind,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get sentAtMs => $composableBuilder(
    column: $table.sentAtMs,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get reactionId => $composableBuilder(
    column: $table.reactionId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get arrivedAt => $composableBuilder(
    column: $table.arrivedAt,
    builder: (column) => ColumnFilters(column),
  );
}

class $$ReactionsTableOrderingComposer
    extends Composer<_$AppDatabase, $ReactionsTable> {
  $$ReactionsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get conversationId => $composableBuilder(
    column: $table.conversationId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get targetId => $composableBuilder(
    column: $table.targetId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get memberId => $composableBuilder(
    column: $table.memberId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get kind => $composableBuilder(
    column: $table.kind,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get sentAtMs => $composableBuilder(
    column: $table.sentAtMs,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get reactionId => $composableBuilder(
    column: $table.reactionId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get arrivedAt => $composableBuilder(
    column: $table.arrivedAt,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$ReactionsTableAnnotationComposer
    extends Composer<_$AppDatabase, $ReactionsTable> {
  $$ReactionsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get conversationId => $composableBuilder(
    column: $table.conversationId,
    builder: (column) => column,
  );

  GeneratedColumn<String> get targetId =>
      $composableBuilder(column: $table.targetId, builder: (column) => column);

  GeneratedColumn<String> get memberId =>
      $composableBuilder(column: $table.memberId, builder: (column) => column);

  GeneratedColumn<int> get kind =>
      $composableBuilder(column: $table.kind, builder: (column) => column);

  GeneratedColumn<int> get sentAtMs =>
      $composableBuilder(column: $table.sentAtMs, builder: (column) => column);

  GeneratedColumn<String> get reactionId => $composableBuilder(
    column: $table.reactionId,
    builder: (column) => column,
  );

  GeneratedColumn<DateTime> get arrivedAt =>
      $composableBuilder(column: $table.arrivedAt, builder: (column) => column);
}

class $$ReactionsTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $ReactionsTable,
          ReactionRow,
          $$ReactionsTableFilterComposer,
          $$ReactionsTableOrderingComposer,
          $$ReactionsTableAnnotationComposer,
          $$ReactionsTableCreateCompanionBuilder,
          $$ReactionsTableUpdateCompanionBuilder,
          (
            ReactionRow,
            BaseReferences<_$AppDatabase, $ReactionsTable, ReactionRow>,
          ),
          ReactionRow,
          PrefetchHooks Function()
        > {
  $$ReactionsTableTableManager(_$AppDatabase db, $ReactionsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$ReactionsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$ReactionsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$ReactionsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> conversationId = const Value.absent(),
                Value<String> targetId = const Value.absent(),
                Value<String> memberId = const Value.absent(),
                Value<int> kind = const Value.absent(),
                Value<int> sentAtMs = const Value.absent(),
                Value<String> reactionId = const Value.absent(),
                Value<DateTime> arrivedAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => ReactionsCompanion(
                conversationId: conversationId,
                targetId: targetId,
                memberId: memberId,
                kind: kind,
                sentAtMs: sentAtMs,
                reactionId: reactionId,
                arrivedAt: arrivedAt,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String conversationId,
                required String targetId,
                required String memberId,
                required int kind,
                required int sentAtMs,
                required String reactionId,
                required DateTime arrivedAt,
                Value<int> rowid = const Value.absent(),
              }) => ReactionsCompanion.insert(
                conversationId: conversationId,
                targetId: targetId,
                memberId: memberId,
                kind: kind,
                sentAtMs: sentAtMs,
                reactionId: reactionId,
                arrivedAt: arrivedAt,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map((e) => (e.readTable(table), BaseReferences(db, table, e)))
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$ReactionsTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $ReactionsTable,
      ReactionRow,
      $$ReactionsTableFilterComposer,
      $$ReactionsTableOrderingComposer,
      $$ReactionsTableAnnotationComposer,
      $$ReactionsTableCreateCompanionBuilder,
      $$ReactionsTableUpdateCompanionBuilder,
      (
        ReactionRow,
        BaseReferences<_$AppDatabase, $ReactionsTable, ReactionRow>,
      ),
      ReactionRow,
      PrefetchHooks Function()
    >;
typedef $$MessageWaysTableCreateCompanionBuilder =
    MessageWaysCompanion Function({
      Value<int> id,
      required String conversationId,
      required String messageId,
      required String attemptId,
      required int way,
      required int handedOverAt,
      Value<String?> entryId,
      required String stationIds,
      required String mailboxId,
      Value<String?> hostId,
      Value<bool?> endsAtHost,
      required bool asksReceipt,
      required bool viaReplyPath,
      Value<int?> status,
      Value<int?> serverTimeMs,
      Value<int?> answeredAt,
      Value<int?> pickedUpAt,
      Value<bool?> pickedUpBounded,
    });
typedef $$MessageWaysTableUpdateCompanionBuilder =
    MessageWaysCompanion Function({
      Value<int> id,
      Value<String> conversationId,
      Value<String> messageId,
      Value<String> attemptId,
      Value<int> way,
      Value<int> handedOverAt,
      Value<String?> entryId,
      Value<String> stationIds,
      Value<String> mailboxId,
      Value<String?> hostId,
      Value<bool?> endsAtHost,
      Value<bool> asksReceipt,
      Value<bool> viaReplyPath,
      Value<int?> status,
      Value<int?> serverTimeMs,
      Value<int?> answeredAt,
      Value<int?> pickedUpAt,
      Value<bool?> pickedUpBounded,
    });

class $$MessageWaysTableFilterComposer
    extends Composer<_$AppDatabase, $MessageWaysTable> {
  $$MessageWaysTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<int> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get conversationId => $composableBuilder(
    column: $table.conversationId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get messageId => $composableBuilder(
    column: $table.messageId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get attemptId => $composableBuilder(
    column: $table.attemptId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get way => $composableBuilder(
    column: $table.way,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get handedOverAt => $composableBuilder(
    column: $table.handedOverAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get entryId => $composableBuilder(
    column: $table.entryId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get stationIds => $composableBuilder(
    column: $table.stationIds,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get mailboxId => $composableBuilder(
    column: $table.mailboxId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get hostId => $composableBuilder(
    column: $table.hostId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get endsAtHost => $composableBuilder(
    column: $table.endsAtHost,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get asksReceipt => $composableBuilder(
    column: $table.asksReceipt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get viaReplyPath => $composableBuilder(
    column: $table.viaReplyPath,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get status => $composableBuilder(
    column: $table.status,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get serverTimeMs => $composableBuilder(
    column: $table.serverTimeMs,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get answeredAt => $composableBuilder(
    column: $table.answeredAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get pickedUpAt => $composableBuilder(
    column: $table.pickedUpAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get pickedUpBounded => $composableBuilder(
    column: $table.pickedUpBounded,
    builder: (column) => ColumnFilters(column),
  );
}

class $$MessageWaysTableOrderingComposer
    extends Composer<_$AppDatabase, $MessageWaysTable> {
  $$MessageWaysTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<int> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get conversationId => $composableBuilder(
    column: $table.conversationId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get messageId => $composableBuilder(
    column: $table.messageId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get attemptId => $composableBuilder(
    column: $table.attemptId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get way => $composableBuilder(
    column: $table.way,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get handedOverAt => $composableBuilder(
    column: $table.handedOverAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get entryId => $composableBuilder(
    column: $table.entryId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get stationIds => $composableBuilder(
    column: $table.stationIds,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get mailboxId => $composableBuilder(
    column: $table.mailboxId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get hostId => $composableBuilder(
    column: $table.hostId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get endsAtHost => $composableBuilder(
    column: $table.endsAtHost,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get asksReceipt => $composableBuilder(
    column: $table.asksReceipt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get viaReplyPath => $composableBuilder(
    column: $table.viaReplyPath,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get status => $composableBuilder(
    column: $table.status,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get serverTimeMs => $composableBuilder(
    column: $table.serverTimeMs,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get answeredAt => $composableBuilder(
    column: $table.answeredAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get pickedUpAt => $composableBuilder(
    column: $table.pickedUpAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get pickedUpBounded => $composableBuilder(
    column: $table.pickedUpBounded,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$MessageWaysTableAnnotationComposer
    extends Composer<_$AppDatabase, $MessageWaysTable> {
  $$MessageWaysTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<int> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get conversationId => $composableBuilder(
    column: $table.conversationId,
    builder: (column) => column,
  );

  GeneratedColumn<String> get messageId =>
      $composableBuilder(column: $table.messageId, builder: (column) => column);

  GeneratedColumn<String> get attemptId =>
      $composableBuilder(column: $table.attemptId, builder: (column) => column);

  GeneratedColumn<int> get way =>
      $composableBuilder(column: $table.way, builder: (column) => column);

  GeneratedColumn<int> get handedOverAt => $composableBuilder(
    column: $table.handedOverAt,
    builder: (column) => column,
  );

  GeneratedColumn<String> get entryId =>
      $composableBuilder(column: $table.entryId, builder: (column) => column);

  GeneratedColumn<String> get stationIds => $composableBuilder(
    column: $table.stationIds,
    builder: (column) => column,
  );

  GeneratedColumn<String> get mailboxId =>
      $composableBuilder(column: $table.mailboxId, builder: (column) => column);

  GeneratedColumn<String> get hostId =>
      $composableBuilder(column: $table.hostId, builder: (column) => column);

  GeneratedColumn<bool> get endsAtHost => $composableBuilder(
    column: $table.endsAtHost,
    builder: (column) => column,
  );

  GeneratedColumn<bool> get asksReceipt => $composableBuilder(
    column: $table.asksReceipt,
    builder: (column) => column,
  );

  GeneratedColumn<bool> get viaReplyPath => $composableBuilder(
    column: $table.viaReplyPath,
    builder: (column) => column,
  );

  GeneratedColumn<int> get status =>
      $composableBuilder(column: $table.status, builder: (column) => column);

  GeneratedColumn<int> get serverTimeMs => $composableBuilder(
    column: $table.serverTimeMs,
    builder: (column) => column,
  );

  GeneratedColumn<int> get answeredAt => $composableBuilder(
    column: $table.answeredAt,
    builder: (column) => column,
  );

  GeneratedColumn<int> get pickedUpAt => $composableBuilder(
    column: $table.pickedUpAt,
    builder: (column) => column,
  );

  GeneratedColumn<bool> get pickedUpBounded => $composableBuilder(
    column: $table.pickedUpBounded,
    builder: (column) => column,
  );
}

class $$MessageWaysTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $MessageWaysTable,
          MessageWayRow,
          $$MessageWaysTableFilterComposer,
          $$MessageWaysTableOrderingComposer,
          $$MessageWaysTableAnnotationComposer,
          $$MessageWaysTableCreateCompanionBuilder,
          $$MessageWaysTableUpdateCompanionBuilder,
          (
            MessageWayRow,
            BaseReferences<_$AppDatabase, $MessageWaysTable, MessageWayRow>,
          ),
          MessageWayRow,
          PrefetchHooks Function()
        > {
  $$MessageWaysTableTableManager(_$AppDatabase db, $MessageWaysTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$MessageWaysTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$MessageWaysTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$MessageWaysTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                Value<String> conversationId = const Value.absent(),
                Value<String> messageId = const Value.absent(),
                Value<String> attemptId = const Value.absent(),
                Value<int> way = const Value.absent(),
                Value<int> handedOverAt = const Value.absent(),
                Value<String?> entryId = const Value.absent(),
                Value<String> stationIds = const Value.absent(),
                Value<String> mailboxId = const Value.absent(),
                Value<String?> hostId = const Value.absent(),
                Value<bool?> endsAtHost = const Value.absent(),
                Value<bool> asksReceipt = const Value.absent(),
                Value<bool> viaReplyPath = const Value.absent(),
                Value<int?> status = const Value.absent(),
                Value<int?> serverTimeMs = const Value.absent(),
                Value<int?> answeredAt = const Value.absent(),
                Value<int?> pickedUpAt = const Value.absent(),
                Value<bool?> pickedUpBounded = const Value.absent(),
              }) => MessageWaysCompanion(
                id: id,
                conversationId: conversationId,
                messageId: messageId,
                attemptId: attemptId,
                way: way,
                handedOverAt: handedOverAt,
                entryId: entryId,
                stationIds: stationIds,
                mailboxId: mailboxId,
                hostId: hostId,
                endsAtHost: endsAtHost,
                asksReceipt: asksReceipt,
                viaReplyPath: viaReplyPath,
                status: status,
                serverTimeMs: serverTimeMs,
                answeredAt: answeredAt,
                pickedUpAt: pickedUpAt,
                pickedUpBounded: pickedUpBounded,
              ),
          createCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                required String conversationId,
                required String messageId,
                required String attemptId,
                required int way,
                required int handedOverAt,
                Value<String?> entryId = const Value.absent(),
                required String stationIds,
                required String mailboxId,
                Value<String?> hostId = const Value.absent(),
                Value<bool?> endsAtHost = const Value.absent(),
                required bool asksReceipt,
                required bool viaReplyPath,
                Value<int?> status = const Value.absent(),
                Value<int?> serverTimeMs = const Value.absent(),
                Value<int?> answeredAt = const Value.absent(),
                Value<int?> pickedUpAt = const Value.absent(),
                Value<bool?> pickedUpBounded = const Value.absent(),
              }) => MessageWaysCompanion.insert(
                id: id,
                conversationId: conversationId,
                messageId: messageId,
                attemptId: attemptId,
                way: way,
                handedOverAt: handedOverAt,
                entryId: entryId,
                stationIds: stationIds,
                mailboxId: mailboxId,
                hostId: hostId,
                endsAtHost: endsAtHost,
                asksReceipt: asksReceipt,
                viaReplyPath: viaReplyPath,
                status: status,
                serverTimeMs: serverTimeMs,
                answeredAt: answeredAt,
                pickedUpAt: pickedUpAt,
                pickedUpBounded: pickedUpBounded,
              ),
          withReferenceMapper: (p0) => p0
              .map((e) => (e.readTable(table), BaseReferences(db, table, e)))
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$MessageWaysTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $MessageWaysTable,
      MessageWayRow,
      $$MessageWaysTableFilterComposer,
      $$MessageWaysTableOrderingComposer,
      $$MessageWaysTableAnnotationComposer,
      $$MessageWaysTableCreateCompanionBuilder,
      $$MessageWaysTableUpdateCompanionBuilder,
      (
        MessageWayRow,
        BaseReferences<_$AppDatabase, $MessageWaysTable, MessageWayRow>,
      ),
      MessageWayRow,
      PrefetchHooks Function()
    >;

class $AppDatabaseManager {
  final _$AppDatabase _db;
  $AppDatabaseManager(this._db);
  $$UsersTableTableManager get users =>
      $$UsersTableTableManager(_db, _db.users);
  $$ChannelsTableTableManager get channels =>
      $$ChannelsTableTableManager(_db, _db.channels);
  $$MessagesTableTableManager get messages =>
      $$MessagesTableTableManager(_db, _db.messages);
  $$PeersTableTableManager get peers =>
      $$PeersTableTableManager(_db, _db.peers);
  $$OutboundHandlesTableTableManager get outboundHandles =>
      $$OutboundHandlesTableTableManager(_db, _db.outboundHandles);
  $$SessionTagsTableTableManager get sessionTags =>
      $$SessionTagsTableTableManager(_db, _db.sessionTags);
  $$NodeScoresTableTableManager get nodeScores =>
      $$NodeScoresTableTableManager(_db, _db.nodeScores);
  $$GroupChannelsTableTableManager get groupChannels =>
      $$GroupChannelsTableTableManager(_db, _db.groupChannels);
  $$GroupMembersTableTableManager get groupMembers =>
      $$GroupMembersTableTableManager(_db, _db.groupMembers);
  $$GroupPendingItemsTableTableManager get groupPendingItems =>
      $$GroupPendingItemsTableTableManager(_db, _db.groupPendingItems);
  $$GroupInvitesTableTableManager get groupInvites =>
      $$GroupInvitesTableTableManager(_db, _db.groupInvites);
  $$JoinAnswersTableTableManager get joinAnswers =>
      $$JoinAnswersTableTableManager(_db, _db.joinAnswers);
  $$MessageReceiptsTableTableManager get messageReceipts =>
      $$MessageReceiptsTableTableManager(_db, _db.messageReceipts);
  $$StoredPoliciesTableTableManager get storedPolicies =>
      $$StoredPoliciesTableTableManager(_db, _db.storedPolicies);
  $$KeyBundlesTableTableManager get keyBundles =>
      $$KeyBundlesTableTableManager(_db, _db.keyBundles);
  $$UnsentInvitesTableTableManager get unsentInvites =>
      $$UnsentInvitesTableTableManager(_db, _db.unsentInvites);
  $$ChatStatesTableTableManager get chatStates =>
      $$ChatStatesTableTableManager(_db, _db.chatStates);
  $$ContactSignsTableTableManager get contactSigns =>
      $$ContactSignsTableTableManager(_db, _db.contactSigns);
  $$PicturesTableTableManager get pictures =>
      $$PicturesTableTableManager(_db, _db.pictures);
  $$StoredPiecesTableTableManager get storedPieces =>
      $$StoredPiecesTableTableManager(_db, _db.storedPieces);
  $$ChainCountersTableTableManager get chainCounters =>
      $$ChainCountersTableTableManager(_db, _db.chainCounters);
  $$ReactionsTableTableManager get reactions =>
      $$ReactionsTableTableManager(_db, _db.reactions);
  $$MessageWaysTableTableManager get messageWays =>
      $$MessageWaysTableTableManager(_db, _db.messageWays);
}
