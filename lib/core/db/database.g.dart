// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'database.dart';

// ignore_for_file: type=lint
class $SettingsTable extends Settings with TableInfo<$SettingsTable, Setting> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $SettingsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _keyMeta = const VerificationMeta('key');
  @override
  late final GeneratedColumn<String> key = GeneratedColumn<String>(
    'key',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _valueMeta = const VerificationMeta('value');
  @override
  late final GeneratedColumn<String> value = GeneratedColumn<String>(
    'value',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [key, value];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'settings';
  @override
  VerificationContext validateIntegrity(Insertable<Setting> instance, {bool isInserting = false}) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('key')) {
      context.handle(_keyMeta, key.isAcceptableOrUnknown(data['key']!, _keyMeta));
    } else if (isInserting) {
      context.missing(_keyMeta);
    }
    if (data.containsKey('value')) {
      context.handle(_valueMeta, value.isAcceptableOrUnknown(data['value']!, _valueMeta));
    } else if (isInserting) {
      context.missing(_valueMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {key};
  @override
  Setting map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return Setting(
      key: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}key'])!,
      value: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}value'])!,
    );
  }

  @override
  $SettingsTable createAlias(String alias) {
    return $SettingsTable(attachedDatabase, alias);
  }
}

class Setting extends DataClass implements Insertable<Setting> {
  final String key;
  final String value;
  const Setting({required this.key, required this.value});
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['key'] = Variable<String>(key);
    map['value'] = Variable<String>(value);
    return map;
  }

  SettingsCompanion toCompanion(bool nullToAbsent) {
    return SettingsCompanion(key: Value(key), value: Value(value));
  }

  factory Setting.fromJson(Map<String, dynamic> json, {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return Setting(
      key: serializer.fromJson<String>(json['key']),
      value: serializer.fromJson<String>(json['value']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'key': serializer.toJson<String>(key),
      'value': serializer.toJson<String>(value),
    };
  }

  Setting copyWith({String? key, String? value}) => Setting(key: key ?? this.key, value: value ?? this.value);
  Setting copyWithCompanion(SettingsCompanion data) {
    return Setting(
      key: data.key.present ? data.key.value : this.key,
      value: data.value.present ? data.value.value : this.value,
    );
  }

  @override
  String toString() {
    return (StringBuffer('Setting(')
          ..write('key: $key, ')
          ..write('value: $value')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(key, value);
  @override
  bool operator ==(Object other) =>
      identical(this, other) || (other is Setting && other.key == this.key && other.value == this.value);
}

class SettingsCompanion extends UpdateCompanion<Setting> {
  final Value<String> key;
  final Value<String> value;
  final Value<int> rowid;
  const SettingsCompanion({
    this.key = const Value.absent(),
    this.value = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  SettingsCompanion.insert({required String key, required String value, this.rowid = const Value.absent()})
    : key = Value(key),
      value = Value(value);
  static Insertable<Setting> custom({
    Expression<String>? key,
    Expression<String>? value,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (key != null) 'key': key,
      if (value != null) 'value': value,
      if (rowid != null) 'rowid': rowid,
    });
  }

  SettingsCompanion copyWith({Value<String>? key, Value<String>? value, Value<int>? rowid}) {
    return SettingsCompanion(key: key ?? this.key, value: value ?? this.value, rowid: rowid ?? this.rowid);
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (key.present) {
      map['key'] = Variable<String>(key.value);
    }
    if (value.present) {
      map['value'] = Variable<String>(value.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('SettingsCompanion(')
          ..write('key: $key, ')
          ..write('value: $value, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $RuntimeStateTable extends RuntimeState with TableInfo<$RuntimeStateTable, RuntimeStateData> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $RuntimeStateTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _keyMeta = const VerificationMeta('key');
  @override
  late final GeneratedColumn<String> key = GeneratedColumn<String>(
    'key',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _valueMeta = const VerificationMeta('value');
  @override
  late final GeneratedColumn<String> value = GeneratedColumn<String>(
    'value',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [key, value];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'runtime_state';
  @override
  VerificationContext validateIntegrity(Insertable<RuntimeStateData> instance, {bool isInserting = false}) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('key')) {
      context.handle(_keyMeta, key.isAcceptableOrUnknown(data['key']!, _keyMeta));
    } else if (isInserting) {
      context.missing(_keyMeta);
    }
    if (data.containsKey('value')) {
      context.handle(_valueMeta, value.isAcceptableOrUnknown(data['value']!, _valueMeta));
    } else if (isInserting) {
      context.missing(_valueMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {key};
  @override
  RuntimeStateData map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return RuntimeStateData(
      key: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}key'])!,
      value: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}value'])!,
    );
  }

  @override
  $RuntimeStateTable createAlias(String alias) {
    return $RuntimeStateTable(attachedDatabase, alias);
  }
}

class RuntimeStateData extends DataClass implements Insertable<RuntimeStateData> {
  final String key;
  final String value;
  const RuntimeStateData({required this.key, required this.value});
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['key'] = Variable<String>(key);
    map['value'] = Variable<String>(value);
    return map;
  }

  RuntimeStateCompanion toCompanion(bool nullToAbsent) {
    return RuntimeStateCompanion(key: Value(key), value: Value(value));
  }

  factory RuntimeStateData.fromJson(Map<String, dynamic> json, {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return RuntimeStateData(
      key: serializer.fromJson<String>(json['key']),
      value: serializer.fromJson<String>(json['value']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'key': serializer.toJson<String>(key),
      'value': serializer.toJson<String>(value),
    };
  }

  RuntimeStateData copyWith({String? key, String? value}) =>
      RuntimeStateData(key: key ?? this.key, value: value ?? this.value);
  RuntimeStateData copyWithCompanion(RuntimeStateCompanion data) {
    return RuntimeStateData(
      key: data.key.present ? data.key.value : this.key,
      value: data.value.present ? data.value.value : this.value,
    );
  }

  @override
  String toString() {
    return (StringBuffer('RuntimeStateData(')
          ..write('key: $key, ')
          ..write('value: $value')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(key, value);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is RuntimeStateData && other.key == this.key && other.value == this.value);
}

class RuntimeStateCompanion extends UpdateCompanion<RuntimeStateData> {
  final Value<String> key;
  final Value<String> value;
  final Value<int> rowid;
  const RuntimeStateCompanion({
    this.key = const Value.absent(),
    this.value = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  RuntimeStateCompanion.insert({
    required String key,
    required String value,
    this.rowid = const Value.absent(),
  }) : key = Value(key),
       value = Value(value);
  static Insertable<RuntimeStateData> custom({
    Expression<String>? key,
    Expression<String>? value,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (key != null) 'key': key,
      if (value != null) 'value': value,
      if (rowid != null) 'rowid': rowid,
    });
  }

  RuntimeStateCompanion copyWith({Value<String>? key, Value<String>? value, Value<int>? rowid}) {
    return RuntimeStateCompanion(
      key: key ?? this.key,
      value: value ?? this.value,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (key.present) {
      map['key'] = Variable<String>(key.value);
    }
    if (value.present) {
      map['value'] = Variable<String>(value.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('RuntimeStateCompanion(')
          ..write('key: $key, ')
          ..write('value: $value, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $ApiCacheEntriesTable extends ApiCacheEntries with TableInfo<$ApiCacheEntriesTable, ApiCacheEntry> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $ApiCacheEntriesTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _keyMeta = const VerificationMeta('key');
  @override
  late final GeneratedColumn<String> key = GeneratedColumn<String>(
    'key',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _jsonMeta = const VerificationMeta('json');
  @override
  late final GeneratedColumn<String> json = GeneratedColumn<String>(
    'json',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _fetchedAtMeta = const VerificationMeta('fetchedAt');
  @override
  late final GeneratedColumn<DateTime> fetchedAt = GeneratedColumn<DateTime>(
    'fetched_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _etagMeta = const VerificationMeta('etag');
  @override
  late final GeneratedColumn<String> etag = GeneratedColumn<String>(
    'etag',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  @override
  List<GeneratedColumn> get $columns => [key, json, fetchedAt, etag];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'api_cache_entries';
  @override
  VerificationContext validateIntegrity(Insertable<ApiCacheEntry> instance, {bool isInserting = false}) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('key')) {
      context.handle(_keyMeta, key.isAcceptableOrUnknown(data['key']!, _keyMeta));
    } else if (isInserting) {
      context.missing(_keyMeta);
    }
    if (data.containsKey('json')) {
      context.handle(_jsonMeta, json.isAcceptableOrUnknown(data['json']!, _jsonMeta));
    } else if (isInserting) {
      context.missing(_jsonMeta);
    }
    if (data.containsKey('fetched_at')) {
      context.handle(_fetchedAtMeta, fetchedAt.isAcceptableOrUnknown(data['fetched_at']!, _fetchedAtMeta));
    } else if (isInserting) {
      context.missing(_fetchedAtMeta);
    }
    if (data.containsKey('etag')) {
      context.handle(_etagMeta, etag.isAcceptableOrUnknown(data['etag']!, _etagMeta));
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {key};
  @override
  ApiCacheEntry map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return ApiCacheEntry(
      key: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}key'])!,
      json: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}json'])!,
      fetchedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}fetched_at'],
      )!,
      etag: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}etag']),
    );
  }

  @override
  $ApiCacheEntriesTable createAlias(String alias) {
    return $ApiCacheEntriesTable(attachedDatabase, alias);
  }
}

class ApiCacheEntry extends DataClass implements Insertable<ApiCacheEntry> {
  final String key;
  final String json;
  final DateTime fetchedAt;

  /// The response's `ETag`, sent back as `If-None-Match` (REST reads, v9).
  final String? etag;
  const ApiCacheEntry({required this.key, required this.json, required this.fetchedAt, this.etag});
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['key'] = Variable<String>(key);
    map['json'] = Variable<String>(json);
    map['fetched_at'] = Variable<DateTime>(fetchedAt);
    if (!nullToAbsent || etag != null) {
      map['etag'] = Variable<String>(etag);
    }
    return map;
  }

  ApiCacheEntriesCompanion toCompanion(bool nullToAbsent) {
    return ApiCacheEntriesCompanion(
      key: Value(key),
      json: Value(json),
      fetchedAt: Value(fetchedAt),
      etag: etag == null && nullToAbsent ? const Value.absent() : Value(etag),
    );
  }

  factory ApiCacheEntry.fromJson(Map<String, dynamic> json, {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return ApiCacheEntry(
      key: serializer.fromJson<String>(json['key']),
      json: serializer.fromJson<String>(json['json']),
      fetchedAt: serializer.fromJson<DateTime>(json['fetchedAt']),
      etag: serializer.fromJson<String?>(json['etag']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'key': serializer.toJson<String>(key),
      'json': serializer.toJson<String>(json),
      'fetchedAt': serializer.toJson<DateTime>(fetchedAt),
      'etag': serializer.toJson<String?>(etag),
    };
  }

  ApiCacheEntry copyWith({
    String? key,
    String? json,
    DateTime? fetchedAt,
    Value<String?> etag = const Value.absent(),
  }) => ApiCacheEntry(
    key: key ?? this.key,
    json: json ?? this.json,
    fetchedAt: fetchedAt ?? this.fetchedAt,
    etag: etag.present ? etag.value : this.etag,
  );
  ApiCacheEntry copyWithCompanion(ApiCacheEntriesCompanion data) {
    return ApiCacheEntry(
      key: data.key.present ? data.key.value : this.key,
      json: data.json.present ? data.json.value : this.json,
      fetchedAt: data.fetchedAt.present ? data.fetchedAt.value : this.fetchedAt,
      etag: data.etag.present ? data.etag.value : this.etag,
    );
  }

  @override
  String toString() {
    return (StringBuffer('ApiCacheEntry(')
          ..write('key: $key, ')
          ..write('json: $json, ')
          ..write('fetchedAt: $fetchedAt, ')
          ..write('etag: $etag')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(key, json, fetchedAt, etag);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is ApiCacheEntry &&
          other.key == this.key &&
          other.json == this.json &&
          other.fetchedAt == this.fetchedAt &&
          other.etag == this.etag);
}

class ApiCacheEntriesCompanion extends UpdateCompanion<ApiCacheEntry> {
  final Value<String> key;
  final Value<String> json;
  final Value<DateTime> fetchedAt;
  final Value<String?> etag;
  final Value<int> rowid;
  const ApiCacheEntriesCompanion({
    this.key = const Value.absent(),
    this.json = const Value.absent(),
    this.fetchedAt = const Value.absent(),
    this.etag = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  ApiCacheEntriesCompanion.insert({
    required String key,
    required String json,
    required DateTime fetchedAt,
    this.etag = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : key = Value(key),
       json = Value(json),
       fetchedAt = Value(fetchedAt);
  static Insertable<ApiCacheEntry> custom({
    Expression<String>? key,
    Expression<String>? json,
    Expression<DateTime>? fetchedAt,
    Expression<String>? etag,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (key != null) 'key': key,
      if (json != null) 'json': json,
      if (fetchedAt != null) 'fetched_at': fetchedAt,
      if (etag != null) 'etag': etag,
      if (rowid != null) 'rowid': rowid,
    });
  }

  ApiCacheEntriesCompanion copyWith({
    Value<String>? key,
    Value<String>? json,
    Value<DateTime>? fetchedAt,
    Value<String?>? etag,
    Value<int>? rowid,
  }) {
    return ApiCacheEntriesCompanion(
      key: key ?? this.key,
      json: json ?? this.json,
      fetchedAt: fetchedAt ?? this.fetchedAt,
      etag: etag ?? this.etag,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (key.present) {
      map['key'] = Variable<String>(key.value);
    }
    if (json.present) {
      map['json'] = Variable<String>(json.value);
    }
    if (fetchedAt.present) {
      map['fetched_at'] = Variable<DateTime>(fetchedAt.value);
    }
    if (etag.present) {
      map['etag'] = Variable<String>(etag.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('ApiCacheEntriesCompanion(')
          ..write('key: $key, ')
          ..write('json: $json, ')
          ..write('fetchedAt: $fetchedAt, ')
          ..write('etag: $etag, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $OutboxEntriesTable extends OutboxEntries with TableInfo<$OutboxEntriesTable, OutboxEntry> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $OutboxEntriesTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _opTypeMeta = const VerificationMeta('opType');
  @override
  late final GeneratedColumn<String> opType = GeneratedColumn<String>(
    'op_type',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _payloadJsonMeta = const VerificationMeta('payloadJson');
  @override
  late final GeneratedColumn<String> payloadJson = GeneratedColumn<String>(
    'payload_json',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _attemptsMeta = const VerificationMeta('attempts');
  @override
  late final GeneratedColumn<int> attempts = GeneratedColumn<int>(
    'attempts',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _nextTryAtMeta = const VerificationMeta('nextTryAt');
  @override
  late final GeneratedColumn<DateTime> nextTryAt = GeneratedColumn<DateTime>(
    'next_try_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _lastErrorMeta = const VerificationMeta('lastError');
  @override
  late final GeneratedColumn<String> lastError = GeneratedColumn<String>(
    'last_error',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _lastErrorKindMeta = const VerificationMeta('lastErrorKind');
  @override
  late final GeneratedColumn<String> lastErrorKind = GeneratedColumn<String>(
    'last_error_kind',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _createdAtMeta = const VerificationMeta('createdAt');
  @override
  late final GeneratedColumn<DateTime> createdAt = GeneratedColumn<DateTime>(
    'created_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    opType,
    payloadJson,
    attempts,
    nextTryAt,
    lastError,
    lastErrorKind,
    createdAt,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'outbox';
  @override
  VerificationContext validateIntegrity(Insertable<OutboxEntry> instance, {bool isInserting = false}) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('op_type')) {
      context.handle(_opTypeMeta, opType.isAcceptableOrUnknown(data['op_type']!, _opTypeMeta));
    } else if (isInserting) {
      context.missing(_opTypeMeta);
    }
    if (data.containsKey('payload_json')) {
      context.handle(
        _payloadJsonMeta,
        payloadJson.isAcceptableOrUnknown(data['payload_json']!, _payloadJsonMeta),
      );
    } else if (isInserting) {
      context.missing(_payloadJsonMeta);
    }
    if (data.containsKey('attempts')) {
      context.handle(_attemptsMeta, attempts.isAcceptableOrUnknown(data['attempts']!, _attemptsMeta));
    }
    if (data.containsKey('next_try_at')) {
      context.handle(_nextTryAtMeta, nextTryAt.isAcceptableOrUnknown(data['next_try_at']!, _nextTryAtMeta));
    } else if (isInserting) {
      context.missing(_nextTryAtMeta);
    }
    if (data.containsKey('last_error')) {
      context.handle(_lastErrorMeta, lastError.isAcceptableOrUnknown(data['last_error']!, _lastErrorMeta));
    }
    if (data.containsKey('last_error_kind')) {
      context.handle(
        _lastErrorKindMeta,
        lastErrorKind.isAcceptableOrUnknown(data['last_error_kind']!, _lastErrorKindMeta),
      );
    }
    if (data.containsKey('created_at')) {
      context.handle(_createdAtMeta, createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta));
    } else if (isInserting) {
      context.missing(_createdAtMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  OutboxEntry map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return OutboxEntry(
      id: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}id'])!,
      opType: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}op_type'])!,
      payloadJson: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}payload_json'],
      )!,
      attempts: attachedDatabase.typeMapping.read(DriftSqlType.int, data['${effectivePrefix}attempts'])!,
      nextTryAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}next_try_at'],
      )!,
      lastError: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}last_error']),
      lastErrorKind: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}last_error_kind'],
      ),
      createdAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}created_at'],
      )!,
    );
  }

  @override
  $OutboxEntriesTable createAlias(String alias) {
    return $OutboxEntriesTable(attachedDatabase, alias);
  }
}

class OutboxEntry extends DataClass implements Insertable<OutboxEntry> {
  final String id;
  final String opType;
  final String payloadJson;
  final int attempts;
  final DateTime nextTryAt;
  final String? lastError;
  final String? lastErrorKind;
  final DateTime createdAt;
  const OutboxEntry({
    required this.id,
    required this.opType,
    required this.payloadJson,
    required this.attempts,
    required this.nextTryAt,
    this.lastError,
    this.lastErrorKind,
    required this.createdAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['op_type'] = Variable<String>(opType);
    map['payload_json'] = Variable<String>(payloadJson);
    map['attempts'] = Variable<int>(attempts);
    map['next_try_at'] = Variable<DateTime>(nextTryAt);
    if (!nullToAbsent || lastError != null) {
      map['last_error'] = Variable<String>(lastError);
    }
    if (!nullToAbsent || lastErrorKind != null) {
      map['last_error_kind'] = Variable<String>(lastErrorKind);
    }
    map['created_at'] = Variable<DateTime>(createdAt);
    return map;
  }

  OutboxEntriesCompanion toCompanion(bool nullToAbsent) {
    return OutboxEntriesCompanion(
      id: Value(id),
      opType: Value(opType),
      payloadJson: Value(payloadJson),
      attempts: Value(attempts),
      nextTryAt: Value(nextTryAt),
      lastError: lastError == null && nullToAbsent ? const Value.absent() : Value(lastError),
      lastErrorKind: lastErrorKind == null && nullToAbsent ? const Value.absent() : Value(lastErrorKind),
      createdAt: Value(createdAt),
    );
  }

  factory OutboxEntry.fromJson(Map<String, dynamic> json, {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return OutboxEntry(
      id: serializer.fromJson<String>(json['id']),
      opType: serializer.fromJson<String>(json['opType']),
      payloadJson: serializer.fromJson<String>(json['payloadJson']),
      attempts: serializer.fromJson<int>(json['attempts']),
      nextTryAt: serializer.fromJson<DateTime>(json['nextTryAt']),
      lastError: serializer.fromJson<String?>(json['lastError']),
      lastErrorKind: serializer.fromJson<String?>(json['lastErrorKind']),
      createdAt: serializer.fromJson<DateTime>(json['createdAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'opType': serializer.toJson<String>(opType),
      'payloadJson': serializer.toJson<String>(payloadJson),
      'attempts': serializer.toJson<int>(attempts),
      'nextTryAt': serializer.toJson<DateTime>(nextTryAt),
      'lastError': serializer.toJson<String?>(lastError),
      'lastErrorKind': serializer.toJson<String?>(lastErrorKind),
      'createdAt': serializer.toJson<DateTime>(createdAt),
    };
  }

  OutboxEntry copyWith({
    String? id,
    String? opType,
    String? payloadJson,
    int? attempts,
    DateTime? nextTryAt,
    Value<String?> lastError = const Value.absent(),
    Value<String?> lastErrorKind = const Value.absent(),
    DateTime? createdAt,
  }) => OutboxEntry(
    id: id ?? this.id,
    opType: opType ?? this.opType,
    payloadJson: payloadJson ?? this.payloadJson,
    attempts: attempts ?? this.attempts,
    nextTryAt: nextTryAt ?? this.nextTryAt,
    lastError: lastError.present ? lastError.value : this.lastError,
    lastErrorKind: lastErrorKind.present ? lastErrorKind.value : this.lastErrorKind,
    createdAt: createdAt ?? this.createdAt,
  );
  OutboxEntry copyWithCompanion(OutboxEntriesCompanion data) {
    return OutboxEntry(
      id: data.id.present ? data.id.value : this.id,
      opType: data.opType.present ? data.opType.value : this.opType,
      payloadJson: data.payloadJson.present ? data.payloadJson.value : this.payloadJson,
      attempts: data.attempts.present ? data.attempts.value : this.attempts,
      nextTryAt: data.nextTryAt.present ? data.nextTryAt.value : this.nextTryAt,
      lastError: data.lastError.present ? data.lastError.value : this.lastError,
      lastErrorKind: data.lastErrorKind.present ? data.lastErrorKind.value : this.lastErrorKind,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('OutboxEntry(')
          ..write('id: $id, ')
          ..write('opType: $opType, ')
          ..write('payloadJson: $payloadJson, ')
          ..write('attempts: $attempts, ')
          ..write('nextTryAt: $nextTryAt, ')
          ..write('lastError: $lastError, ')
          ..write('lastErrorKind: $lastErrorKind, ')
          ..write('createdAt: $createdAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode =>
      Object.hash(id, opType, payloadJson, attempts, nextTryAt, lastError, lastErrorKind, createdAt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is OutboxEntry &&
          other.id == this.id &&
          other.opType == this.opType &&
          other.payloadJson == this.payloadJson &&
          other.attempts == this.attempts &&
          other.nextTryAt == this.nextTryAt &&
          other.lastError == this.lastError &&
          other.lastErrorKind == this.lastErrorKind &&
          other.createdAt == this.createdAt);
}

class OutboxEntriesCompanion extends UpdateCompanion<OutboxEntry> {
  final Value<String> id;
  final Value<String> opType;
  final Value<String> payloadJson;
  final Value<int> attempts;
  final Value<DateTime> nextTryAt;
  final Value<String?> lastError;
  final Value<String?> lastErrorKind;
  final Value<DateTime> createdAt;
  final Value<int> rowid;
  const OutboxEntriesCompanion({
    this.id = const Value.absent(),
    this.opType = const Value.absent(),
    this.payloadJson = const Value.absent(),
    this.attempts = const Value.absent(),
    this.nextTryAt = const Value.absent(),
    this.lastError = const Value.absent(),
    this.lastErrorKind = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  OutboxEntriesCompanion.insert({
    required String id,
    required String opType,
    required String payloadJson,
    this.attempts = const Value.absent(),
    required DateTime nextTryAt,
    this.lastError = const Value.absent(),
    this.lastErrorKind = const Value.absent(),
    required DateTime createdAt,
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       opType = Value(opType),
       payloadJson = Value(payloadJson),
       nextTryAt = Value(nextTryAt),
       createdAt = Value(createdAt);
  static Insertable<OutboxEntry> custom({
    Expression<String>? id,
    Expression<String>? opType,
    Expression<String>? payloadJson,
    Expression<int>? attempts,
    Expression<DateTime>? nextTryAt,
    Expression<String>? lastError,
    Expression<String>? lastErrorKind,
    Expression<DateTime>? createdAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (opType != null) 'op_type': opType,
      if (payloadJson != null) 'payload_json': payloadJson,
      if (attempts != null) 'attempts': attempts,
      if (nextTryAt != null) 'next_try_at': nextTryAt,
      if (lastError != null) 'last_error': lastError,
      if (lastErrorKind != null) 'last_error_kind': lastErrorKind,
      if (createdAt != null) 'created_at': createdAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  OutboxEntriesCompanion copyWith({
    Value<String>? id,
    Value<String>? opType,
    Value<String>? payloadJson,
    Value<int>? attempts,
    Value<DateTime>? nextTryAt,
    Value<String?>? lastError,
    Value<String?>? lastErrorKind,
    Value<DateTime>? createdAt,
    Value<int>? rowid,
  }) {
    return OutboxEntriesCompanion(
      id: id ?? this.id,
      opType: opType ?? this.opType,
      payloadJson: payloadJson ?? this.payloadJson,
      attempts: attempts ?? this.attempts,
      nextTryAt: nextTryAt ?? this.nextTryAt,
      lastError: lastError ?? this.lastError,
      lastErrorKind: lastErrorKind ?? this.lastErrorKind,
      createdAt: createdAt ?? this.createdAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (opType.present) {
      map['op_type'] = Variable<String>(opType.value);
    }
    if (payloadJson.present) {
      map['payload_json'] = Variable<String>(payloadJson.value);
    }
    if (attempts.present) {
      map['attempts'] = Variable<int>(attempts.value);
    }
    if (nextTryAt.present) {
      map['next_try_at'] = Variable<DateTime>(nextTryAt.value);
    }
    if (lastError.present) {
      map['last_error'] = Variable<String>(lastError.value);
    }
    if (lastErrorKind.present) {
      map['last_error_kind'] = Variable<String>(lastErrorKind.value);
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
    return (StringBuffer('OutboxEntriesCompanion(')
          ..write('id: $id, ')
          ..write('opType: $opType, ')
          ..write('payloadJson: $payloadJson, ')
          ..write('attempts: $attempts, ')
          ..write('nextTryAt: $nextTryAt, ')
          ..write('lastError: $lastError, ')
          ..write('lastErrorKind: $lastErrorKind, ')
          ..write('createdAt: $createdAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $ServersTable extends Servers with TableInfo<$ServersTable, Server> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $ServersTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _projectIdMeta = const VerificationMeta('projectId');
  @override
  late final GeneratedColumn<String> projectId = GeneratedColumn<String>(
    'project_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _nameMeta = const VerificationMeta('name');
  @override
  late final GeneratedColumn<String> name = GeneratedColumn<String>(
    'name',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _envMeta = const VerificationMeta('env');
  @override
  late final GeneratedColumn<String> env = GeneratedColumn<String>(
    'env',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _hostMeta = const VerificationMeta('host');
  @override
  late final GeneratedColumn<String> host = GeneratedColumn<String>(
    'host',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _portMeta = const VerificationMeta('port');
  @override
  late final GeneratedColumn<int> port = GeneratedColumn<int>(
    'port',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(22),
  );
  static const VerificationMeta _userMeta = const VerificationMeta('user');
  @override
  late final GeneratedColumn<String> user = GeneratedColumn<String>(
    'user',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _authKindMeta = const VerificationMeta('authKind');
  @override
  late final GeneratedColumn<String> authKind = GeneratedColumn<String>(
    'auth_kind',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _vaultRefMeta = const VerificationMeta('vaultRef');
  @override
  late final GeneratedColumn<String> vaultRef = GeneratedColumn<String>(
    'vault_ref',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _hostKeyFpMeta = const VerificationMeta('hostKeyFp');
  @override
  late final GeneratedColumn<String> hostKeyFp = GeneratedColumn<String>(
    'host_key_fp',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _startupCommandMeta = const VerificationMeta('startupCommand');
  @override
  late final GeneratedColumn<String> startupCommand = GeneratedColumn<String>(
    'startup_command',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    projectId,
    name,
    env,
    host,
    port,
    user,
    authKind,
    vaultRef,
    hostKeyFp,
    startupCommand,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'servers';
  @override
  VerificationContext validateIntegrity(Insertable<Server> instance, {bool isInserting = false}) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('project_id')) {
      context.handle(_projectIdMeta, projectId.isAcceptableOrUnknown(data['project_id']!, _projectIdMeta));
    } else if (isInserting) {
      context.missing(_projectIdMeta);
    }
    if (data.containsKey('name')) {
      context.handle(_nameMeta, name.isAcceptableOrUnknown(data['name']!, _nameMeta));
    } else if (isInserting) {
      context.missing(_nameMeta);
    }
    if (data.containsKey('env')) {
      context.handle(_envMeta, env.isAcceptableOrUnknown(data['env']!, _envMeta));
    } else if (isInserting) {
      context.missing(_envMeta);
    }
    if (data.containsKey('host')) {
      context.handle(_hostMeta, host.isAcceptableOrUnknown(data['host']!, _hostMeta));
    } else if (isInserting) {
      context.missing(_hostMeta);
    }
    if (data.containsKey('port')) {
      context.handle(_portMeta, port.isAcceptableOrUnknown(data['port']!, _portMeta));
    }
    if (data.containsKey('user')) {
      context.handle(_userMeta, user.isAcceptableOrUnknown(data['user']!, _userMeta));
    } else if (isInserting) {
      context.missing(_userMeta);
    }
    if (data.containsKey('auth_kind')) {
      context.handle(_authKindMeta, authKind.isAcceptableOrUnknown(data['auth_kind']!, _authKindMeta));
    } else if (isInserting) {
      context.missing(_authKindMeta);
    }
    if (data.containsKey('vault_ref')) {
      context.handle(_vaultRefMeta, vaultRef.isAcceptableOrUnknown(data['vault_ref']!, _vaultRefMeta));
    } else if (isInserting) {
      context.missing(_vaultRefMeta);
    }
    if (data.containsKey('host_key_fp')) {
      context.handle(_hostKeyFpMeta, hostKeyFp.isAcceptableOrUnknown(data['host_key_fp']!, _hostKeyFpMeta));
    }
    if (data.containsKey('startup_command')) {
      context.handle(
        _startupCommandMeta,
        startupCommand.isAcceptableOrUnknown(data['startup_command']!, _startupCommandMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  Server map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return Server(
      id: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}id'])!,
      projectId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}project_id'],
      )!,
      name: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}name'])!,
      env: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}env'])!,
      host: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}host'])!,
      port: attachedDatabase.typeMapping.read(DriftSqlType.int, data['${effectivePrefix}port'])!,
      user: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}user'])!,
      authKind: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}auth_kind'])!,
      vaultRef: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}vault_ref'])!,
      hostKeyFp: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}host_key_fp'],
      ),
      startupCommand: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}startup_command'],
      ),
    );
  }

  @override
  $ServersTable createAlias(String alias) {
    return $ServersTable(attachedDatabase, alias);
  }
}

class Server extends DataClass implements Insertable<Server> {
  final String id;
  final String projectId;
  final String name;
  final String env;
  final String host;
  final int port;
  final String user;
  final String authKind;
  final String vaultRef;
  final String? hostKeyFp;
  final String? startupCommand;
  const Server({
    required this.id,
    required this.projectId,
    required this.name,
    required this.env,
    required this.host,
    required this.port,
    required this.user,
    required this.authKind,
    required this.vaultRef,
    this.hostKeyFp,
    this.startupCommand,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['project_id'] = Variable<String>(projectId);
    map['name'] = Variable<String>(name);
    map['env'] = Variable<String>(env);
    map['host'] = Variable<String>(host);
    map['port'] = Variable<int>(port);
    map['user'] = Variable<String>(user);
    map['auth_kind'] = Variable<String>(authKind);
    map['vault_ref'] = Variable<String>(vaultRef);
    if (!nullToAbsent || hostKeyFp != null) {
      map['host_key_fp'] = Variable<String>(hostKeyFp);
    }
    if (!nullToAbsent || startupCommand != null) {
      map['startup_command'] = Variable<String>(startupCommand);
    }
    return map;
  }

  ServersCompanion toCompanion(bool nullToAbsent) {
    return ServersCompanion(
      id: Value(id),
      projectId: Value(projectId),
      name: Value(name),
      env: Value(env),
      host: Value(host),
      port: Value(port),
      user: Value(user),
      authKind: Value(authKind),
      vaultRef: Value(vaultRef),
      hostKeyFp: hostKeyFp == null && nullToAbsent ? const Value.absent() : Value(hostKeyFp),
      startupCommand: startupCommand == null && nullToAbsent ? const Value.absent() : Value(startupCommand),
    );
  }

  factory Server.fromJson(Map<String, dynamic> json, {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return Server(
      id: serializer.fromJson<String>(json['id']),
      projectId: serializer.fromJson<String>(json['projectId']),
      name: serializer.fromJson<String>(json['name']),
      env: serializer.fromJson<String>(json['env']),
      host: serializer.fromJson<String>(json['host']),
      port: serializer.fromJson<int>(json['port']),
      user: serializer.fromJson<String>(json['user']),
      authKind: serializer.fromJson<String>(json['authKind']),
      vaultRef: serializer.fromJson<String>(json['vaultRef']),
      hostKeyFp: serializer.fromJson<String?>(json['hostKeyFp']),
      startupCommand: serializer.fromJson<String?>(json['startupCommand']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'projectId': serializer.toJson<String>(projectId),
      'name': serializer.toJson<String>(name),
      'env': serializer.toJson<String>(env),
      'host': serializer.toJson<String>(host),
      'port': serializer.toJson<int>(port),
      'user': serializer.toJson<String>(user),
      'authKind': serializer.toJson<String>(authKind),
      'vaultRef': serializer.toJson<String>(vaultRef),
      'hostKeyFp': serializer.toJson<String?>(hostKeyFp),
      'startupCommand': serializer.toJson<String?>(startupCommand),
    };
  }

  Server copyWith({
    String? id,
    String? projectId,
    String? name,
    String? env,
    String? host,
    int? port,
    String? user,
    String? authKind,
    String? vaultRef,
    Value<String?> hostKeyFp = const Value.absent(),
    Value<String?> startupCommand = const Value.absent(),
  }) => Server(
    id: id ?? this.id,
    projectId: projectId ?? this.projectId,
    name: name ?? this.name,
    env: env ?? this.env,
    host: host ?? this.host,
    port: port ?? this.port,
    user: user ?? this.user,
    authKind: authKind ?? this.authKind,
    vaultRef: vaultRef ?? this.vaultRef,
    hostKeyFp: hostKeyFp.present ? hostKeyFp.value : this.hostKeyFp,
    startupCommand: startupCommand.present ? startupCommand.value : this.startupCommand,
  );
  Server copyWithCompanion(ServersCompanion data) {
    return Server(
      id: data.id.present ? data.id.value : this.id,
      projectId: data.projectId.present ? data.projectId.value : this.projectId,
      name: data.name.present ? data.name.value : this.name,
      env: data.env.present ? data.env.value : this.env,
      host: data.host.present ? data.host.value : this.host,
      port: data.port.present ? data.port.value : this.port,
      user: data.user.present ? data.user.value : this.user,
      authKind: data.authKind.present ? data.authKind.value : this.authKind,
      vaultRef: data.vaultRef.present ? data.vaultRef.value : this.vaultRef,
      hostKeyFp: data.hostKeyFp.present ? data.hostKeyFp.value : this.hostKeyFp,
      startupCommand: data.startupCommand.present ? data.startupCommand.value : this.startupCommand,
    );
  }

  @override
  String toString() {
    return (StringBuffer('Server(')
          ..write('id: $id, ')
          ..write('projectId: $projectId, ')
          ..write('name: $name, ')
          ..write('env: $env, ')
          ..write('host: $host, ')
          ..write('port: $port, ')
          ..write('user: $user, ')
          ..write('authKind: $authKind, ')
          ..write('vaultRef: $vaultRef, ')
          ..write('hostKeyFp: $hostKeyFp, ')
          ..write('startupCommand: $startupCommand')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode =>
      Object.hash(id, projectId, name, env, host, port, user, authKind, vaultRef, hostKeyFp, startupCommand);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is Server &&
          other.id == this.id &&
          other.projectId == this.projectId &&
          other.name == this.name &&
          other.env == this.env &&
          other.host == this.host &&
          other.port == this.port &&
          other.user == this.user &&
          other.authKind == this.authKind &&
          other.vaultRef == this.vaultRef &&
          other.hostKeyFp == this.hostKeyFp &&
          other.startupCommand == this.startupCommand);
}

class ServersCompanion extends UpdateCompanion<Server> {
  final Value<String> id;
  final Value<String> projectId;
  final Value<String> name;
  final Value<String> env;
  final Value<String> host;
  final Value<int> port;
  final Value<String> user;
  final Value<String> authKind;
  final Value<String> vaultRef;
  final Value<String?> hostKeyFp;
  final Value<String?> startupCommand;
  final Value<int> rowid;
  const ServersCompanion({
    this.id = const Value.absent(),
    this.projectId = const Value.absent(),
    this.name = const Value.absent(),
    this.env = const Value.absent(),
    this.host = const Value.absent(),
    this.port = const Value.absent(),
    this.user = const Value.absent(),
    this.authKind = const Value.absent(),
    this.vaultRef = const Value.absent(),
    this.hostKeyFp = const Value.absent(),
    this.startupCommand = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  ServersCompanion.insert({
    required String id,
    required String projectId,
    required String name,
    required String env,
    required String host,
    this.port = const Value.absent(),
    required String user,
    required String authKind,
    required String vaultRef,
    this.hostKeyFp = const Value.absent(),
    this.startupCommand = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       projectId = Value(projectId),
       name = Value(name),
       env = Value(env),
       host = Value(host),
       user = Value(user),
       authKind = Value(authKind),
       vaultRef = Value(vaultRef);
  static Insertable<Server> custom({
    Expression<String>? id,
    Expression<String>? projectId,
    Expression<String>? name,
    Expression<String>? env,
    Expression<String>? host,
    Expression<int>? port,
    Expression<String>? user,
    Expression<String>? authKind,
    Expression<String>? vaultRef,
    Expression<String>? hostKeyFp,
    Expression<String>? startupCommand,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (projectId != null) 'project_id': projectId,
      if (name != null) 'name': name,
      if (env != null) 'env': env,
      if (host != null) 'host': host,
      if (port != null) 'port': port,
      if (user != null) 'user': user,
      if (authKind != null) 'auth_kind': authKind,
      if (vaultRef != null) 'vault_ref': vaultRef,
      if (hostKeyFp != null) 'host_key_fp': hostKeyFp,
      if (startupCommand != null) 'startup_command': startupCommand,
      if (rowid != null) 'rowid': rowid,
    });
  }

  ServersCompanion copyWith({
    Value<String>? id,
    Value<String>? projectId,
    Value<String>? name,
    Value<String>? env,
    Value<String>? host,
    Value<int>? port,
    Value<String>? user,
    Value<String>? authKind,
    Value<String>? vaultRef,
    Value<String?>? hostKeyFp,
    Value<String?>? startupCommand,
    Value<int>? rowid,
  }) {
    return ServersCompanion(
      id: id ?? this.id,
      projectId: projectId ?? this.projectId,
      name: name ?? this.name,
      env: env ?? this.env,
      host: host ?? this.host,
      port: port ?? this.port,
      user: user ?? this.user,
      authKind: authKind ?? this.authKind,
      vaultRef: vaultRef ?? this.vaultRef,
      hostKeyFp: hostKeyFp ?? this.hostKeyFp,
      startupCommand: startupCommand ?? this.startupCommand,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (projectId.present) {
      map['project_id'] = Variable<String>(projectId.value);
    }
    if (name.present) {
      map['name'] = Variable<String>(name.value);
    }
    if (env.present) {
      map['env'] = Variable<String>(env.value);
    }
    if (host.present) {
      map['host'] = Variable<String>(host.value);
    }
    if (port.present) {
      map['port'] = Variable<int>(port.value);
    }
    if (user.present) {
      map['user'] = Variable<String>(user.value);
    }
    if (authKind.present) {
      map['auth_kind'] = Variable<String>(authKind.value);
    }
    if (vaultRef.present) {
      map['vault_ref'] = Variable<String>(vaultRef.value);
    }
    if (hostKeyFp.present) {
      map['host_key_fp'] = Variable<String>(hostKeyFp.value);
    }
    if (startupCommand.present) {
      map['startup_command'] = Variable<String>(startupCommand.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('ServersCompanion(')
          ..write('id: $id, ')
          ..write('projectId: $projectId, ')
          ..write('name: $name, ')
          ..write('env: $env, ')
          ..write('host: $host, ')
          ..write('port: $port, ')
          ..write('user: $user, ')
          ..write('authKind: $authKind, ')
          ..write('vaultRef: $vaultRef, ')
          ..write('hostKeyFp: $hostKeyFp, ')
          ..write('startupCommand: $startupCommand, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $NoteRowsTable extends NoteRows with TableInfo<$NoteRowsTable, NoteRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $NoteRowsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _projectIdMeta = const VerificationMeta('projectId');
  @override
  late final GeneratedColumn<String> projectId = GeneratedColumn<String>(
    'project_id',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _titleMeta = const VerificationMeta('title');
  @override
  late final GeneratedColumn<String> title = GeneratedColumn<String>(
    'title',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant(''),
  );
  static const VerificationMeta _bodyMeta = const VerificationMeta('body');
  @override
  late final GeneratedColumn<String> body = GeneratedColumn<String>(
    'body',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant(''),
  );
  static const VerificationMeta _pinnedMeta = const VerificationMeta('pinned');
  @override
  late final GeneratedColumn<bool> pinned = GeneratedColumn<bool>(
    'pinned',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways('CHECK ("pinned" IN (0, 1))'),
    defaultValue: const Constant(false),
  );
  static const VerificationMeta _updatedAtMeta = const VerificationMeta('updatedAt');
  @override
  late final GeneratedColumn<DateTime> updatedAt = GeneratedColumn<DateTime>(
    'updated_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _deletedMeta = const VerificationMeta('deleted');
  @override
  late final GeneratedColumn<bool> deleted = GeneratedColumn<bool>(
    'deleted',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways('CHECK ("deleted" IN (0, 1))'),
    defaultValue: const Constant(false),
  );
  static const VerificationMeta _syncedHashMeta = const VerificationMeta('syncedHash');
  @override
  late final GeneratedColumn<String> syncedHash = GeneratedColumn<String>(
    'synced_hash',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  @override
  List<GeneratedColumn> get $columns => [id, projectId, title, body, pinned, updatedAt, deleted, syncedHash];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'notes';
  @override
  VerificationContext validateIntegrity(Insertable<NoteRow> instance, {bool isInserting = false}) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('project_id')) {
      context.handle(_projectIdMeta, projectId.isAcceptableOrUnknown(data['project_id']!, _projectIdMeta));
    }
    if (data.containsKey('title')) {
      context.handle(_titleMeta, title.isAcceptableOrUnknown(data['title']!, _titleMeta));
    }
    if (data.containsKey('body')) {
      context.handle(_bodyMeta, body.isAcceptableOrUnknown(data['body']!, _bodyMeta));
    }
    if (data.containsKey('pinned')) {
      context.handle(_pinnedMeta, pinned.isAcceptableOrUnknown(data['pinned']!, _pinnedMeta));
    }
    if (data.containsKey('updated_at')) {
      context.handle(_updatedAtMeta, updatedAt.isAcceptableOrUnknown(data['updated_at']!, _updatedAtMeta));
    } else if (isInserting) {
      context.missing(_updatedAtMeta);
    }
    if (data.containsKey('deleted')) {
      context.handle(_deletedMeta, deleted.isAcceptableOrUnknown(data['deleted']!, _deletedMeta));
    }
    if (data.containsKey('synced_hash')) {
      context.handle(
        _syncedHashMeta,
        syncedHash.isAcceptableOrUnknown(data['synced_hash']!, _syncedHashMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  NoteRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return NoteRow(
      id: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}id'])!,
      projectId: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}project_id']),
      title: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}title'])!,
      body: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}body'])!,
      pinned: attachedDatabase.typeMapping.read(DriftSqlType.bool, data['${effectivePrefix}pinned'])!,
      updatedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}updated_at'],
      )!,
      deleted: attachedDatabase.typeMapping.read(DriftSqlType.bool, data['${effectivePrefix}deleted'])!,
      syncedHash: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}synced_hash'],
      ),
    );
  }

  @override
  $NoteRowsTable createAlias(String alias) {
    return $NoteRowsTable(attachedDatabase, alias);
  }
}

class NoteRow extends DataClass implements Insertable<NoteRow> {
  final String id;
  final String? projectId;
  final String title;
  final String body;
  final bool pinned;
  final DateTime updatedAt;
  final bool deleted;
  final String? syncedHash;
  const NoteRow({
    required this.id,
    this.projectId,
    required this.title,
    required this.body,
    required this.pinned,
    required this.updatedAt,
    required this.deleted,
    this.syncedHash,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    if (!nullToAbsent || projectId != null) {
      map['project_id'] = Variable<String>(projectId);
    }
    map['title'] = Variable<String>(title);
    map['body'] = Variable<String>(body);
    map['pinned'] = Variable<bool>(pinned);
    map['updated_at'] = Variable<DateTime>(updatedAt);
    map['deleted'] = Variable<bool>(deleted);
    if (!nullToAbsent || syncedHash != null) {
      map['synced_hash'] = Variable<String>(syncedHash);
    }
    return map;
  }

  NoteRowsCompanion toCompanion(bool nullToAbsent) {
    return NoteRowsCompanion(
      id: Value(id),
      projectId: projectId == null && nullToAbsent ? const Value.absent() : Value(projectId),
      title: Value(title),
      body: Value(body),
      pinned: Value(pinned),
      updatedAt: Value(updatedAt),
      deleted: Value(deleted),
      syncedHash: syncedHash == null && nullToAbsent ? const Value.absent() : Value(syncedHash),
    );
  }

  factory NoteRow.fromJson(Map<String, dynamic> json, {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return NoteRow(
      id: serializer.fromJson<String>(json['id']),
      projectId: serializer.fromJson<String?>(json['projectId']),
      title: serializer.fromJson<String>(json['title']),
      body: serializer.fromJson<String>(json['body']),
      pinned: serializer.fromJson<bool>(json['pinned']),
      updatedAt: serializer.fromJson<DateTime>(json['updatedAt']),
      deleted: serializer.fromJson<bool>(json['deleted']),
      syncedHash: serializer.fromJson<String?>(json['syncedHash']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'projectId': serializer.toJson<String?>(projectId),
      'title': serializer.toJson<String>(title),
      'body': serializer.toJson<String>(body),
      'pinned': serializer.toJson<bool>(pinned),
      'updatedAt': serializer.toJson<DateTime>(updatedAt),
      'deleted': serializer.toJson<bool>(deleted),
      'syncedHash': serializer.toJson<String?>(syncedHash),
    };
  }

  NoteRow copyWith({
    String? id,
    Value<String?> projectId = const Value.absent(),
    String? title,
    String? body,
    bool? pinned,
    DateTime? updatedAt,
    bool? deleted,
    Value<String?> syncedHash = const Value.absent(),
  }) => NoteRow(
    id: id ?? this.id,
    projectId: projectId.present ? projectId.value : this.projectId,
    title: title ?? this.title,
    body: body ?? this.body,
    pinned: pinned ?? this.pinned,
    updatedAt: updatedAt ?? this.updatedAt,
    deleted: deleted ?? this.deleted,
    syncedHash: syncedHash.present ? syncedHash.value : this.syncedHash,
  );
  NoteRow copyWithCompanion(NoteRowsCompanion data) {
    return NoteRow(
      id: data.id.present ? data.id.value : this.id,
      projectId: data.projectId.present ? data.projectId.value : this.projectId,
      title: data.title.present ? data.title.value : this.title,
      body: data.body.present ? data.body.value : this.body,
      pinned: data.pinned.present ? data.pinned.value : this.pinned,
      updatedAt: data.updatedAt.present ? data.updatedAt.value : this.updatedAt,
      deleted: data.deleted.present ? data.deleted.value : this.deleted,
      syncedHash: data.syncedHash.present ? data.syncedHash.value : this.syncedHash,
    );
  }

  @override
  String toString() {
    return (StringBuffer('NoteRow(')
          ..write('id: $id, ')
          ..write('projectId: $projectId, ')
          ..write('title: $title, ')
          ..write('body: $body, ')
          ..write('pinned: $pinned, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('deleted: $deleted, ')
          ..write('syncedHash: $syncedHash')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(id, projectId, title, body, pinned, updatedAt, deleted, syncedHash);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is NoteRow &&
          other.id == this.id &&
          other.projectId == this.projectId &&
          other.title == this.title &&
          other.body == this.body &&
          other.pinned == this.pinned &&
          other.updatedAt == this.updatedAt &&
          other.deleted == this.deleted &&
          other.syncedHash == this.syncedHash);
}

class NoteRowsCompanion extends UpdateCompanion<NoteRow> {
  final Value<String> id;
  final Value<String?> projectId;
  final Value<String> title;
  final Value<String> body;
  final Value<bool> pinned;
  final Value<DateTime> updatedAt;
  final Value<bool> deleted;
  final Value<String?> syncedHash;
  final Value<int> rowid;
  const NoteRowsCompanion({
    this.id = const Value.absent(),
    this.projectId = const Value.absent(),
    this.title = const Value.absent(),
    this.body = const Value.absent(),
    this.pinned = const Value.absent(),
    this.updatedAt = const Value.absent(),
    this.deleted = const Value.absent(),
    this.syncedHash = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  NoteRowsCompanion.insert({
    required String id,
    this.projectId = const Value.absent(),
    this.title = const Value.absent(),
    this.body = const Value.absent(),
    this.pinned = const Value.absent(),
    required DateTime updatedAt,
    this.deleted = const Value.absent(),
    this.syncedHash = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       updatedAt = Value(updatedAt);
  static Insertable<NoteRow> custom({
    Expression<String>? id,
    Expression<String>? projectId,
    Expression<String>? title,
    Expression<String>? body,
    Expression<bool>? pinned,
    Expression<DateTime>? updatedAt,
    Expression<bool>? deleted,
    Expression<String>? syncedHash,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (projectId != null) 'project_id': projectId,
      if (title != null) 'title': title,
      if (body != null) 'body': body,
      if (pinned != null) 'pinned': pinned,
      if (updatedAt != null) 'updated_at': updatedAt,
      if (deleted != null) 'deleted': deleted,
      if (syncedHash != null) 'synced_hash': syncedHash,
      if (rowid != null) 'rowid': rowid,
    });
  }

  NoteRowsCompanion copyWith({
    Value<String>? id,
    Value<String?>? projectId,
    Value<String>? title,
    Value<String>? body,
    Value<bool>? pinned,
    Value<DateTime>? updatedAt,
    Value<bool>? deleted,
    Value<String?>? syncedHash,
    Value<int>? rowid,
  }) {
    return NoteRowsCompanion(
      id: id ?? this.id,
      projectId: projectId ?? this.projectId,
      title: title ?? this.title,
      body: body ?? this.body,
      pinned: pinned ?? this.pinned,
      updatedAt: updatedAt ?? this.updatedAt,
      deleted: deleted ?? this.deleted,
      syncedHash: syncedHash ?? this.syncedHash,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (projectId.present) {
      map['project_id'] = Variable<String>(projectId.value);
    }
    if (title.present) {
      map['title'] = Variable<String>(title.value);
    }
    if (body.present) {
      map['body'] = Variable<String>(body.value);
    }
    if (pinned.present) {
      map['pinned'] = Variable<bool>(pinned.value);
    }
    if (updatedAt.present) {
      map['updated_at'] = Variable<DateTime>(updatedAt.value);
    }
    if (deleted.present) {
      map['deleted'] = Variable<bool>(deleted.value);
    }
    if (syncedHash.present) {
      map['synced_hash'] = Variable<String>(syncedHash.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('NoteRowsCompanion(')
          ..write('id: $id, ')
          ..write('projectId: $projectId, ')
          ..write('title: $title, ')
          ..write('body: $body, ')
          ..write('pinned: $pinned, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('deleted: $deleted, ')
          ..write('syncedHash: $syncedHash, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $StickyRowsTable extends StickyRows with TableInfo<$StickyRowsTable, StickyRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $StickyRowsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _bodyMeta = const VerificationMeta('body');
  @override
  late final GeneratedColumn<String> body = GeneratedColumn<String>(
    'body',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant(''),
  );
  static const VerificationMeta _colorMeta = const VerificationMeta('color');
  @override
  late final GeneratedColumn<String> color = GeneratedColumn<String>(
    'color',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('yellow'),
  );
  static const VerificationMeta _projectIdMeta = const VerificationMeta('projectId');
  @override
  late final GeneratedColumn<String> projectId = GeneratedColumn<String>(
    'project_id',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _dueMeta = const VerificationMeta('due');
  @override
  late final GeneratedColumn<DateTime> due = GeneratedColumn<DateTime>(
    'due',
    aliasedName,
    true,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _positionMeta = const VerificationMeta('position');
  @override
  late final GeneratedColumn<int> position = GeneratedColumn<int>(
    'position',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _noteIdMeta = const VerificationMeta('noteId');
  @override
  late final GeneratedColumn<String> noteId = GeneratedColumn<String>(
    'note_id',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _updatedAtMeta = const VerificationMeta('updatedAt');
  @override
  late final GeneratedColumn<DateTime> updatedAt = GeneratedColumn<DateTime>(
    'updated_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _deletedMeta = const VerificationMeta('deleted');
  @override
  late final GeneratedColumn<bool> deleted = GeneratedColumn<bool>(
    'deleted',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways('CHECK ("deleted" IN (0, 1))'),
    defaultValue: const Constant(false),
  );
  static const VerificationMeta _syncedHashMeta = const VerificationMeta('syncedHash');
  @override
  late final GeneratedColumn<String> syncedHash = GeneratedColumn<String>(
    'synced_hash',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    body,
    color,
    projectId,
    due,
    position,
    noteId,
    updatedAt,
    deleted,
    syncedHash,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'stickies';
  @override
  VerificationContext validateIntegrity(Insertable<StickyRow> instance, {bool isInserting = false}) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('body')) {
      context.handle(_bodyMeta, body.isAcceptableOrUnknown(data['body']!, _bodyMeta));
    }
    if (data.containsKey('color')) {
      context.handle(_colorMeta, color.isAcceptableOrUnknown(data['color']!, _colorMeta));
    }
    if (data.containsKey('project_id')) {
      context.handle(_projectIdMeta, projectId.isAcceptableOrUnknown(data['project_id']!, _projectIdMeta));
    }
    if (data.containsKey('due')) {
      context.handle(_dueMeta, due.isAcceptableOrUnknown(data['due']!, _dueMeta));
    }
    if (data.containsKey('position')) {
      context.handle(_positionMeta, position.isAcceptableOrUnknown(data['position']!, _positionMeta));
    }
    if (data.containsKey('note_id')) {
      context.handle(_noteIdMeta, noteId.isAcceptableOrUnknown(data['note_id']!, _noteIdMeta));
    }
    if (data.containsKey('updated_at')) {
      context.handle(_updatedAtMeta, updatedAt.isAcceptableOrUnknown(data['updated_at']!, _updatedAtMeta));
    } else if (isInserting) {
      context.missing(_updatedAtMeta);
    }
    if (data.containsKey('deleted')) {
      context.handle(_deletedMeta, deleted.isAcceptableOrUnknown(data['deleted']!, _deletedMeta));
    }
    if (data.containsKey('synced_hash')) {
      context.handle(
        _syncedHashMeta,
        syncedHash.isAcceptableOrUnknown(data['synced_hash']!, _syncedHashMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  StickyRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return StickyRow(
      id: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}id'])!,
      body: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}body'])!,
      color: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}color'])!,
      projectId: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}project_id']),
      due: attachedDatabase.typeMapping.read(DriftSqlType.dateTime, data['${effectivePrefix}due']),
      position: attachedDatabase.typeMapping.read(DriftSqlType.int, data['${effectivePrefix}position'])!,
      noteId: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}note_id']),
      updatedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}updated_at'],
      )!,
      deleted: attachedDatabase.typeMapping.read(DriftSqlType.bool, data['${effectivePrefix}deleted'])!,
      syncedHash: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}synced_hash'],
      ),
    );
  }

  @override
  $StickyRowsTable createAlias(String alias) {
    return $StickyRowsTable(attachedDatabase, alias);
  }
}

class StickyRow extends DataClass implements Insertable<StickyRow> {
  final String id;
  final String body;
  final String color;
  final String? projectId;
  final DateTime? due;
  final int position;
  final String? noteId;
  final DateTime updatedAt;
  final bool deleted;
  final String? syncedHash;
  const StickyRow({
    required this.id,
    required this.body,
    required this.color,
    this.projectId,
    this.due,
    required this.position,
    this.noteId,
    required this.updatedAt,
    required this.deleted,
    this.syncedHash,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['body'] = Variable<String>(body);
    map['color'] = Variable<String>(color);
    if (!nullToAbsent || projectId != null) {
      map['project_id'] = Variable<String>(projectId);
    }
    if (!nullToAbsent || due != null) {
      map['due'] = Variable<DateTime>(due);
    }
    map['position'] = Variable<int>(position);
    if (!nullToAbsent || noteId != null) {
      map['note_id'] = Variable<String>(noteId);
    }
    map['updated_at'] = Variable<DateTime>(updatedAt);
    map['deleted'] = Variable<bool>(deleted);
    if (!nullToAbsent || syncedHash != null) {
      map['synced_hash'] = Variable<String>(syncedHash);
    }
    return map;
  }

  StickyRowsCompanion toCompanion(bool nullToAbsent) {
    return StickyRowsCompanion(
      id: Value(id),
      body: Value(body),
      color: Value(color),
      projectId: projectId == null && nullToAbsent ? const Value.absent() : Value(projectId),
      due: due == null && nullToAbsent ? const Value.absent() : Value(due),
      position: Value(position),
      noteId: noteId == null && nullToAbsent ? const Value.absent() : Value(noteId),
      updatedAt: Value(updatedAt),
      deleted: Value(deleted),
      syncedHash: syncedHash == null && nullToAbsent ? const Value.absent() : Value(syncedHash),
    );
  }

  factory StickyRow.fromJson(Map<String, dynamic> json, {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return StickyRow(
      id: serializer.fromJson<String>(json['id']),
      body: serializer.fromJson<String>(json['body']),
      color: serializer.fromJson<String>(json['color']),
      projectId: serializer.fromJson<String?>(json['projectId']),
      due: serializer.fromJson<DateTime?>(json['due']),
      position: serializer.fromJson<int>(json['position']),
      noteId: serializer.fromJson<String?>(json['noteId']),
      updatedAt: serializer.fromJson<DateTime>(json['updatedAt']),
      deleted: serializer.fromJson<bool>(json['deleted']),
      syncedHash: serializer.fromJson<String?>(json['syncedHash']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'body': serializer.toJson<String>(body),
      'color': serializer.toJson<String>(color),
      'projectId': serializer.toJson<String?>(projectId),
      'due': serializer.toJson<DateTime?>(due),
      'position': serializer.toJson<int>(position),
      'noteId': serializer.toJson<String?>(noteId),
      'updatedAt': serializer.toJson<DateTime>(updatedAt),
      'deleted': serializer.toJson<bool>(deleted),
      'syncedHash': serializer.toJson<String?>(syncedHash),
    };
  }

  StickyRow copyWith({
    String? id,
    String? body,
    String? color,
    Value<String?> projectId = const Value.absent(),
    Value<DateTime?> due = const Value.absent(),
    int? position,
    Value<String?> noteId = const Value.absent(),
    DateTime? updatedAt,
    bool? deleted,
    Value<String?> syncedHash = const Value.absent(),
  }) => StickyRow(
    id: id ?? this.id,
    body: body ?? this.body,
    color: color ?? this.color,
    projectId: projectId.present ? projectId.value : this.projectId,
    due: due.present ? due.value : this.due,
    position: position ?? this.position,
    noteId: noteId.present ? noteId.value : this.noteId,
    updatedAt: updatedAt ?? this.updatedAt,
    deleted: deleted ?? this.deleted,
    syncedHash: syncedHash.present ? syncedHash.value : this.syncedHash,
  );
  StickyRow copyWithCompanion(StickyRowsCompanion data) {
    return StickyRow(
      id: data.id.present ? data.id.value : this.id,
      body: data.body.present ? data.body.value : this.body,
      color: data.color.present ? data.color.value : this.color,
      projectId: data.projectId.present ? data.projectId.value : this.projectId,
      due: data.due.present ? data.due.value : this.due,
      position: data.position.present ? data.position.value : this.position,
      noteId: data.noteId.present ? data.noteId.value : this.noteId,
      updatedAt: data.updatedAt.present ? data.updatedAt.value : this.updatedAt,
      deleted: data.deleted.present ? data.deleted.value : this.deleted,
      syncedHash: data.syncedHash.present ? data.syncedHash.value : this.syncedHash,
    );
  }

  @override
  String toString() {
    return (StringBuffer('StickyRow(')
          ..write('id: $id, ')
          ..write('body: $body, ')
          ..write('color: $color, ')
          ..write('projectId: $projectId, ')
          ..write('due: $due, ')
          ..write('position: $position, ')
          ..write('noteId: $noteId, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('deleted: $deleted, ')
          ..write('syncedHash: $syncedHash')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode =>
      Object.hash(id, body, color, projectId, due, position, noteId, updatedAt, deleted, syncedHash);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is StickyRow &&
          other.id == this.id &&
          other.body == this.body &&
          other.color == this.color &&
          other.projectId == this.projectId &&
          other.due == this.due &&
          other.position == this.position &&
          other.noteId == this.noteId &&
          other.updatedAt == this.updatedAt &&
          other.deleted == this.deleted &&
          other.syncedHash == this.syncedHash);
}

class StickyRowsCompanion extends UpdateCompanion<StickyRow> {
  final Value<String> id;
  final Value<String> body;
  final Value<String> color;
  final Value<String?> projectId;
  final Value<DateTime?> due;
  final Value<int> position;
  final Value<String?> noteId;
  final Value<DateTime> updatedAt;
  final Value<bool> deleted;
  final Value<String?> syncedHash;
  final Value<int> rowid;
  const StickyRowsCompanion({
    this.id = const Value.absent(),
    this.body = const Value.absent(),
    this.color = const Value.absent(),
    this.projectId = const Value.absent(),
    this.due = const Value.absent(),
    this.position = const Value.absent(),
    this.noteId = const Value.absent(),
    this.updatedAt = const Value.absent(),
    this.deleted = const Value.absent(),
    this.syncedHash = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  StickyRowsCompanion.insert({
    required String id,
    this.body = const Value.absent(),
    this.color = const Value.absent(),
    this.projectId = const Value.absent(),
    this.due = const Value.absent(),
    this.position = const Value.absent(),
    this.noteId = const Value.absent(),
    required DateTime updatedAt,
    this.deleted = const Value.absent(),
    this.syncedHash = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       updatedAt = Value(updatedAt);
  static Insertable<StickyRow> custom({
    Expression<String>? id,
    Expression<String>? body,
    Expression<String>? color,
    Expression<String>? projectId,
    Expression<DateTime>? due,
    Expression<int>? position,
    Expression<String>? noteId,
    Expression<DateTime>? updatedAt,
    Expression<bool>? deleted,
    Expression<String>? syncedHash,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (body != null) 'body': body,
      if (color != null) 'color': color,
      if (projectId != null) 'project_id': projectId,
      if (due != null) 'due': due,
      if (position != null) 'position': position,
      if (noteId != null) 'note_id': noteId,
      if (updatedAt != null) 'updated_at': updatedAt,
      if (deleted != null) 'deleted': deleted,
      if (syncedHash != null) 'synced_hash': syncedHash,
      if (rowid != null) 'rowid': rowid,
    });
  }

  StickyRowsCompanion copyWith({
    Value<String>? id,
    Value<String>? body,
    Value<String>? color,
    Value<String?>? projectId,
    Value<DateTime?>? due,
    Value<int>? position,
    Value<String?>? noteId,
    Value<DateTime>? updatedAt,
    Value<bool>? deleted,
    Value<String?>? syncedHash,
    Value<int>? rowid,
  }) {
    return StickyRowsCompanion(
      id: id ?? this.id,
      body: body ?? this.body,
      color: color ?? this.color,
      projectId: projectId ?? this.projectId,
      due: due ?? this.due,
      position: position ?? this.position,
      noteId: noteId ?? this.noteId,
      updatedAt: updatedAt ?? this.updatedAt,
      deleted: deleted ?? this.deleted,
      syncedHash: syncedHash ?? this.syncedHash,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (body.present) {
      map['body'] = Variable<String>(body.value);
    }
    if (color.present) {
      map['color'] = Variable<String>(color.value);
    }
    if (projectId.present) {
      map['project_id'] = Variable<String>(projectId.value);
    }
    if (due.present) {
      map['due'] = Variable<DateTime>(due.value);
    }
    if (position.present) {
      map['position'] = Variable<int>(position.value);
    }
    if (noteId.present) {
      map['note_id'] = Variable<String>(noteId.value);
    }
    if (updatedAt.present) {
      map['updated_at'] = Variable<DateTime>(updatedAt.value);
    }
    if (deleted.present) {
      map['deleted'] = Variable<bool>(deleted.value);
    }
    if (syncedHash.present) {
      map['synced_hash'] = Variable<String>(syncedHash.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('StickyRowsCompanion(')
          ..write('id: $id, ')
          ..write('body: $body, ')
          ..write('color: $color, ')
          ..write('projectId: $projectId, ')
          ..write('due: $due, ')
          ..write('position: $position, ')
          ..write('noteId: $noteId, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('deleted: $deleted, ')
          ..write('syncedHash: $syncedHash, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $TodoRowsTable extends TodoRows with TableInfo<$TodoRowsTable, TodoRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $TodoRowsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _projectIdMeta = const VerificationMeta('projectId');
  @override
  late final GeneratedColumn<String> projectId = GeneratedColumn<String>(
    'project_id',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _titleMeta = const VerificationMeta('title');
  @override
  late final GeneratedColumn<String> title = GeneratedColumn<String>(
    'title',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant(''),
  );
  static const VerificationMeta _doneMeta = const VerificationMeta('done');
  @override
  late final GeneratedColumn<bool> done = GeneratedColumn<bool>(
    'done',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways('CHECK ("done" IN (0, 1))'),
    defaultValue: const Constant(false),
  );
  static const VerificationMeta _doneAtMeta = const VerificationMeta('doneAt');
  @override
  late final GeneratedColumn<DateTime> doneAt = GeneratedColumn<DateTime>(
    'done_at',
    aliasedName,
    true,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _dueMeta = const VerificationMeta('due');
  @override
  late final GeneratedColumn<DateTime> due = GeneratedColumn<DateTime>(
    'due',
    aliasedName,
    true,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _createdAtMeta = const VerificationMeta('createdAt');
  @override
  late final GeneratedColumn<DateTime> createdAt = GeneratedColumn<DateTime>(
    'created_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _updatedAtMeta = const VerificationMeta('updatedAt');
  @override
  late final GeneratedColumn<DateTime> updatedAt = GeneratedColumn<DateTime>(
    'updated_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _deletedMeta = const VerificationMeta('deleted');
  @override
  late final GeneratedColumn<bool> deleted = GeneratedColumn<bool>(
    'deleted',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways('CHECK ("deleted" IN (0, 1))'),
    defaultValue: const Constant(false),
  );
  static const VerificationMeta _syncedHashMeta = const VerificationMeta('syncedHash');
  @override
  late final GeneratedColumn<String> syncedHash = GeneratedColumn<String>(
    'synced_hash',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    projectId,
    title,
    done,
    doneAt,
    due,
    createdAt,
    updatedAt,
    deleted,
    syncedHash,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'todos';
  @override
  VerificationContext validateIntegrity(Insertable<TodoRow> instance, {bool isInserting = false}) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('project_id')) {
      context.handle(_projectIdMeta, projectId.isAcceptableOrUnknown(data['project_id']!, _projectIdMeta));
    }
    if (data.containsKey('title')) {
      context.handle(_titleMeta, title.isAcceptableOrUnknown(data['title']!, _titleMeta));
    }
    if (data.containsKey('done')) {
      context.handle(_doneMeta, done.isAcceptableOrUnknown(data['done']!, _doneMeta));
    }
    if (data.containsKey('done_at')) {
      context.handle(_doneAtMeta, doneAt.isAcceptableOrUnknown(data['done_at']!, _doneAtMeta));
    }
    if (data.containsKey('due')) {
      context.handle(_dueMeta, due.isAcceptableOrUnknown(data['due']!, _dueMeta));
    }
    if (data.containsKey('created_at')) {
      context.handle(_createdAtMeta, createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta));
    } else if (isInserting) {
      context.missing(_createdAtMeta);
    }
    if (data.containsKey('updated_at')) {
      context.handle(_updatedAtMeta, updatedAt.isAcceptableOrUnknown(data['updated_at']!, _updatedAtMeta));
    } else if (isInserting) {
      context.missing(_updatedAtMeta);
    }
    if (data.containsKey('deleted')) {
      context.handle(_deletedMeta, deleted.isAcceptableOrUnknown(data['deleted']!, _deletedMeta));
    }
    if (data.containsKey('synced_hash')) {
      context.handle(
        _syncedHashMeta,
        syncedHash.isAcceptableOrUnknown(data['synced_hash']!, _syncedHashMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  TodoRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return TodoRow(
      id: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}id'])!,
      projectId: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}project_id']),
      title: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}title'])!,
      done: attachedDatabase.typeMapping.read(DriftSqlType.bool, data['${effectivePrefix}done'])!,
      doneAt: attachedDatabase.typeMapping.read(DriftSqlType.dateTime, data['${effectivePrefix}done_at']),
      due: attachedDatabase.typeMapping.read(DriftSqlType.dateTime, data['${effectivePrefix}due']),
      createdAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}created_at'],
      )!,
      updatedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}updated_at'],
      )!,
      deleted: attachedDatabase.typeMapping.read(DriftSqlType.bool, data['${effectivePrefix}deleted'])!,
      syncedHash: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}synced_hash'],
      ),
    );
  }

  @override
  $TodoRowsTable createAlias(String alias) {
    return $TodoRowsTable(attachedDatabase, alias);
  }
}

class TodoRow extends DataClass implements Insertable<TodoRow> {
  final String id;
  final String? projectId;
  final String title;
  final bool done;
  final DateTime? doneAt;
  final DateTime? due;
  final DateTime createdAt;
  final DateTime updatedAt;
  final bool deleted;
  final String? syncedHash;
  const TodoRow({
    required this.id,
    this.projectId,
    required this.title,
    required this.done,
    this.doneAt,
    this.due,
    required this.createdAt,
    required this.updatedAt,
    required this.deleted,
    this.syncedHash,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    if (!nullToAbsent || projectId != null) {
      map['project_id'] = Variable<String>(projectId);
    }
    map['title'] = Variable<String>(title);
    map['done'] = Variable<bool>(done);
    if (!nullToAbsent || doneAt != null) {
      map['done_at'] = Variable<DateTime>(doneAt);
    }
    if (!nullToAbsent || due != null) {
      map['due'] = Variable<DateTime>(due);
    }
    map['created_at'] = Variable<DateTime>(createdAt);
    map['updated_at'] = Variable<DateTime>(updatedAt);
    map['deleted'] = Variable<bool>(deleted);
    if (!nullToAbsent || syncedHash != null) {
      map['synced_hash'] = Variable<String>(syncedHash);
    }
    return map;
  }

  TodoRowsCompanion toCompanion(bool nullToAbsent) {
    return TodoRowsCompanion(
      id: Value(id),
      projectId: projectId == null && nullToAbsent ? const Value.absent() : Value(projectId),
      title: Value(title),
      done: Value(done),
      doneAt: doneAt == null && nullToAbsent ? const Value.absent() : Value(doneAt),
      due: due == null && nullToAbsent ? const Value.absent() : Value(due),
      createdAt: Value(createdAt),
      updatedAt: Value(updatedAt),
      deleted: Value(deleted),
      syncedHash: syncedHash == null && nullToAbsent ? const Value.absent() : Value(syncedHash),
    );
  }

  factory TodoRow.fromJson(Map<String, dynamic> json, {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return TodoRow(
      id: serializer.fromJson<String>(json['id']),
      projectId: serializer.fromJson<String?>(json['projectId']),
      title: serializer.fromJson<String>(json['title']),
      done: serializer.fromJson<bool>(json['done']),
      doneAt: serializer.fromJson<DateTime?>(json['doneAt']),
      due: serializer.fromJson<DateTime?>(json['due']),
      createdAt: serializer.fromJson<DateTime>(json['createdAt']),
      updatedAt: serializer.fromJson<DateTime>(json['updatedAt']),
      deleted: serializer.fromJson<bool>(json['deleted']),
      syncedHash: serializer.fromJson<String?>(json['syncedHash']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'projectId': serializer.toJson<String?>(projectId),
      'title': serializer.toJson<String>(title),
      'done': serializer.toJson<bool>(done),
      'doneAt': serializer.toJson<DateTime?>(doneAt),
      'due': serializer.toJson<DateTime?>(due),
      'createdAt': serializer.toJson<DateTime>(createdAt),
      'updatedAt': serializer.toJson<DateTime>(updatedAt),
      'deleted': serializer.toJson<bool>(deleted),
      'syncedHash': serializer.toJson<String?>(syncedHash),
    };
  }

  TodoRow copyWith({
    String? id,
    Value<String?> projectId = const Value.absent(),
    String? title,
    bool? done,
    Value<DateTime?> doneAt = const Value.absent(),
    Value<DateTime?> due = const Value.absent(),
    DateTime? createdAt,
    DateTime? updatedAt,
    bool? deleted,
    Value<String?> syncedHash = const Value.absent(),
  }) => TodoRow(
    id: id ?? this.id,
    projectId: projectId.present ? projectId.value : this.projectId,
    title: title ?? this.title,
    done: done ?? this.done,
    doneAt: doneAt.present ? doneAt.value : this.doneAt,
    due: due.present ? due.value : this.due,
    createdAt: createdAt ?? this.createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
    deleted: deleted ?? this.deleted,
    syncedHash: syncedHash.present ? syncedHash.value : this.syncedHash,
  );
  TodoRow copyWithCompanion(TodoRowsCompanion data) {
    return TodoRow(
      id: data.id.present ? data.id.value : this.id,
      projectId: data.projectId.present ? data.projectId.value : this.projectId,
      title: data.title.present ? data.title.value : this.title,
      done: data.done.present ? data.done.value : this.done,
      doneAt: data.doneAt.present ? data.doneAt.value : this.doneAt,
      due: data.due.present ? data.due.value : this.due,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
      updatedAt: data.updatedAt.present ? data.updatedAt.value : this.updatedAt,
      deleted: data.deleted.present ? data.deleted.value : this.deleted,
      syncedHash: data.syncedHash.present ? data.syncedHash.value : this.syncedHash,
    );
  }

  @override
  String toString() {
    return (StringBuffer('TodoRow(')
          ..write('id: $id, ')
          ..write('projectId: $projectId, ')
          ..write('title: $title, ')
          ..write('done: $done, ')
          ..write('doneAt: $doneAt, ')
          ..write('due: $due, ')
          ..write('createdAt: $createdAt, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('deleted: $deleted, ')
          ..write('syncedHash: $syncedHash')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode =>
      Object.hash(id, projectId, title, done, doneAt, due, createdAt, updatedAt, deleted, syncedHash);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is TodoRow &&
          other.id == this.id &&
          other.projectId == this.projectId &&
          other.title == this.title &&
          other.done == this.done &&
          other.doneAt == this.doneAt &&
          other.due == this.due &&
          other.createdAt == this.createdAt &&
          other.updatedAt == this.updatedAt &&
          other.deleted == this.deleted &&
          other.syncedHash == this.syncedHash);
}

class TodoRowsCompanion extends UpdateCompanion<TodoRow> {
  final Value<String> id;
  final Value<String?> projectId;
  final Value<String> title;
  final Value<bool> done;
  final Value<DateTime?> doneAt;
  final Value<DateTime?> due;
  final Value<DateTime> createdAt;
  final Value<DateTime> updatedAt;
  final Value<bool> deleted;
  final Value<String?> syncedHash;
  final Value<int> rowid;
  const TodoRowsCompanion({
    this.id = const Value.absent(),
    this.projectId = const Value.absent(),
    this.title = const Value.absent(),
    this.done = const Value.absent(),
    this.doneAt = const Value.absent(),
    this.due = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.updatedAt = const Value.absent(),
    this.deleted = const Value.absent(),
    this.syncedHash = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  TodoRowsCompanion.insert({
    required String id,
    this.projectId = const Value.absent(),
    this.title = const Value.absent(),
    this.done = const Value.absent(),
    this.doneAt = const Value.absent(),
    this.due = const Value.absent(),
    required DateTime createdAt,
    required DateTime updatedAt,
    this.deleted = const Value.absent(),
    this.syncedHash = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       createdAt = Value(createdAt),
       updatedAt = Value(updatedAt);
  static Insertable<TodoRow> custom({
    Expression<String>? id,
    Expression<String>? projectId,
    Expression<String>? title,
    Expression<bool>? done,
    Expression<DateTime>? doneAt,
    Expression<DateTime>? due,
    Expression<DateTime>? createdAt,
    Expression<DateTime>? updatedAt,
    Expression<bool>? deleted,
    Expression<String>? syncedHash,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (projectId != null) 'project_id': projectId,
      if (title != null) 'title': title,
      if (done != null) 'done': done,
      if (doneAt != null) 'done_at': doneAt,
      if (due != null) 'due': due,
      if (createdAt != null) 'created_at': createdAt,
      if (updatedAt != null) 'updated_at': updatedAt,
      if (deleted != null) 'deleted': deleted,
      if (syncedHash != null) 'synced_hash': syncedHash,
      if (rowid != null) 'rowid': rowid,
    });
  }

  TodoRowsCompanion copyWith({
    Value<String>? id,
    Value<String?>? projectId,
    Value<String>? title,
    Value<bool>? done,
    Value<DateTime?>? doneAt,
    Value<DateTime?>? due,
    Value<DateTime>? createdAt,
    Value<DateTime>? updatedAt,
    Value<bool>? deleted,
    Value<String?>? syncedHash,
    Value<int>? rowid,
  }) {
    return TodoRowsCompanion(
      id: id ?? this.id,
      projectId: projectId ?? this.projectId,
      title: title ?? this.title,
      done: done ?? this.done,
      doneAt: doneAt ?? this.doneAt,
      due: due ?? this.due,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      deleted: deleted ?? this.deleted,
      syncedHash: syncedHash ?? this.syncedHash,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (projectId.present) {
      map['project_id'] = Variable<String>(projectId.value);
    }
    if (title.present) {
      map['title'] = Variable<String>(title.value);
    }
    if (done.present) {
      map['done'] = Variable<bool>(done.value);
    }
    if (doneAt.present) {
      map['done_at'] = Variable<DateTime>(doneAt.value);
    }
    if (due.present) {
      map['due'] = Variable<DateTime>(due.value);
    }
    if (createdAt.present) {
      map['created_at'] = Variable<DateTime>(createdAt.value);
    }
    if (updatedAt.present) {
      map['updated_at'] = Variable<DateTime>(updatedAt.value);
    }
    if (deleted.present) {
      map['deleted'] = Variable<bool>(deleted.value);
    }
    if (syncedHash.present) {
      map['synced_hash'] = Variable<String>(syncedHash.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('TodoRowsCompanion(')
          ..write('id: $id, ')
          ..write('projectId: $projectId, ')
          ..write('title: $title, ')
          ..write('done: $done, ')
          ..write('doneAt: $doneAt, ')
          ..write('due: $due, ')
          ..write('createdAt: $createdAt, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('deleted: $deleted, ')
          ..write('syncedHash: $syncedHash, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $NotificationRowsTable extends NotificationRows
    with TableInfo<$NotificationRowsTable, NotificationRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $NotificationRowsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _categoryMeta = const VerificationMeta('category');
  @override
  late final GeneratedColumn<String> category = GeneratedColumn<String>(
    'category',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _titleMeta = const VerificationMeta('title');
  @override
  late final GeneratedColumn<String> title = GeneratedColumn<String>(
    'title',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _bodyMeta = const VerificationMeta('body');
  @override
  late final GeneratedColumn<String> body = GeneratedColumn<String>(
    'body',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant(''),
  );
  static const VerificationMeta _atMeta = const VerificationMeta('at');
  @override
  late final GeneratedColumn<DateTime> at = GeneratedColumn<DateTime>(
    'at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _readMeta = const VerificationMeta('read');
  @override
  late final GeneratedColumn<bool> read = GeneratedColumn<bool>(
    'read',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways('CHECK ("read" IN (0, 1))'),
    defaultValue: const Constant(false),
  );
  static const VerificationMeta _actionsJsonMeta = const VerificationMeta('actionsJson');
  @override
  late final GeneratedColumn<String> actionsJson = GeneratedColumn<String>(
    'actions_json',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('[]'),
  );
  static const VerificationMeta _projectIdMeta = const VerificationMeta('projectId');
  @override
  late final GeneratedColumn<String> projectId = GeneratedColumn<String>(
    'project_id',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _subjectMeta = const VerificationMeta('subject');
  @override
  late final GeneratedColumn<String> subject = GeneratedColumn<String>(
    'subject',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    category,
    title,
    body,
    at,
    read,
    actionsJson,
    projectId,
    subject,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'notifications';
  @override
  VerificationContext validateIntegrity(Insertable<NotificationRow> instance, {bool isInserting = false}) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('category')) {
      context.handle(_categoryMeta, category.isAcceptableOrUnknown(data['category']!, _categoryMeta));
    } else if (isInserting) {
      context.missing(_categoryMeta);
    }
    if (data.containsKey('title')) {
      context.handle(_titleMeta, title.isAcceptableOrUnknown(data['title']!, _titleMeta));
    } else if (isInserting) {
      context.missing(_titleMeta);
    }
    if (data.containsKey('body')) {
      context.handle(_bodyMeta, body.isAcceptableOrUnknown(data['body']!, _bodyMeta));
    }
    if (data.containsKey('at')) {
      context.handle(_atMeta, at.isAcceptableOrUnknown(data['at']!, _atMeta));
    } else if (isInserting) {
      context.missing(_atMeta);
    }
    if (data.containsKey('read')) {
      context.handle(_readMeta, read.isAcceptableOrUnknown(data['read']!, _readMeta));
    }
    if (data.containsKey('actions_json')) {
      context.handle(
        _actionsJsonMeta,
        actionsJson.isAcceptableOrUnknown(data['actions_json']!, _actionsJsonMeta),
      );
    }
    if (data.containsKey('project_id')) {
      context.handle(_projectIdMeta, projectId.isAcceptableOrUnknown(data['project_id']!, _projectIdMeta));
    }
    if (data.containsKey('subject')) {
      context.handle(_subjectMeta, subject.isAcceptableOrUnknown(data['subject']!, _subjectMeta));
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  NotificationRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return NotificationRow(
      id: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}id'])!,
      category: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}category'])!,
      title: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}title'])!,
      body: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}body'])!,
      at: attachedDatabase.typeMapping.read(DriftSqlType.dateTime, data['${effectivePrefix}at'])!,
      read: attachedDatabase.typeMapping.read(DriftSqlType.bool, data['${effectivePrefix}read'])!,
      actionsJson: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}actions_json'],
      )!,
      projectId: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}project_id']),
      subject: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}subject']),
    );
  }

  @override
  $NotificationRowsTable createAlias(String alias) {
    return $NotificationRowsTable(attachedDatabase, alias);
  }
}

class NotificationRow extends DataClass implements Insertable<NotificationRow> {
  final String id;
  final String category;
  final String title;
  final String body;
  final DateTime at;
  final bool read;
  final String actionsJson;
  final String? projectId;
  final String? subject;
  const NotificationRow({
    required this.id,
    required this.category,
    required this.title,
    required this.body,
    required this.at,
    required this.read,
    required this.actionsJson,
    this.projectId,
    this.subject,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['category'] = Variable<String>(category);
    map['title'] = Variable<String>(title);
    map['body'] = Variable<String>(body);
    map['at'] = Variable<DateTime>(at);
    map['read'] = Variable<bool>(read);
    map['actions_json'] = Variable<String>(actionsJson);
    if (!nullToAbsent || projectId != null) {
      map['project_id'] = Variable<String>(projectId);
    }
    if (!nullToAbsent || subject != null) {
      map['subject'] = Variable<String>(subject);
    }
    return map;
  }

  NotificationRowsCompanion toCompanion(bool nullToAbsent) {
    return NotificationRowsCompanion(
      id: Value(id),
      category: Value(category),
      title: Value(title),
      body: Value(body),
      at: Value(at),
      read: Value(read),
      actionsJson: Value(actionsJson),
      projectId: projectId == null && nullToAbsent ? const Value.absent() : Value(projectId),
      subject: subject == null && nullToAbsent ? const Value.absent() : Value(subject),
    );
  }

  factory NotificationRow.fromJson(Map<String, dynamic> json, {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return NotificationRow(
      id: serializer.fromJson<String>(json['id']),
      category: serializer.fromJson<String>(json['category']),
      title: serializer.fromJson<String>(json['title']),
      body: serializer.fromJson<String>(json['body']),
      at: serializer.fromJson<DateTime>(json['at']),
      read: serializer.fromJson<bool>(json['read']),
      actionsJson: serializer.fromJson<String>(json['actionsJson']),
      projectId: serializer.fromJson<String?>(json['projectId']),
      subject: serializer.fromJson<String?>(json['subject']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'category': serializer.toJson<String>(category),
      'title': serializer.toJson<String>(title),
      'body': serializer.toJson<String>(body),
      'at': serializer.toJson<DateTime>(at),
      'read': serializer.toJson<bool>(read),
      'actionsJson': serializer.toJson<String>(actionsJson),
      'projectId': serializer.toJson<String?>(projectId),
      'subject': serializer.toJson<String?>(subject),
    };
  }

  NotificationRow copyWith({
    String? id,
    String? category,
    String? title,
    String? body,
    DateTime? at,
    bool? read,
    String? actionsJson,
    Value<String?> projectId = const Value.absent(),
    Value<String?> subject = const Value.absent(),
  }) => NotificationRow(
    id: id ?? this.id,
    category: category ?? this.category,
    title: title ?? this.title,
    body: body ?? this.body,
    at: at ?? this.at,
    read: read ?? this.read,
    actionsJson: actionsJson ?? this.actionsJson,
    projectId: projectId.present ? projectId.value : this.projectId,
    subject: subject.present ? subject.value : this.subject,
  );
  NotificationRow copyWithCompanion(NotificationRowsCompanion data) {
    return NotificationRow(
      id: data.id.present ? data.id.value : this.id,
      category: data.category.present ? data.category.value : this.category,
      title: data.title.present ? data.title.value : this.title,
      body: data.body.present ? data.body.value : this.body,
      at: data.at.present ? data.at.value : this.at,
      read: data.read.present ? data.read.value : this.read,
      actionsJson: data.actionsJson.present ? data.actionsJson.value : this.actionsJson,
      projectId: data.projectId.present ? data.projectId.value : this.projectId,
      subject: data.subject.present ? data.subject.value : this.subject,
    );
  }

  @override
  String toString() {
    return (StringBuffer('NotificationRow(')
          ..write('id: $id, ')
          ..write('category: $category, ')
          ..write('title: $title, ')
          ..write('body: $body, ')
          ..write('at: $at, ')
          ..write('read: $read, ')
          ..write('actionsJson: $actionsJson, ')
          ..write('projectId: $projectId, ')
          ..write('subject: $subject')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(id, category, title, body, at, read, actionsJson, projectId, subject);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is NotificationRow &&
          other.id == this.id &&
          other.category == this.category &&
          other.title == this.title &&
          other.body == this.body &&
          other.at == this.at &&
          other.read == this.read &&
          other.actionsJson == this.actionsJson &&
          other.projectId == this.projectId &&
          other.subject == this.subject);
}

class NotificationRowsCompanion extends UpdateCompanion<NotificationRow> {
  final Value<String> id;
  final Value<String> category;
  final Value<String> title;
  final Value<String> body;
  final Value<DateTime> at;
  final Value<bool> read;
  final Value<String> actionsJson;
  final Value<String?> projectId;
  final Value<String?> subject;
  final Value<int> rowid;
  const NotificationRowsCompanion({
    this.id = const Value.absent(),
    this.category = const Value.absent(),
    this.title = const Value.absent(),
    this.body = const Value.absent(),
    this.at = const Value.absent(),
    this.read = const Value.absent(),
    this.actionsJson = const Value.absent(),
    this.projectId = const Value.absent(),
    this.subject = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  NotificationRowsCompanion.insert({
    required String id,
    required String category,
    required String title,
    this.body = const Value.absent(),
    required DateTime at,
    this.read = const Value.absent(),
    this.actionsJson = const Value.absent(),
    this.projectId = const Value.absent(),
    this.subject = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       category = Value(category),
       title = Value(title),
       at = Value(at);
  static Insertable<NotificationRow> custom({
    Expression<String>? id,
    Expression<String>? category,
    Expression<String>? title,
    Expression<String>? body,
    Expression<DateTime>? at,
    Expression<bool>? read,
    Expression<String>? actionsJson,
    Expression<String>? projectId,
    Expression<String>? subject,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (category != null) 'category': category,
      if (title != null) 'title': title,
      if (body != null) 'body': body,
      if (at != null) 'at': at,
      if (read != null) 'read': read,
      if (actionsJson != null) 'actions_json': actionsJson,
      if (projectId != null) 'project_id': projectId,
      if (subject != null) 'subject': subject,
      if (rowid != null) 'rowid': rowid,
    });
  }

  NotificationRowsCompanion copyWith({
    Value<String>? id,
    Value<String>? category,
    Value<String>? title,
    Value<String>? body,
    Value<DateTime>? at,
    Value<bool>? read,
    Value<String>? actionsJson,
    Value<String?>? projectId,
    Value<String?>? subject,
    Value<int>? rowid,
  }) {
    return NotificationRowsCompanion(
      id: id ?? this.id,
      category: category ?? this.category,
      title: title ?? this.title,
      body: body ?? this.body,
      at: at ?? this.at,
      read: read ?? this.read,
      actionsJson: actionsJson ?? this.actionsJson,
      projectId: projectId ?? this.projectId,
      subject: subject ?? this.subject,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (category.present) {
      map['category'] = Variable<String>(category.value);
    }
    if (title.present) {
      map['title'] = Variable<String>(title.value);
    }
    if (body.present) {
      map['body'] = Variable<String>(body.value);
    }
    if (at.present) {
      map['at'] = Variable<DateTime>(at.value);
    }
    if (read.present) {
      map['read'] = Variable<bool>(read.value);
    }
    if (actionsJson.present) {
      map['actions_json'] = Variable<String>(actionsJson.value);
    }
    if (projectId.present) {
      map['project_id'] = Variable<String>(projectId.value);
    }
    if (subject.present) {
      map['subject'] = Variable<String>(subject.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('NotificationRowsCompanion(')
          ..write('id: $id, ')
          ..write('category: $category, ')
          ..write('title: $title, ')
          ..write('body: $body, ')
          ..write('at: $at, ')
          ..write('read: $read, ')
          ..write('actionsJson: $actionsJson, ')
          ..write('projectId: $projectId, ')
          ..write('subject: $subject, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $ConfigSyncStatesTable extends ConfigSyncStates with TableInfo<$ConfigSyncStatesTable, ConfigSyncRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $ConfigSyncStatesTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _typeMeta = const VerificationMeta('type');
  @override
  late final GeneratedColumn<String> type = GeneratedColumn<String>(
    'type',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _keyMeta = const VerificationMeta('key');
  @override
  late final GeneratedColumn<String> key = GeneratedColumn<String>(
    'key',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _updatedAtMsMeta = const VerificationMeta('updatedAtMs');
  @override
  late final GeneratedColumn<int> updatedAtMs = GeneratedColumn<int>(
    'updated_at_ms',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _syncedHashMeta = const VerificationMeta('syncedHash');
  @override
  late final GeneratedColumn<String> syncedHash = GeneratedColumn<String>(
    'synced_hash',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _deletedMeta = const VerificationMeta('deleted');
  @override
  late final GeneratedColumn<bool> deleted = GeneratedColumn<bool>(
    'deleted',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways('CHECK ("deleted" IN (0, 1))'),
    defaultValue: const Constant(false),
  );
  static const VerificationMeta _localOnlyMeta = const VerificationMeta('localOnly');
  @override
  late final GeneratedColumn<bool> localOnly = GeneratedColumn<bool>(
    'local_only',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways('CHECK ("local_only" IN (0, 1))'),
    defaultValue: const Constant(false),
  );
  @override
  List<GeneratedColumn> get $columns => [type, key, updatedAtMs, syncedHash, deleted, localOnly];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'config_sync_state';
  @override
  VerificationContext validateIntegrity(Insertable<ConfigSyncRow> instance, {bool isInserting = false}) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('type')) {
      context.handle(_typeMeta, type.isAcceptableOrUnknown(data['type']!, _typeMeta));
    } else if (isInserting) {
      context.missing(_typeMeta);
    }
    if (data.containsKey('key')) {
      context.handle(_keyMeta, key.isAcceptableOrUnknown(data['key']!, _keyMeta));
    } else if (isInserting) {
      context.missing(_keyMeta);
    }
    if (data.containsKey('updated_at_ms')) {
      context.handle(
        _updatedAtMsMeta,
        updatedAtMs.isAcceptableOrUnknown(data['updated_at_ms']!, _updatedAtMsMeta),
      );
    } else if (isInserting) {
      context.missing(_updatedAtMsMeta);
    }
    if (data.containsKey('synced_hash')) {
      context.handle(
        _syncedHashMeta,
        syncedHash.isAcceptableOrUnknown(data['synced_hash']!, _syncedHashMeta),
      );
    }
    if (data.containsKey('deleted')) {
      context.handle(_deletedMeta, deleted.isAcceptableOrUnknown(data['deleted']!, _deletedMeta));
    }
    if (data.containsKey('local_only')) {
      context.handle(_localOnlyMeta, localOnly.isAcceptableOrUnknown(data['local_only']!, _localOnlyMeta));
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {type, key};
  @override
  ConfigSyncRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return ConfigSyncRow(
      type: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}type'])!,
      key: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}key'])!,
      updatedAtMs: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}updated_at_ms'],
      )!,
      syncedHash: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}synced_hash'],
      ),
      deleted: attachedDatabase.typeMapping.read(DriftSqlType.bool, data['${effectivePrefix}deleted'])!,
      localOnly: attachedDatabase.typeMapping.read(DriftSqlType.bool, data['${effectivePrefix}local_only'])!,
    );
  }

  @override
  $ConfigSyncStatesTable createAlias(String alias) {
    return $ConfigSyncStatesTable(attachedDatabase, alias);
  }
}

class ConfigSyncRow extends DataClass implements Insertable<ConfigSyncRow> {
  /// A `ConfigKind.name`.
  final String type;

  /// Server id, repo `owner/name` or pipeline project id.
  final String key;

  /// Milliseconds since the epoch: the last edit, here or where it came from.
  final int updatedAtMs;

  /// Its content at the last sync.
  final String? syncedHash;

  /// A tombstone: kept after the item is gone so the delete syncs.
  final bool deleted;

  /// Deleted on another device but kept here (a runner host uses it).
  final bool localOnly;
  const ConfigSyncRow({
    required this.type,
    required this.key,
    required this.updatedAtMs,
    this.syncedHash,
    required this.deleted,
    required this.localOnly,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['type'] = Variable<String>(type);
    map['key'] = Variable<String>(key);
    map['updated_at_ms'] = Variable<int>(updatedAtMs);
    if (!nullToAbsent || syncedHash != null) {
      map['synced_hash'] = Variable<String>(syncedHash);
    }
    map['deleted'] = Variable<bool>(deleted);
    map['local_only'] = Variable<bool>(localOnly);
    return map;
  }

  ConfigSyncStatesCompanion toCompanion(bool nullToAbsent) {
    return ConfigSyncStatesCompanion(
      type: Value(type),
      key: Value(key),
      updatedAtMs: Value(updatedAtMs),
      syncedHash: syncedHash == null && nullToAbsent ? const Value.absent() : Value(syncedHash),
      deleted: Value(deleted),
      localOnly: Value(localOnly),
    );
  }

  factory ConfigSyncRow.fromJson(Map<String, dynamic> json, {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return ConfigSyncRow(
      type: serializer.fromJson<String>(json['type']),
      key: serializer.fromJson<String>(json['key']),
      updatedAtMs: serializer.fromJson<int>(json['updatedAtMs']),
      syncedHash: serializer.fromJson<String?>(json['syncedHash']),
      deleted: serializer.fromJson<bool>(json['deleted']),
      localOnly: serializer.fromJson<bool>(json['localOnly']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'type': serializer.toJson<String>(type),
      'key': serializer.toJson<String>(key),
      'updatedAtMs': serializer.toJson<int>(updatedAtMs),
      'syncedHash': serializer.toJson<String?>(syncedHash),
      'deleted': serializer.toJson<bool>(deleted),
      'localOnly': serializer.toJson<bool>(localOnly),
    };
  }

  ConfigSyncRow copyWith({
    String? type,
    String? key,
    int? updatedAtMs,
    Value<String?> syncedHash = const Value.absent(),
    bool? deleted,
    bool? localOnly,
  }) => ConfigSyncRow(
    type: type ?? this.type,
    key: key ?? this.key,
    updatedAtMs: updatedAtMs ?? this.updatedAtMs,
    syncedHash: syncedHash.present ? syncedHash.value : this.syncedHash,
    deleted: deleted ?? this.deleted,
    localOnly: localOnly ?? this.localOnly,
  );
  ConfigSyncRow copyWithCompanion(ConfigSyncStatesCompanion data) {
    return ConfigSyncRow(
      type: data.type.present ? data.type.value : this.type,
      key: data.key.present ? data.key.value : this.key,
      updatedAtMs: data.updatedAtMs.present ? data.updatedAtMs.value : this.updatedAtMs,
      syncedHash: data.syncedHash.present ? data.syncedHash.value : this.syncedHash,
      deleted: data.deleted.present ? data.deleted.value : this.deleted,
      localOnly: data.localOnly.present ? data.localOnly.value : this.localOnly,
    );
  }

  @override
  String toString() {
    return (StringBuffer('ConfigSyncRow(')
          ..write('type: $type, ')
          ..write('key: $key, ')
          ..write('updatedAtMs: $updatedAtMs, ')
          ..write('syncedHash: $syncedHash, ')
          ..write('deleted: $deleted, ')
          ..write('localOnly: $localOnly')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(type, key, updatedAtMs, syncedHash, deleted, localOnly);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is ConfigSyncRow &&
          other.type == this.type &&
          other.key == this.key &&
          other.updatedAtMs == this.updatedAtMs &&
          other.syncedHash == this.syncedHash &&
          other.deleted == this.deleted &&
          other.localOnly == this.localOnly);
}

class ConfigSyncStatesCompanion extends UpdateCompanion<ConfigSyncRow> {
  final Value<String> type;
  final Value<String> key;
  final Value<int> updatedAtMs;
  final Value<String?> syncedHash;
  final Value<bool> deleted;
  final Value<bool> localOnly;
  final Value<int> rowid;
  const ConfigSyncStatesCompanion({
    this.type = const Value.absent(),
    this.key = const Value.absent(),
    this.updatedAtMs = const Value.absent(),
    this.syncedHash = const Value.absent(),
    this.deleted = const Value.absent(),
    this.localOnly = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  ConfigSyncStatesCompanion.insert({
    required String type,
    required String key,
    required int updatedAtMs,
    this.syncedHash = const Value.absent(),
    this.deleted = const Value.absent(),
    this.localOnly = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : type = Value(type),
       key = Value(key),
       updatedAtMs = Value(updatedAtMs);
  static Insertable<ConfigSyncRow> custom({
    Expression<String>? type,
    Expression<String>? key,
    Expression<int>? updatedAtMs,
    Expression<String>? syncedHash,
    Expression<bool>? deleted,
    Expression<bool>? localOnly,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (type != null) 'type': type,
      if (key != null) 'key': key,
      if (updatedAtMs != null) 'updated_at_ms': updatedAtMs,
      if (syncedHash != null) 'synced_hash': syncedHash,
      if (deleted != null) 'deleted': deleted,
      if (localOnly != null) 'local_only': localOnly,
      if (rowid != null) 'rowid': rowid,
    });
  }

  ConfigSyncStatesCompanion copyWith({
    Value<String>? type,
    Value<String>? key,
    Value<int>? updatedAtMs,
    Value<String?>? syncedHash,
    Value<bool>? deleted,
    Value<bool>? localOnly,
    Value<int>? rowid,
  }) {
    return ConfigSyncStatesCompanion(
      type: type ?? this.type,
      key: key ?? this.key,
      updatedAtMs: updatedAtMs ?? this.updatedAtMs,
      syncedHash: syncedHash ?? this.syncedHash,
      deleted: deleted ?? this.deleted,
      localOnly: localOnly ?? this.localOnly,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (type.present) {
      map['type'] = Variable<String>(type.value);
    }
    if (key.present) {
      map['key'] = Variable<String>(key.value);
    }
    if (updatedAtMs.present) {
      map['updated_at_ms'] = Variable<int>(updatedAtMs.value);
    }
    if (syncedHash.present) {
      map['synced_hash'] = Variable<String>(syncedHash.value);
    }
    if (deleted.present) {
      map['deleted'] = Variable<bool>(deleted.value);
    }
    if (localOnly.present) {
      map['local_only'] = Variable<bool>(localOnly.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('ConfigSyncStatesCompanion(')
          ..write('type: $type, ')
          ..write('key: $key, ')
          ..write('updatedAtMs: $updatedAtMs, ')
          ..write('syncedHash: $syncedHash, ')
          ..write('deleted: $deleted, ')
          ..write('localOnly: $localOnly, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $PipelineProjectsTable extends PipelineProjects
    with TableInfo<$PipelineProjectsTable, PipelineProjectRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $PipelineProjectsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _projectIdMeta = const VerificationMeta('projectId');
  @override
  late final GeneratedColumn<String> projectId = GeneratedColumn<String>(
    'project_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _repoMeta = const VerificationMeta('repo');
  @override
  late final GeneratedColumn<String> repo = GeneratedColumn<String>(
    'repo',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _enabledMeta = const VerificationMeta('enabled');
  @override
  late final GeneratedColumn<bool> enabled = GeneratedColumn<bool>(
    'enabled',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways('CHECK ("enabled" IN (0, 1))'),
    defaultValue: const Constant(false),
  );
  static const VerificationMeta _providerMeta = const VerificationMeta('provider');
  @override
  late final GeneratedColumn<String> provider = GeneratedColumn<String>(
    'provider',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('githubActions'),
  );
  static const VerificationMeta _hostModeMeta = const VerificationMeta('hostMode');
  @override
  late final GeneratedColumn<String> hostMode = GeneratedColumn<String>(
    'host_mode',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('pool'),
  );
  static const VerificationMeta _hostLabelsMeta = const VerificationMeta('hostLabels');
  @override
  late final GeneratedColumn<String> hostLabels = GeneratedColumn<String>(
    'host_labels',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('["wp-ci","wp-deploy"]'),
  );
  static const VerificationMeta _pinnedHostIdsMeta = const VerificationMeta('pinnedHostIds');
  @override
  late final GeneratedColumn<String> pinnedHostIds = GeneratedColumn<String>(
    'pinned_host_ids',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('[]'),
  );
  static const VerificationMeta _maxParallelMeta = const VerificationMeta('maxParallel');
  @override
  late final GeneratedColumn<int> maxParallel = GeneratedColumn<int>(
    'max_parallel',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _overflowJsonMeta = const VerificationMeta('overflowJson');
  @override
  late final GeneratedColumn<String> overflowJson = GeneratedColumn<String>(
    'overflow_json',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('{"kind":"never"}'),
  );
  static const VerificationMeta _createdAtMeta = const VerificationMeta('createdAt');
  @override
  late final GeneratedColumn<DateTime> createdAt = GeneratedColumn<DateTime>(
    'created_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [
    projectId,
    repo,
    enabled,
    provider,
    hostMode,
    hostLabels,
    pinnedHostIds,
    maxParallel,
    overflowJson,
    createdAt,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'pipeline_projects';
  @override
  VerificationContext validateIntegrity(Insertable<PipelineProjectRow> instance, {bool isInserting = false}) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('project_id')) {
      context.handle(_projectIdMeta, projectId.isAcceptableOrUnknown(data['project_id']!, _projectIdMeta));
    } else if (isInserting) {
      context.missing(_projectIdMeta);
    }
    if (data.containsKey('repo')) {
      context.handle(_repoMeta, repo.isAcceptableOrUnknown(data['repo']!, _repoMeta));
    } else if (isInserting) {
      context.missing(_repoMeta);
    }
    if (data.containsKey('enabled')) {
      context.handle(_enabledMeta, enabled.isAcceptableOrUnknown(data['enabled']!, _enabledMeta));
    }
    if (data.containsKey('provider')) {
      context.handle(_providerMeta, provider.isAcceptableOrUnknown(data['provider']!, _providerMeta));
    }
    if (data.containsKey('host_mode')) {
      context.handle(_hostModeMeta, hostMode.isAcceptableOrUnknown(data['host_mode']!, _hostModeMeta));
    }
    if (data.containsKey('host_labels')) {
      context.handle(
        _hostLabelsMeta,
        hostLabels.isAcceptableOrUnknown(data['host_labels']!, _hostLabelsMeta),
      );
    }
    if (data.containsKey('pinned_host_ids')) {
      context.handle(
        _pinnedHostIdsMeta,
        pinnedHostIds.isAcceptableOrUnknown(data['pinned_host_ids']!, _pinnedHostIdsMeta),
      );
    }
    if (data.containsKey('max_parallel')) {
      context.handle(
        _maxParallelMeta,
        maxParallel.isAcceptableOrUnknown(data['max_parallel']!, _maxParallelMeta),
      );
    }
    if (data.containsKey('overflow_json')) {
      context.handle(
        _overflowJsonMeta,
        overflowJson.isAcceptableOrUnknown(data['overflow_json']!, _overflowJsonMeta),
      );
    }
    if (data.containsKey('created_at')) {
      context.handle(_createdAtMeta, createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta));
    } else if (isInserting) {
      context.missing(_createdAtMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {projectId};
  @override
  PipelineProjectRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return PipelineProjectRow(
      projectId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}project_id'],
      )!,
      repo: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}repo'])!,
      enabled: attachedDatabase.typeMapping.read(DriftSqlType.bool, data['${effectivePrefix}enabled'])!,
      provider: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}provider'])!,
      hostMode: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}host_mode'])!,
      hostLabels: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}host_labels'],
      )!,
      pinnedHostIds: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}pinned_host_ids'],
      )!,
      maxParallel: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}max_parallel'],
      ),
      overflowJson: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}overflow_json'],
      )!,
      createdAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}created_at'],
      )!,
    );
  }

  @override
  $PipelineProjectsTable createAlias(String alias) {
    return $PipelineProjectsTable(attachedDatabase, alias);
  }
}

class PipelineProjectRow extends DataClass implements Insertable<PipelineProjectRow> {
  final String projectId;

  /// `owner/name` of the repo whose workflows run.
  final String repo;
  final bool enabled;
  final String provider;
  final String hostMode;
  final String hostLabels;
  final String pinnedHostIds;

  /// Null reads as the model's default (1).
  final int? maxParallel;
  final String overflowJson;
  final DateTime createdAt;
  const PipelineProjectRow({
    required this.projectId,
    required this.repo,
    required this.enabled,
    required this.provider,
    required this.hostMode,
    required this.hostLabels,
    required this.pinnedHostIds,
    this.maxParallel,
    required this.overflowJson,
    required this.createdAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['project_id'] = Variable<String>(projectId);
    map['repo'] = Variable<String>(repo);
    map['enabled'] = Variable<bool>(enabled);
    map['provider'] = Variable<String>(provider);
    map['host_mode'] = Variable<String>(hostMode);
    map['host_labels'] = Variable<String>(hostLabels);
    map['pinned_host_ids'] = Variable<String>(pinnedHostIds);
    if (!nullToAbsent || maxParallel != null) {
      map['max_parallel'] = Variable<int>(maxParallel);
    }
    map['overflow_json'] = Variable<String>(overflowJson);
    map['created_at'] = Variable<DateTime>(createdAt);
    return map;
  }

  PipelineProjectsCompanion toCompanion(bool nullToAbsent) {
    return PipelineProjectsCompanion(
      projectId: Value(projectId),
      repo: Value(repo),
      enabled: Value(enabled),
      provider: Value(provider),
      hostMode: Value(hostMode),
      hostLabels: Value(hostLabels),
      pinnedHostIds: Value(pinnedHostIds),
      maxParallel: maxParallel == null && nullToAbsent ? const Value.absent() : Value(maxParallel),
      overflowJson: Value(overflowJson),
      createdAt: Value(createdAt),
    );
  }

  factory PipelineProjectRow.fromJson(Map<String, dynamic> json, {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return PipelineProjectRow(
      projectId: serializer.fromJson<String>(json['projectId']),
      repo: serializer.fromJson<String>(json['repo']),
      enabled: serializer.fromJson<bool>(json['enabled']),
      provider: serializer.fromJson<String>(json['provider']),
      hostMode: serializer.fromJson<String>(json['hostMode']),
      hostLabels: serializer.fromJson<String>(json['hostLabels']),
      pinnedHostIds: serializer.fromJson<String>(json['pinnedHostIds']),
      maxParallel: serializer.fromJson<int?>(json['maxParallel']),
      overflowJson: serializer.fromJson<String>(json['overflowJson']),
      createdAt: serializer.fromJson<DateTime>(json['createdAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'projectId': serializer.toJson<String>(projectId),
      'repo': serializer.toJson<String>(repo),
      'enabled': serializer.toJson<bool>(enabled),
      'provider': serializer.toJson<String>(provider),
      'hostMode': serializer.toJson<String>(hostMode),
      'hostLabels': serializer.toJson<String>(hostLabels),
      'pinnedHostIds': serializer.toJson<String>(pinnedHostIds),
      'maxParallel': serializer.toJson<int?>(maxParallel),
      'overflowJson': serializer.toJson<String>(overflowJson),
      'createdAt': serializer.toJson<DateTime>(createdAt),
    };
  }

  PipelineProjectRow copyWith({
    String? projectId,
    String? repo,
    bool? enabled,
    String? provider,
    String? hostMode,
    String? hostLabels,
    String? pinnedHostIds,
    Value<int?> maxParallel = const Value.absent(),
    String? overflowJson,
    DateTime? createdAt,
  }) => PipelineProjectRow(
    projectId: projectId ?? this.projectId,
    repo: repo ?? this.repo,
    enabled: enabled ?? this.enabled,
    provider: provider ?? this.provider,
    hostMode: hostMode ?? this.hostMode,
    hostLabels: hostLabels ?? this.hostLabels,
    pinnedHostIds: pinnedHostIds ?? this.pinnedHostIds,
    maxParallel: maxParallel.present ? maxParallel.value : this.maxParallel,
    overflowJson: overflowJson ?? this.overflowJson,
    createdAt: createdAt ?? this.createdAt,
  );
  PipelineProjectRow copyWithCompanion(PipelineProjectsCompanion data) {
    return PipelineProjectRow(
      projectId: data.projectId.present ? data.projectId.value : this.projectId,
      repo: data.repo.present ? data.repo.value : this.repo,
      enabled: data.enabled.present ? data.enabled.value : this.enabled,
      provider: data.provider.present ? data.provider.value : this.provider,
      hostMode: data.hostMode.present ? data.hostMode.value : this.hostMode,
      hostLabels: data.hostLabels.present ? data.hostLabels.value : this.hostLabels,
      pinnedHostIds: data.pinnedHostIds.present ? data.pinnedHostIds.value : this.pinnedHostIds,
      maxParallel: data.maxParallel.present ? data.maxParallel.value : this.maxParallel,
      overflowJson: data.overflowJson.present ? data.overflowJson.value : this.overflowJson,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('PipelineProjectRow(')
          ..write('projectId: $projectId, ')
          ..write('repo: $repo, ')
          ..write('enabled: $enabled, ')
          ..write('provider: $provider, ')
          ..write('hostMode: $hostMode, ')
          ..write('hostLabels: $hostLabels, ')
          ..write('pinnedHostIds: $pinnedHostIds, ')
          ..write('maxParallel: $maxParallel, ')
          ..write('overflowJson: $overflowJson, ')
          ..write('createdAt: $createdAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    projectId,
    repo,
    enabled,
    provider,
    hostMode,
    hostLabels,
    pinnedHostIds,
    maxParallel,
    overflowJson,
    createdAt,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is PipelineProjectRow &&
          other.projectId == this.projectId &&
          other.repo == this.repo &&
          other.enabled == this.enabled &&
          other.provider == this.provider &&
          other.hostMode == this.hostMode &&
          other.hostLabels == this.hostLabels &&
          other.pinnedHostIds == this.pinnedHostIds &&
          other.maxParallel == this.maxParallel &&
          other.overflowJson == this.overflowJson &&
          other.createdAt == this.createdAt);
}

class PipelineProjectsCompanion extends UpdateCompanion<PipelineProjectRow> {
  final Value<String> projectId;
  final Value<String> repo;
  final Value<bool> enabled;
  final Value<String> provider;
  final Value<String> hostMode;
  final Value<String> hostLabels;
  final Value<String> pinnedHostIds;
  final Value<int?> maxParallel;
  final Value<String> overflowJson;
  final Value<DateTime> createdAt;
  final Value<int> rowid;
  const PipelineProjectsCompanion({
    this.projectId = const Value.absent(),
    this.repo = const Value.absent(),
    this.enabled = const Value.absent(),
    this.provider = const Value.absent(),
    this.hostMode = const Value.absent(),
    this.hostLabels = const Value.absent(),
    this.pinnedHostIds = const Value.absent(),
    this.maxParallel = const Value.absent(),
    this.overflowJson = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  PipelineProjectsCompanion.insert({
    required String projectId,
    required String repo,
    this.enabled = const Value.absent(),
    this.provider = const Value.absent(),
    this.hostMode = const Value.absent(),
    this.hostLabels = const Value.absent(),
    this.pinnedHostIds = const Value.absent(),
    this.maxParallel = const Value.absent(),
    this.overflowJson = const Value.absent(),
    required DateTime createdAt,
    this.rowid = const Value.absent(),
  }) : projectId = Value(projectId),
       repo = Value(repo),
       createdAt = Value(createdAt);
  static Insertable<PipelineProjectRow> custom({
    Expression<String>? projectId,
    Expression<String>? repo,
    Expression<bool>? enabled,
    Expression<String>? provider,
    Expression<String>? hostMode,
    Expression<String>? hostLabels,
    Expression<String>? pinnedHostIds,
    Expression<int>? maxParallel,
    Expression<String>? overflowJson,
    Expression<DateTime>? createdAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (projectId != null) 'project_id': projectId,
      if (repo != null) 'repo': repo,
      if (enabled != null) 'enabled': enabled,
      if (provider != null) 'provider': provider,
      if (hostMode != null) 'host_mode': hostMode,
      if (hostLabels != null) 'host_labels': hostLabels,
      if (pinnedHostIds != null) 'pinned_host_ids': pinnedHostIds,
      if (maxParallel != null) 'max_parallel': maxParallel,
      if (overflowJson != null) 'overflow_json': overflowJson,
      if (createdAt != null) 'created_at': createdAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  PipelineProjectsCompanion copyWith({
    Value<String>? projectId,
    Value<String>? repo,
    Value<bool>? enabled,
    Value<String>? provider,
    Value<String>? hostMode,
    Value<String>? hostLabels,
    Value<String>? pinnedHostIds,
    Value<int?>? maxParallel,
    Value<String>? overflowJson,
    Value<DateTime>? createdAt,
    Value<int>? rowid,
  }) {
    return PipelineProjectsCompanion(
      projectId: projectId ?? this.projectId,
      repo: repo ?? this.repo,
      enabled: enabled ?? this.enabled,
      provider: provider ?? this.provider,
      hostMode: hostMode ?? this.hostMode,
      hostLabels: hostLabels ?? this.hostLabels,
      pinnedHostIds: pinnedHostIds ?? this.pinnedHostIds,
      maxParallel: maxParallel ?? this.maxParallel,
      overflowJson: overflowJson ?? this.overflowJson,
      createdAt: createdAt ?? this.createdAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (projectId.present) {
      map['project_id'] = Variable<String>(projectId.value);
    }
    if (repo.present) {
      map['repo'] = Variable<String>(repo.value);
    }
    if (enabled.present) {
      map['enabled'] = Variable<bool>(enabled.value);
    }
    if (provider.present) {
      map['provider'] = Variable<String>(provider.value);
    }
    if (hostMode.present) {
      map['host_mode'] = Variable<String>(hostMode.value);
    }
    if (hostLabels.present) {
      map['host_labels'] = Variable<String>(hostLabels.value);
    }
    if (pinnedHostIds.present) {
      map['pinned_host_ids'] = Variable<String>(pinnedHostIds.value);
    }
    if (maxParallel.present) {
      map['max_parallel'] = Variable<int>(maxParallel.value);
    }
    if (overflowJson.present) {
      map['overflow_json'] = Variable<String>(overflowJson.value);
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
    return (StringBuffer('PipelineProjectsCompanion(')
          ..write('projectId: $projectId, ')
          ..write('repo: $repo, ')
          ..write('enabled: $enabled, ')
          ..write('provider: $provider, ')
          ..write('hostMode: $hostMode, ')
          ..write('hostLabels: $hostLabels, ')
          ..write('pinnedHostIds: $pinnedHostIds, ')
          ..write('maxParallel: $maxParallel, ')
          ..write('overflowJson: $overflowJson, ')
          ..write('createdAt: $createdAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $DeploySecretBindingsTable extends DeploySecretBindings
    with TableInfo<$DeploySecretBindingsTable, DeploySecretBindingRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $DeploySecretBindingsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _projectIdMeta = const VerificationMeta('projectId');
  @override
  late final GeneratedColumn<String> projectId = GeneratedColumn<String>(
    'project_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _environmentMeta = const VerificationMeta('environment');
  @override
  late final GeneratedColumn<String> environment = GeneratedColumn<String>(
    'environment',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _envVarMeta = const VerificationMeta('envVar');
  @override
  late final GeneratedColumn<String> envVar = GeneratedColumn<String>(
    'env_var',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _vaultEntryIdMeta = const VerificationMeta('vaultEntryId');
  @override
  late final GeneratedColumn<String> vaultEntryId = GeneratedColumn<String>(
    'vault_entry_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [projectId, environment, envVar, vaultEntryId];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'deploy_secret_bindings';
  @override
  VerificationContext validateIntegrity(
    Insertable<DeploySecretBindingRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('project_id')) {
      context.handle(_projectIdMeta, projectId.isAcceptableOrUnknown(data['project_id']!, _projectIdMeta));
    } else if (isInserting) {
      context.missing(_projectIdMeta);
    }
    if (data.containsKey('environment')) {
      context.handle(
        _environmentMeta,
        environment.isAcceptableOrUnknown(data['environment']!, _environmentMeta),
      );
    } else if (isInserting) {
      context.missing(_environmentMeta);
    }
    if (data.containsKey('env_var')) {
      context.handle(_envVarMeta, envVar.isAcceptableOrUnknown(data['env_var']!, _envVarMeta));
    } else if (isInserting) {
      context.missing(_envVarMeta);
    }
    if (data.containsKey('vault_entry_id')) {
      context.handle(
        _vaultEntryIdMeta,
        vaultEntryId.isAcceptableOrUnknown(data['vault_entry_id']!, _vaultEntryIdMeta),
      );
    } else if (isInserting) {
      context.missing(_vaultEntryIdMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {projectId, environment, envVar};
  @override
  DeploySecretBindingRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return DeploySecretBindingRow(
      projectId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}project_id'],
      )!,
      environment: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}environment'],
      )!,
      envVar: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}env_var'])!,
      vaultEntryId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}vault_entry_id'],
      )!,
    );
  }

  @override
  $DeploySecretBindingsTable createAlias(String alias) {
    return $DeploySecretBindingsTable(attachedDatabase, alias);
  }
}

class DeploySecretBindingRow extends DataClass implements Insertable<DeploySecretBindingRow> {
  final String projectId;
  final String environment;
  final String envVar;
  final String vaultEntryId;
  const DeploySecretBindingRow({
    required this.projectId,
    required this.environment,
    required this.envVar,
    required this.vaultEntryId,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['project_id'] = Variable<String>(projectId);
    map['environment'] = Variable<String>(environment);
    map['env_var'] = Variable<String>(envVar);
    map['vault_entry_id'] = Variable<String>(vaultEntryId);
    return map;
  }

  DeploySecretBindingsCompanion toCompanion(bool nullToAbsent) {
    return DeploySecretBindingsCompanion(
      projectId: Value(projectId),
      environment: Value(environment),
      envVar: Value(envVar),
      vaultEntryId: Value(vaultEntryId),
    );
  }

  factory DeploySecretBindingRow.fromJson(Map<String, dynamic> json, {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return DeploySecretBindingRow(
      projectId: serializer.fromJson<String>(json['projectId']),
      environment: serializer.fromJson<String>(json['environment']),
      envVar: serializer.fromJson<String>(json['envVar']),
      vaultEntryId: serializer.fromJson<String>(json['vaultEntryId']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'projectId': serializer.toJson<String>(projectId),
      'environment': serializer.toJson<String>(environment),
      'envVar': serializer.toJson<String>(envVar),
      'vaultEntryId': serializer.toJson<String>(vaultEntryId),
    };
  }

  DeploySecretBindingRow copyWith({
    String? projectId,
    String? environment,
    String? envVar,
    String? vaultEntryId,
  }) => DeploySecretBindingRow(
    projectId: projectId ?? this.projectId,
    environment: environment ?? this.environment,
    envVar: envVar ?? this.envVar,
    vaultEntryId: vaultEntryId ?? this.vaultEntryId,
  );
  DeploySecretBindingRow copyWithCompanion(DeploySecretBindingsCompanion data) {
    return DeploySecretBindingRow(
      projectId: data.projectId.present ? data.projectId.value : this.projectId,
      environment: data.environment.present ? data.environment.value : this.environment,
      envVar: data.envVar.present ? data.envVar.value : this.envVar,
      vaultEntryId: data.vaultEntryId.present ? data.vaultEntryId.value : this.vaultEntryId,
    );
  }

  @override
  String toString() {
    return (StringBuffer('DeploySecretBindingRow(')
          ..write('projectId: $projectId, ')
          ..write('environment: $environment, ')
          ..write('envVar: $envVar, ')
          ..write('vaultEntryId: $vaultEntryId')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(projectId, environment, envVar, vaultEntryId);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is DeploySecretBindingRow &&
          other.projectId == this.projectId &&
          other.environment == this.environment &&
          other.envVar == this.envVar &&
          other.vaultEntryId == this.vaultEntryId);
}

class DeploySecretBindingsCompanion extends UpdateCompanion<DeploySecretBindingRow> {
  final Value<String> projectId;
  final Value<String> environment;
  final Value<String> envVar;
  final Value<String> vaultEntryId;
  final Value<int> rowid;
  const DeploySecretBindingsCompanion({
    this.projectId = const Value.absent(),
    this.environment = const Value.absent(),
    this.envVar = const Value.absent(),
    this.vaultEntryId = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  DeploySecretBindingsCompanion.insert({
    required String projectId,
    required String environment,
    required String envVar,
    required String vaultEntryId,
    this.rowid = const Value.absent(),
  }) : projectId = Value(projectId),
       environment = Value(environment),
       envVar = Value(envVar),
       vaultEntryId = Value(vaultEntryId);
  static Insertable<DeploySecretBindingRow> custom({
    Expression<String>? projectId,
    Expression<String>? environment,
    Expression<String>? envVar,
    Expression<String>? vaultEntryId,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (projectId != null) 'project_id': projectId,
      if (environment != null) 'environment': environment,
      if (envVar != null) 'env_var': envVar,
      if (vaultEntryId != null) 'vault_entry_id': vaultEntryId,
      if (rowid != null) 'rowid': rowid,
    });
  }

  DeploySecretBindingsCompanion copyWith({
    Value<String>? projectId,
    Value<String>? environment,
    Value<String>? envVar,
    Value<String>? vaultEntryId,
    Value<int>? rowid,
  }) {
    return DeploySecretBindingsCompanion(
      projectId: projectId ?? this.projectId,
      environment: environment ?? this.environment,
      envVar: envVar ?? this.envVar,
      vaultEntryId: vaultEntryId ?? this.vaultEntryId,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (projectId.present) {
      map['project_id'] = Variable<String>(projectId.value);
    }
    if (environment.present) {
      map['environment'] = Variable<String>(environment.value);
    }
    if (envVar.present) {
      map['env_var'] = Variable<String>(envVar.value);
    }
    if (vaultEntryId.present) {
      map['vault_entry_id'] = Variable<String>(vaultEntryId.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('DeploySecretBindingsCompanion(')
          ..write('projectId: $projectId, ')
          ..write('environment: $environment, ')
          ..write('envVar: $envVar, ')
          ..write('vaultEntryId: $vaultEntryId, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $RunnerHostsTable extends RunnerHosts with TableInfo<$RunnerHostsTable, RunnerHostRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $RunnerHostsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _nameMeta = const VerificationMeta('name');
  @override
  late final GeneratedColumn<String> name = GeneratedColumn<String>(
    'name',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _serverIdMeta = const VerificationMeta('serverId');
  @override
  late final GeneratedColumn<String> serverId = GeneratedColumn<String>(
    'server_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'UNIQUE REFERENCES servers (id) ON DELETE CASCADE',
    ),
  );
  static const VerificationMeta _labelsMeta = const VerificationMeta('labels');
  @override
  late final GeneratedColumn<String> labels = GeneratedColumn<String>(
    'labels',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('["wp-ci","wp-deploy"]'),
  );
  static const VerificationMeta _enabledMeta = const VerificationMeta('enabled');
  @override
  late final GeneratedColumn<bool> enabled = GeneratedColumn<bool>(
    'enabled',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways('CHECK ("enabled" IN (0, 1))'),
    defaultValue: const Constant(true),
  );
  static const VerificationMeta _drainingMeta = const VerificationMeta('draining');
  @override
  late final GeneratedColumn<bool> draining = GeneratedColumn<bool>(
    'draining',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways('CHECK ("draining" IN (0, 1))'),
    defaultValue: const Constant(false),
  );
  static const VerificationMeta _configJsonMeta = const VerificationMeta('configJson');
  @override
  late final GeneratedColumn<String> configJson = GeneratedColumn<String>(
    'config_json',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('{}'),
  );
  static const VerificationMeta _agentVersionMeta = const VerificationMeta('agentVersion');
  @override
  late final GeneratedColumn<String> agentVersion = GeneratedColumn<String>(
    'agent_version',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _lastSeenMeta = const VerificationMeta('lastSeen');
  @override
  late final GeneratedColumn<DateTime> lastSeen = GeneratedColumn<DateTime>(
    'last_seen',
    aliasedName,
    true,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _lastStatusJsonMeta = const VerificationMeta('lastStatusJson');
  @override
  late final GeneratedColumn<String> lastStatusJson = GeneratedColumn<String>(
    'last_status_json',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _createdAtMeta = const VerificationMeta('createdAt');
  @override
  late final GeneratedColumn<DateTime> createdAt = GeneratedColumn<DateTime>(
    'created_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    name,
    serverId,
    labels,
    enabled,
    draining,
    configJson,
    agentVersion,
    lastSeen,
    lastStatusJson,
    createdAt,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'runner_hosts';
  @override
  VerificationContext validateIntegrity(Insertable<RunnerHostRow> instance, {bool isInserting = false}) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('name')) {
      context.handle(_nameMeta, name.isAcceptableOrUnknown(data['name']!, _nameMeta));
    } else if (isInserting) {
      context.missing(_nameMeta);
    }
    if (data.containsKey('server_id')) {
      context.handle(_serverIdMeta, serverId.isAcceptableOrUnknown(data['server_id']!, _serverIdMeta));
    } else if (isInserting) {
      context.missing(_serverIdMeta);
    }
    if (data.containsKey('labels')) {
      context.handle(_labelsMeta, labels.isAcceptableOrUnknown(data['labels']!, _labelsMeta));
    }
    if (data.containsKey('enabled')) {
      context.handle(_enabledMeta, enabled.isAcceptableOrUnknown(data['enabled']!, _enabledMeta));
    }
    if (data.containsKey('draining')) {
      context.handle(_drainingMeta, draining.isAcceptableOrUnknown(data['draining']!, _drainingMeta));
    }
    if (data.containsKey('config_json')) {
      context.handle(
        _configJsonMeta,
        configJson.isAcceptableOrUnknown(data['config_json']!, _configJsonMeta),
      );
    }
    if (data.containsKey('agent_version')) {
      context.handle(
        _agentVersionMeta,
        agentVersion.isAcceptableOrUnknown(data['agent_version']!, _agentVersionMeta),
      );
    }
    if (data.containsKey('last_seen')) {
      context.handle(_lastSeenMeta, lastSeen.isAcceptableOrUnknown(data['last_seen']!, _lastSeenMeta));
    }
    if (data.containsKey('last_status_json')) {
      context.handle(
        _lastStatusJsonMeta,
        lastStatusJson.isAcceptableOrUnknown(data['last_status_json']!, _lastStatusJsonMeta),
      );
    }
    if (data.containsKey('created_at')) {
      context.handle(_createdAtMeta, createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta));
    } else if (isInserting) {
      context.missing(_createdAtMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  RunnerHostRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return RunnerHostRow(
      id: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}id'])!,
      name: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}name'])!,
      serverId: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}server_id'])!,
      labels: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}labels'])!,
      enabled: attachedDatabase.typeMapping.read(DriftSqlType.bool, data['${effectivePrefix}enabled'])!,
      draining: attachedDatabase.typeMapping.read(DriftSqlType.bool, data['${effectivePrefix}draining'])!,
      configJson: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}config_json'],
      )!,
      agentVersion: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}agent_version'],
      ),
      lastSeen: attachedDatabase.typeMapping.read(DriftSqlType.dateTime, data['${effectivePrefix}last_seen']),
      lastStatusJson: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}last_status_json'],
      ),
      createdAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}created_at'],
      )!,
    );
  }

  @override
  $RunnerHostsTable createAlias(String alias) {
    return $RunnerHostsTable(attachedDatabase, alias);
  }
}

class RunnerHostRow extends DataClass implements Insertable<RunnerHostRow> {
  final String id;
  final String name;
  final String serverId;
  final String labels;
  final bool enabled;
  final bool draining;
  final String configJson;
  final String? agentVersion;
  final DateTime? lastSeen;
  final String? lastStatusJson;
  final DateTime createdAt;
  const RunnerHostRow({
    required this.id,
    required this.name,
    required this.serverId,
    required this.labels,
    required this.enabled,
    required this.draining,
    required this.configJson,
    this.agentVersion,
    this.lastSeen,
    this.lastStatusJson,
    required this.createdAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['name'] = Variable<String>(name);
    map['server_id'] = Variable<String>(serverId);
    map['labels'] = Variable<String>(labels);
    map['enabled'] = Variable<bool>(enabled);
    map['draining'] = Variable<bool>(draining);
    map['config_json'] = Variable<String>(configJson);
    if (!nullToAbsent || agentVersion != null) {
      map['agent_version'] = Variable<String>(agentVersion);
    }
    if (!nullToAbsent || lastSeen != null) {
      map['last_seen'] = Variable<DateTime>(lastSeen);
    }
    if (!nullToAbsent || lastStatusJson != null) {
      map['last_status_json'] = Variable<String>(lastStatusJson);
    }
    map['created_at'] = Variable<DateTime>(createdAt);
    return map;
  }

  RunnerHostsCompanion toCompanion(bool nullToAbsent) {
    return RunnerHostsCompanion(
      id: Value(id),
      name: Value(name),
      serverId: Value(serverId),
      labels: Value(labels),
      enabled: Value(enabled),
      draining: Value(draining),
      configJson: Value(configJson),
      agentVersion: agentVersion == null && nullToAbsent ? const Value.absent() : Value(agentVersion),
      lastSeen: lastSeen == null && nullToAbsent ? const Value.absent() : Value(lastSeen),
      lastStatusJson: lastStatusJson == null && nullToAbsent ? const Value.absent() : Value(lastStatusJson),
      createdAt: Value(createdAt),
    );
  }

  factory RunnerHostRow.fromJson(Map<String, dynamic> json, {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return RunnerHostRow(
      id: serializer.fromJson<String>(json['id']),
      name: serializer.fromJson<String>(json['name']),
      serverId: serializer.fromJson<String>(json['serverId']),
      labels: serializer.fromJson<String>(json['labels']),
      enabled: serializer.fromJson<bool>(json['enabled']),
      draining: serializer.fromJson<bool>(json['draining']),
      configJson: serializer.fromJson<String>(json['configJson']),
      agentVersion: serializer.fromJson<String?>(json['agentVersion']),
      lastSeen: serializer.fromJson<DateTime?>(json['lastSeen']),
      lastStatusJson: serializer.fromJson<String?>(json['lastStatusJson']),
      createdAt: serializer.fromJson<DateTime>(json['createdAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'name': serializer.toJson<String>(name),
      'serverId': serializer.toJson<String>(serverId),
      'labels': serializer.toJson<String>(labels),
      'enabled': serializer.toJson<bool>(enabled),
      'draining': serializer.toJson<bool>(draining),
      'configJson': serializer.toJson<String>(configJson),
      'agentVersion': serializer.toJson<String?>(agentVersion),
      'lastSeen': serializer.toJson<DateTime?>(lastSeen),
      'lastStatusJson': serializer.toJson<String?>(lastStatusJson),
      'createdAt': serializer.toJson<DateTime>(createdAt),
    };
  }

  RunnerHostRow copyWith({
    String? id,
    String? name,
    String? serverId,
    String? labels,
    bool? enabled,
    bool? draining,
    String? configJson,
    Value<String?> agentVersion = const Value.absent(),
    Value<DateTime?> lastSeen = const Value.absent(),
    Value<String?> lastStatusJson = const Value.absent(),
    DateTime? createdAt,
  }) => RunnerHostRow(
    id: id ?? this.id,
    name: name ?? this.name,
    serverId: serverId ?? this.serverId,
    labels: labels ?? this.labels,
    enabled: enabled ?? this.enabled,
    draining: draining ?? this.draining,
    configJson: configJson ?? this.configJson,
    agentVersion: agentVersion.present ? agentVersion.value : this.agentVersion,
    lastSeen: lastSeen.present ? lastSeen.value : this.lastSeen,
    lastStatusJson: lastStatusJson.present ? lastStatusJson.value : this.lastStatusJson,
    createdAt: createdAt ?? this.createdAt,
  );
  RunnerHostRow copyWithCompanion(RunnerHostsCompanion data) {
    return RunnerHostRow(
      id: data.id.present ? data.id.value : this.id,
      name: data.name.present ? data.name.value : this.name,
      serverId: data.serverId.present ? data.serverId.value : this.serverId,
      labels: data.labels.present ? data.labels.value : this.labels,
      enabled: data.enabled.present ? data.enabled.value : this.enabled,
      draining: data.draining.present ? data.draining.value : this.draining,
      configJson: data.configJson.present ? data.configJson.value : this.configJson,
      agentVersion: data.agentVersion.present ? data.agentVersion.value : this.agentVersion,
      lastSeen: data.lastSeen.present ? data.lastSeen.value : this.lastSeen,
      lastStatusJson: data.lastStatusJson.present ? data.lastStatusJson.value : this.lastStatusJson,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('RunnerHostRow(')
          ..write('id: $id, ')
          ..write('name: $name, ')
          ..write('serverId: $serverId, ')
          ..write('labels: $labels, ')
          ..write('enabled: $enabled, ')
          ..write('draining: $draining, ')
          ..write('configJson: $configJson, ')
          ..write('agentVersion: $agentVersion, ')
          ..write('lastSeen: $lastSeen, ')
          ..write('lastStatusJson: $lastStatusJson, ')
          ..write('createdAt: $createdAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    id,
    name,
    serverId,
    labels,
    enabled,
    draining,
    configJson,
    agentVersion,
    lastSeen,
    lastStatusJson,
    createdAt,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is RunnerHostRow &&
          other.id == this.id &&
          other.name == this.name &&
          other.serverId == this.serverId &&
          other.labels == this.labels &&
          other.enabled == this.enabled &&
          other.draining == this.draining &&
          other.configJson == this.configJson &&
          other.agentVersion == this.agentVersion &&
          other.lastSeen == this.lastSeen &&
          other.lastStatusJson == this.lastStatusJson &&
          other.createdAt == this.createdAt);
}

class RunnerHostsCompanion extends UpdateCompanion<RunnerHostRow> {
  final Value<String> id;
  final Value<String> name;
  final Value<String> serverId;
  final Value<String> labels;
  final Value<bool> enabled;
  final Value<bool> draining;
  final Value<String> configJson;
  final Value<String?> agentVersion;
  final Value<DateTime?> lastSeen;
  final Value<String?> lastStatusJson;
  final Value<DateTime> createdAt;
  final Value<int> rowid;
  const RunnerHostsCompanion({
    this.id = const Value.absent(),
    this.name = const Value.absent(),
    this.serverId = const Value.absent(),
    this.labels = const Value.absent(),
    this.enabled = const Value.absent(),
    this.draining = const Value.absent(),
    this.configJson = const Value.absent(),
    this.agentVersion = const Value.absent(),
    this.lastSeen = const Value.absent(),
    this.lastStatusJson = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  RunnerHostsCompanion.insert({
    required String id,
    required String name,
    required String serverId,
    this.labels = const Value.absent(),
    this.enabled = const Value.absent(),
    this.draining = const Value.absent(),
    this.configJson = const Value.absent(),
    this.agentVersion = const Value.absent(),
    this.lastSeen = const Value.absent(),
    this.lastStatusJson = const Value.absent(),
    required DateTime createdAt,
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       name = Value(name),
       serverId = Value(serverId),
       createdAt = Value(createdAt);
  static Insertable<RunnerHostRow> custom({
    Expression<String>? id,
    Expression<String>? name,
    Expression<String>? serverId,
    Expression<String>? labels,
    Expression<bool>? enabled,
    Expression<bool>? draining,
    Expression<String>? configJson,
    Expression<String>? agentVersion,
    Expression<DateTime>? lastSeen,
    Expression<String>? lastStatusJson,
    Expression<DateTime>? createdAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (name != null) 'name': name,
      if (serverId != null) 'server_id': serverId,
      if (labels != null) 'labels': labels,
      if (enabled != null) 'enabled': enabled,
      if (draining != null) 'draining': draining,
      if (configJson != null) 'config_json': configJson,
      if (agentVersion != null) 'agent_version': agentVersion,
      if (lastSeen != null) 'last_seen': lastSeen,
      if (lastStatusJson != null) 'last_status_json': lastStatusJson,
      if (createdAt != null) 'created_at': createdAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  RunnerHostsCompanion copyWith({
    Value<String>? id,
    Value<String>? name,
    Value<String>? serverId,
    Value<String>? labels,
    Value<bool>? enabled,
    Value<bool>? draining,
    Value<String>? configJson,
    Value<String?>? agentVersion,
    Value<DateTime?>? lastSeen,
    Value<String?>? lastStatusJson,
    Value<DateTime>? createdAt,
    Value<int>? rowid,
  }) {
    return RunnerHostsCompanion(
      id: id ?? this.id,
      name: name ?? this.name,
      serverId: serverId ?? this.serverId,
      labels: labels ?? this.labels,
      enabled: enabled ?? this.enabled,
      draining: draining ?? this.draining,
      configJson: configJson ?? this.configJson,
      agentVersion: agentVersion ?? this.agentVersion,
      lastSeen: lastSeen ?? this.lastSeen,
      lastStatusJson: lastStatusJson ?? this.lastStatusJson,
      createdAt: createdAt ?? this.createdAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (name.present) {
      map['name'] = Variable<String>(name.value);
    }
    if (serverId.present) {
      map['server_id'] = Variable<String>(serverId.value);
    }
    if (labels.present) {
      map['labels'] = Variable<String>(labels.value);
    }
    if (enabled.present) {
      map['enabled'] = Variable<bool>(enabled.value);
    }
    if (draining.present) {
      map['draining'] = Variable<bool>(draining.value);
    }
    if (configJson.present) {
      map['config_json'] = Variable<String>(configJson.value);
    }
    if (agentVersion.present) {
      map['agent_version'] = Variable<String>(agentVersion.value);
    }
    if (lastSeen.present) {
      map['last_seen'] = Variable<DateTime>(lastSeen.value);
    }
    if (lastStatusJson.present) {
      map['last_status_json'] = Variable<String>(lastStatusJson.value);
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
    return (StringBuffer('RunnerHostsCompanion(')
          ..write('id: $id, ')
          ..write('name: $name, ')
          ..write('serverId: $serverId, ')
          ..write('labels: $labels, ')
          ..write('enabled: $enabled, ')
          ..write('draining: $draining, ')
          ..write('configJson: $configJson, ')
          ..write('agentVersion: $agentVersion, ')
          ..write('lastSeen: $lastSeen, ')
          ..write('lastStatusJson: $lastStatusJson, ')
          ..write('createdAt: $createdAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $ProjectHostPinsTable extends ProjectHostPins with TableInfo<$ProjectHostPinsTable, ProjectHostPinRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $ProjectHostPinsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _projectIdMeta = const VerificationMeta('projectId');
  @override
  late final GeneratedColumn<String> projectId = GeneratedColumn<String>(
    'project_id',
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
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    defaultConstraints: GeneratedColumn.constraintIsAlways('REFERENCES runner_hosts (id) ON DELETE CASCADE'),
  );
  @override
  List<GeneratedColumn> get $columns => [projectId, hostId];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'project_host_pins';
  @override
  VerificationContext validateIntegrity(Insertable<ProjectHostPinRow> instance, {bool isInserting = false}) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('project_id')) {
      context.handle(_projectIdMeta, projectId.isAcceptableOrUnknown(data['project_id']!, _projectIdMeta));
    } else if (isInserting) {
      context.missing(_projectIdMeta);
    }
    if (data.containsKey('host_id')) {
      context.handle(_hostIdMeta, hostId.isAcceptableOrUnknown(data['host_id']!, _hostIdMeta));
    } else if (isInserting) {
      context.missing(_hostIdMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {projectId, hostId};
  @override
  ProjectHostPinRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return ProjectHostPinRow(
      projectId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}project_id'],
      )!,
      hostId: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}host_id'])!,
    );
  }

  @override
  $ProjectHostPinsTable createAlias(String alias) {
    return $ProjectHostPinsTable(attachedDatabase, alias);
  }
}

class ProjectHostPinRow extends DataClass implements Insertable<ProjectHostPinRow> {
  final String projectId;
  final String hostId;
  const ProjectHostPinRow({required this.projectId, required this.hostId});
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['project_id'] = Variable<String>(projectId);
    map['host_id'] = Variable<String>(hostId);
    return map;
  }

  ProjectHostPinsCompanion toCompanion(bool nullToAbsent) {
    return ProjectHostPinsCompanion(projectId: Value(projectId), hostId: Value(hostId));
  }

  factory ProjectHostPinRow.fromJson(Map<String, dynamic> json, {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return ProjectHostPinRow(
      projectId: serializer.fromJson<String>(json['projectId']),
      hostId: serializer.fromJson<String>(json['hostId']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'projectId': serializer.toJson<String>(projectId),
      'hostId': serializer.toJson<String>(hostId),
    };
  }

  ProjectHostPinRow copyWith({String? projectId, String? hostId}) =>
      ProjectHostPinRow(projectId: projectId ?? this.projectId, hostId: hostId ?? this.hostId);
  ProjectHostPinRow copyWithCompanion(ProjectHostPinsCompanion data) {
    return ProjectHostPinRow(
      projectId: data.projectId.present ? data.projectId.value : this.projectId,
      hostId: data.hostId.present ? data.hostId.value : this.hostId,
    );
  }

  @override
  String toString() {
    return (StringBuffer('ProjectHostPinRow(')
          ..write('projectId: $projectId, ')
          ..write('hostId: $hostId')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(projectId, hostId);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is ProjectHostPinRow && other.projectId == this.projectId && other.hostId == this.hostId);
}

class ProjectHostPinsCompanion extends UpdateCompanion<ProjectHostPinRow> {
  final Value<String> projectId;
  final Value<String> hostId;
  final Value<int> rowid;
  const ProjectHostPinsCompanion({
    this.projectId = const Value.absent(),
    this.hostId = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  ProjectHostPinsCompanion.insert({
    required String projectId,
    required String hostId,
    this.rowid = const Value.absent(),
  }) : projectId = Value(projectId),
       hostId = Value(hostId);
  static Insertable<ProjectHostPinRow> custom({
    Expression<String>? projectId,
    Expression<String>? hostId,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (projectId != null) 'project_id': projectId,
      if (hostId != null) 'host_id': hostId,
      if (rowid != null) 'rowid': rowid,
    });
  }

  ProjectHostPinsCompanion copyWith({Value<String>? projectId, Value<String>? hostId, Value<int>? rowid}) {
    return ProjectHostPinsCompanion(
      projectId: projectId ?? this.projectId,
      hostId: hostId ?? this.hostId,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (projectId.present) {
      map['project_id'] = Variable<String>(projectId.value);
    }
    if (hostId.present) {
      map['host_id'] = Variable<String>(hostId.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('ProjectHostPinsCompanion(')
          ..write('projectId: $projectId, ')
          ..write('hostId: $hostId, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $LocalDeployRunsTable extends LocalDeployRuns with TableInfo<$LocalDeployRunsTable, LocalDeployRunRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $LocalDeployRunsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _projectIdMeta = const VerificationMeta('projectId');
  @override
  late final GeneratedColumn<String> projectId = GeneratedColumn<String>(
    'project_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _repoMeta = const VerificationMeta('repo');
  @override
  late final GeneratedColumn<String> repo = GeneratedColumn<String>(
    'repo',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _environmentMeta = const VerificationMeta('environment');
  @override
  late final GeneratedColumn<String> environment = GeneratedColumn<String>(
    'environment',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _refMeta = const VerificationMeta('ref');
  @override
  late final GeneratedColumn<String> ref = GeneratedColumn<String>(
    'ref',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _shaMeta = const VerificationMeta('sha');
  @override
  late final GeneratedColumn<String> sha = GeneratedColumn<String>(
    'sha',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _githubDeploymentIdMeta = const VerificationMeta('githubDeploymentId');
  @override
  late final GeneratedColumn<int> githubDeploymentId = GeneratedColumn<int>(
    'github_deployment_id',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _statusMeta = const VerificationMeta('status');
  @override
  late final GeneratedColumn<String> status = GeneratedColumn<String>(
    'status',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _exitCodeMeta = const VerificationMeta('exitCode');
  @override
  late final GeneratedColumn<int> exitCode = GeneratedColumn<int>(
    'exit_code',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _worktreePathMeta = const VerificationMeta('worktreePath');
  @override
  late final GeneratedColumn<String> worktreePath = GeneratedColumn<String>(
    'worktree_path',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _startedAtMeta = const VerificationMeta('startedAt');
  @override
  late final GeneratedColumn<DateTime> startedAt = GeneratedColumn<DateTime>(
    'started_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _finishedAtMeta = const VerificationMeta('finishedAt');
  @override
  late final GeneratedColumn<DateTime> finishedAt = GeneratedColumn<DateTime>(
    'finished_at',
    aliasedName,
    true,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: false,
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    projectId,
    repo,
    environment,
    ref,
    sha,
    githubDeploymentId,
    status,
    exitCode,
    worktreePath,
    startedAt,
    finishedAt,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'local_deploy_runs';
  @override
  VerificationContext validateIntegrity(Insertable<LocalDeployRunRow> instance, {bool isInserting = false}) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('project_id')) {
      context.handle(_projectIdMeta, projectId.isAcceptableOrUnknown(data['project_id']!, _projectIdMeta));
    } else if (isInserting) {
      context.missing(_projectIdMeta);
    }
    if (data.containsKey('repo')) {
      context.handle(_repoMeta, repo.isAcceptableOrUnknown(data['repo']!, _repoMeta));
    } else if (isInserting) {
      context.missing(_repoMeta);
    }
    if (data.containsKey('environment')) {
      context.handle(
        _environmentMeta,
        environment.isAcceptableOrUnknown(data['environment']!, _environmentMeta),
      );
    } else if (isInserting) {
      context.missing(_environmentMeta);
    }
    if (data.containsKey('ref')) {
      context.handle(_refMeta, ref.isAcceptableOrUnknown(data['ref']!, _refMeta));
    } else if (isInserting) {
      context.missing(_refMeta);
    }
    if (data.containsKey('sha')) {
      context.handle(_shaMeta, sha.isAcceptableOrUnknown(data['sha']!, _shaMeta));
    } else if (isInserting) {
      context.missing(_shaMeta);
    }
    if (data.containsKey('github_deployment_id')) {
      context.handle(
        _githubDeploymentIdMeta,
        githubDeploymentId.isAcceptableOrUnknown(data['github_deployment_id']!, _githubDeploymentIdMeta),
      );
    }
    if (data.containsKey('status')) {
      context.handle(_statusMeta, status.isAcceptableOrUnknown(data['status']!, _statusMeta));
    } else if (isInserting) {
      context.missing(_statusMeta);
    }
    if (data.containsKey('exit_code')) {
      context.handle(_exitCodeMeta, exitCode.isAcceptableOrUnknown(data['exit_code']!, _exitCodeMeta));
    }
    if (data.containsKey('worktree_path')) {
      context.handle(
        _worktreePathMeta,
        worktreePath.isAcceptableOrUnknown(data['worktree_path']!, _worktreePathMeta),
      );
    }
    if (data.containsKey('started_at')) {
      context.handle(_startedAtMeta, startedAt.isAcceptableOrUnknown(data['started_at']!, _startedAtMeta));
    } else if (isInserting) {
      context.missing(_startedAtMeta);
    }
    if (data.containsKey('finished_at')) {
      context.handle(
        _finishedAtMeta,
        finishedAt.isAcceptableOrUnknown(data['finished_at']!, _finishedAtMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  LocalDeployRunRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return LocalDeployRunRow(
      id: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}id'])!,
      projectId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}project_id'],
      )!,
      repo: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}repo'])!,
      environment: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}environment'],
      )!,
      ref: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}ref'])!,
      sha: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}sha'])!,
      githubDeploymentId: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}github_deployment_id'],
      ),
      status: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}status'])!,
      exitCode: attachedDatabase.typeMapping.read(DriftSqlType.int, data['${effectivePrefix}exit_code']),
      worktreePath: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}worktree_path'],
      ),
      startedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}started_at'],
      )!,
      finishedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}finished_at'],
      ),
    );
  }

  @override
  $LocalDeployRunsTable createAlias(String alias) {
    return $LocalDeployRunsTable(attachedDatabase, alias);
  }
}

class LocalDeployRunRow extends DataClass implements Insertable<LocalDeployRunRow> {
  final String id;
  final String projectId;

  /// `owner/name`, to update the GitHub deployment after a restart.
  final String repo;

  /// A `VaultEnv.name` (`staging` or `prod`).
  final String environment;
  final String ref;
  final String sha;

  /// Null until GitHub has created the deployment.
  final int? githubDeploymentId;

  /// A `LocalDeployStatus.name`.
  final String status;
  final int? exitCode;

  /// The temporary worktree the command ran in (removed when it ends).
  final String? worktreePath;
  final DateTime startedAt;
  final DateTime? finishedAt;
  const LocalDeployRunRow({
    required this.id,
    required this.projectId,
    required this.repo,
    required this.environment,
    required this.ref,
    required this.sha,
    this.githubDeploymentId,
    required this.status,
    this.exitCode,
    this.worktreePath,
    required this.startedAt,
    this.finishedAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['project_id'] = Variable<String>(projectId);
    map['repo'] = Variable<String>(repo);
    map['environment'] = Variable<String>(environment);
    map['ref'] = Variable<String>(ref);
    map['sha'] = Variable<String>(sha);
    if (!nullToAbsent || githubDeploymentId != null) {
      map['github_deployment_id'] = Variable<int>(githubDeploymentId);
    }
    map['status'] = Variable<String>(status);
    if (!nullToAbsent || exitCode != null) {
      map['exit_code'] = Variable<int>(exitCode);
    }
    if (!nullToAbsent || worktreePath != null) {
      map['worktree_path'] = Variable<String>(worktreePath);
    }
    map['started_at'] = Variable<DateTime>(startedAt);
    if (!nullToAbsent || finishedAt != null) {
      map['finished_at'] = Variable<DateTime>(finishedAt);
    }
    return map;
  }

  LocalDeployRunsCompanion toCompanion(bool nullToAbsent) {
    return LocalDeployRunsCompanion(
      id: Value(id),
      projectId: Value(projectId),
      repo: Value(repo),
      environment: Value(environment),
      ref: Value(ref),
      sha: Value(sha),
      githubDeploymentId: githubDeploymentId == null && nullToAbsent
          ? const Value.absent()
          : Value(githubDeploymentId),
      status: Value(status),
      exitCode: exitCode == null && nullToAbsent ? const Value.absent() : Value(exitCode),
      worktreePath: worktreePath == null && nullToAbsent ? const Value.absent() : Value(worktreePath),
      startedAt: Value(startedAt),
      finishedAt: finishedAt == null && nullToAbsent ? const Value.absent() : Value(finishedAt),
    );
  }

  factory LocalDeployRunRow.fromJson(Map<String, dynamic> json, {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return LocalDeployRunRow(
      id: serializer.fromJson<String>(json['id']),
      projectId: serializer.fromJson<String>(json['projectId']),
      repo: serializer.fromJson<String>(json['repo']),
      environment: serializer.fromJson<String>(json['environment']),
      ref: serializer.fromJson<String>(json['ref']),
      sha: serializer.fromJson<String>(json['sha']),
      githubDeploymentId: serializer.fromJson<int?>(json['githubDeploymentId']),
      status: serializer.fromJson<String>(json['status']),
      exitCode: serializer.fromJson<int?>(json['exitCode']),
      worktreePath: serializer.fromJson<String?>(json['worktreePath']),
      startedAt: serializer.fromJson<DateTime>(json['startedAt']),
      finishedAt: serializer.fromJson<DateTime?>(json['finishedAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'projectId': serializer.toJson<String>(projectId),
      'repo': serializer.toJson<String>(repo),
      'environment': serializer.toJson<String>(environment),
      'ref': serializer.toJson<String>(ref),
      'sha': serializer.toJson<String>(sha),
      'githubDeploymentId': serializer.toJson<int?>(githubDeploymentId),
      'status': serializer.toJson<String>(status),
      'exitCode': serializer.toJson<int?>(exitCode),
      'worktreePath': serializer.toJson<String?>(worktreePath),
      'startedAt': serializer.toJson<DateTime>(startedAt),
      'finishedAt': serializer.toJson<DateTime?>(finishedAt),
    };
  }

  LocalDeployRunRow copyWith({
    String? id,
    String? projectId,
    String? repo,
    String? environment,
    String? ref,
    String? sha,
    Value<int?> githubDeploymentId = const Value.absent(),
    String? status,
    Value<int?> exitCode = const Value.absent(),
    Value<String?> worktreePath = const Value.absent(),
    DateTime? startedAt,
    Value<DateTime?> finishedAt = const Value.absent(),
  }) => LocalDeployRunRow(
    id: id ?? this.id,
    projectId: projectId ?? this.projectId,
    repo: repo ?? this.repo,
    environment: environment ?? this.environment,
    ref: ref ?? this.ref,
    sha: sha ?? this.sha,
    githubDeploymentId: githubDeploymentId.present ? githubDeploymentId.value : this.githubDeploymentId,
    status: status ?? this.status,
    exitCode: exitCode.present ? exitCode.value : this.exitCode,
    worktreePath: worktreePath.present ? worktreePath.value : this.worktreePath,
    startedAt: startedAt ?? this.startedAt,
    finishedAt: finishedAt.present ? finishedAt.value : this.finishedAt,
  );
  LocalDeployRunRow copyWithCompanion(LocalDeployRunsCompanion data) {
    return LocalDeployRunRow(
      id: data.id.present ? data.id.value : this.id,
      projectId: data.projectId.present ? data.projectId.value : this.projectId,
      repo: data.repo.present ? data.repo.value : this.repo,
      environment: data.environment.present ? data.environment.value : this.environment,
      ref: data.ref.present ? data.ref.value : this.ref,
      sha: data.sha.present ? data.sha.value : this.sha,
      githubDeploymentId: data.githubDeploymentId.present
          ? data.githubDeploymentId.value
          : this.githubDeploymentId,
      status: data.status.present ? data.status.value : this.status,
      exitCode: data.exitCode.present ? data.exitCode.value : this.exitCode,
      worktreePath: data.worktreePath.present ? data.worktreePath.value : this.worktreePath,
      startedAt: data.startedAt.present ? data.startedAt.value : this.startedAt,
      finishedAt: data.finishedAt.present ? data.finishedAt.value : this.finishedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('LocalDeployRunRow(')
          ..write('id: $id, ')
          ..write('projectId: $projectId, ')
          ..write('repo: $repo, ')
          ..write('environment: $environment, ')
          ..write('ref: $ref, ')
          ..write('sha: $sha, ')
          ..write('githubDeploymentId: $githubDeploymentId, ')
          ..write('status: $status, ')
          ..write('exitCode: $exitCode, ')
          ..write('worktreePath: $worktreePath, ')
          ..write('startedAt: $startedAt, ')
          ..write('finishedAt: $finishedAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    id,
    projectId,
    repo,
    environment,
    ref,
    sha,
    githubDeploymentId,
    status,
    exitCode,
    worktreePath,
    startedAt,
    finishedAt,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is LocalDeployRunRow &&
          other.id == this.id &&
          other.projectId == this.projectId &&
          other.repo == this.repo &&
          other.environment == this.environment &&
          other.ref == this.ref &&
          other.sha == this.sha &&
          other.githubDeploymentId == this.githubDeploymentId &&
          other.status == this.status &&
          other.exitCode == this.exitCode &&
          other.worktreePath == this.worktreePath &&
          other.startedAt == this.startedAt &&
          other.finishedAt == this.finishedAt);
}

class LocalDeployRunsCompanion extends UpdateCompanion<LocalDeployRunRow> {
  final Value<String> id;
  final Value<String> projectId;
  final Value<String> repo;
  final Value<String> environment;
  final Value<String> ref;
  final Value<String> sha;
  final Value<int?> githubDeploymentId;
  final Value<String> status;
  final Value<int?> exitCode;
  final Value<String?> worktreePath;
  final Value<DateTime> startedAt;
  final Value<DateTime?> finishedAt;
  final Value<int> rowid;
  const LocalDeployRunsCompanion({
    this.id = const Value.absent(),
    this.projectId = const Value.absent(),
    this.repo = const Value.absent(),
    this.environment = const Value.absent(),
    this.ref = const Value.absent(),
    this.sha = const Value.absent(),
    this.githubDeploymentId = const Value.absent(),
    this.status = const Value.absent(),
    this.exitCode = const Value.absent(),
    this.worktreePath = const Value.absent(),
    this.startedAt = const Value.absent(),
    this.finishedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  LocalDeployRunsCompanion.insert({
    required String id,
    required String projectId,
    required String repo,
    required String environment,
    required String ref,
    required String sha,
    this.githubDeploymentId = const Value.absent(),
    required String status,
    this.exitCode = const Value.absent(),
    this.worktreePath = const Value.absent(),
    required DateTime startedAt,
    this.finishedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       projectId = Value(projectId),
       repo = Value(repo),
       environment = Value(environment),
       ref = Value(ref),
       sha = Value(sha),
       status = Value(status),
       startedAt = Value(startedAt);
  static Insertable<LocalDeployRunRow> custom({
    Expression<String>? id,
    Expression<String>? projectId,
    Expression<String>? repo,
    Expression<String>? environment,
    Expression<String>? ref,
    Expression<String>? sha,
    Expression<int>? githubDeploymentId,
    Expression<String>? status,
    Expression<int>? exitCode,
    Expression<String>? worktreePath,
    Expression<DateTime>? startedAt,
    Expression<DateTime>? finishedAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (projectId != null) 'project_id': projectId,
      if (repo != null) 'repo': repo,
      if (environment != null) 'environment': environment,
      if (ref != null) 'ref': ref,
      if (sha != null) 'sha': sha,
      if (githubDeploymentId != null) 'github_deployment_id': githubDeploymentId,
      if (status != null) 'status': status,
      if (exitCode != null) 'exit_code': exitCode,
      if (worktreePath != null) 'worktree_path': worktreePath,
      if (startedAt != null) 'started_at': startedAt,
      if (finishedAt != null) 'finished_at': finishedAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  LocalDeployRunsCompanion copyWith({
    Value<String>? id,
    Value<String>? projectId,
    Value<String>? repo,
    Value<String>? environment,
    Value<String>? ref,
    Value<String>? sha,
    Value<int?>? githubDeploymentId,
    Value<String>? status,
    Value<int?>? exitCode,
    Value<String?>? worktreePath,
    Value<DateTime>? startedAt,
    Value<DateTime?>? finishedAt,
    Value<int>? rowid,
  }) {
    return LocalDeployRunsCompanion(
      id: id ?? this.id,
      projectId: projectId ?? this.projectId,
      repo: repo ?? this.repo,
      environment: environment ?? this.environment,
      ref: ref ?? this.ref,
      sha: sha ?? this.sha,
      githubDeploymentId: githubDeploymentId ?? this.githubDeploymentId,
      status: status ?? this.status,
      exitCode: exitCode ?? this.exitCode,
      worktreePath: worktreePath ?? this.worktreePath,
      startedAt: startedAt ?? this.startedAt,
      finishedAt: finishedAt ?? this.finishedAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (projectId.present) {
      map['project_id'] = Variable<String>(projectId.value);
    }
    if (repo.present) {
      map['repo'] = Variable<String>(repo.value);
    }
    if (environment.present) {
      map['environment'] = Variable<String>(environment.value);
    }
    if (ref.present) {
      map['ref'] = Variable<String>(ref.value);
    }
    if (sha.present) {
      map['sha'] = Variable<String>(sha.value);
    }
    if (githubDeploymentId.present) {
      map['github_deployment_id'] = Variable<int>(githubDeploymentId.value);
    }
    if (status.present) {
      map['status'] = Variable<String>(status.value);
    }
    if (exitCode.present) {
      map['exit_code'] = Variable<int>(exitCode.value);
    }
    if (worktreePath.present) {
      map['worktree_path'] = Variable<String>(worktreePath.value);
    }
    if (startedAt.present) {
      map['started_at'] = Variable<DateTime>(startedAt.value);
    }
    if (finishedAt.present) {
      map['finished_at'] = Variable<DateTime>(finishedAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('LocalDeployRunsCompanion(')
          ..write('id: $id, ')
          ..write('projectId: $projectId, ')
          ..write('repo: $repo, ')
          ..write('environment: $environment, ')
          ..write('ref: $ref, ')
          ..write('sha: $sha, ')
          ..write('githubDeploymentId: $githubDeploymentId, ')
          ..write('status: $status, ')
          ..write('exitCode: $exitCode, ')
          ..write('worktreePath: $worktreePath, ')
          ..write('startedAt: $startedAt, ')
          ..write('finishedAt: $finishedAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $AgentRunsTable extends AgentRuns with TableInfo<$AgentRunsTable, AgentRunRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $AgentRunsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _projectIdMeta = const VerificationMeta('projectId');
  @override
  late final GeneratedColumn<String> projectId = GeneratedColumn<String>(
    'project_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _statusMeta = const VerificationMeta('status');
  @override
  late final GeneratedColumn<String> status = GeneratedColumn<String>(
    'status',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _updatedAtMeta = const VerificationMeta('updatedAt');
  @override
  late final GeneratedColumn<DateTime> updatedAt = GeneratedColumn<DateTime>(
    'updated_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _jsonMeta = const VerificationMeta('json');
  @override
  late final GeneratedColumn<String> json = GeneratedColumn<String>(
    'json',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [id, projectId, status, updatedAt, json];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'agent_runs';
  @override
  VerificationContext validateIntegrity(Insertable<AgentRunRow> instance, {bool isInserting = false}) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('project_id')) {
      context.handle(_projectIdMeta, projectId.isAcceptableOrUnknown(data['project_id']!, _projectIdMeta));
    } else if (isInserting) {
      context.missing(_projectIdMeta);
    }
    if (data.containsKey('status')) {
      context.handle(_statusMeta, status.isAcceptableOrUnknown(data['status']!, _statusMeta));
    } else if (isInserting) {
      context.missing(_statusMeta);
    }
    if (data.containsKey('updated_at')) {
      context.handle(_updatedAtMeta, updatedAt.isAcceptableOrUnknown(data['updated_at']!, _updatedAtMeta));
    } else if (isInserting) {
      context.missing(_updatedAtMeta);
    }
    if (data.containsKey('json')) {
      context.handle(_jsonMeta, json.isAcceptableOrUnknown(data['json']!, _jsonMeta));
    } else if (isInserting) {
      context.missing(_jsonMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  AgentRunRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return AgentRunRow(
      id: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}id'])!,
      projectId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}project_id'],
      )!,
      status: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}status'])!,
      updatedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}updated_at'],
      )!,
      json: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}json'])!,
    );
  }

  @override
  $AgentRunsTable createAlias(String alias) {
    return $AgentRunsTable(attachedDatabase, alias);
  }
}

class AgentRunRow extends DataClass implements Insertable<AgentRunRow> {
  final String id;
  final String projectId;

  /// An `AgentRunStatus.name`.
  final String status;
  final DateTime updatedAt;

  /// `AgentRun.toJson()`.
  final String json;
  const AgentRunRow({
    required this.id,
    required this.projectId,
    required this.status,
    required this.updatedAt,
    required this.json,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['project_id'] = Variable<String>(projectId);
    map['status'] = Variable<String>(status);
    map['updated_at'] = Variable<DateTime>(updatedAt);
    map['json'] = Variable<String>(json);
    return map;
  }

  AgentRunsCompanion toCompanion(bool nullToAbsent) {
    return AgentRunsCompanion(
      id: Value(id),
      projectId: Value(projectId),
      status: Value(status),
      updatedAt: Value(updatedAt),
      json: Value(json),
    );
  }

  factory AgentRunRow.fromJson(Map<String, dynamic> json, {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return AgentRunRow(
      id: serializer.fromJson<String>(json['id']),
      projectId: serializer.fromJson<String>(json['projectId']),
      status: serializer.fromJson<String>(json['status']),
      updatedAt: serializer.fromJson<DateTime>(json['updatedAt']),
      json: serializer.fromJson<String>(json['json']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'projectId': serializer.toJson<String>(projectId),
      'status': serializer.toJson<String>(status),
      'updatedAt': serializer.toJson<DateTime>(updatedAt),
      'json': serializer.toJson<String>(json),
    };
  }

  AgentRunRow copyWith({String? id, String? projectId, String? status, DateTime? updatedAt, String? json}) =>
      AgentRunRow(
        id: id ?? this.id,
        projectId: projectId ?? this.projectId,
        status: status ?? this.status,
        updatedAt: updatedAt ?? this.updatedAt,
        json: json ?? this.json,
      );
  AgentRunRow copyWithCompanion(AgentRunsCompanion data) {
    return AgentRunRow(
      id: data.id.present ? data.id.value : this.id,
      projectId: data.projectId.present ? data.projectId.value : this.projectId,
      status: data.status.present ? data.status.value : this.status,
      updatedAt: data.updatedAt.present ? data.updatedAt.value : this.updatedAt,
      json: data.json.present ? data.json.value : this.json,
    );
  }

  @override
  String toString() {
    return (StringBuffer('AgentRunRow(')
          ..write('id: $id, ')
          ..write('projectId: $projectId, ')
          ..write('status: $status, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('json: $json')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(id, projectId, status, updatedAt, json);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is AgentRunRow &&
          other.id == this.id &&
          other.projectId == this.projectId &&
          other.status == this.status &&
          other.updatedAt == this.updatedAt &&
          other.json == this.json);
}

class AgentRunsCompanion extends UpdateCompanion<AgentRunRow> {
  final Value<String> id;
  final Value<String> projectId;
  final Value<String> status;
  final Value<DateTime> updatedAt;
  final Value<String> json;
  final Value<int> rowid;
  const AgentRunsCompanion({
    this.id = const Value.absent(),
    this.projectId = const Value.absent(),
    this.status = const Value.absent(),
    this.updatedAt = const Value.absent(),
    this.json = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  AgentRunsCompanion.insert({
    required String id,
    required String projectId,
    required String status,
    required DateTime updatedAt,
    required String json,
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       projectId = Value(projectId),
       status = Value(status),
       updatedAt = Value(updatedAt),
       json = Value(json);
  static Insertable<AgentRunRow> custom({
    Expression<String>? id,
    Expression<String>? projectId,
    Expression<String>? status,
    Expression<DateTime>? updatedAt,
    Expression<String>? json,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (projectId != null) 'project_id': projectId,
      if (status != null) 'status': status,
      if (updatedAt != null) 'updated_at': updatedAt,
      if (json != null) 'json': json,
      if (rowid != null) 'rowid': rowid,
    });
  }

  AgentRunsCompanion copyWith({
    Value<String>? id,
    Value<String>? projectId,
    Value<String>? status,
    Value<DateTime>? updatedAt,
    Value<String>? json,
    Value<int>? rowid,
  }) {
    return AgentRunsCompanion(
      id: id ?? this.id,
      projectId: projectId ?? this.projectId,
      status: status ?? this.status,
      updatedAt: updatedAt ?? this.updatedAt,
      json: json ?? this.json,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (projectId.present) {
      map['project_id'] = Variable<String>(projectId.value);
    }
    if (status.present) {
      map['status'] = Variable<String>(status.value);
    }
    if (updatedAt.present) {
      map['updated_at'] = Variable<DateTime>(updatedAt.value);
    }
    if (json.present) {
      map['json'] = Variable<String>(json.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('AgentRunsCompanion(')
          ..write('id: $id, ')
          ..write('projectId: $projectId, ')
          ..write('status: $status, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('json: $json, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $AgentRunEventsTable extends AgentRunEvents with TableInfo<$AgentRunEventsTable, AgentRunEventRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $AgentRunEventsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<int> id = GeneratedColumn<int>(
    'id',
    aliasedName,
    false,
    hasAutoIncrement: true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways('PRIMARY KEY AUTOINCREMENT'),
  );
  static const VerificationMeta _runIdMeta = const VerificationMeta('runId');
  @override
  late final GeneratedColumn<String> runId = GeneratedColumn<String>(
    'run_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _kindMeta = const VerificationMeta('kind');
  @override
  late final GeneratedColumn<String> kind = GeneratedColumn<String>(
    'kind',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _bodyMeta = const VerificationMeta('body');
  @override
  late final GeneratedColumn<String> body = GeneratedColumn<String>(
    'body',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _atMeta = const VerificationMeta('at');
  @override
  late final GeneratedColumn<DateTime> at = GeneratedColumn<DateTime>(
    'at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [id, runId, kind, body, at];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'agent_run_events';
  @override
  VerificationContext validateIntegrity(Insertable<AgentRunEventRow> instance, {bool isInserting = false}) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    }
    if (data.containsKey('run_id')) {
      context.handle(_runIdMeta, runId.isAcceptableOrUnknown(data['run_id']!, _runIdMeta));
    } else if (isInserting) {
      context.missing(_runIdMeta);
    }
    if (data.containsKey('kind')) {
      context.handle(_kindMeta, kind.isAcceptableOrUnknown(data['kind']!, _kindMeta));
    } else if (isInserting) {
      context.missing(_kindMeta);
    }
    if (data.containsKey('body')) {
      context.handle(_bodyMeta, body.isAcceptableOrUnknown(data['body']!, _bodyMeta));
    } else if (isInserting) {
      context.missing(_bodyMeta);
    }
    if (data.containsKey('at')) {
      context.handle(_atMeta, at.isAcceptableOrUnknown(data['at']!, _atMeta));
    } else if (isInserting) {
      context.missing(_atMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  AgentRunEventRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return AgentRunEventRow(
      id: attachedDatabase.typeMapping.read(DriftSqlType.int, data['${effectivePrefix}id'])!,
      runId: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}run_id'])!,
      kind: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}kind'])!,
      body: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}body'])!,
      at: attachedDatabase.typeMapping.read(DriftSqlType.dateTime, data['${effectivePrefix}at'])!,
    );
  }

  @override
  $AgentRunEventsTable createAlias(String alias) {
    return $AgentRunEventsTable(attachedDatabase, alias);
  }
}

class AgentRunEventRow extends DataClass implements Insertable<AgentRunEventRow> {
  final int id;
  final String runId;

  /// A `RunLogKind.name`.
  final String kind;
  final String body;
  final DateTime at;
  const AgentRunEventRow({
    required this.id,
    required this.runId,
    required this.kind,
    required this.body,
    required this.at,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<int>(id);
    map['run_id'] = Variable<String>(runId);
    map['kind'] = Variable<String>(kind);
    map['body'] = Variable<String>(body);
    map['at'] = Variable<DateTime>(at);
    return map;
  }

  AgentRunEventsCompanion toCompanion(bool nullToAbsent) {
    return AgentRunEventsCompanion(
      id: Value(id),
      runId: Value(runId),
      kind: Value(kind),
      body: Value(body),
      at: Value(at),
    );
  }

  factory AgentRunEventRow.fromJson(Map<String, dynamic> json, {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return AgentRunEventRow(
      id: serializer.fromJson<int>(json['id']),
      runId: serializer.fromJson<String>(json['runId']),
      kind: serializer.fromJson<String>(json['kind']),
      body: serializer.fromJson<String>(json['body']),
      at: serializer.fromJson<DateTime>(json['at']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<int>(id),
      'runId': serializer.toJson<String>(runId),
      'kind': serializer.toJson<String>(kind),
      'body': serializer.toJson<String>(body),
      'at': serializer.toJson<DateTime>(at),
    };
  }

  AgentRunEventRow copyWith({int? id, String? runId, String? kind, String? body, DateTime? at}) =>
      AgentRunEventRow(
        id: id ?? this.id,
        runId: runId ?? this.runId,
        kind: kind ?? this.kind,
        body: body ?? this.body,
        at: at ?? this.at,
      );
  AgentRunEventRow copyWithCompanion(AgentRunEventsCompanion data) {
    return AgentRunEventRow(
      id: data.id.present ? data.id.value : this.id,
      runId: data.runId.present ? data.runId.value : this.runId,
      kind: data.kind.present ? data.kind.value : this.kind,
      body: data.body.present ? data.body.value : this.body,
      at: data.at.present ? data.at.value : this.at,
    );
  }

  @override
  String toString() {
    return (StringBuffer('AgentRunEventRow(')
          ..write('id: $id, ')
          ..write('runId: $runId, ')
          ..write('kind: $kind, ')
          ..write('body: $body, ')
          ..write('at: $at')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(id, runId, kind, body, at);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is AgentRunEventRow &&
          other.id == this.id &&
          other.runId == this.runId &&
          other.kind == this.kind &&
          other.body == this.body &&
          other.at == this.at);
}

class AgentRunEventsCompanion extends UpdateCompanion<AgentRunEventRow> {
  final Value<int> id;
  final Value<String> runId;
  final Value<String> kind;
  final Value<String> body;
  final Value<DateTime> at;
  const AgentRunEventsCompanion({
    this.id = const Value.absent(),
    this.runId = const Value.absent(),
    this.kind = const Value.absent(),
    this.body = const Value.absent(),
    this.at = const Value.absent(),
  });
  AgentRunEventsCompanion.insert({
    this.id = const Value.absent(),
    required String runId,
    required String kind,
    required String body,
    required DateTime at,
  }) : runId = Value(runId),
       kind = Value(kind),
       body = Value(body),
       at = Value(at);
  static Insertable<AgentRunEventRow> custom({
    Expression<int>? id,
    Expression<String>? runId,
    Expression<String>? kind,
    Expression<String>? body,
    Expression<DateTime>? at,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (runId != null) 'run_id': runId,
      if (kind != null) 'kind': kind,
      if (body != null) 'body': body,
      if (at != null) 'at': at,
    });
  }

  AgentRunEventsCompanion copyWith({
    Value<int>? id,
    Value<String>? runId,
    Value<String>? kind,
    Value<String>? body,
    Value<DateTime>? at,
  }) {
    return AgentRunEventsCompanion(
      id: id ?? this.id,
      runId: runId ?? this.runId,
      kind: kind ?? this.kind,
      body: body ?? this.body,
      at: at ?? this.at,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<int>(id.value);
    }
    if (runId.present) {
      map['run_id'] = Variable<String>(runId.value);
    }
    if (kind.present) {
      map['kind'] = Variable<String>(kind.value);
    }
    if (body.present) {
      map['body'] = Variable<String>(body.value);
    }
    if (at.present) {
      map['at'] = Variable<DateTime>(at.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('AgentRunEventsCompanion(')
          ..write('id: $id, ')
          ..write('runId: $runId, ')
          ..write('kind: $kind, ')
          ..write('body: $body, ')
          ..write('at: $at')
          ..write(')'))
        .toString();
  }
}

class $AgentThreadsTable extends AgentThreads with TableInfo<$AgentThreadsTable, AgentThreadRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $AgentThreadsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _projectIdMeta = const VerificationMeta('projectId');
  @override
  late final GeneratedColumn<String> projectId = GeneratedColumn<String>(
    'project_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _kindMeta = const VerificationMeta('kind');
  @override
  late final GeneratedColumn<String> kind = GeneratedColumn<String>(
    'kind',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _titleMeta = const VerificationMeta('title');
  @override
  late final GeneratedColumn<String> title = GeneratedColumn<String>(
    'title',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _runIdMeta = const VerificationMeta('runId');
  @override
  late final GeneratedColumn<String> runId = GeneratedColumn<String>(
    'run_id',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _issueNumberMeta = const VerificationMeta('issueNumber');
  @override
  late final GeneratedColumn<int> issueNumber = GeneratedColumn<int>(
    'issue_number',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _participantsJsonMeta = const VerificationMeta('participantsJson');
  @override
  late final GeneratedColumn<String> participantsJson = GeneratedColumn<String>(
    'participants_json',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('[]'),
  );
  static const VerificationMeta _needsYouMeta = const VerificationMeta('needsYou');
  @override
  late final GeneratedColumn<bool> needsYou = GeneratedColumn<bool>(
    'needs_you',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways('CHECK ("needs_you" IN (0, 1))'),
    defaultValue: const Constant(false),
  );
  static const VerificationMeta _updatedAtMeta = const VerificationMeta('updatedAt');
  @override
  late final GeneratedColumn<DateTime> updatedAt = GeneratedColumn<DateTime>(
    'updated_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    projectId,
    kind,
    title,
    runId,
    issueNumber,
    participantsJson,
    needsYou,
    updatedAt,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'agent_threads';
  @override
  VerificationContext validateIntegrity(Insertable<AgentThreadRow> instance, {bool isInserting = false}) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('project_id')) {
      context.handle(_projectIdMeta, projectId.isAcceptableOrUnknown(data['project_id']!, _projectIdMeta));
    } else if (isInserting) {
      context.missing(_projectIdMeta);
    }
    if (data.containsKey('kind')) {
      context.handle(_kindMeta, kind.isAcceptableOrUnknown(data['kind']!, _kindMeta));
    } else if (isInserting) {
      context.missing(_kindMeta);
    }
    if (data.containsKey('title')) {
      context.handle(_titleMeta, title.isAcceptableOrUnknown(data['title']!, _titleMeta));
    } else if (isInserting) {
      context.missing(_titleMeta);
    }
    if (data.containsKey('run_id')) {
      context.handle(_runIdMeta, runId.isAcceptableOrUnknown(data['run_id']!, _runIdMeta));
    }
    if (data.containsKey('issue_number')) {
      context.handle(
        _issueNumberMeta,
        issueNumber.isAcceptableOrUnknown(data['issue_number']!, _issueNumberMeta),
      );
    }
    if (data.containsKey('participants_json')) {
      context.handle(
        _participantsJsonMeta,
        participantsJson.isAcceptableOrUnknown(data['participants_json']!, _participantsJsonMeta),
      );
    }
    if (data.containsKey('needs_you')) {
      context.handle(_needsYouMeta, needsYou.isAcceptableOrUnknown(data['needs_you']!, _needsYouMeta));
    }
    if (data.containsKey('updated_at')) {
      context.handle(_updatedAtMeta, updatedAt.isAcceptableOrUnknown(data['updated_at']!, _updatedAtMeta));
    } else if (isInserting) {
      context.missing(_updatedAtMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  AgentThreadRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return AgentThreadRow(
      id: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}id'])!,
      projectId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}project_id'],
      )!,
      kind: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}kind'])!,
      title: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}title'])!,
      runId: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}run_id']),
      issueNumber: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}issue_number'],
      ),
      participantsJson: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}participants_json'],
      )!,
      needsYou: attachedDatabase.typeMapping.read(DriftSqlType.bool, data['${effectivePrefix}needs_you'])!,
      updatedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}updated_at'],
      )!,
    );
  }

  @override
  $AgentThreadsTable createAlias(String alias) {
    return $AgentThreadsTable(attachedDatabase, alias);
  }
}

class AgentThreadRow extends DataClass implements Insertable<AgentThreadRow> {
  final String id;
  final String projectId;

  /// A `ThreadKind.name`.
  final String kind;
  final String title;
  final String? runId;
  final int? issueNumber;

  /// Role ids, JSON array.
  final String participantsJson;
  final bool needsYou;
  final DateTime updatedAt;
  const AgentThreadRow({
    required this.id,
    required this.projectId,
    required this.kind,
    required this.title,
    this.runId,
    this.issueNumber,
    required this.participantsJson,
    required this.needsYou,
    required this.updatedAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['project_id'] = Variable<String>(projectId);
    map['kind'] = Variable<String>(kind);
    map['title'] = Variable<String>(title);
    if (!nullToAbsent || runId != null) {
      map['run_id'] = Variable<String>(runId);
    }
    if (!nullToAbsent || issueNumber != null) {
      map['issue_number'] = Variable<int>(issueNumber);
    }
    map['participants_json'] = Variable<String>(participantsJson);
    map['needs_you'] = Variable<bool>(needsYou);
    map['updated_at'] = Variable<DateTime>(updatedAt);
    return map;
  }

  AgentThreadsCompanion toCompanion(bool nullToAbsent) {
    return AgentThreadsCompanion(
      id: Value(id),
      projectId: Value(projectId),
      kind: Value(kind),
      title: Value(title),
      runId: runId == null && nullToAbsent ? const Value.absent() : Value(runId),
      issueNumber: issueNumber == null && nullToAbsent ? const Value.absent() : Value(issueNumber),
      participantsJson: Value(participantsJson),
      needsYou: Value(needsYou),
      updatedAt: Value(updatedAt),
    );
  }

  factory AgentThreadRow.fromJson(Map<String, dynamic> json, {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return AgentThreadRow(
      id: serializer.fromJson<String>(json['id']),
      projectId: serializer.fromJson<String>(json['projectId']),
      kind: serializer.fromJson<String>(json['kind']),
      title: serializer.fromJson<String>(json['title']),
      runId: serializer.fromJson<String?>(json['runId']),
      issueNumber: serializer.fromJson<int?>(json['issueNumber']),
      participantsJson: serializer.fromJson<String>(json['participantsJson']),
      needsYou: serializer.fromJson<bool>(json['needsYou']),
      updatedAt: serializer.fromJson<DateTime>(json['updatedAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'projectId': serializer.toJson<String>(projectId),
      'kind': serializer.toJson<String>(kind),
      'title': serializer.toJson<String>(title),
      'runId': serializer.toJson<String?>(runId),
      'issueNumber': serializer.toJson<int?>(issueNumber),
      'participantsJson': serializer.toJson<String>(participantsJson),
      'needsYou': serializer.toJson<bool>(needsYou),
      'updatedAt': serializer.toJson<DateTime>(updatedAt),
    };
  }

  AgentThreadRow copyWith({
    String? id,
    String? projectId,
    String? kind,
    String? title,
    Value<String?> runId = const Value.absent(),
    Value<int?> issueNumber = const Value.absent(),
    String? participantsJson,
    bool? needsYou,
    DateTime? updatedAt,
  }) => AgentThreadRow(
    id: id ?? this.id,
    projectId: projectId ?? this.projectId,
    kind: kind ?? this.kind,
    title: title ?? this.title,
    runId: runId.present ? runId.value : this.runId,
    issueNumber: issueNumber.present ? issueNumber.value : this.issueNumber,
    participantsJson: participantsJson ?? this.participantsJson,
    needsYou: needsYou ?? this.needsYou,
    updatedAt: updatedAt ?? this.updatedAt,
  );
  AgentThreadRow copyWithCompanion(AgentThreadsCompanion data) {
    return AgentThreadRow(
      id: data.id.present ? data.id.value : this.id,
      projectId: data.projectId.present ? data.projectId.value : this.projectId,
      kind: data.kind.present ? data.kind.value : this.kind,
      title: data.title.present ? data.title.value : this.title,
      runId: data.runId.present ? data.runId.value : this.runId,
      issueNumber: data.issueNumber.present ? data.issueNumber.value : this.issueNumber,
      participantsJson: data.participantsJson.present ? data.participantsJson.value : this.participantsJson,
      needsYou: data.needsYou.present ? data.needsYou.value : this.needsYou,
      updatedAt: data.updatedAt.present ? data.updatedAt.value : this.updatedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('AgentThreadRow(')
          ..write('id: $id, ')
          ..write('projectId: $projectId, ')
          ..write('kind: $kind, ')
          ..write('title: $title, ')
          ..write('runId: $runId, ')
          ..write('issueNumber: $issueNumber, ')
          ..write('participantsJson: $participantsJson, ')
          ..write('needsYou: $needsYou, ')
          ..write('updatedAt: $updatedAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode =>
      Object.hash(id, projectId, kind, title, runId, issueNumber, participantsJson, needsYou, updatedAt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is AgentThreadRow &&
          other.id == this.id &&
          other.projectId == this.projectId &&
          other.kind == this.kind &&
          other.title == this.title &&
          other.runId == this.runId &&
          other.issueNumber == this.issueNumber &&
          other.participantsJson == this.participantsJson &&
          other.needsYou == this.needsYou &&
          other.updatedAt == this.updatedAt);
}

class AgentThreadsCompanion extends UpdateCompanion<AgentThreadRow> {
  final Value<String> id;
  final Value<String> projectId;
  final Value<String> kind;
  final Value<String> title;
  final Value<String?> runId;
  final Value<int?> issueNumber;
  final Value<String> participantsJson;
  final Value<bool> needsYou;
  final Value<DateTime> updatedAt;
  final Value<int> rowid;
  const AgentThreadsCompanion({
    this.id = const Value.absent(),
    this.projectId = const Value.absent(),
    this.kind = const Value.absent(),
    this.title = const Value.absent(),
    this.runId = const Value.absent(),
    this.issueNumber = const Value.absent(),
    this.participantsJson = const Value.absent(),
    this.needsYou = const Value.absent(),
    this.updatedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  AgentThreadsCompanion.insert({
    required String id,
    required String projectId,
    required String kind,
    required String title,
    this.runId = const Value.absent(),
    this.issueNumber = const Value.absent(),
    this.participantsJson = const Value.absent(),
    this.needsYou = const Value.absent(),
    required DateTime updatedAt,
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       projectId = Value(projectId),
       kind = Value(kind),
       title = Value(title),
       updatedAt = Value(updatedAt);
  static Insertable<AgentThreadRow> custom({
    Expression<String>? id,
    Expression<String>? projectId,
    Expression<String>? kind,
    Expression<String>? title,
    Expression<String>? runId,
    Expression<int>? issueNumber,
    Expression<String>? participantsJson,
    Expression<bool>? needsYou,
    Expression<DateTime>? updatedAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (projectId != null) 'project_id': projectId,
      if (kind != null) 'kind': kind,
      if (title != null) 'title': title,
      if (runId != null) 'run_id': runId,
      if (issueNumber != null) 'issue_number': issueNumber,
      if (participantsJson != null) 'participants_json': participantsJson,
      if (needsYou != null) 'needs_you': needsYou,
      if (updatedAt != null) 'updated_at': updatedAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  AgentThreadsCompanion copyWith({
    Value<String>? id,
    Value<String>? projectId,
    Value<String>? kind,
    Value<String>? title,
    Value<String?>? runId,
    Value<int?>? issueNumber,
    Value<String>? participantsJson,
    Value<bool>? needsYou,
    Value<DateTime>? updatedAt,
    Value<int>? rowid,
  }) {
    return AgentThreadsCompanion(
      id: id ?? this.id,
      projectId: projectId ?? this.projectId,
      kind: kind ?? this.kind,
      title: title ?? this.title,
      runId: runId ?? this.runId,
      issueNumber: issueNumber ?? this.issueNumber,
      participantsJson: participantsJson ?? this.participantsJson,
      needsYou: needsYou ?? this.needsYou,
      updatedAt: updatedAt ?? this.updatedAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (projectId.present) {
      map['project_id'] = Variable<String>(projectId.value);
    }
    if (kind.present) {
      map['kind'] = Variable<String>(kind.value);
    }
    if (title.present) {
      map['title'] = Variable<String>(title.value);
    }
    if (runId.present) {
      map['run_id'] = Variable<String>(runId.value);
    }
    if (issueNumber.present) {
      map['issue_number'] = Variable<int>(issueNumber.value);
    }
    if (participantsJson.present) {
      map['participants_json'] = Variable<String>(participantsJson.value);
    }
    if (needsYou.present) {
      map['needs_you'] = Variable<bool>(needsYou.value);
    }
    if (updatedAt.present) {
      map['updated_at'] = Variable<DateTime>(updatedAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('AgentThreadsCompanion(')
          ..write('id: $id, ')
          ..write('projectId: $projectId, ')
          ..write('kind: $kind, ')
          ..write('title: $title, ')
          ..write('runId: $runId, ')
          ..write('issueNumber: $issueNumber, ')
          ..write('participantsJson: $participantsJson, ')
          ..write('needsYou: $needsYou, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $AgentMessagesTable extends AgentMessages with TableInfo<$AgentMessagesTable, AgentMessageRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $AgentMessagesTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _threadIdMeta = const VerificationMeta('threadId');
  @override
  late final GeneratedColumn<String> threadId = GeneratedColumn<String>(
    'thread_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    defaultConstraints: GeneratedColumn.constraintIsAlways('REFERENCES agent_threads (id) ON DELETE CASCADE'),
  );
  static const VerificationMeta _createdAtMeta = const VerificationMeta('createdAt');
  @override
  late final GeneratedColumn<DateTime> createdAt = GeneratedColumn<DateTime>(
    'created_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _jsonMeta = const VerificationMeta('json');
  @override
  late final GeneratedColumn<String> json = GeneratedColumn<String>(
    'json',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [id, threadId, createdAt, json];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'agent_messages';
  @override
  VerificationContext validateIntegrity(Insertable<AgentMessageRow> instance, {bool isInserting = false}) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('thread_id')) {
      context.handle(_threadIdMeta, threadId.isAcceptableOrUnknown(data['thread_id']!, _threadIdMeta));
    } else if (isInserting) {
      context.missing(_threadIdMeta);
    }
    if (data.containsKey('created_at')) {
      context.handle(_createdAtMeta, createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta));
    } else if (isInserting) {
      context.missing(_createdAtMeta);
    }
    if (data.containsKey('json')) {
      context.handle(_jsonMeta, json.isAcceptableOrUnknown(data['json']!, _jsonMeta));
    } else if (isInserting) {
      context.missing(_jsonMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  AgentMessageRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return AgentMessageRow(
      id: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}id'])!,
      threadId: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}thread_id'])!,
      createdAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}created_at'],
      )!,
      json: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}json'])!,
    );
  }

  @override
  $AgentMessagesTable createAlias(String alias) {
    return $AgentMessagesTable(attachedDatabase, alias);
  }
}

class AgentMessageRow extends DataClass implements Insertable<AgentMessageRow> {
  final String id;
  final String threadId;
  final DateTime createdAt;
  final String json;
  const AgentMessageRow({
    required this.id,
    required this.threadId,
    required this.createdAt,
    required this.json,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['thread_id'] = Variable<String>(threadId);
    map['created_at'] = Variable<DateTime>(createdAt);
    map['json'] = Variable<String>(json);
    return map;
  }

  AgentMessagesCompanion toCompanion(bool nullToAbsent) {
    return AgentMessagesCompanion(
      id: Value(id),
      threadId: Value(threadId),
      createdAt: Value(createdAt),
      json: Value(json),
    );
  }

  factory AgentMessageRow.fromJson(Map<String, dynamic> json, {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return AgentMessageRow(
      id: serializer.fromJson<String>(json['id']),
      threadId: serializer.fromJson<String>(json['threadId']),
      createdAt: serializer.fromJson<DateTime>(json['createdAt']),
      json: serializer.fromJson<String>(json['json']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'threadId': serializer.toJson<String>(threadId),
      'createdAt': serializer.toJson<DateTime>(createdAt),
      'json': serializer.toJson<String>(json),
    };
  }

  AgentMessageRow copyWith({String? id, String? threadId, DateTime? createdAt, String? json}) =>
      AgentMessageRow(
        id: id ?? this.id,
        threadId: threadId ?? this.threadId,
        createdAt: createdAt ?? this.createdAt,
        json: json ?? this.json,
      );
  AgentMessageRow copyWithCompanion(AgentMessagesCompanion data) {
    return AgentMessageRow(
      id: data.id.present ? data.id.value : this.id,
      threadId: data.threadId.present ? data.threadId.value : this.threadId,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
      json: data.json.present ? data.json.value : this.json,
    );
  }

  @override
  String toString() {
    return (StringBuffer('AgentMessageRow(')
          ..write('id: $id, ')
          ..write('threadId: $threadId, ')
          ..write('createdAt: $createdAt, ')
          ..write('json: $json')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(id, threadId, createdAt, json);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is AgentMessageRow &&
          other.id == this.id &&
          other.threadId == this.threadId &&
          other.createdAt == this.createdAt &&
          other.json == this.json);
}

class AgentMessagesCompanion extends UpdateCompanion<AgentMessageRow> {
  final Value<String> id;
  final Value<String> threadId;
  final Value<DateTime> createdAt;
  final Value<String> json;
  final Value<int> rowid;
  const AgentMessagesCompanion({
    this.id = const Value.absent(),
    this.threadId = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.json = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  AgentMessagesCompanion.insert({
    required String id,
    required String threadId,
    required DateTime createdAt,
    required String json,
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       threadId = Value(threadId),
       createdAt = Value(createdAt),
       json = Value(json);
  static Insertable<AgentMessageRow> custom({
    Expression<String>? id,
    Expression<String>? threadId,
    Expression<DateTime>? createdAt,
    Expression<String>? json,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (threadId != null) 'thread_id': threadId,
      if (createdAt != null) 'created_at': createdAt,
      if (json != null) 'json': json,
      if (rowid != null) 'rowid': rowid,
    });
  }

  AgentMessagesCompanion copyWith({
    Value<String>? id,
    Value<String>? threadId,
    Value<DateTime>? createdAt,
    Value<String>? json,
    Value<int>? rowid,
  }) {
    return AgentMessagesCompanion(
      id: id ?? this.id,
      threadId: threadId ?? this.threadId,
      createdAt: createdAt ?? this.createdAt,
      json: json ?? this.json,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (threadId.present) {
      map['thread_id'] = Variable<String>(threadId.value);
    }
    if (createdAt.present) {
      map['created_at'] = Variable<DateTime>(createdAt.value);
    }
    if (json.present) {
      map['json'] = Variable<String>(json.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('AgentMessagesCompanion(')
          ..write('id: $id, ')
          ..write('threadId: $threadId, ')
          ..write('createdAt: $createdAt, ')
          ..write('json: $json, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $TokenLedgerTable extends TokenLedger with TableInfo<$TokenLedgerTable, TokenLedgerRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $TokenLedgerTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _runIdMeta = const VerificationMeta('runId');
  @override
  late final GeneratedColumn<String> runId = GeneratedColumn<String>(
    'run_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _projectIdMeta = const VerificationMeta('projectId');
  @override
  late final GeneratedColumn<String> projectId = GeneratedColumn<String>(
    'project_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _dayMeta = const VerificationMeta('day');
  @override
  late final GeneratedColumn<String> day = GeneratedColumn<String>(
    'day',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _weightedMeta = const VerificationMeta('weighted');
  @override
  late final GeneratedColumn<int> weighted = GeneratedColumn<int>(
    'weighted',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [runId, projectId, day, weighted];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'token_ledger';
  @override
  VerificationContext validateIntegrity(Insertable<TokenLedgerRow> instance, {bool isInserting = false}) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('run_id')) {
      context.handle(_runIdMeta, runId.isAcceptableOrUnknown(data['run_id']!, _runIdMeta));
    } else if (isInserting) {
      context.missing(_runIdMeta);
    }
    if (data.containsKey('project_id')) {
      context.handle(_projectIdMeta, projectId.isAcceptableOrUnknown(data['project_id']!, _projectIdMeta));
    } else if (isInserting) {
      context.missing(_projectIdMeta);
    }
    if (data.containsKey('day')) {
      context.handle(_dayMeta, day.isAcceptableOrUnknown(data['day']!, _dayMeta));
    } else if (isInserting) {
      context.missing(_dayMeta);
    }
    if (data.containsKey('weighted')) {
      context.handle(_weightedMeta, weighted.isAcceptableOrUnknown(data['weighted']!, _weightedMeta));
    } else if (isInserting) {
      context.missing(_weightedMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {runId, day};
  @override
  TokenLedgerRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return TokenLedgerRow(
      runId: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}run_id'])!,
      projectId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}project_id'],
      )!,
      day: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}day'])!,
      weighted: attachedDatabase.typeMapping.read(DriftSqlType.int, data['${effectivePrefix}weighted'])!,
    );
  }

  @override
  $TokenLedgerTable createAlias(String alias) {
    return $TokenLedgerTable(attachedDatabase, alias);
  }
}

class TokenLedgerRow extends DataClass implements Insertable<TokenLedgerRow> {
  final String runId;
  final String projectId;

  /// Local date, `yyyy-mm-dd`.
  final String day;
  final int weighted;
  const TokenLedgerRow({
    required this.runId,
    required this.projectId,
    required this.day,
    required this.weighted,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['run_id'] = Variable<String>(runId);
    map['project_id'] = Variable<String>(projectId);
    map['day'] = Variable<String>(day);
    map['weighted'] = Variable<int>(weighted);
    return map;
  }

  TokenLedgerCompanion toCompanion(bool nullToAbsent) {
    return TokenLedgerCompanion(
      runId: Value(runId),
      projectId: Value(projectId),
      day: Value(day),
      weighted: Value(weighted),
    );
  }

  factory TokenLedgerRow.fromJson(Map<String, dynamic> json, {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return TokenLedgerRow(
      runId: serializer.fromJson<String>(json['runId']),
      projectId: serializer.fromJson<String>(json['projectId']),
      day: serializer.fromJson<String>(json['day']),
      weighted: serializer.fromJson<int>(json['weighted']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'runId': serializer.toJson<String>(runId),
      'projectId': serializer.toJson<String>(projectId),
      'day': serializer.toJson<String>(day),
      'weighted': serializer.toJson<int>(weighted),
    };
  }

  TokenLedgerRow copyWith({String? runId, String? projectId, String? day, int? weighted}) => TokenLedgerRow(
    runId: runId ?? this.runId,
    projectId: projectId ?? this.projectId,
    day: day ?? this.day,
    weighted: weighted ?? this.weighted,
  );
  TokenLedgerRow copyWithCompanion(TokenLedgerCompanion data) {
    return TokenLedgerRow(
      runId: data.runId.present ? data.runId.value : this.runId,
      projectId: data.projectId.present ? data.projectId.value : this.projectId,
      day: data.day.present ? data.day.value : this.day,
      weighted: data.weighted.present ? data.weighted.value : this.weighted,
    );
  }

  @override
  String toString() {
    return (StringBuffer('TokenLedgerRow(')
          ..write('runId: $runId, ')
          ..write('projectId: $projectId, ')
          ..write('day: $day, ')
          ..write('weighted: $weighted')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(runId, projectId, day, weighted);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is TokenLedgerRow &&
          other.runId == this.runId &&
          other.projectId == this.projectId &&
          other.day == this.day &&
          other.weighted == this.weighted);
}

class TokenLedgerCompanion extends UpdateCompanion<TokenLedgerRow> {
  final Value<String> runId;
  final Value<String> projectId;
  final Value<String> day;
  final Value<int> weighted;
  final Value<int> rowid;
  const TokenLedgerCompanion({
    this.runId = const Value.absent(),
    this.projectId = const Value.absent(),
    this.day = const Value.absent(),
    this.weighted = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  TokenLedgerCompanion.insert({
    required String runId,
    required String projectId,
    required String day,
    required int weighted,
    this.rowid = const Value.absent(),
  }) : runId = Value(runId),
       projectId = Value(projectId),
       day = Value(day),
       weighted = Value(weighted);
  static Insertable<TokenLedgerRow> custom({
    Expression<String>? runId,
    Expression<String>? projectId,
    Expression<String>? day,
    Expression<int>? weighted,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (runId != null) 'run_id': runId,
      if (projectId != null) 'project_id': projectId,
      if (day != null) 'day': day,
      if (weighted != null) 'weighted': weighted,
      if (rowid != null) 'rowid': rowid,
    });
  }

  TokenLedgerCompanion copyWith({
    Value<String>? runId,
    Value<String>? projectId,
    Value<String>? day,
    Value<int>? weighted,
    Value<int>? rowid,
  }) {
    return TokenLedgerCompanion(
      runId: runId ?? this.runId,
      projectId: projectId ?? this.projectId,
      day: day ?? this.day,
      weighted: weighted ?? this.weighted,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (runId.present) {
      map['run_id'] = Variable<String>(runId.value);
    }
    if (projectId.present) {
      map['project_id'] = Variable<String>(projectId.value);
    }
    if (day.present) {
      map['day'] = Variable<String>(day.value);
    }
    if (weighted.present) {
      map['weighted'] = Variable<int>(weighted.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('TokenLedgerCompanion(')
          ..write('runId: $runId, ')
          ..write('projectId: $projectId, ')
          ..write('day: $day, ')
          ..write('weighted: $weighted, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $LessonsTable extends Lessons with TableInfo<$LessonsTable, LessonRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $LessonsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _projectIdMeta = const VerificationMeta('projectId');
  @override
  late final GeneratedColumn<String> projectId = GeneratedColumn<String>(
    'project_id',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _roleIdMeta = const VerificationMeta('roleId');
  @override
  late final GeneratedColumn<String> roleId = GeneratedColumn<String>(
    'role_id',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _statusMeta = const VerificationMeta('status');
  @override
  late final GeneratedColumn<String> status = GeneratedColumn<String>(
    'status',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _ruleKeyMeta = const VerificationMeta('ruleKey');
  @override
  late final GeneratedColumn<String> ruleKey = GeneratedColumn<String>(
    'rule_key',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _jsonMeta = const VerificationMeta('json');
  @override
  late final GeneratedColumn<String> json = GeneratedColumn<String>(
    'json',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [id, projectId, roleId, status, ruleKey, json];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'lessons';
  @override
  VerificationContext validateIntegrity(Insertable<LessonRow> instance, {bool isInserting = false}) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('project_id')) {
      context.handle(_projectIdMeta, projectId.isAcceptableOrUnknown(data['project_id']!, _projectIdMeta));
    }
    if (data.containsKey('role_id')) {
      context.handle(_roleIdMeta, roleId.isAcceptableOrUnknown(data['role_id']!, _roleIdMeta));
    }
    if (data.containsKey('status')) {
      context.handle(_statusMeta, status.isAcceptableOrUnknown(data['status']!, _statusMeta));
    } else if (isInserting) {
      context.missing(_statusMeta);
    }
    if (data.containsKey('rule_key')) {
      context.handle(_ruleKeyMeta, ruleKey.isAcceptableOrUnknown(data['rule_key']!, _ruleKeyMeta));
    } else if (isInserting) {
      context.missing(_ruleKeyMeta);
    }
    if (data.containsKey('json')) {
      context.handle(_jsonMeta, json.isAcceptableOrUnknown(data['json']!, _jsonMeta));
    } else if (isInserting) {
      context.missing(_jsonMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  LessonRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return LessonRow(
      id: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}id'])!,
      projectId: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}project_id']),
      roleId: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}role_id']),
      status: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}status'])!,
      ruleKey: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}rule_key'])!,
      json: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}json'])!,
    );
  }

  @override
  $LessonsTable createAlias(String alias) {
    return $LessonsTable(attachedDatabase, alias);
  }
}

class LessonRow extends DataClass implements Insertable<LessonRow> {
  final String id;
  final String? projectId;
  final String? roleId;

  /// A `LessonStatus.name`.
  final String status;

  /// Lower-cased rule, to count a repeat as a hit.
  final String ruleKey;
  final String json;
  const LessonRow({
    required this.id,
    this.projectId,
    this.roleId,
    required this.status,
    required this.ruleKey,
    required this.json,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    if (!nullToAbsent || projectId != null) {
      map['project_id'] = Variable<String>(projectId);
    }
    if (!nullToAbsent || roleId != null) {
      map['role_id'] = Variable<String>(roleId);
    }
    map['status'] = Variable<String>(status);
    map['rule_key'] = Variable<String>(ruleKey);
    map['json'] = Variable<String>(json);
    return map;
  }

  LessonsCompanion toCompanion(bool nullToAbsent) {
    return LessonsCompanion(
      id: Value(id),
      projectId: projectId == null && nullToAbsent ? const Value.absent() : Value(projectId),
      roleId: roleId == null && nullToAbsent ? const Value.absent() : Value(roleId),
      status: Value(status),
      ruleKey: Value(ruleKey),
      json: Value(json),
    );
  }

  factory LessonRow.fromJson(Map<String, dynamic> json, {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return LessonRow(
      id: serializer.fromJson<String>(json['id']),
      projectId: serializer.fromJson<String?>(json['projectId']),
      roleId: serializer.fromJson<String?>(json['roleId']),
      status: serializer.fromJson<String>(json['status']),
      ruleKey: serializer.fromJson<String>(json['ruleKey']),
      json: serializer.fromJson<String>(json['json']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'projectId': serializer.toJson<String?>(projectId),
      'roleId': serializer.toJson<String?>(roleId),
      'status': serializer.toJson<String>(status),
      'ruleKey': serializer.toJson<String>(ruleKey),
      'json': serializer.toJson<String>(json),
    };
  }

  LessonRow copyWith({
    String? id,
    Value<String?> projectId = const Value.absent(),
    Value<String?> roleId = const Value.absent(),
    String? status,
    String? ruleKey,
    String? json,
  }) => LessonRow(
    id: id ?? this.id,
    projectId: projectId.present ? projectId.value : this.projectId,
    roleId: roleId.present ? roleId.value : this.roleId,
    status: status ?? this.status,
    ruleKey: ruleKey ?? this.ruleKey,
    json: json ?? this.json,
  );
  LessonRow copyWithCompanion(LessonsCompanion data) {
    return LessonRow(
      id: data.id.present ? data.id.value : this.id,
      projectId: data.projectId.present ? data.projectId.value : this.projectId,
      roleId: data.roleId.present ? data.roleId.value : this.roleId,
      status: data.status.present ? data.status.value : this.status,
      ruleKey: data.ruleKey.present ? data.ruleKey.value : this.ruleKey,
      json: data.json.present ? data.json.value : this.json,
    );
  }

  @override
  String toString() {
    return (StringBuffer('LessonRow(')
          ..write('id: $id, ')
          ..write('projectId: $projectId, ')
          ..write('roleId: $roleId, ')
          ..write('status: $status, ')
          ..write('ruleKey: $ruleKey, ')
          ..write('json: $json')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(id, projectId, roleId, status, ruleKey, json);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is LessonRow &&
          other.id == this.id &&
          other.projectId == this.projectId &&
          other.roleId == this.roleId &&
          other.status == this.status &&
          other.ruleKey == this.ruleKey &&
          other.json == this.json);
}

class LessonsCompanion extends UpdateCompanion<LessonRow> {
  final Value<String> id;
  final Value<String?> projectId;
  final Value<String?> roleId;
  final Value<String> status;
  final Value<String> ruleKey;
  final Value<String> json;
  final Value<int> rowid;
  const LessonsCompanion({
    this.id = const Value.absent(),
    this.projectId = const Value.absent(),
    this.roleId = const Value.absent(),
    this.status = const Value.absent(),
    this.ruleKey = const Value.absent(),
    this.json = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  LessonsCompanion.insert({
    required String id,
    this.projectId = const Value.absent(),
    this.roleId = const Value.absent(),
    required String status,
    required String ruleKey,
    required String json,
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       status = Value(status),
       ruleKey = Value(ruleKey),
       json = Value(json);
  static Insertable<LessonRow> custom({
    Expression<String>? id,
    Expression<String>? projectId,
    Expression<String>? roleId,
    Expression<String>? status,
    Expression<String>? ruleKey,
    Expression<String>? json,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (projectId != null) 'project_id': projectId,
      if (roleId != null) 'role_id': roleId,
      if (status != null) 'status': status,
      if (ruleKey != null) 'rule_key': ruleKey,
      if (json != null) 'json': json,
      if (rowid != null) 'rowid': rowid,
    });
  }

  LessonsCompanion copyWith({
    Value<String>? id,
    Value<String?>? projectId,
    Value<String?>? roleId,
    Value<String>? status,
    Value<String>? ruleKey,
    Value<String>? json,
    Value<int>? rowid,
  }) {
    return LessonsCompanion(
      id: id ?? this.id,
      projectId: projectId ?? this.projectId,
      roleId: roleId ?? this.roleId,
      status: status ?? this.status,
      ruleKey: ruleKey ?? this.ruleKey,
      json: json ?? this.json,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (projectId.present) {
      map['project_id'] = Variable<String>(projectId.value);
    }
    if (roleId.present) {
      map['role_id'] = Variable<String>(roleId.value);
    }
    if (status.present) {
      map['status'] = Variable<String>(status.value);
    }
    if (ruleKey.present) {
      map['rule_key'] = Variable<String>(ruleKey.value);
    }
    if (json.present) {
      map['json'] = Variable<String>(json.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('LessonsCompanion(')
          ..write('id: $id, ')
          ..write('projectId: $projectId, ')
          ..write('roleId: $roleId, ')
          ..write('status: $status, ')
          ..write('ruleKey: $ruleKey, ')
          ..write('json: $json, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

abstract class _$AppDatabase extends GeneratedDatabase {
  _$AppDatabase(QueryExecutor e) : super(e);
  $AppDatabaseManager get managers => $AppDatabaseManager(this);
  late final $SettingsTable settings = $SettingsTable(this);
  late final $RuntimeStateTable runtimeState = $RuntimeStateTable(this);
  late final $ApiCacheEntriesTable apiCacheEntries = $ApiCacheEntriesTable(this);
  late final $OutboxEntriesTable outboxEntries = $OutboxEntriesTable(this);
  late final $ServersTable servers = $ServersTable(this);
  late final $NoteRowsTable noteRows = $NoteRowsTable(this);
  late final $StickyRowsTable stickyRows = $StickyRowsTable(this);
  late final $TodoRowsTable todoRows = $TodoRowsTable(this);
  late final $NotificationRowsTable notificationRows = $NotificationRowsTable(this);
  late final $ConfigSyncStatesTable configSyncStates = $ConfigSyncStatesTable(this);
  late final $PipelineProjectsTable pipelineProjects = $PipelineProjectsTable(this);
  late final $DeploySecretBindingsTable deploySecretBindings = $DeploySecretBindingsTable(this);
  late final $RunnerHostsTable runnerHosts = $RunnerHostsTable(this);
  late final $ProjectHostPinsTable projectHostPins = $ProjectHostPinsTable(this);
  late final $LocalDeployRunsTable localDeployRuns = $LocalDeployRunsTable(this);
  late final $AgentRunsTable agentRuns = $AgentRunsTable(this);
  late final $AgentRunEventsTable agentRunEvents = $AgentRunEventsTable(this);
  late final $AgentThreadsTable agentThreads = $AgentThreadsTable(this);
  late final $AgentMessagesTable agentMessages = $AgentMessagesTable(this);
  late final $TokenLedgerTable tokenLedger = $TokenLedgerTable(this);
  late final $LessonsTable lessons = $LessonsTable(this);
  late final Index localDeployRunsProjectStarted = Index(
    'local_deploy_runs_project_started',
    'CREATE INDEX local_deploy_runs_project_started ON local_deploy_runs (project_id, started_at)',
  );
  late final Index agentRunsProjectStatus = Index(
    'agent_runs_project_status',
    'CREATE INDEX agent_runs_project_status ON agent_runs (project_id, status)',
  );
  late final Index agentRunEventsRun = Index(
    'agent_run_events_run',
    'CREATE INDEX agent_run_events_run ON agent_run_events (run_id, id)',
  );
  late final Index agentMessagesThread = Index(
    'agent_messages_thread',
    'CREATE INDEX agent_messages_thread ON agent_messages (thread_id, created_at)',
  );
  late final Index tokenLedgerProjectDay = Index(
    'token_ledger_project_day',
    'CREATE INDEX token_ledger_project_day ON token_ledger (project_id, day)',
  );
  @override
  Iterable<TableInfo<Table, Object?>> get allTables =>
      allSchemaEntities.whereType<TableInfo<Table, Object?>>();
  @override
  List<DatabaseSchemaEntity> get allSchemaEntities => [
    settings,
    runtimeState,
    apiCacheEntries,
    outboxEntries,
    servers,
    noteRows,
    stickyRows,
    todoRows,
    notificationRows,
    configSyncStates,
    pipelineProjects,
    deploySecretBindings,
    runnerHosts,
    projectHostPins,
    localDeployRuns,
    agentRuns,
    agentRunEvents,
    agentThreads,
    agentMessages,
    tokenLedger,
    lessons,
    localDeployRunsProjectStarted,
    agentRunsProjectStatus,
    agentRunEventsRun,
    agentMessagesThread,
    tokenLedgerProjectDay,
  ];
  @override
  StreamQueryUpdateRules get streamUpdateRules => const StreamQueryUpdateRules([
    WritePropagation(
      on: TableUpdateQuery.onTableName('servers', limitUpdateKind: UpdateKind.delete),
      result: [TableUpdate('runner_hosts', kind: UpdateKind.delete)],
    ),
    WritePropagation(
      on: TableUpdateQuery.onTableName('runner_hosts', limitUpdateKind: UpdateKind.delete),
      result: [TableUpdate('project_host_pins', kind: UpdateKind.delete)],
    ),
    WritePropagation(
      on: TableUpdateQuery.onTableName('agent_threads', limitUpdateKind: UpdateKind.delete),
      result: [TableUpdate('agent_messages', kind: UpdateKind.delete)],
    ),
  ]);
}

typedef $$SettingsTableCreateCompanionBuilder = SettingsCompanion Function({
  required String key,
  required String value,
  Value<int> rowid,
});
typedef $$SettingsTableUpdateCompanionBuilder = SettingsCompanion Function({
  Value<String> key,
  Value<String> value,
  Value<int> rowid,
});

class $$SettingsTableFilterComposer extends Composer<_$AppDatabase, $SettingsTable> {
  $$SettingsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get key =>
      $composableBuilder(column: $table.key, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get value =>
      $composableBuilder(column: $table.value, builder: (column) => ColumnFilters(column));
}

class $$SettingsTableOrderingComposer extends Composer<_$AppDatabase, $SettingsTable> {
  $$SettingsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get key =>
      $composableBuilder(column: $table.key, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get value =>
      $composableBuilder(column: $table.value, builder: (column) => ColumnOrderings(column));
}

class $$SettingsTableAnnotationComposer extends Composer<_$AppDatabase, $SettingsTable> {
  $$SettingsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get key => $composableBuilder(column: $table.key, builder: (column) => column);

  GeneratedColumn<String> get value => $composableBuilder(column: $table.value, builder: (column) => column);
}

class $$SettingsTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $SettingsTable,
          Setting,
          $$SettingsTableFilterComposer,
          $$SettingsTableOrderingComposer,
          $$SettingsTableAnnotationComposer,
          $$SettingsTableCreateCompanionBuilder,
          $$SettingsTableUpdateCompanionBuilder,
          (Setting, BaseReferences<_$AppDatabase, $SettingsTable, Setting>),
          Setting,
          PrefetchHooks Function()
        > {
  $$SettingsTableTableManager(_$AppDatabase db, $SettingsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () => $$SettingsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () => $$SettingsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () => $$SettingsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback: ({
            Value<String> key = const Value.absent(),
            Value<String> value = const Value.absent(),
            Value<int> rowid = const Value.absent(),
          }) => SettingsCompanion(key: key, value: value, rowid: rowid),
          createCompanionCallback: ({
            required String key,
            required String value,
            Value<int> rowid = const Value.absent(),
          }) => SettingsCompanion.insert(key: key, value: value, rowid: rowid),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$SettingsTable, Setting>(table),
                  BaseReferences<_$AppDatabase, $SettingsTable, Setting>(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$SettingsTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $SettingsTable,
      Setting,
      $$SettingsTableFilterComposer,
      $$SettingsTableOrderingComposer,
      $$SettingsTableAnnotationComposer,
      $$SettingsTableCreateCompanionBuilder,
      $$SettingsTableUpdateCompanionBuilder,
      (Setting, BaseReferences<_$AppDatabase, $SettingsTable, Setting>),
      Setting,
      PrefetchHooks Function()
    >;
typedef $$RuntimeStateTableCreateCompanionBuilder = RuntimeStateCompanion Function({
  required String key,
  required String value,
  Value<int> rowid,
});
typedef $$RuntimeStateTableUpdateCompanionBuilder = RuntimeStateCompanion Function({
  Value<String> key,
  Value<String> value,
  Value<int> rowid,
});

class $$RuntimeStateTableFilterComposer extends Composer<_$AppDatabase, $RuntimeStateTable> {
  $$RuntimeStateTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get key =>
      $composableBuilder(column: $table.key, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get value =>
      $composableBuilder(column: $table.value, builder: (column) => ColumnFilters(column));
}

class $$RuntimeStateTableOrderingComposer extends Composer<_$AppDatabase, $RuntimeStateTable> {
  $$RuntimeStateTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get key =>
      $composableBuilder(column: $table.key, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get value =>
      $composableBuilder(column: $table.value, builder: (column) => ColumnOrderings(column));
}

class $$RuntimeStateTableAnnotationComposer extends Composer<_$AppDatabase, $RuntimeStateTable> {
  $$RuntimeStateTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get key => $composableBuilder(column: $table.key, builder: (column) => column);

  GeneratedColumn<String> get value => $composableBuilder(column: $table.value, builder: (column) => column);
}

class $$RuntimeStateTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $RuntimeStateTable,
          RuntimeStateData,
          $$RuntimeStateTableFilterComposer,
          $$RuntimeStateTableOrderingComposer,
          $$RuntimeStateTableAnnotationComposer,
          $$RuntimeStateTableCreateCompanionBuilder,
          $$RuntimeStateTableUpdateCompanionBuilder,
          (RuntimeStateData, BaseReferences<_$AppDatabase, $RuntimeStateTable, RuntimeStateData>),
          RuntimeStateData,
          PrefetchHooks Function()
        > {
  $$RuntimeStateTableTableManager(_$AppDatabase db, $RuntimeStateTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () => $$RuntimeStateTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () => $$RuntimeStateTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () => $$RuntimeStateTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback: ({
            Value<String> key = const Value.absent(),
            Value<String> value = const Value.absent(),
            Value<int> rowid = const Value.absent(),
          }) => RuntimeStateCompanion(key: key, value: value, rowid: rowid),
          createCompanionCallback: ({
            required String key,
            required String value,
            Value<int> rowid = const Value.absent(),
          }) => RuntimeStateCompanion.insert(key: key, value: value, rowid: rowid),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$RuntimeStateTable, RuntimeStateData>(table),
                  BaseReferences<_$AppDatabase, $RuntimeStateTable, RuntimeStateData>(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$RuntimeStateTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $RuntimeStateTable,
      RuntimeStateData,
      $$RuntimeStateTableFilterComposer,
      $$RuntimeStateTableOrderingComposer,
      $$RuntimeStateTableAnnotationComposer,
      $$RuntimeStateTableCreateCompanionBuilder,
      $$RuntimeStateTableUpdateCompanionBuilder,
      (RuntimeStateData, BaseReferences<_$AppDatabase, $RuntimeStateTable, RuntimeStateData>),
      RuntimeStateData,
      PrefetchHooks Function()
    >;
typedef $$ApiCacheEntriesTableCreateCompanionBuilder = ApiCacheEntriesCompanion Function({
  required String key,
  required String json,
  required DateTime fetchedAt,
  Value<String?> etag,
  Value<int> rowid,
});
typedef $$ApiCacheEntriesTableUpdateCompanionBuilder = ApiCacheEntriesCompanion Function({
  Value<String> key,
  Value<String> json,
  Value<DateTime> fetchedAt,
  Value<String?> etag,
  Value<int> rowid,
});

class $$ApiCacheEntriesTableFilterComposer extends Composer<_$AppDatabase, $ApiCacheEntriesTable> {
  $$ApiCacheEntriesTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get key =>
      $composableBuilder(column: $table.key, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get json =>
      $composableBuilder(column: $table.json, builder: (column) => ColumnFilters(column));

  ColumnFilters<DateTime> get fetchedAt =>
      $composableBuilder(column: $table.fetchedAt, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get etag =>
      $composableBuilder(column: $table.etag, builder: (column) => ColumnFilters(column));
}

class $$ApiCacheEntriesTableOrderingComposer extends Composer<_$AppDatabase, $ApiCacheEntriesTable> {
  $$ApiCacheEntriesTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get key =>
      $composableBuilder(column: $table.key, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get json =>
      $composableBuilder(column: $table.json, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<DateTime> get fetchedAt =>
      $composableBuilder(column: $table.fetchedAt, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get etag =>
      $composableBuilder(column: $table.etag, builder: (column) => ColumnOrderings(column));
}

class $$ApiCacheEntriesTableAnnotationComposer extends Composer<_$AppDatabase, $ApiCacheEntriesTable> {
  $$ApiCacheEntriesTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get key => $composableBuilder(column: $table.key, builder: (column) => column);

  GeneratedColumn<String> get json => $composableBuilder(column: $table.json, builder: (column) => column);

  GeneratedColumn<DateTime> get fetchedAt =>
      $composableBuilder(column: $table.fetchedAt, builder: (column) => column);

  GeneratedColumn<String> get etag => $composableBuilder(column: $table.etag, builder: (column) => column);
}

class $$ApiCacheEntriesTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $ApiCacheEntriesTable,
          ApiCacheEntry,
          $$ApiCacheEntriesTableFilterComposer,
          $$ApiCacheEntriesTableOrderingComposer,
          $$ApiCacheEntriesTableAnnotationComposer,
          $$ApiCacheEntriesTableCreateCompanionBuilder,
          $$ApiCacheEntriesTableUpdateCompanionBuilder,
          (ApiCacheEntry, BaseReferences<_$AppDatabase, $ApiCacheEntriesTable, ApiCacheEntry>),
          ApiCacheEntry,
          PrefetchHooks Function()
        > {
  $$ApiCacheEntriesTableTableManager(_$AppDatabase db, $ApiCacheEntriesTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () => $$ApiCacheEntriesTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () => $$ApiCacheEntriesTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () => $$ApiCacheEntriesTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> key = const Value.absent(),
                Value<String> json = const Value.absent(),
                Value<DateTime> fetchedAt = const Value.absent(),
                Value<String?> etag = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => ApiCacheEntriesCompanion(
                key: key,
                json: json,
                fetchedAt: fetchedAt,
                etag: etag,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String key,
                required String json,
                required DateTime fetchedAt,
                Value<String?> etag = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => ApiCacheEntriesCompanion.insert(
                key: key,
                json: json,
                fetchedAt: fetchedAt,
                etag: etag,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$ApiCacheEntriesTable, ApiCacheEntry>(table),
                  BaseReferences<_$AppDatabase, $ApiCacheEntriesTable, ApiCacheEntry>(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$ApiCacheEntriesTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $ApiCacheEntriesTable,
      ApiCacheEntry,
      $$ApiCacheEntriesTableFilterComposer,
      $$ApiCacheEntriesTableOrderingComposer,
      $$ApiCacheEntriesTableAnnotationComposer,
      $$ApiCacheEntriesTableCreateCompanionBuilder,
      $$ApiCacheEntriesTableUpdateCompanionBuilder,
      (ApiCacheEntry, BaseReferences<_$AppDatabase, $ApiCacheEntriesTable, ApiCacheEntry>),
      ApiCacheEntry,
      PrefetchHooks Function()
    >;
typedef $$OutboxEntriesTableCreateCompanionBuilder = OutboxEntriesCompanion Function({
  required String id,
  required String opType,
  required String payloadJson,
  Value<int> attempts,
  required DateTime nextTryAt,
  Value<String?> lastError,
  Value<String?> lastErrorKind,
  required DateTime createdAt,
  Value<int> rowid,
});
typedef $$OutboxEntriesTableUpdateCompanionBuilder = OutboxEntriesCompanion Function({
  Value<String> id,
  Value<String> opType,
  Value<String> payloadJson,
  Value<int> attempts,
  Value<DateTime> nextTryAt,
  Value<String?> lastError,
  Value<String?> lastErrorKind,
  Value<DateTime> createdAt,
  Value<int> rowid,
});

class $$OutboxEntriesTableFilterComposer extends Composer<_$AppDatabase, $OutboxEntriesTable> {
  $$OutboxEntriesTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get opType =>
      $composableBuilder(column: $table.opType, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get payloadJson =>
      $composableBuilder(column: $table.payloadJson, builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get attempts =>
      $composableBuilder(column: $table.attempts, builder: (column) => ColumnFilters(column));

  ColumnFilters<DateTime> get nextTryAt =>
      $composableBuilder(column: $table.nextTryAt, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get lastError =>
      $composableBuilder(column: $table.lastError, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get lastErrorKind =>
      $composableBuilder(column: $table.lastErrorKind, builder: (column) => ColumnFilters(column));

  ColumnFilters<DateTime> get createdAt =>
      $composableBuilder(column: $table.createdAt, builder: (column) => ColumnFilters(column));
}

class $$OutboxEntriesTableOrderingComposer extends Composer<_$AppDatabase, $OutboxEntriesTable> {
  $$OutboxEntriesTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get opType =>
      $composableBuilder(column: $table.opType, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get payloadJson =>
      $composableBuilder(column: $table.payloadJson, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get attempts =>
      $composableBuilder(column: $table.attempts, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<DateTime> get nextTryAt =>
      $composableBuilder(column: $table.nextTryAt, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get lastError =>
      $composableBuilder(column: $table.lastError, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get lastErrorKind =>
      $composableBuilder(column: $table.lastErrorKind, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<DateTime> get createdAt =>
      $composableBuilder(column: $table.createdAt, builder: (column) => ColumnOrderings(column));
}

class $$OutboxEntriesTableAnnotationComposer extends Composer<_$AppDatabase, $OutboxEntriesTable> {
  $$OutboxEntriesTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id => $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get opType =>
      $composableBuilder(column: $table.opType, builder: (column) => column);

  GeneratedColumn<String> get payloadJson =>
      $composableBuilder(column: $table.payloadJson, builder: (column) => column);

  GeneratedColumn<int> get attempts =>
      $composableBuilder(column: $table.attempts, builder: (column) => column);

  GeneratedColumn<DateTime> get nextTryAt =>
      $composableBuilder(column: $table.nextTryAt, builder: (column) => column);

  GeneratedColumn<String> get lastError =>
      $composableBuilder(column: $table.lastError, builder: (column) => column);

  GeneratedColumn<String> get lastErrorKind =>
      $composableBuilder(column: $table.lastErrorKind, builder: (column) => column);

  GeneratedColumn<DateTime> get createdAt =>
      $composableBuilder(column: $table.createdAt, builder: (column) => column);
}

class $$OutboxEntriesTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $OutboxEntriesTable,
          OutboxEntry,
          $$OutboxEntriesTableFilterComposer,
          $$OutboxEntriesTableOrderingComposer,
          $$OutboxEntriesTableAnnotationComposer,
          $$OutboxEntriesTableCreateCompanionBuilder,
          $$OutboxEntriesTableUpdateCompanionBuilder,
          (OutboxEntry, BaseReferences<_$AppDatabase, $OutboxEntriesTable, OutboxEntry>),
          OutboxEntry,
          PrefetchHooks Function()
        > {
  $$OutboxEntriesTableTableManager(_$AppDatabase db, $OutboxEntriesTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () => $$OutboxEntriesTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () => $$OutboxEntriesTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () => $$OutboxEntriesTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<String> opType = const Value.absent(),
                Value<String> payloadJson = const Value.absent(),
                Value<int> attempts = const Value.absent(),
                Value<DateTime> nextTryAt = const Value.absent(),
                Value<String?> lastError = const Value.absent(),
                Value<String?> lastErrorKind = const Value.absent(),
                Value<DateTime> createdAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => OutboxEntriesCompanion(
                id: id,
                opType: opType,
                payloadJson: payloadJson,
                attempts: attempts,
                nextTryAt: nextTryAt,
                lastError: lastError,
                lastErrorKind: lastErrorKind,
                createdAt: createdAt,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required String opType,
                required String payloadJson,
                Value<int> attempts = const Value.absent(),
                required DateTime nextTryAt,
                Value<String?> lastError = const Value.absent(),
                Value<String?> lastErrorKind = const Value.absent(),
                required DateTime createdAt,
                Value<int> rowid = const Value.absent(),
              }) => OutboxEntriesCompanion.insert(
                id: id,
                opType: opType,
                payloadJson: payloadJson,
                attempts: attempts,
                nextTryAt: nextTryAt,
                lastError: lastError,
                lastErrorKind: lastErrorKind,
                createdAt: createdAt,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$OutboxEntriesTable, OutboxEntry>(table),
                  BaseReferences<_$AppDatabase, $OutboxEntriesTable, OutboxEntry>(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$OutboxEntriesTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $OutboxEntriesTable,
      OutboxEntry,
      $$OutboxEntriesTableFilterComposer,
      $$OutboxEntriesTableOrderingComposer,
      $$OutboxEntriesTableAnnotationComposer,
      $$OutboxEntriesTableCreateCompanionBuilder,
      $$OutboxEntriesTableUpdateCompanionBuilder,
      (OutboxEntry, BaseReferences<_$AppDatabase, $OutboxEntriesTable, OutboxEntry>),
      OutboxEntry,
      PrefetchHooks Function()
    >;
typedef $$ServersTableCreateCompanionBuilder = ServersCompanion Function({
  required String id,
  required String projectId,
  required String name,
  required String env,
  required String host,
  Value<int> port,
  required String user,
  required String authKind,
  required String vaultRef,
  Value<String?> hostKeyFp,
  Value<String?> startupCommand,
  Value<int> rowid,
});
typedef $$ServersTableUpdateCompanionBuilder = ServersCompanion Function({
  Value<String> id,
  Value<String> projectId,
  Value<String> name,
  Value<String> env,
  Value<String> host,
  Value<int> port,
  Value<String> user,
  Value<String> authKind,
  Value<String> vaultRef,
  Value<String?> hostKeyFp,
  Value<String?> startupCommand,
  Value<int> rowid,
});

final class $$ServersTableReferences extends BaseReferences<_$AppDatabase, $ServersTable, Server> {
  $$ServersTableReferences(super.$_db, super.$_table, super.$_typedResult);

  static MultiTypedResultKey<$RunnerHostsTable, List<RunnerHostRow>> _runnerHostsRefsTable(
    _$AppDatabase db,
  ) => MultiTypedResultKey.fromTable(db.runnerHosts, aliasName: 'servers__id__runner_hosts__server_id');

  $$RunnerHostsTableProcessedTableManager get runnerHostsRefs {
    final manager = $$RunnerHostsTableTableManager(
      $_db,
      $_db.runnerHosts,
    ).filter((f) => f.serverId.id.sqlEquals($_itemColumn<String>('id')!));

    final cache = $_typedResult.readTableOrNull(_runnerHostsRefsTable($_db));
    return ProcessedTableManager(manager.$state.copyWith(prefetchedData: cache));
  }
}

class $$ServersTableFilterComposer extends Composer<_$AppDatabase, $ServersTable> {
  $$ServersTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get projectId =>
      $composableBuilder(column: $table.projectId, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get name =>
      $composableBuilder(column: $table.name, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get env =>
      $composableBuilder(column: $table.env, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get host =>
      $composableBuilder(column: $table.host, builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get port =>
      $composableBuilder(column: $table.port, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get user =>
      $composableBuilder(column: $table.user, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get authKind =>
      $composableBuilder(column: $table.authKind, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get vaultRef =>
      $composableBuilder(column: $table.vaultRef, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get hostKeyFp =>
      $composableBuilder(column: $table.hostKeyFp, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get startupCommand =>
      $composableBuilder(column: $table.startupCommand, builder: (column) => ColumnFilters(column));

  Expression<bool> runnerHostsRefs(Expression<bool> Function($$RunnerHostsTableFilterComposer f) f) {
    final $$RunnerHostsTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.runnerHosts,
      getReferencedColumn: (t) => t.serverId,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$RunnerHostsTableFilterComposer(
            $db: $db,
            $table: $db.runnerHosts,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }
}

class $$ServersTableOrderingComposer extends Composer<_$AppDatabase, $ServersTable> {
  $$ServersTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get projectId =>
      $composableBuilder(column: $table.projectId, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get name =>
      $composableBuilder(column: $table.name, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get env =>
      $composableBuilder(column: $table.env, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get host =>
      $composableBuilder(column: $table.host, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get port =>
      $composableBuilder(column: $table.port, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get user =>
      $composableBuilder(column: $table.user, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get authKind =>
      $composableBuilder(column: $table.authKind, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get vaultRef =>
      $composableBuilder(column: $table.vaultRef, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get hostKeyFp =>
      $composableBuilder(column: $table.hostKeyFp, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get startupCommand =>
      $composableBuilder(column: $table.startupCommand, builder: (column) => ColumnOrderings(column));
}

class $$ServersTableAnnotationComposer extends Composer<_$AppDatabase, $ServersTable> {
  $$ServersTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id => $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get projectId =>
      $composableBuilder(column: $table.projectId, builder: (column) => column);

  GeneratedColumn<String> get name => $composableBuilder(column: $table.name, builder: (column) => column);

  GeneratedColumn<String> get env => $composableBuilder(column: $table.env, builder: (column) => column);

  GeneratedColumn<String> get host => $composableBuilder(column: $table.host, builder: (column) => column);

  GeneratedColumn<int> get port => $composableBuilder(column: $table.port, builder: (column) => column);

  GeneratedColumn<String> get user => $composableBuilder(column: $table.user, builder: (column) => column);

  GeneratedColumn<String> get authKind =>
      $composableBuilder(column: $table.authKind, builder: (column) => column);

  GeneratedColumn<String> get vaultRef =>
      $composableBuilder(column: $table.vaultRef, builder: (column) => column);

  GeneratedColumn<String> get hostKeyFp =>
      $composableBuilder(column: $table.hostKeyFp, builder: (column) => column);

  GeneratedColumn<String> get startupCommand =>
      $composableBuilder(column: $table.startupCommand, builder: (column) => column);

  Expression<T> runnerHostsRefs<T extends Object>(
    Expression<T> Function($$RunnerHostsTableAnnotationComposer a) f,
  ) {
    final $$RunnerHostsTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.runnerHosts,
      getReferencedColumn: (t) => t.serverId,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$RunnerHostsTableAnnotationComposer(
            $db: $db,
            $table: $db.runnerHosts,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }
}

class $$ServersTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $ServersTable,
          Server,
          $$ServersTableFilterComposer,
          $$ServersTableOrderingComposer,
          $$ServersTableAnnotationComposer,
          $$ServersTableCreateCompanionBuilder,
          $$ServersTableUpdateCompanionBuilder,
          (Server, $$ServersTableReferences),
          Server,
          PrefetchHooks Function({bool runnerHostsRefs})
        > {
  $$ServersTableTableManager(_$AppDatabase db, $ServersTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () => $$ServersTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () => $$ServersTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () => $$ServersTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<String> projectId = const Value.absent(),
                Value<String> name = const Value.absent(),
                Value<String> env = const Value.absent(),
                Value<String> host = const Value.absent(),
                Value<int> port = const Value.absent(),
                Value<String> user = const Value.absent(),
                Value<String> authKind = const Value.absent(),
                Value<String> vaultRef = const Value.absent(),
                Value<String?> hostKeyFp = const Value.absent(),
                Value<String?> startupCommand = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => ServersCompanion(
                id: id,
                projectId: projectId,
                name: name,
                env: env,
                host: host,
                port: port,
                user: user,
                authKind: authKind,
                vaultRef: vaultRef,
                hostKeyFp: hostKeyFp,
                startupCommand: startupCommand,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required String projectId,
                required String name,
                required String env,
                required String host,
                Value<int> port = const Value.absent(),
                required String user,
                required String authKind,
                required String vaultRef,
                Value<String?> hostKeyFp = const Value.absent(),
                Value<String?> startupCommand = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => ServersCompanion.insert(
                id: id,
                projectId: projectId,
                name: name,
                env: env,
                host: host,
                port: port,
                user: user,
                authKind: authKind,
                vaultRef: vaultRef,
                hostKeyFp: hostKeyFp,
                startupCommand: startupCommand,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map((e) => (e.readTable<$ServersTable, Server>(table), $$ServersTableReferences(db, table, e)))
              .toList(),
          prefetchHooksCallback: ({runnerHostsRefs = false}) {
            return PrefetchHooks(
              db: db,
              explicitlyWatchedTables: [if (runnerHostsRefs) db.runnerHosts],
              addJoins: null,
              getPrefetchedDataCallback: (items) async {
                return [
                  if (runnerHostsRefs)
                    await $_getPrefetchedDataByColumns<
                      Server,
                      $ServersTable,
                      RunnerHostRow,
                      $RunnerHostsTable
                    >(
                      currentTable: table,
                      referencedTable: $$ServersTableReferences._runnerHostsRefsTable(db),
                      managerFromTypedResult: (p0) => $$ServersTableReferences(db, table, p0).runnerHostsRefs,
                      currentColumn: 'id',
                      referencedColumn: 'server_id',
                      typedResults: items,
                    ),
                ];
              },
            );
          },
        ),
      );
}

typedef $$ServersTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $ServersTable,
      Server,
      $$ServersTableFilterComposer,
      $$ServersTableOrderingComposer,
      $$ServersTableAnnotationComposer,
      $$ServersTableCreateCompanionBuilder,
      $$ServersTableUpdateCompanionBuilder,
      (Server, $$ServersTableReferences),
      Server,
      PrefetchHooks Function({bool runnerHostsRefs})
    >;
typedef $$NoteRowsTableCreateCompanionBuilder = NoteRowsCompanion Function({
  required String id,
  Value<String?> projectId,
  Value<String> title,
  Value<String> body,
  Value<bool> pinned,
  required DateTime updatedAt,
  Value<bool> deleted,
  Value<String?> syncedHash,
  Value<int> rowid,
});
typedef $$NoteRowsTableUpdateCompanionBuilder = NoteRowsCompanion Function({
  Value<String> id,
  Value<String?> projectId,
  Value<String> title,
  Value<String> body,
  Value<bool> pinned,
  Value<DateTime> updatedAt,
  Value<bool> deleted,
  Value<String?> syncedHash,
  Value<int> rowid,
});

class $$NoteRowsTableFilterComposer extends Composer<_$AppDatabase, $NoteRowsTable> {
  $$NoteRowsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get projectId =>
      $composableBuilder(column: $table.projectId, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get title =>
      $composableBuilder(column: $table.title, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get body =>
      $composableBuilder(column: $table.body, builder: (column) => ColumnFilters(column));

  ColumnFilters<bool> get pinned =>
      $composableBuilder(column: $table.pinned, builder: (column) => ColumnFilters(column));

  ColumnFilters<DateTime> get updatedAt =>
      $composableBuilder(column: $table.updatedAt, builder: (column) => ColumnFilters(column));

  ColumnFilters<bool> get deleted =>
      $composableBuilder(column: $table.deleted, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get syncedHash =>
      $composableBuilder(column: $table.syncedHash, builder: (column) => ColumnFilters(column));
}

class $$NoteRowsTableOrderingComposer extends Composer<_$AppDatabase, $NoteRowsTable> {
  $$NoteRowsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get projectId =>
      $composableBuilder(column: $table.projectId, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get title =>
      $composableBuilder(column: $table.title, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get body =>
      $composableBuilder(column: $table.body, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<bool> get pinned =>
      $composableBuilder(column: $table.pinned, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<DateTime> get updatedAt =>
      $composableBuilder(column: $table.updatedAt, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<bool> get deleted =>
      $composableBuilder(column: $table.deleted, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get syncedHash =>
      $composableBuilder(column: $table.syncedHash, builder: (column) => ColumnOrderings(column));
}

class $$NoteRowsTableAnnotationComposer extends Composer<_$AppDatabase, $NoteRowsTable> {
  $$NoteRowsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id => $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get projectId =>
      $composableBuilder(column: $table.projectId, builder: (column) => column);

  GeneratedColumn<String> get title => $composableBuilder(column: $table.title, builder: (column) => column);

  GeneratedColumn<String> get body => $composableBuilder(column: $table.body, builder: (column) => column);

  GeneratedColumn<bool> get pinned => $composableBuilder(column: $table.pinned, builder: (column) => column);

  GeneratedColumn<DateTime> get updatedAt =>
      $composableBuilder(column: $table.updatedAt, builder: (column) => column);

  GeneratedColumn<bool> get deleted =>
      $composableBuilder(column: $table.deleted, builder: (column) => column);

  GeneratedColumn<String> get syncedHash =>
      $composableBuilder(column: $table.syncedHash, builder: (column) => column);
}

class $$NoteRowsTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $NoteRowsTable,
          NoteRow,
          $$NoteRowsTableFilterComposer,
          $$NoteRowsTableOrderingComposer,
          $$NoteRowsTableAnnotationComposer,
          $$NoteRowsTableCreateCompanionBuilder,
          $$NoteRowsTableUpdateCompanionBuilder,
          (NoteRow, BaseReferences<_$AppDatabase, $NoteRowsTable, NoteRow>),
          NoteRow,
          PrefetchHooks Function()
        > {
  $$NoteRowsTableTableManager(_$AppDatabase db, $NoteRowsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () => $$NoteRowsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () => $$NoteRowsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () => $$NoteRowsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<String?> projectId = const Value.absent(),
                Value<String> title = const Value.absent(),
                Value<String> body = const Value.absent(),
                Value<bool> pinned = const Value.absent(),
                Value<DateTime> updatedAt = const Value.absent(),
                Value<bool> deleted = const Value.absent(),
                Value<String?> syncedHash = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => NoteRowsCompanion(
                id: id,
                projectId: projectId,
                title: title,
                body: body,
                pinned: pinned,
                updatedAt: updatedAt,
                deleted: deleted,
                syncedHash: syncedHash,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                Value<String?> projectId = const Value.absent(),
                Value<String> title = const Value.absent(),
                Value<String> body = const Value.absent(),
                Value<bool> pinned = const Value.absent(),
                required DateTime updatedAt,
                Value<bool> deleted = const Value.absent(),
                Value<String?> syncedHash = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => NoteRowsCompanion.insert(
                id: id,
                projectId: projectId,
                title: title,
                body: body,
                pinned: pinned,
                updatedAt: updatedAt,
                deleted: deleted,
                syncedHash: syncedHash,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$NoteRowsTable, NoteRow>(table),
                  BaseReferences<_$AppDatabase, $NoteRowsTable, NoteRow>(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$NoteRowsTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $NoteRowsTable,
      NoteRow,
      $$NoteRowsTableFilterComposer,
      $$NoteRowsTableOrderingComposer,
      $$NoteRowsTableAnnotationComposer,
      $$NoteRowsTableCreateCompanionBuilder,
      $$NoteRowsTableUpdateCompanionBuilder,
      (NoteRow, BaseReferences<_$AppDatabase, $NoteRowsTable, NoteRow>),
      NoteRow,
      PrefetchHooks Function()
    >;
typedef $$StickyRowsTableCreateCompanionBuilder = StickyRowsCompanion Function({
  required String id,
  Value<String> body,
  Value<String> color,
  Value<String?> projectId,
  Value<DateTime?> due,
  Value<int> position,
  Value<String?> noteId,
  required DateTime updatedAt,
  Value<bool> deleted,
  Value<String?> syncedHash,
  Value<int> rowid,
});
typedef $$StickyRowsTableUpdateCompanionBuilder = StickyRowsCompanion Function({
  Value<String> id,
  Value<String> body,
  Value<String> color,
  Value<String?> projectId,
  Value<DateTime?> due,
  Value<int> position,
  Value<String?> noteId,
  Value<DateTime> updatedAt,
  Value<bool> deleted,
  Value<String?> syncedHash,
  Value<int> rowid,
});

class $$StickyRowsTableFilterComposer extends Composer<_$AppDatabase, $StickyRowsTable> {
  $$StickyRowsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get body =>
      $composableBuilder(column: $table.body, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get color =>
      $composableBuilder(column: $table.color, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get projectId =>
      $composableBuilder(column: $table.projectId, builder: (column) => ColumnFilters(column));

  ColumnFilters<DateTime> get due =>
      $composableBuilder(column: $table.due, builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get position =>
      $composableBuilder(column: $table.position, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get noteId =>
      $composableBuilder(column: $table.noteId, builder: (column) => ColumnFilters(column));

  ColumnFilters<DateTime> get updatedAt =>
      $composableBuilder(column: $table.updatedAt, builder: (column) => ColumnFilters(column));

  ColumnFilters<bool> get deleted =>
      $composableBuilder(column: $table.deleted, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get syncedHash =>
      $composableBuilder(column: $table.syncedHash, builder: (column) => ColumnFilters(column));
}

class $$StickyRowsTableOrderingComposer extends Composer<_$AppDatabase, $StickyRowsTable> {
  $$StickyRowsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get body =>
      $composableBuilder(column: $table.body, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get color =>
      $composableBuilder(column: $table.color, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get projectId =>
      $composableBuilder(column: $table.projectId, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<DateTime> get due =>
      $composableBuilder(column: $table.due, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get position =>
      $composableBuilder(column: $table.position, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get noteId =>
      $composableBuilder(column: $table.noteId, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<DateTime> get updatedAt =>
      $composableBuilder(column: $table.updatedAt, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<bool> get deleted =>
      $composableBuilder(column: $table.deleted, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get syncedHash =>
      $composableBuilder(column: $table.syncedHash, builder: (column) => ColumnOrderings(column));
}

class $$StickyRowsTableAnnotationComposer extends Composer<_$AppDatabase, $StickyRowsTable> {
  $$StickyRowsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id => $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get body => $composableBuilder(column: $table.body, builder: (column) => column);

  GeneratedColumn<String> get color => $composableBuilder(column: $table.color, builder: (column) => column);

  GeneratedColumn<String> get projectId =>
      $composableBuilder(column: $table.projectId, builder: (column) => column);

  GeneratedColumn<DateTime> get due => $composableBuilder(column: $table.due, builder: (column) => column);

  GeneratedColumn<int> get position =>
      $composableBuilder(column: $table.position, builder: (column) => column);

  GeneratedColumn<String> get noteId =>
      $composableBuilder(column: $table.noteId, builder: (column) => column);

  GeneratedColumn<DateTime> get updatedAt =>
      $composableBuilder(column: $table.updatedAt, builder: (column) => column);

  GeneratedColumn<bool> get deleted =>
      $composableBuilder(column: $table.deleted, builder: (column) => column);

  GeneratedColumn<String> get syncedHash =>
      $composableBuilder(column: $table.syncedHash, builder: (column) => column);
}

class $$StickyRowsTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $StickyRowsTable,
          StickyRow,
          $$StickyRowsTableFilterComposer,
          $$StickyRowsTableOrderingComposer,
          $$StickyRowsTableAnnotationComposer,
          $$StickyRowsTableCreateCompanionBuilder,
          $$StickyRowsTableUpdateCompanionBuilder,
          (StickyRow, BaseReferences<_$AppDatabase, $StickyRowsTable, StickyRow>),
          StickyRow,
          PrefetchHooks Function()
        > {
  $$StickyRowsTableTableManager(_$AppDatabase db, $StickyRowsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () => $$StickyRowsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () => $$StickyRowsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () => $$StickyRowsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<String> body = const Value.absent(),
                Value<String> color = const Value.absent(),
                Value<String?> projectId = const Value.absent(),
                Value<DateTime?> due = const Value.absent(),
                Value<int> position = const Value.absent(),
                Value<String?> noteId = const Value.absent(),
                Value<DateTime> updatedAt = const Value.absent(),
                Value<bool> deleted = const Value.absent(),
                Value<String?> syncedHash = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => StickyRowsCompanion(
                id: id,
                body: body,
                color: color,
                projectId: projectId,
                due: due,
                position: position,
                noteId: noteId,
                updatedAt: updatedAt,
                deleted: deleted,
                syncedHash: syncedHash,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                Value<String> body = const Value.absent(),
                Value<String> color = const Value.absent(),
                Value<String?> projectId = const Value.absent(),
                Value<DateTime?> due = const Value.absent(),
                Value<int> position = const Value.absent(),
                Value<String?> noteId = const Value.absent(),
                required DateTime updatedAt,
                Value<bool> deleted = const Value.absent(),
                Value<String?> syncedHash = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => StickyRowsCompanion.insert(
                id: id,
                body: body,
                color: color,
                projectId: projectId,
                due: due,
                position: position,
                noteId: noteId,
                updatedAt: updatedAt,
                deleted: deleted,
                syncedHash: syncedHash,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$StickyRowsTable, StickyRow>(table),
                  BaseReferences<_$AppDatabase, $StickyRowsTable, StickyRow>(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$StickyRowsTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $StickyRowsTable,
      StickyRow,
      $$StickyRowsTableFilterComposer,
      $$StickyRowsTableOrderingComposer,
      $$StickyRowsTableAnnotationComposer,
      $$StickyRowsTableCreateCompanionBuilder,
      $$StickyRowsTableUpdateCompanionBuilder,
      (StickyRow, BaseReferences<_$AppDatabase, $StickyRowsTable, StickyRow>),
      StickyRow,
      PrefetchHooks Function()
    >;
typedef $$TodoRowsTableCreateCompanionBuilder = TodoRowsCompanion Function({
  required String id,
  Value<String?> projectId,
  Value<String> title,
  Value<bool> done,
  Value<DateTime?> doneAt,
  Value<DateTime?> due,
  required DateTime createdAt,
  required DateTime updatedAt,
  Value<bool> deleted,
  Value<String?> syncedHash,
  Value<int> rowid,
});
typedef $$TodoRowsTableUpdateCompanionBuilder = TodoRowsCompanion Function({
  Value<String> id,
  Value<String?> projectId,
  Value<String> title,
  Value<bool> done,
  Value<DateTime?> doneAt,
  Value<DateTime?> due,
  Value<DateTime> createdAt,
  Value<DateTime> updatedAt,
  Value<bool> deleted,
  Value<String?> syncedHash,
  Value<int> rowid,
});

class $$TodoRowsTableFilterComposer extends Composer<_$AppDatabase, $TodoRowsTable> {
  $$TodoRowsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get projectId =>
      $composableBuilder(column: $table.projectId, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get title =>
      $composableBuilder(column: $table.title, builder: (column) => ColumnFilters(column));

  ColumnFilters<bool> get done =>
      $composableBuilder(column: $table.done, builder: (column) => ColumnFilters(column));

  ColumnFilters<DateTime> get doneAt =>
      $composableBuilder(column: $table.doneAt, builder: (column) => ColumnFilters(column));

  ColumnFilters<DateTime> get due =>
      $composableBuilder(column: $table.due, builder: (column) => ColumnFilters(column));

  ColumnFilters<DateTime> get createdAt =>
      $composableBuilder(column: $table.createdAt, builder: (column) => ColumnFilters(column));

  ColumnFilters<DateTime> get updatedAt =>
      $composableBuilder(column: $table.updatedAt, builder: (column) => ColumnFilters(column));

  ColumnFilters<bool> get deleted =>
      $composableBuilder(column: $table.deleted, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get syncedHash =>
      $composableBuilder(column: $table.syncedHash, builder: (column) => ColumnFilters(column));
}

class $$TodoRowsTableOrderingComposer extends Composer<_$AppDatabase, $TodoRowsTable> {
  $$TodoRowsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get projectId =>
      $composableBuilder(column: $table.projectId, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get title =>
      $composableBuilder(column: $table.title, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<bool> get done =>
      $composableBuilder(column: $table.done, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<DateTime> get doneAt =>
      $composableBuilder(column: $table.doneAt, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<DateTime> get due =>
      $composableBuilder(column: $table.due, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<DateTime> get createdAt =>
      $composableBuilder(column: $table.createdAt, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<DateTime> get updatedAt =>
      $composableBuilder(column: $table.updatedAt, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<bool> get deleted =>
      $composableBuilder(column: $table.deleted, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get syncedHash =>
      $composableBuilder(column: $table.syncedHash, builder: (column) => ColumnOrderings(column));
}

class $$TodoRowsTableAnnotationComposer extends Composer<_$AppDatabase, $TodoRowsTable> {
  $$TodoRowsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id => $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get projectId =>
      $composableBuilder(column: $table.projectId, builder: (column) => column);

  GeneratedColumn<String> get title => $composableBuilder(column: $table.title, builder: (column) => column);

  GeneratedColumn<bool> get done => $composableBuilder(column: $table.done, builder: (column) => column);

  GeneratedColumn<DateTime> get doneAt =>
      $composableBuilder(column: $table.doneAt, builder: (column) => column);

  GeneratedColumn<DateTime> get due => $composableBuilder(column: $table.due, builder: (column) => column);

  GeneratedColumn<DateTime> get createdAt =>
      $composableBuilder(column: $table.createdAt, builder: (column) => column);

  GeneratedColumn<DateTime> get updatedAt =>
      $composableBuilder(column: $table.updatedAt, builder: (column) => column);

  GeneratedColumn<bool> get deleted =>
      $composableBuilder(column: $table.deleted, builder: (column) => column);

  GeneratedColumn<String> get syncedHash =>
      $composableBuilder(column: $table.syncedHash, builder: (column) => column);
}

class $$TodoRowsTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $TodoRowsTable,
          TodoRow,
          $$TodoRowsTableFilterComposer,
          $$TodoRowsTableOrderingComposer,
          $$TodoRowsTableAnnotationComposer,
          $$TodoRowsTableCreateCompanionBuilder,
          $$TodoRowsTableUpdateCompanionBuilder,
          (TodoRow, BaseReferences<_$AppDatabase, $TodoRowsTable, TodoRow>),
          TodoRow,
          PrefetchHooks Function()
        > {
  $$TodoRowsTableTableManager(_$AppDatabase db, $TodoRowsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () => $$TodoRowsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () => $$TodoRowsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () => $$TodoRowsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<String?> projectId = const Value.absent(),
                Value<String> title = const Value.absent(),
                Value<bool> done = const Value.absent(),
                Value<DateTime?> doneAt = const Value.absent(),
                Value<DateTime?> due = const Value.absent(),
                Value<DateTime> createdAt = const Value.absent(),
                Value<DateTime> updatedAt = const Value.absent(),
                Value<bool> deleted = const Value.absent(),
                Value<String?> syncedHash = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => TodoRowsCompanion(
                id: id,
                projectId: projectId,
                title: title,
                done: done,
                doneAt: doneAt,
                due: due,
                createdAt: createdAt,
                updatedAt: updatedAt,
                deleted: deleted,
                syncedHash: syncedHash,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                Value<String?> projectId = const Value.absent(),
                Value<String> title = const Value.absent(),
                Value<bool> done = const Value.absent(),
                Value<DateTime?> doneAt = const Value.absent(),
                Value<DateTime?> due = const Value.absent(),
                required DateTime createdAt,
                required DateTime updatedAt,
                Value<bool> deleted = const Value.absent(),
                Value<String?> syncedHash = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => TodoRowsCompanion.insert(
                id: id,
                projectId: projectId,
                title: title,
                done: done,
                doneAt: doneAt,
                due: due,
                createdAt: createdAt,
                updatedAt: updatedAt,
                deleted: deleted,
                syncedHash: syncedHash,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$TodoRowsTable, TodoRow>(table),
                  BaseReferences<_$AppDatabase, $TodoRowsTable, TodoRow>(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$TodoRowsTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $TodoRowsTable,
      TodoRow,
      $$TodoRowsTableFilterComposer,
      $$TodoRowsTableOrderingComposer,
      $$TodoRowsTableAnnotationComposer,
      $$TodoRowsTableCreateCompanionBuilder,
      $$TodoRowsTableUpdateCompanionBuilder,
      (TodoRow, BaseReferences<_$AppDatabase, $TodoRowsTable, TodoRow>),
      TodoRow,
      PrefetchHooks Function()
    >;
typedef $$NotificationRowsTableCreateCompanionBuilder = NotificationRowsCompanion Function({
  required String id,
  required String category,
  required String title,
  Value<String> body,
  required DateTime at,
  Value<bool> read,
  Value<String> actionsJson,
  Value<String?> projectId,
  Value<String?> subject,
  Value<int> rowid,
});
typedef $$NotificationRowsTableUpdateCompanionBuilder = NotificationRowsCompanion Function({
  Value<String> id,
  Value<String> category,
  Value<String> title,
  Value<String> body,
  Value<DateTime> at,
  Value<bool> read,
  Value<String> actionsJson,
  Value<String?> projectId,
  Value<String?> subject,
  Value<int> rowid,
});

class $$NotificationRowsTableFilterComposer extends Composer<_$AppDatabase, $NotificationRowsTable> {
  $$NotificationRowsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get category =>
      $composableBuilder(column: $table.category, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get title =>
      $composableBuilder(column: $table.title, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get body =>
      $composableBuilder(column: $table.body, builder: (column) => ColumnFilters(column));

  ColumnFilters<DateTime> get at =>
      $composableBuilder(column: $table.at, builder: (column) => ColumnFilters(column));

  ColumnFilters<bool> get read =>
      $composableBuilder(column: $table.read, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get actionsJson =>
      $composableBuilder(column: $table.actionsJson, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get projectId =>
      $composableBuilder(column: $table.projectId, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get subject =>
      $composableBuilder(column: $table.subject, builder: (column) => ColumnFilters(column));
}

class $$NotificationRowsTableOrderingComposer extends Composer<_$AppDatabase, $NotificationRowsTable> {
  $$NotificationRowsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get category =>
      $composableBuilder(column: $table.category, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get title =>
      $composableBuilder(column: $table.title, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get body =>
      $composableBuilder(column: $table.body, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<DateTime> get at =>
      $composableBuilder(column: $table.at, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<bool> get read =>
      $composableBuilder(column: $table.read, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get actionsJson =>
      $composableBuilder(column: $table.actionsJson, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get projectId =>
      $composableBuilder(column: $table.projectId, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get subject =>
      $composableBuilder(column: $table.subject, builder: (column) => ColumnOrderings(column));
}

class $$NotificationRowsTableAnnotationComposer extends Composer<_$AppDatabase, $NotificationRowsTable> {
  $$NotificationRowsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id => $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get category =>
      $composableBuilder(column: $table.category, builder: (column) => column);

  GeneratedColumn<String> get title => $composableBuilder(column: $table.title, builder: (column) => column);

  GeneratedColumn<String> get body => $composableBuilder(column: $table.body, builder: (column) => column);

  GeneratedColumn<DateTime> get at => $composableBuilder(column: $table.at, builder: (column) => column);

  GeneratedColumn<bool> get read => $composableBuilder(column: $table.read, builder: (column) => column);

  GeneratedColumn<String> get actionsJson =>
      $composableBuilder(column: $table.actionsJson, builder: (column) => column);

  GeneratedColumn<String> get projectId =>
      $composableBuilder(column: $table.projectId, builder: (column) => column);

  GeneratedColumn<String> get subject =>
      $composableBuilder(column: $table.subject, builder: (column) => column);
}

class $$NotificationRowsTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $NotificationRowsTable,
          NotificationRow,
          $$NotificationRowsTableFilterComposer,
          $$NotificationRowsTableOrderingComposer,
          $$NotificationRowsTableAnnotationComposer,
          $$NotificationRowsTableCreateCompanionBuilder,
          $$NotificationRowsTableUpdateCompanionBuilder,
          (NotificationRow, BaseReferences<_$AppDatabase, $NotificationRowsTable, NotificationRow>),
          NotificationRow,
          PrefetchHooks Function()
        > {
  $$NotificationRowsTableTableManager(_$AppDatabase db, $NotificationRowsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () => $$NotificationRowsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () => $$NotificationRowsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$NotificationRowsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<String> category = const Value.absent(),
                Value<String> title = const Value.absent(),
                Value<String> body = const Value.absent(),
                Value<DateTime> at = const Value.absent(),
                Value<bool> read = const Value.absent(),
                Value<String> actionsJson = const Value.absent(),
                Value<String?> projectId = const Value.absent(),
                Value<String?> subject = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => NotificationRowsCompanion(
                id: id,
                category: category,
                title: title,
                body: body,
                at: at,
                read: read,
                actionsJson: actionsJson,
                projectId: projectId,
                subject: subject,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required String category,
                required String title,
                Value<String> body = const Value.absent(),
                required DateTime at,
                Value<bool> read = const Value.absent(),
                Value<String> actionsJson = const Value.absent(),
                Value<String?> projectId = const Value.absent(),
                Value<String?> subject = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => NotificationRowsCompanion.insert(
                id: id,
                category: category,
                title: title,
                body: body,
                at: at,
                read: read,
                actionsJson: actionsJson,
                projectId: projectId,
                subject: subject,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$NotificationRowsTable, NotificationRow>(table),
                  BaseReferences<_$AppDatabase, $NotificationRowsTable, NotificationRow>(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$NotificationRowsTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $NotificationRowsTable,
      NotificationRow,
      $$NotificationRowsTableFilterComposer,
      $$NotificationRowsTableOrderingComposer,
      $$NotificationRowsTableAnnotationComposer,
      $$NotificationRowsTableCreateCompanionBuilder,
      $$NotificationRowsTableUpdateCompanionBuilder,
      (NotificationRow, BaseReferences<_$AppDatabase, $NotificationRowsTable, NotificationRow>),
      NotificationRow,
      PrefetchHooks Function()
    >;
typedef $$ConfigSyncStatesTableCreateCompanionBuilder = ConfigSyncStatesCompanion Function({
  required String type,
  required String key,
  required int updatedAtMs,
  Value<String?> syncedHash,
  Value<bool> deleted,
  Value<bool> localOnly,
  Value<int> rowid,
});
typedef $$ConfigSyncStatesTableUpdateCompanionBuilder = ConfigSyncStatesCompanion Function({
  Value<String> type,
  Value<String> key,
  Value<int> updatedAtMs,
  Value<String?> syncedHash,
  Value<bool> deleted,
  Value<bool> localOnly,
  Value<int> rowid,
});

class $$ConfigSyncStatesTableFilterComposer extends Composer<_$AppDatabase, $ConfigSyncStatesTable> {
  $$ConfigSyncStatesTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get type =>
      $composableBuilder(column: $table.type, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get key =>
      $composableBuilder(column: $table.key, builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get updatedAtMs =>
      $composableBuilder(column: $table.updatedAtMs, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get syncedHash =>
      $composableBuilder(column: $table.syncedHash, builder: (column) => ColumnFilters(column));

  ColumnFilters<bool> get deleted =>
      $composableBuilder(column: $table.deleted, builder: (column) => ColumnFilters(column));

  ColumnFilters<bool> get localOnly =>
      $composableBuilder(column: $table.localOnly, builder: (column) => ColumnFilters(column));
}

class $$ConfigSyncStatesTableOrderingComposer extends Composer<_$AppDatabase, $ConfigSyncStatesTable> {
  $$ConfigSyncStatesTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get type =>
      $composableBuilder(column: $table.type, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get key =>
      $composableBuilder(column: $table.key, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get updatedAtMs =>
      $composableBuilder(column: $table.updatedAtMs, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get syncedHash =>
      $composableBuilder(column: $table.syncedHash, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<bool> get deleted =>
      $composableBuilder(column: $table.deleted, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<bool> get localOnly =>
      $composableBuilder(column: $table.localOnly, builder: (column) => ColumnOrderings(column));
}

class $$ConfigSyncStatesTableAnnotationComposer extends Composer<_$AppDatabase, $ConfigSyncStatesTable> {
  $$ConfigSyncStatesTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get type => $composableBuilder(column: $table.type, builder: (column) => column);

  GeneratedColumn<String> get key => $composableBuilder(column: $table.key, builder: (column) => column);

  GeneratedColumn<int> get updatedAtMs =>
      $composableBuilder(column: $table.updatedAtMs, builder: (column) => column);

  GeneratedColumn<String> get syncedHash =>
      $composableBuilder(column: $table.syncedHash, builder: (column) => column);

  GeneratedColumn<bool> get deleted =>
      $composableBuilder(column: $table.deleted, builder: (column) => column);

  GeneratedColumn<bool> get localOnly =>
      $composableBuilder(column: $table.localOnly, builder: (column) => column);
}

class $$ConfigSyncStatesTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $ConfigSyncStatesTable,
          ConfigSyncRow,
          $$ConfigSyncStatesTableFilterComposer,
          $$ConfigSyncStatesTableOrderingComposer,
          $$ConfigSyncStatesTableAnnotationComposer,
          $$ConfigSyncStatesTableCreateCompanionBuilder,
          $$ConfigSyncStatesTableUpdateCompanionBuilder,
          (ConfigSyncRow, BaseReferences<_$AppDatabase, $ConfigSyncStatesTable, ConfigSyncRow>),
          ConfigSyncRow,
          PrefetchHooks Function()
        > {
  $$ConfigSyncStatesTableTableManager(_$AppDatabase db, $ConfigSyncStatesTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () => $$ConfigSyncStatesTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () => $$ConfigSyncStatesTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$ConfigSyncStatesTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> type = const Value.absent(),
                Value<String> key = const Value.absent(),
                Value<int> updatedAtMs = const Value.absent(),
                Value<String?> syncedHash = const Value.absent(),
                Value<bool> deleted = const Value.absent(),
                Value<bool> localOnly = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => ConfigSyncStatesCompanion(
                type: type,
                key: key,
                updatedAtMs: updatedAtMs,
                syncedHash: syncedHash,
                deleted: deleted,
                localOnly: localOnly,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String type,
                required String key,
                required int updatedAtMs,
                Value<String?> syncedHash = const Value.absent(),
                Value<bool> deleted = const Value.absent(),
                Value<bool> localOnly = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => ConfigSyncStatesCompanion.insert(
                type: type,
                key: key,
                updatedAtMs: updatedAtMs,
                syncedHash: syncedHash,
                deleted: deleted,
                localOnly: localOnly,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$ConfigSyncStatesTable, ConfigSyncRow>(table),
                  BaseReferences<_$AppDatabase, $ConfigSyncStatesTable, ConfigSyncRow>(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$ConfigSyncStatesTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $ConfigSyncStatesTable,
      ConfigSyncRow,
      $$ConfigSyncStatesTableFilterComposer,
      $$ConfigSyncStatesTableOrderingComposer,
      $$ConfigSyncStatesTableAnnotationComposer,
      $$ConfigSyncStatesTableCreateCompanionBuilder,
      $$ConfigSyncStatesTableUpdateCompanionBuilder,
      (ConfigSyncRow, BaseReferences<_$AppDatabase, $ConfigSyncStatesTable, ConfigSyncRow>),
      ConfigSyncRow,
      PrefetchHooks Function()
    >;
typedef $$PipelineProjectsTableCreateCompanionBuilder = PipelineProjectsCompanion Function({
  required String projectId,
  required String repo,
  Value<bool> enabled,
  Value<String> provider,
  Value<String> hostMode,
  Value<String> hostLabels,
  Value<String> pinnedHostIds,
  Value<int?> maxParallel,
  Value<String> overflowJson,
  required DateTime createdAt,
  Value<int> rowid,
});
typedef $$PipelineProjectsTableUpdateCompanionBuilder = PipelineProjectsCompanion Function({
  Value<String> projectId,
  Value<String> repo,
  Value<bool> enabled,
  Value<String> provider,
  Value<String> hostMode,
  Value<String> hostLabels,
  Value<String> pinnedHostIds,
  Value<int?> maxParallel,
  Value<String> overflowJson,
  Value<DateTime> createdAt,
  Value<int> rowid,
});

class $$PipelineProjectsTableFilterComposer extends Composer<_$AppDatabase, $PipelineProjectsTable> {
  $$PipelineProjectsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get projectId =>
      $composableBuilder(column: $table.projectId, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get repo =>
      $composableBuilder(column: $table.repo, builder: (column) => ColumnFilters(column));

  ColumnFilters<bool> get enabled =>
      $composableBuilder(column: $table.enabled, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get provider =>
      $composableBuilder(column: $table.provider, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get hostMode =>
      $composableBuilder(column: $table.hostMode, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get hostLabels =>
      $composableBuilder(column: $table.hostLabels, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get pinnedHostIds =>
      $composableBuilder(column: $table.pinnedHostIds, builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get maxParallel =>
      $composableBuilder(column: $table.maxParallel, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get overflowJson =>
      $composableBuilder(column: $table.overflowJson, builder: (column) => ColumnFilters(column));

  ColumnFilters<DateTime> get createdAt =>
      $composableBuilder(column: $table.createdAt, builder: (column) => ColumnFilters(column));
}

class $$PipelineProjectsTableOrderingComposer extends Composer<_$AppDatabase, $PipelineProjectsTable> {
  $$PipelineProjectsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get projectId =>
      $composableBuilder(column: $table.projectId, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get repo =>
      $composableBuilder(column: $table.repo, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<bool> get enabled =>
      $composableBuilder(column: $table.enabled, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get provider =>
      $composableBuilder(column: $table.provider, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get hostMode =>
      $composableBuilder(column: $table.hostMode, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get hostLabels =>
      $composableBuilder(column: $table.hostLabels, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get pinnedHostIds =>
      $composableBuilder(column: $table.pinnedHostIds, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get maxParallel =>
      $composableBuilder(column: $table.maxParallel, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get overflowJson =>
      $composableBuilder(column: $table.overflowJson, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<DateTime> get createdAt =>
      $composableBuilder(column: $table.createdAt, builder: (column) => ColumnOrderings(column));
}

class $$PipelineProjectsTableAnnotationComposer extends Composer<_$AppDatabase, $PipelineProjectsTable> {
  $$PipelineProjectsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get projectId =>
      $composableBuilder(column: $table.projectId, builder: (column) => column);

  GeneratedColumn<String> get repo => $composableBuilder(column: $table.repo, builder: (column) => column);

  GeneratedColumn<bool> get enabled =>
      $composableBuilder(column: $table.enabled, builder: (column) => column);

  GeneratedColumn<String> get provider =>
      $composableBuilder(column: $table.provider, builder: (column) => column);

  GeneratedColumn<String> get hostMode =>
      $composableBuilder(column: $table.hostMode, builder: (column) => column);

  GeneratedColumn<String> get hostLabels =>
      $composableBuilder(column: $table.hostLabels, builder: (column) => column);

  GeneratedColumn<String> get pinnedHostIds =>
      $composableBuilder(column: $table.pinnedHostIds, builder: (column) => column);

  GeneratedColumn<int> get maxParallel =>
      $composableBuilder(column: $table.maxParallel, builder: (column) => column);

  GeneratedColumn<String> get overflowJson =>
      $composableBuilder(column: $table.overflowJson, builder: (column) => column);

  GeneratedColumn<DateTime> get createdAt =>
      $composableBuilder(column: $table.createdAt, builder: (column) => column);
}

class $$PipelineProjectsTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $PipelineProjectsTable,
          PipelineProjectRow,
          $$PipelineProjectsTableFilterComposer,
          $$PipelineProjectsTableOrderingComposer,
          $$PipelineProjectsTableAnnotationComposer,
          $$PipelineProjectsTableCreateCompanionBuilder,
          $$PipelineProjectsTableUpdateCompanionBuilder,
          (PipelineProjectRow, BaseReferences<_$AppDatabase, $PipelineProjectsTable, PipelineProjectRow>),
          PipelineProjectRow,
          PrefetchHooks Function()
        > {
  $$PipelineProjectsTableTableManager(_$AppDatabase db, $PipelineProjectsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () => $$PipelineProjectsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () => $$PipelineProjectsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$PipelineProjectsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> projectId = const Value.absent(),
                Value<String> repo = const Value.absent(),
                Value<bool> enabled = const Value.absent(),
                Value<String> provider = const Value.absent(),
                Value<String> hostMode = const Value.absent(),
                Value<String> hostLabels = const Value.absent(),
                Value<String> pinnedHostIds = const Value.absent(),
                Value<int?> maxParallel = const Value.absent(),
                Value<String> overflowJson = const Value.absent(),
                Value<DateTime> createdAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => PipelineProjectsCompanion(
                projectId: projectId,
                repo: repo,
                enabled: enabled,
                provider: provider,
                hostMode: hostMode,
                hostLabels: hostLabels,
                pinnedHostIds: pinnedHostIds,
                maxParallel: maxParallel,
                overflowJson: overflowJson,
                createdAt: createdAt,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String projectId,
                required String repo,
                Value<bool> enabled = const Value.absent(),
                Value<String> provider = const Value.absent(),
                Value<String> hostMode = const Value.absent(),
                Value<String> hostLabels = const Value.absent(),
                Value<String> pinnedHostIds = const Value.absent(),
                Value<int?> maxParallel = const Value.absent(),
                Value<String> overflowJson = const Value.absent(),
                required DateTime createdAt,
                Value<int> rowid = const Value.absent(),
              }) => PipelineProjectsCompanion.insert(
                projectId: projectId,
                repo: repo,
                enabled: enabled,
                provider: provider,
                hostMode: hostMode,
                hostLabels: hostLabels,
                pinnedHostIds: pinnedHostIds,
                maxParallel: maxParallel,
                overflowJson: overflowJson,
                createdAt: createdAt,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$PipelineProjectsTable, PipelineProjectRow>(table),
                  BaseReferences<_$AppDatabase, $PipelineProjectsTable, PipelineProjectRow>(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$PipelineProjectsTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $PipelineProjectsTable,
      PipelineProjectRow,
      $$PipelineProjectsTableFilterComposer,
      $$PipelineProjectsTableOrderingComposer,
      $$PipelineProjectsTableAnnotationComposer,
      $$PipelineProjectsTableCreateCompanionBuilder,
      $$PipelineProjectsTableUpdateCompanionBuilder,
      (PipelineProjectRow, BaseReferences<_$AppDatabase, $PipelineProjectsTable, PipelineProjectRow>),
      PipelineProjectRow,
      PrefetchHooks Function()
    >;
typedef $$DeploySecretBindingsTableCreateCompanionBuilder = DeploySecretBindingsCompanion Function({
  required String projectId,
  required String environment,
  required String envVar,
  required String vaultEntryId,
  Value<int> rowid,
});
typedef $$DeploySecretBindingsTableUpdateCompanionBuilder = DeploySecretBindingsCompanion Function({
  Value<String> projectId,
  Value<String> environment,
  Value<String> envVar,
  Value<String> vaultEntryId,
  Value<int> rowid,
});

class $$DeploySecretBindingsTableFilterComposer extends Composer<_$AppDatabase, $DeploySecretBindingsTable> {
  $$DeploySecretBindingsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get projectId =>
      $composableBuilder(column: $table.projectId, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get environment =>
      $composableBuilder(column: $table.environment, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get envVar =>
      $composableBuilder(column: $table.envVar, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get vaultEntryId =>
      $composableBuilder(column: $table.vaultEntryId, builder: (column) => ColumnFilters(column));
}

class $$DeploySecretBindingsTableOrderingComposer
    extends Composer<_$AppDatabase, $DeploySecretBindingsTable> {
  $$DeploySecretBindingsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get projectId =>
      $composableBuilder(column: $table.projectId, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get environment =>
      $composableBuilder(column: $table.environment, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get envVar =>
      $composableBuilder(column: $table.envVar, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get vaultEntryId =>
      $composableBuilder(column: $table.vaultEntryId, builder: (column) => ColumnOrderings(column));
}

class $$DeploySecretBindingsTableAnnotationComposer
    extends Composer<_$AppDatabase, $DeploySecretBindingsTable> {
  $$DeploySecretBindingsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get projectId =>
      $composableBuilder(column: $table.projectId, builder: (column) => column);

  GeneratedColumn<String> get environment =>
      $composableBuilder(column: $table.environment, builder: (column) => column);

  GeneratedColumn<String> get envVar =>
      $composableBuilder(column: $table.envVar, builder: (column) => column);

  GeneratedColumn<String> get vaultEntryId =>
      $composableBuilder(column: $table.vaultEntryId, builder: (column) => column);
}

class $$DeploySecretBindingsTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $DeploySecretBindingsTable,
          DeploySecretBindingRow,
          $$DeploySecretBindingsTableFilterComposer,
          $$DeploySecretBindingsTableOrderingComposer,
          $$DeploySecretBindingsTableAnnotationComposer,
          $$DeploySecretBindingsTableCreateCompanionBuilder,
          $$DeploySecretBindingsTableUpdateCompanionBuilder,
          (
            DeploySecretBindingRow,
            BaseReferences<_$AppDatabase, $DeploySecretBindingsTable, DeploySecretBindingRow>,
          ),
          DeploySecretBindingRow,
          PrefetchHooks Function()
        > {
  $$DeploySecretBindingsTableTableManager(_$AppDatabase db, $DeploySecretBindingsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () => $$DeploySecretBindingsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () => $$DeploySecretBindingsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$DeploySecretBindingsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> projectId = const Value.absent(),
                Value<String> environment = const Value.absent(),
                Value<String> envVar = const Value.absent(),
                Value<String> vaultEntryId = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => DeploySecretBindingsCompanion(
                projectId: projectId,
                environment: environment,
                envVar: envVar,
                vaultEntryId: vaultEntryId,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String projectId,
                required String environment,
                required String envVar,
                required String vaultEntryId,
                Value<int> rowid = const Value.absent(),
              }) => DeploySecretBindingsCompanion.insert(
                projectId: projectId,
                environment: environment,
                envVar: envVar,
                vaultEntryId: vaultEntryId,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$DeploySecretBindingsTable, DeploySecretBindingRow>(table),
                  BaseReferences<_$AppDatabase, $DeploySecretBindingsTable, DeploySecretBindingRow>(
                    db,
                    table,
                    e,
                  ),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$DeploySecretBindingsTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $DeploySecretBindingsTable,
      DeploySecretBindingRow,
      $$DeploySecretBindingsTableFilterComposer,
      $$DeploySecretBindingsTableOrderingComposer,
      $$DeploySecretBindingsTableAnnotationComposer,
      $$DeploySecretBindingsTableCreateCompanionBuilder,
      $$DeploySecretBindingsTableUpdateCompanionBuilder,
      (
        DeploySecretBindingRow,
        BaseReferences<_$AppDatabase, $DeploySecretBindingsTable, DeploySecretBindingRow>,
      ),
      DeploySecretBindingRow,
      PrefetchHooks Function()
    >;
typedef $$RunnerHostsTableCreateCompanionBuilder = RunnerHostsCompanion Function({
  required String id,
  required String name,
  required String serverId,
  Value<String> labels,
  Value<bool> enabled,
  Value<bool> draining,
  Value<String> configJson,
  Value<String?> agentVersion,
  Value<DateTime?> lastSeen,
  Value<String?> lastStatusJson,
  required DateTime createdAt,
  Value<int> rowid,
});
typedef $$RunnerHostsTableUpdateCompanionBuilder = RunnerHostsCompanion Function({
  Value<String> id,
  Value<String> name,
  Value<String> serverId,
  Value<String> labels,
  Value<bool> enabled,
  Value<bool> draining,
  Value<String> configJson,
  Value<String?> agentVersion,
  Value<DateTime?> lastSeen,
  Value<String?> lastStatusJson,
  Value<DateTime> createdAt,
  Value<int> rowid,
});

final class $$RunnerHostsTableReferences
    extends BaseReferences<_$AppDatabase, $RunnerHostsTable, RunnerHostRow> {
  $$RunnerHostsTableReferences(super.$_db, super.$_table, super.$_typedResult);

  static $ServersTable _serverIdTable(_$AppDatabase db) =>
      db.servers.createAlias('runner_hosts__server_id__servers__id');

  $$ServersTableProcessedTableManager get serverId {
    final $_column = $_itemColumn<String>('server_id')!;

    final manager = $$ServersTableTableManager($_db, $_db.servers).filter((f) => f.id.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_serverIdTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(manager.$state.copyWith(prefetchedData: [item]));
  }

  static MultiTypedResultKey<$ProjectHostPinsTable, List<ProjectHostPinRow>> _projectHostPinsRefsTable(
    _$AppDatabase db,
  ) => MultiTypedResultKey.fromTable(
    db.projectHostPins,
    aliasName: 'runner_hosts__id__project_host_pins__host_id',
  );

  $$ProjectHostPinsTableProcessedTableManager get projectHostPinsRefs {
    final manager = $$ProjectHostPinsTableTableManager(
      $_db,
      $_db.projectHostPins,
    ).filter((f) => f.hostId.id.sqlEquals($_itemColumn<String>('id')!));

    final cache = $_typedResult.readTableOrNull(_projectHostPinsRefsTable($_db));
    return ProcessedTableManager(manager.$state.copyWith(prefetchedData: cache));
  }
}

class $$RunnerHostsTableFilterComposer extends Composer<_$AppDatabase, $RunnerHostsTable> {
  $$RunnerHostsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get name =>
      $composableBuilder(column: $table.name, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get labels =>
      $composableBuilder(column: $table.labels, builder: (column) => ColumnFilters(column));

  ColumnFilters<bool> get enabled =>
      $composableBuilder(column: $table.enabled, builder: (column) => ColumnFilters(column));

  ColumnFilters<bool> get draining =>
      $composableBuilder(column: $table.draining, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get configJson =>
      $composableBuilder(column: $table.configJson, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get agentVersion =>
      $composableBuilder(column: $table.agentVersion, builder: (column) => ColumnFilters(column));

  ColumnFilters<DateTime> get lastSeen =>
      $composableBuilder(column: $table.lastSeen, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get lastStatusJson =>
      $composableBuilder(column: $table.lastStatusJson, builder: (column) => ColumnFilters(column));

  ColumnFilters<DateTime> get createdAt =>
      $composableBuilder(column: $table.createdAt, builder: (column) => ColumnFilters(column));

  $$ServersTableFilterComposer get serverId {
    final $$ServersTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.serverId,
      referencedTable: $db.servers,
      getReferencedColumn: (t) => t.id,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$ServersTableFilterComposer(
            $db: $db,
            $table: $db.servers,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }

  Expression<bool> projectHostPinsRefs(Expression<bool> Function($$ProjectHostPinsTableFilterComposer f) f) {
    final $$ProjectHostPinsTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.projectHostPins,
      getReferencedColumn: (t) => t.hostId,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$ProjectHostPinsTableFilterComposer(
            $db: $db,
            $table: $db.projectHostPins,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }
}

class $$RunnerHostsTableOrderingComposer extends Composer<_$AppDatabase, $RunnerHostsTable> {
  $$RunnerHostsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get name =>
      $composableBuilder(column: $table.name, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get labels =>
      $composableBuilder(column: $table.labels, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<bool> get enabled =>
      $composableBuilder(column: $table.enabled, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<bool> get draining =>
      $composableBuilder(column: $table.draining, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get configJson =>
      $composableBuilder(column: $table.configJson, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get agentVersion =>
      $composableBuilder(column: $table.agentVersion, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<DateTime> get lastSeen =>
      $composableBuilder(column: $table.lastSeen, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get lastStatusJson =>
      $composableBuilder(column: $table.lastStatusJson, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<DateTime> get createdAt =>
      $composableBuilder(column: $table.createdAt, builder: (column) => ColumnOrderings(column));

  $$ServersTableOrderingComposer get serverId {
    final $$ServersTableOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.serverId,
      referencedTable: $db.servers,
      getReferencedColumn: (t) => t.id,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$ServersTableOrderingComposer(
            $db: $db,
            $table: $db.servers,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$RunnerHostsTableAnnotationComposer extends Composer<_$AppDatabase, $RunnerHostsTable> {
  $$RunnerHostsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id => $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get name => $composableBuilder(column: $table.name, builder: (column) => column);

  GeneratedColumn<String> get labels =>
      $composableBuilder(column: $table.labels, builder: (column) => column);

  GeneratedColumn<bool> get enabled =>
      $composableBuilder(column: $table.enabled, builder: (column) => column);

  GeneratedColumn<bool> get draining =>
      $composableBuilder(column: $table.draining, builder: (column) => column);

  GeneratedColumn<String> get configJson =>
      $composableBuilder(column: $table.configJson, builder: (column) => column);

  GeneratedColumn<String> get agentVersion =>
      $composableBuilder(column: $table.agentVersion, builder: (column) => column);

  GeneratedColumn<DateTime> get lastSeen =>
      $composableBuilder(column: $table.lastSeen, builder: (column) => column);

  GeneratedColumn<String> get lastStatusJson =>
      $composableBuilder(column: $table.lastStatusJson, builder: (column) => column);

  GeneratedColumn<DateTime> get createdAt =>
      $composableBuilder(column: $table.createdAt, builder: (column) => column);

  $$ServersTableAnnotationComposer get serverId {
    final $$ServersTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.serverId,
      referencedTable: $db.servers,
      getReferencedColumn: (t) => t.id,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$ServersTableAnnotationComposer(
            $db: $db,
            $table: $db.servers,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }

  Expression<T> projectHostPinsRefs<T extends Object>(
    Expression<T> Function($$ProjectHostPinsTableAnnotationComposer a) f,
  ) {
    final $$ProjectHostPinsTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.projectHostPins,
      getReferencedColumn: (t) => t.hostId,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$ProjectHostPinsTableAnnotationComposer(
            $db: $db,
            $table: $db.projectHostPins,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }
}

class $$RunnerHostsTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $RunnerHostsTable,
          RunnerHostRow,
          $$RunnerHostsTableFilterComposer,
          $$RunnerHostsTableOrderingComposer,
          $$RunnerHostsTableAnnotationComposer,
          $$RunnerHostsTableCreateCompanionBuilder,
          $$RunnerHostsTableUpdateCompanionBuilder,
          (RunnerHostRow, $$RunnerHostsTableReferences),
          RunnerHostRow,
          PrefetchHooks Function({bool serverId, bool projectHostPinsRefs})
        > {
  $$RunnerHostsTableTableManager(_$AppDatabase db, $RunnerHostsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () => $$RunnerHostsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () => $$RunnerHostsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () => $$RunnerHostsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<String> name = const Value.absent(),
                Value<String> serverId = const Value.absent(),
                Value<String> labels = const Value.absent(),
                Value<bool> enabled = const Value.absent(),
                Value<bool> draining = const Value.absent(),
                Value<String> configJson = const Value.absent(),
                Value<String?> agentVersion = const Value.absent(),
                Value<DateTime?> lastSeen = const Value.absent(),
                Value<String?> lastStatusJson = const Value.absent(),
                Value<DateTime> createdAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => RunnerHostsCompanion(
                id: id,
                name: name,
                serverId: serverId,
                labels: labels,
                enabled: enabled,
                draining: draining,
                configJson: configJson,
                agentVersion: agentVersion,
                lastSeen: lastSeen,
                lastStatusJson: lastStatusJson,
                createdAt: createdAt,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required String name,
                required String serverId,
                Value<String> labels = const Value.absent(),
                Value<bool> enabled = const Value.absent(),
                Value<bool> draining = const Value.absent(),
                Value<String> configJson = const Value.absent(),
                Value<String?> agentVersion = const Value.absent(),
                Value<DateTime?> lastSeen = const Value.absent(),
                Value<String?> lastStatusJson = const Value.absent(),
                required DateTime createdAt,
                Value<int> rowid = const Value.absent(),
              }) => RunnerHostsCompanion.insert(
                id: id,
                name: name,
                serverId: serverId,
                labels: labels,
                enabled: enabled,
                draining: draining,
                configJson: configJson,
                agentVersion: agentVersion,
                lastSeen: lastSeen,
                lastStatusJson: lastStatusJson,
                createdAt: createdAt,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$RunnerHostsTable, RunnerHostRow>(table),
                  $$RunnerHostsTableReferences(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: ({serverId = false, projectHostPinsRefs = false}) {
            return PrefetchHooks(
              db: db,
              explicitlyWatchedTables: [if (projectHostPinsRefs) db.projectHostPins],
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
                    if (serverId) {
                      state = state.withJoin(
                        currentTable: table,
                        currentColumn: table.serverId,
                        referencedTable: $$RunnerHostsTableReferences._serverIdTable(db),
                        referencedColumn: $$RunnerHostsTableReferences._serverIdTable(db).id,
                      ) as T;
                    }

                    return state;
                  },
              getPrefetchedDataCallback: (items) async {
                return [
                  if (projectHostPinsRefs)
                    await $_getPrefetchedDataByColumns<
                      RunnerHostRow,
                      $RunnerHostsTable,
                      ProjectHostPinRow,
                      $ProjectHostPinsTable
                    >(
                      currentTable: table,
                      referencedTable: $$RunnerHostsTableReferences._projectHostPinsRefsTable(db),
                      managerFromTypedResult: (p0) =>
                          $$RunnerHostsTableReferences(db, table, p0).projectHostPinsRefs,
                      currentColumn: 'id',
                      referencedColumn: 'host_id',
                      typedResults: items,
                    ),
                ];
              },
            );
          },
        ),
      );
}

typedef $$RunnerHostsTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $RunnerHostsTable,
      RunnerHostRow,
      $$RunnerHostsTableFilterComposer,
      $$RunnerHostsTableOrderingComposer,
      $$RunnerHostsTableAnnotationComposer,
      $$RunnerHostsTableCreateCompanionBuilder,
      $$RunnerHostsTableUpdateCompanionBuilder,
      (RunnerHostRow, $$RunnerHostsTableReferences),
      RunnerHostRow,
      PrefetchHooks Function({bool serverId, bool projectHostPinsRefs})
    >;
typedef $$ProjectHostPinsTableCreateCompanionBuilder = ProjectHostPinsCompanion Function({
  required String projectId,
  required String hostId,
  Value<int> rowid,
});
typedef $$ProjectHostPinsTableUpdateCompanionBuilder = ProjectHostPinsCompanion Function({
  Value<String> projectId,
  Value<String> hostId,
  Value<int> rowid,
});

final class $$ProjectHostPinsTableReferences
    extends BaseReferences<_$AppDatabase, $ProjectHostPinsTable, ProjectHostPinRow> {
  $$ProjectHostPinsTableReferences(super.$_db, super.$_table, super.$_typedResult);

  static $RunnerHostsTable _hostIdTable(_$AppDatabase db) =>
      db.runnerHosts.createAlias('project_host_pins__host_id__runner_hosts__id');

  $$RunnerHostsTableProcessedTableManager get hostId {
    final $_column = $_itemColumn<String>('host_id')!;

    final manager = $$RunnerHostsTableTableManager(
      $_db,
      $_db.runnerHosts,
    ).filter((f) => f.id.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_hostIdTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(manager.$state.copyWith(prefetchedData: [item]));
  }
}

class $$ProjectHostPinsTableFilterComposer extends Composer<_$AppDatabase, $ProjectHostPinsTable> {
  $$ProjectHostPinsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get projectId =>
      $composableBuilder(column: $table.projectId, builder: (column) => ColumnFilters(column));

  $$RunnerHostsTableFilterComposer get hostId {
    final $$RunnerHostsTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.hostId,
      referencedTable: $db.runnerHosts,
      getReferencedColumn: (t) => t.id,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$RunnerHostsTableFilterComposer(
            $db: $db,
            $table: $db.runnerHosts,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$ProjectHostPinsTableOrderingComposer extends Composer<_$AppDatabase, $ProjectHostPinsTable> {
  $$ProjectHostPinsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get projectId =>
      $composableBuilder(column: $table.projectId, builder: (column) => ColumnOrderings(column));

  $$RunnerHostsTableOrderingComposer get hostId {
    final $$RunnerHostsTableOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.hostId,
      referencedTable: $db.runnerHosts,
      getReferencedColumn: (t) => t.id,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$RunnerHostsTableOrderingComposer(
            $db: $db,
            $table: $db.runnerHosts,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$ProjectHostPinsTableAnnotationComposer extends Composer<_$AppDatabase, $ProjectHostPinsTable> {
  $$ProjectHostPinsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get projectId =>
      $composableBuilder(column: $table.projectId, builder: (column) => column);

  $$RunnerHostsTableAnnotationComposer get hostId {
    final $$RunnerHostsTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.hostId,
      referencedTable: $db.runnerHosts,
      getReferencedColumn: (t) => t.id,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$RunnerHostsTableAnnotationComposer(
            $db: $db,
            $table: $db.runnerHosts,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$ProjectHostPinsTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $ProjectHostPinsTable,
          ProjectHostPinRow,
          $$ProjectHostPinsTableFilterComposer,
          $$ProjectHostPinsTableOrderingComposer,
          $$ProjectHostPinsTableAnnotationComposer,
          $$ProjectHostPinsTableCreateCompanionBuilder,
          $$ProjectHostPinsTableUpdateCompanionBuilder,
          (ProjectHostPinRow, $$ProjectHostPinsTableReferences),
          ProjectHostPinRow,
          PrefetchHooks Function({bool hostId})
        > {
  $$ProjectHostPinsTableTableManager(_$AppDatabase db, $ProjectHostPinsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () => $$ProjectHostPinsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () => $$ProjectHostPinsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () => $$ProjectHostPinsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback: ({
            Value<String> projectId = const Value.absent(),
            Value<String> hostId = const Value.absent(),
            Value<int> rowid = const Value.absent(),
          }) => ProjectHostPinsCompanion(projectId: projectId, hostId: hostId, rowid: rowid),
          createCompanionCallback: ({
            required String projectId,
            required String hostId,
            Value<int> rowid = const Value.absent(),
          }) => ProjectHostPinsCompanion.insert(projectId: projectId, hostId: hostId, rowid: rowid),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$ProjectHostPinsTable, ProjectHostPinRow>(table),
                  $$ProjectHostPinsTableReferences(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: ({hostId = false}) {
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
                    if (hostId) {
                      state = state.withJoin(
                        currentTable: table,
                        currentColumn: table.hostId,
                        referencedTable: $$ProjectHostPinsTableReferences._hostIdTable(db),
                        referencedColumn: $$ProjectHostPinsTableReferences._hostIdTable(db).id,
                      ) as T;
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

typedef $$ProjectHostPinsTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $ProjectHostPinsTable,
      ProjectHostPinRow,
      $$ProjectHostPinsTableFilterComposer,
      $$ProjectHostPinsTableOrderingComposer,
      $$ProjectHostPinsTableAnnotationComposer,
      $$ProjectHostPinsTableCreateCompanionBuilder,
      $$ProjectHostPinsTableUpdateCompanionBuilder,
      (ProjectHostPinRow, $$ProjectHostPinsTableReferences),
      ProjectHostPinRow,
      PrefetchHooks Function({bool hostId})
    >;
typedef $$LocalDeployRunsTableCreateCompanionBuilder = LocalDeployRunsCompanion Function({
  required String id,
  required String projectId,
  required String repo,
  required String environment,
  required String ref,
  required String sha,
  Value<int?> githubDeploymentId,
  required String status,
  Value<int?> exitCode,
  Value<String?> worktreePath,
  required DateTime startedAt,
  Value<DateTime?> finishedAt,
  Value<int> rowid,
});
typedef $$LocalDeployRunsTableUpdateCompanionBuilder = LocalDeployRunsCompanion Function({
  Value<String> id,
  Value<String> projectId,
  Value<String> repo,
  Value<String> environment,
  Value<String> ref,
  Value<String> sha,
  Value<int?> githubDeploymentId,
  Value<String> status,
  Value<int?> exitCode,
  Value<String?> worktreePath,
  Value<DateTime> startedAt,
  Value<DateTime?> finishedAt,
  Value<int> rowid,
});

class $$LocalDeployRunsTableFilterComposer extends Composer<_$AppDatabase, $LocalDeployRunsTable> {
  $$LocalDeployRunsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get projectId =>
      $composableBuilder(column: $table.projectId, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get repo =>
      $composableBuilder(column: $table.repo, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get environment =>
      $composableBuilder(column: $table.environment, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get ref =>
      $composableBuilder(column: $table.ref, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get sha =>
      $composableBuilder(column: $table.sha, builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get githubDeploymentId =>
      $composableBuilder(column: $table.githubDeploymentId, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get status =>
      $composableBuilder(column: $table.status, builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get exitCode =>
      $composableBuilder(column: $table.exitCode, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get worktreePath =>
      $composableBuilder(column: $table.worktreePath, builder: (column) => ColumnFilters(column));

  ColumnFilters<DateTime> get startedAt =>
      $composableBuilder(column: $table.startedAt, builder: (column) => ColumnFilters(column));

  ColumnFilters<DateTime> get finishedAt =>
      $composableBuilder(column: $table.finishedAt, builder: (column) => ColumnFilters(column));
}

class $$LocalDeployRunsTableOrderingComposer extends Composer<_$AppDatabase, $LocalDeployRunsTable> {
  $$LocalDeployRunsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get projectId =>
      $composableBuilder(column: $table.projectId, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get repo =>
      $composableBuilder(column: $table.repo, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get environment =>
      $composableBuilder(column: $table.environment, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get ref =>
      $composableBuilder(column: $table.ref, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get sha =>
      $composableBuilder(column: $table.sha, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get githubDeploymentId =>
      $composableBuilder(column: $table.githubDeploymentId, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get status =>
      $composableBuilder(column: $table.status, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get exitCode =>
      $composableBuilder(column: $table.exitCode, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get worktreePath =>
      $composableBuilder(column: $table.worktreePath, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<DateTime> get startedAt =>
      $composableBuilder(column: $table.startedAt, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<DateTime> get finishedAt =>
      $composableBuilder(column: $table.finishedAt, builder: (column) => ColumnOrderings(column));
}

class $$LocalDeployRunsTableAnnotationComposer extends Composer<_$AppDatabase, $LocalDeployRunsTable> {
  $$LocalDeployRunsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id => $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get projectId =>
      $composableBuilder(column: $table.projectId, builder: (column) => column);

  GeneratedColumn<String> get repo => $composableBuilder(column: $table.repo, builder: (column) => column);

  GeneratedColumn<String> get environment =>
      $composableBuilder(column: $table.environment, builder: (column) => column);

  GeneratedColumn<String> get ref => $composableBuilder(column: $table.ref, builder: (column) => column);

  GeneratedColumn<String> get sha => $composableBuilder(column: $table.sha, builder: (column) => column);

  GeneratedColumn<int> get githubDeploymentId =>
      $composableBuilder(column: $table.githubDeploymentId, builder: (column) => column);

  GeneratedColumn<String> get status =>
      $composableBuilder(column: $table.status, builder: (column) => column);

  GeneratedColumn<int> get exitCode =>
      $composableBuilder(column: $table.exitCode, builder: (column) => column);

  GeneratedColumn<String> get worktreePath =>
      $composableBuilder(column: $table.worktreePath, builder: (column) => column);

  GeneratedColumn<DateTime> get startedAt =>
      $composableBuilder(column: $table.startedAt, builder: (column) => column);

  GeneratedColumn<DateTime> get finishedAt =>
      $composableBuilder(column: $table.finishedAt, builder: (column) => column);
}

class $$LocalDeployRunsTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $LocalDeployRunsTable,
          LocalDeployRunRow,
          $$LocalDeployRunsTableFilterComposer,
          $$LocalDeployRunsTableOrderingComposer,
          $$LocalDeployRunsTableAnnotationComposer,
          $$LocalDeployRunsTableCreateCompanionBuilder,
          $$LocalDeployRunsTableUpdateCompanionBuilder,
          (LocalDeployRunRow, BaseReferences<_$AppDatabase, $LocalDeployRunsTable, LocalDeployRunRow>),
          LocalDeployRunRow,
          PrefetchHooks Function()
        > {
  $$LocalDeployRunsTableTableManager(_$AppDatabase db, $LocalDeployRunsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () => $$LocalDeployRunsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () => $$LocalDeployRunsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () => $$LocalDeployRunsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<String> projectId = const Value.absent(),
                Value<String> repo = const Value.absent(),
                Value<String> environment = const Value.absent(),
                Value<String> ref = const Value.absent(),
                Value<String> sha = const Value.absent(),
                Value<int?> githubDeploymentId = const Value.absent(),
                Value<String> status = const Value.absent(),
                Value<int?> exitCode = const Value.absent(),
                Value<String?> worktreePath = const Value.absent(),
                Value<DateTime> startedAt = const Value.absent(),
                Value<DateTime?> finishedAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => LocalDeployRunsCompanion(
                id: id,
                projectId: projectId,
                repo: repo,
                environment: environment,
                ref: ref,
                sha: sha,
                githubDeploymentId: githubDeploymentId,
                status: status,
                exitCode: exitCode,
                worktreePath: worktreePath,
                startedAt: startedAt,
                finishedAt: finishedAt,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required String projectId,
                required String repo,
                required String environment,
                required String ref,
                required String sha,
                Value<int?> githubDeploymentId = const Value.absent(),
                required String status,
                Value<int?> exitCode = const Value.absent(),
                Value<String?> worktreePath = const Value.absent(),
                required DateTime startedAt,
                Value<DateTime?> finishedAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => LocalDeployRunsCompanion.insert(
                id: id,
                projectId: projectId,
                repo: repo,
                environment: environment,
                ref: ref,
                sha: sha,
                githubDeploymentId: githubDeploymentId,
                status: status,
                exitCode: exitCode,
                worktreePath: worktreePath,
                startedAt: startedAt,
                finishedAt: finishedAt,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$LocalDeployRunsTable, LocalDeployRunRow>(table),
                  BaseReferences<_$AppDatabase, $LocalDeployRunsTable, LocalDeployRunRow>(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$LocalDeployRunsTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $LocalDeployRunsTable,
      LocalDeployRunRow,
      $$LocalDeployRunsTableFilterComposer,
      $$LocalDeployRunsTableOrderingComposer,
      $$LocalDeployRunsTableAnnotationComposer,
      $$LocalDeployRunsTableCreateCompanionBuilder,
      $$LocalDeployRunsTableUpdateCompanionBuilder,
      (LocalDeployRunRow, BaseReferences<_$AppDatabase, $LocalDeployRunsTable, LocalDeployRunRow>),
      LocalDeployRunRow,
      PrefetchHooks Function()
    >;
typedef $$AgentRunsTableCreateCompanionBuilder = AgentRunsCompanion Function({
  required String id,
  required String projectId,
  required String status,
  required DateTime updatedAt,
  required String json,
  Value<int> rowid,
});
typedef $$AgentRunsTableUpdateCompanionBuilder = AgentRunsCompanion Function({
  Value<String> id,
  Value<String> projectId,
  Value<String> status,
  Value<DateTime> updatedAt,
  Value<String> json,
  Value<int> rowid,
});

class $$AgentRunsTableFilterComposer extends Composer<_$AppDatabase, $AgentRunsTable> {
  $$AgentRunsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get projectId =>
      $composableBuilder(column: $table.projectId, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get status =>
      $composableBuilder(column: $table.status, builder: (column) => ColumnFilters(column));

  ColumnFilters<DateTime> get updatedAt =>
      $composableBuilder(column: $table.updatedAt, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get json =>
      $composableBuilder(column: $table.json, builder: (column) => ColumnFilters(column));
}

class $$AgentRunsTableOrderingComposer extends Composer<_$AppDatabase, $AgentRunsTable> {
  $$AgentRunsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get projectId =>
      $composableBuilder(column: $table.projectId, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get status =>
      $composableBuilder(column: $table.status, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<DateTime> get updatedAt =>
      $composableBuilder(column: $table.updatedAt, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get json =>
      $composableBuilder(column: $table.json, builder: (column) => ColumnOrderings(column));
}

class $$AgentRunsTableAnnotationComposer extends Composer<_$AppDatabase, $AgentRunsTable> {
  $$AgentRunsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id => $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get projectId =>
      $composableBuilder(column: $table.projectId, builder: (column) => column);

  GeneratedColumn<String> get status =>
      $composableBuilder(column: $table.status, builder: (column) => column);

  GeneratedColumn<DateTime> get updatedAt =>
      $composableBuilder(column: $table.updatedAt, builder: (column) => column);

  GeneratedColumn<String> get json => $composableBuilder(column: $table.json, builder: (column) => column);
}

class $$AgentRunsTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $AgentRunsTable,
          AgentRunRow,
          $$AgentRunsTableFilterComposer,
          $$AgentRunsTableOrderingComposer,
          $$AgentRunsTableAnnotationComposer,
          $$AgentRunsTableCreateCompanionBuilder,
          $$AgentRunsTableUpdateCompanionBuilder,
          (AgentRunRow, BaseReferences<_$AppDatabase, $AgentRunsTable, AgentRunRow>),
          AgentRunRow,
          PrefetchHooks Function()
        > {
  $$AgentRunsTableTableManager(_$AppDatabase db, $AgentRunsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () => $$AgentRunsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () => $$AgentRunsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () => $$AgentRunsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<String> projectId = const Value.absent(),
                Value<String> status = const Value.absent(),
                Value<DateTime> updatedAt = const Value.absent(),
                Value<String> json = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => AgentRunsCompanion(
                id: id,
                projectId: projectId,
                status: status,
                updatedAt: updatedAt,
                json: json,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required String projectId,
                required String status,
                required DateTime updatedAt,
                required String json,
                Value<int> rowid = const Value.absent(),
              }) => AgentRunsCompanion.insert(
                id: id,
                projectId: projectId,
                status: status,
                updatedAt: updatedAt,
                json: json,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$AgentRunsTable, AgentRunRow>(table),
                  BaseReferences<_$AppDatabase, $AgentRunsTable, AgentRunRow>(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$AgentRunsTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $AgentRunsTable,
      AgentRunRow,
      $$AgentRunsTableFilterComposer,
      $$AgentRunsTableOrderingComposer,
      $$AgentRunsTableAnnotationComposer,
      $$AgentRunsTableCreateCompanionBuilder,
      $$AgentRunsTableUpdateCompanionBuilder,
      (AgentRunRow, BaseReferences<_$AppDatabase, $AgentRunsTable, AgentRunRow>),
      AgentRunRow,
      PrefetchHooks Function()
    >;
typedef $$AgentRunEventsTableCreateCompanionBuilder = AgentRunEventsCompanion Function({
  Value<int> id,
  required String runId,
  required String kind,
  required String body,
  required DateTime at,
});
typedef $$AgentRunEventsTableUpdateCompanionBuilder = AgentRunEventsCompanion Function({
  Value<int> id,
  Value<String> runId,
  Value<String> kind,
  Value<String> body,
  Value<DateTime> at,
});

class $$AgentRunEventsTableFilterComposer extends Composer<_$AppDatabase, $AgentRunEventsTable> {
  $$AgentRunEventsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<int> get id =>
      $composableBuilder(column: $table.id, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get runId =>
      $composableBuilder(column: $table.runId, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get kind =>
      $composableBuilder(column: $table.kind, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get body =>
      $composableBuilder(column: $table.body, builder: (column) => ColumnFilters(column));

  ColumnFilters<DateTime> get at =>
      $composableBuilder(column: $table.at, builder: (column) => ColumnFilters(column));
}

class $$AgentRunEventsTableOrderingComposer extends Composer<_$AppDatabase, $AgentRunEventsTable> {
  $$AgentRunEventsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<int> get id =>
      $composableBuilder(column: $table.id, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get runId =>
      $composableBuilder(column: $table.runId, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get kind =>
      $composableBuilder(column: $table.kind, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get body =>
      $composableBuilder(column: $table.body, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<DateTime> get at =>
      $composableBuilder(column: $table.at, builder: (column) => ColumnOrderings(column));
}

class $$AgentRunEventsTableAnnotationComposer extends Composer<_$AppDatabase, $AgentRunEventsTable> {
  $$AgentRunEventsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<int> get id => $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get runId => $composableBuilder(column: $table.runId, builder: (column) => column);

  GeneratedColumn<String> get kind => $composableBuilder(column: $table.kind, builder: (column) => column);

  GeneratedColumn<String> get body => $composableBuilder(column: $table.body, builder: (column) => column);

  GeneratedColumn<DateTime> get at => $composableBuilder(column: $table.at, builder: (column) => column);
}

class $$AgentRunEventsTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $AgentRunEventsTable,
          AgentRunEventRow,
          $$AgentRunEventsTableFilterComposer,
          $$AgentRunEventsTableOrderingComposer,
          $$AgentRunEventsTableAnnotationComposer,
          $$AgentRunEventsTableCreateCompanionBuilder,
          $$AgentRunEventsTableUpdateCompanionBuilder,
          (AgentRunEventRow, BaseReferences<_$AppDatabase, $AgentRunEventsTable, AgentRunEventRow>),
          AgentRunEventRow,
          PrefetchHooks Function()
        > {
  $$AgentRunEventsTableTableManager(_$AppDatabase db, $AgentRunEventsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () => $$AgentRunEventsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () => $$AgentRunEventsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () => $$AgentRunEventsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback: ({
            Value<int> id = const Value.absent(),
            Value<String> runId = const Value.absent(),
            Value<String> kind = const Value.absent(),
            Value<String> body = const Value.absent(),
            Value<DateTime> at = const Value.absent(),
          }) => AgentRunEventsCompanion(id: id, runId: runId, kind: kind, body: body, at: at),
          createCompanionCallback: ({
            Value<int> id = const Value.absent(),
            required String runId,
            required String kind,
            required String body,
            required DateTime at,
          }) => AgentRunEventsCompanion.insert(id: id, runId: runId, kind: kind, body: body, at: at),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$AgentRunEventsTable, AgentRunEventRow>(table),
                  BaseReferences<_$AppDatabase, $AgentRunEventsTable, AgentRunEventRow>(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$AgentRunEventsTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $AgentRunEventsTable,
      AgentRunEventRow,
      $$AgentRunEventsTableFilterComposer,
      $$AgentRunEventsTableOrderingComposer,
      $$AgentRunEventsTableAnnotationComposer,
      $$AgentRunEventsTableCreateCompanionBuilder,
      $$AgentRunEventsTableUpdateCompanionBuilder,
      (AgentRunEventRow, BaseReferences<_$AppDatabase, $AgentRunEventsTable, AgentRunEventRow>),
      AgentRunEventRow,
      PrefetchHooks Function()
    >;
typedef $$AgentThreadsTableCreateCompanionBuilder = AgentThreadsCompanion Function({
  required String id,
  required String projectId,
  required String kind,
  required String title,
  Value<String?> runId,
  Value<int?> issueNumber,
  Value<String> participantsJson,
  Value<bool> needsYou,
  required DateTime updatedAt,
  Value<int> rowid,
});
typedef $$AgentThreadsTableUpdateCompanionBuilder = AgentThreadsCompanion Function({
  Value<String> id,
  Value<String> projectId,
  Value<String> kind,
  Value<String> title,
  Value<String?> runId,
  Value<int?> issueNumber,
  Value<String> participantsJson,
  Value<bool> needsYou,
  Value<DateTime> updatedAt,
  Value<int> rowid,
});

final class $$AgentThreadsTableReferences
    extends BaseReferences<_$AppDatabase, $AgentThreadsTable, AgentThreadRow> {
  $$AgentThreadsTableReferences(super.$_db, super.$_table, super.$_typedResult);

  static MultiTypedResultKey<$AgentMessagesTable, List<AgentMessageRow>> _agentMessagesRefsTable(
    _$AppDatabase db,
  ) => MultiTypedResultKey.fromTable(
    db.agentMessages,
    aliasName: 'agent_threads__id__agent_messages__thread_id',
  );

  $$AgentMessagesTableProcessedTableManager get agentMessagesRefs {
    final manager = $$AgentMessagesTableTableManager(
      $_db,
      $_db.agentMessages,
    ).filter((f) => f.threadId.id.sqlEquals($_itemColumn<String>('id')!));

    final cache = $_typedResult.readTableOrNull(_agentMessagesRefsTable($_db));
    return ProcessedTableManager(manager.$state.copyWith(prefetchedData: cache));
  }
}

class $$AgentThreadsTableFilterComposer extends Composer<_$AppDatabase, $AgentThreadsTable> {
  $$AgentThreadsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get projectId =>
      $composableBuilder(column: $table.projectId, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get kind =>
      $composableBuilder(column: $table.kind, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get title =>
      $composableBuilder(column: $table.title, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get runId =>
      $composableBuilder(column: $table.runId, builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get issueNumber =>
      $composableBuilder(column: $table.issueNumber, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get participantsJson =>
      $composableBuilder(column: $table.participantsJson, builder: (column) => ColumnFilters(column));

  ColumnFilters<bool> get needsYou =>
      $composableBuilder(column: $table.needsYou, builder: (column) => ColumnFilters(column));

  ColumnFilters<DateTime> get updatedAt =>
      $composableBuilder(column: $table.updatedAt, builder: (column) => ColumnFilters(column));

  Expression<bool> agentMessagesRefs(Expression<bool> Function($$AgentMessagesTableFilterComposer f) f) {
    final $$AgentMessagesTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.agentMessages,
      getReferencedColumn: (t) => t.threadId,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$AgentMessagesTableFilterComposer(
            $db: $db,
            $table: $db.agentMessages,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }
}

class $$AgentThreadsTableOrderingComposer extends Composer<_$AppDatabase, $AgentThreadsTable> {
  $$AgentThreadsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get projectId =>
      $composableBuilder(column: $table.projectId, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get kind =>
      $composableBuilder(column: $table.kind, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get title =>
      $composableBuilder(column: $table.title, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get runId =>
      $composableBuilder(column: $table.runId, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get issueNumber =>
      $composableBuilder(column: $table.issueNumber, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get participantsJson =>
      $composableBuilder(column: $table.participantsJson, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<bool> get needsYou =>
      $composableBuilder(column: $table.needsYou, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<DateTime> get updatedAt =>
      $composableBuilder(column: $table.updatedAt, builder: (column) => ColumnOrderings(column));
}

class $$AgentThreadsTableAnnotationComposer extends Composer<_$AppDatabase, $AgentThreadsTable> {
  $$AgentThreadsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id => $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get projectId =>
      $composableBuilder(column: $table.projectId, builder: (column) => column);

  GeneratedColumn<String> get kind => $composableBuilder(column: $table.kind, builder: (column) => column);

  GeneratedColumn<String> get title => $composableBuilder(column: $table.title, builder: (column) => column);

  GeneratedColumn<String> get runId => $composableBuilder(column: $table.runId, builder: (column) => column);

  GeneratedColumn<int> get issueNumber =>
      $composableBuilder(column: $table.issueNumber, builder: (column) => column);

  GeneratedColumn<String> get participantsJson =>
      $composableBuilder(column: $table.participantsJson, builder: (column) => column);

  GeneratedColumn<bool> get needsYou =>
      $composableBuilder(column: $table.needsYou, builder: (column) => column);

  GeneratedColumn<DateTime> get updatedAt =>
      $composableBuilder(column: $table.updatedAt, builder: (column) => column);

  Expression<T> agentMessagesRefs<T extends Object>(
    Expression<T> Function($$AgentMessagesTableAnnotationComposer a) f,
  ) {
    final $$AgentMessagesTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.agentMessages,
      getReferencedColumn: (t) => t.threadId,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$AgentMessagesTableAnnotationComposer(
            $db: $db,
            $table: $db.agentMessages,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }
}

class $$AgentThreadsTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $AgentThreadsTable,
          AgentThreadRow,
          $$AgentThreadsTableFilterComposer,
          $$AgentThreadsTableOrderingComposer,
          $$AgentThreadsTableAnnotationComposer,
          $$AgentThreadsTableCreateCompanionBuilder,
          $$AgentThreadsTableUpdateCompanionBuilder,
          (AgentThreadRow, $$AgentThreadsTableReferences),
          AgentThreadRow,
          PrefetchHooks Function({bool agentMessagesRefs})
        > {
  $$AgentThreadsTableTableManager(_$AppDatabase db, $AgentThreadsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () => $$AgentThreadsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () => $$AgentThreadsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () => $$AgentThreadsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<String> projectId = const Value.absent(),
                Value<String> kind = const Value.absent(),
                Value<String> title = const Value.absent(),
                Value<String?> runId = const Value.absent(),
                Value<int?> issueNumber = const Value.absent(),
                Value<String> participantsJson = const Value.absent(),
                Value<bool> needsYou = const Value.absent(),
                Value<DateTime> updatedAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => AgentThreadsCompanion(
                id: id,
                projectId: projectId,
                kind: kind,
                title: title,
                runId: runId,
                issueNumber: issueNumber,
                participantsJson: participantsJson,
                needsYou: needsYou,
                updatedAt: updatedAt,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required String projectId,
                required String kind,
                required String title,
                Value<String?> runId = const Value.absent(),
                Value<int?> issueNumber = const Value.absent(),
                Value<String> participantsJson = const Value.absent(),
                Value<bool> needsYou = const Value.absent(),
                required DateTime updatedAt,
                Value<int> rowid = const Value.absent(),
              }) => AgentThreadsCompanion.insert(
                id: id,
                projectId: projectId,
                kind: kind,
                title: title,
                runId: runId,
                issueNumber: issueNumber,
                participantsJson: participantsJson,
                needsYou: needsYou,
                updatedAt: updatedAt,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$AgentThreadsTable, AgentThreadRow>(table),
                  $$AgentThreadsTableReferences(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: ({agentMessagesRefs = false}) {
            return PrefetchHooks(
              db: db,
              explicitlyWatchedTables: [if (agentMessagesRefs) db.agentMessages],
              addJoins: null,
              getPrefetchedDataCallback: (items) async {
                return [
                  if (agentMessagesRefs)
                    await $_getPrefetchedDataByColumns<
                      AgentThreadRow,
                      $AgentThreadsTable,
                      AgentMessageRow,
                      $AgentMessagesTable
                    >(
                      currentTable: table,
                      referencedTable: $$AgentThreadsTableReferences._agentMessagesRefsTable(db),
                      managerFromTypedResult: (p0) =>
                          $$AgentThreadsTableReferences(db, table, p0).agentMessagesRefs,
                      currentColumn: 'id',
                      referencedColumn: 'thread_id',
                      typedResults: items,
                    ),
                ];
              },
            );
          },
        ),
      );
}

typedef $$AgentThreadsTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $AgentThreadsTable,
      AgentThreadRow,
      $$AgentThreadsTableFilterComposer,
      $$AgentThreadsTableOrderingComposer,
      $$AgentThreadsTableAnnotationComposer,
      $$AgentThreadsTableCreateCompanionBuilder,
      $$AgentThreadsTableUpdateCompanionBuilder,
      (AgentThreadRow, $$AgentThreadsTableReferences),
      AgentThreadRow,
      PrefetchHooks Function({bool agentMessagesRefs})
    >;
typedef $$AgentMessagesTableCreateCompanionBuilder = AgentMessagesCompanion Function({
  required String id,
  required String threadId,
  required DateTime createdAt,
  required String json,
  Value<int> rowid,
});
typedef $$AgentMessagesTableUpdateCompanionBuilder = AgentMessagesCompanion Function({
  Value<String> id,
  Value<String> threadId,
  Value<DateTime> createdAt,
  Value<String> json,
  Value<int> rowid,
});

final class $$AgentMessagesTableReferences
    extends BaseReferences<_$AppDatabase, $AgentMessagesTable, AgentMessageRow> {
  $$AgentMessagesTableReferences(super.$_db, super.$_table, super.$_typedResult);

  static $AgentThreadsTable _threadIdTable(_$AppDatabase db) =>
      db.agentThreads.createAlias('agent_messages__thread_id__agent_threads__id');

  $$AgentThreadsTableProcessedTableManager get threadId {
    final $_column = $_itemColumn<String>('thread_id')!;

    final manager = $$AgentThreadsTableTableManager(
      $_db,
      $_db.agentThreads,
    ).filter((f) => f.id.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_threadIdTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(manager.$state.copyWith(prefetchedData: [item]));
  }
}

class $$AgentMessagesTableFilterComposer extends Composer<_$AppDatabase, $AgentMessagesTable> {
  $$AgentMessagesTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => ColumnFilters(column));

  ColumnFilters<DateTime> get createdAt =>
      $composableBuilder(column: $table.createdAt, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get json =>
      $composableBuilder(column: $table.json, builder: (column) => ColumnFilters(column));

  $$AgentThreadsTableFilterComposer get threadId {
    final $$AgentThreadsTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.threadId,
      referencedTable: $db.agentThreads,
      getReferencedColumn: (t) => t.id,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$AgentThreadsTableFilterComposer(
            $db: $db,
            $table: $db.agentThreads,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$AgentMessagesTableOrderingComposer extends Composer<_$AppDatabase, $AgentMessagesTable> {
  $$AgentMessagesTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<DateTime> get createdAt =>
      $composableBuilder(column: $table.createdAt, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get json =>
      $composableBuilder(column: $table.json, builder: (column) => ColumnOrderings(column));

  $$AgentThreadsTableOrderingComposer get threadId {
    final $$AgentThreadsTableOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.threadId,
      referencedTable: $db.agentThreads,
      getReferencedColumn: (t) => t.id,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$AgentThreadsTableOrderingComposer(
            $db: $db,
            $table: $db.agentThreads,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$AgentMessagesTableAnnotationComposer extends Composer<_$AppDatabase, $AgentMessagesTable> {
  $$AgentMessagesTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id => $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<DateTime> get createdAt =>
      $composableBuilder(column: $table.createdAt, builder: (column) => column);

  GeneratedColumn<String> get json => $composableBuilder(column: $table.json, builder: (column) => column);

  $$AgentThreadsTableAnnotationComposer get threadId {
    final $$AgentThreadsTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.threadId,
      referencedTable: $db.agentThreads,
      getReferencedColumn: (t) => t.id,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$AgentThreadsTableAnnotationComposer(
            $db: $db,
            $table: $db.agentThreads,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$AgentMessagesTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $AgentMessagesTable,
          AgentMessageRow,
          $$AgentMessagesTableFilterComposer,
          $$AgentMessagesTableOrderingComposer,
          $$AgentMessagesTableAnnotationComposer,
          $$AgentMessagesTableCreateCompanionBuilder,
          $$AgentMessagesTableUpdateCompanionBuilder,
          (AgentMessageRow, $$AgentMessagesTableReferences),
          AgentMessageRow,
          PrefetchHooks Function({bool threadId})
        > {
  $$AgentMessagesTableTableManager(_$AppDatabase db, $AgentMessagesTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () => $$AgentMessagesTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () => $$AgentMessagesTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () => $$AgentMessagesTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<String> threadId = const Value.absent(),
                Value<DateTime> createdAt = const Value.absent(),
                Value<String> json = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => AgentMessagesCompanion(
                id: id,
                threadId: threadId,
                createdAt: createdAt,
                json: json,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required String threadId,
                required DateTime createdAt,
                required String json,
                Value<int> rowid = const Value.absent(),
              }) => AgentMessagesCompanion.insert(
                id: id,
                threadId: threadId,
                createdAt: createdAt,
                json: json,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$AgentMessagesTable, AgentMessageRow>(table),
                  $$AgentMessagesTableReferences(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: ({threadId = false}) {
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
                    if (threadId) {
                      state = state.withJoin(
                        currentTable: table,
                        currentColumn: table.threadId,
                        referencedTable: $$AgentMessagesTableReferences._threadIdTable(db),
                        referencedColumn: $$AgentMessagesTableReferences._threadIdTable(db).id,
                      ) as T;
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

typedef $$AgentMessagesTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $AgentMessagesTable,
      AgentMessageRow,
      $$AgentMessagesTableFilterComposer,
      $$AgentMessagesTableOrderingComposer,
      $$AgentMessagesTableAnnotationComposer,
      $$AgentMessagesTableCreateCompanionBuilder,
      $$AgentMessagesTableUpdateCompanionBuilder,
      (AgentMessageRow, $$AgentMessagesTableReferences),
      AgentMessageRow,
      PrefetchHooks Function({bool threadId})
    >;
typedef $$TokenLedgerTableCreateCompanionBuilder = TokenLedgerCompanion Function({
  required String runId,
  required String projectId,
  required String day,
  required int weighted,
  Value<int> rowid,
});
typedef $$TokenLedgerTableUpdateCompanionBuilder = TokenLedgerCompanion Function({
  Value<String> runId,
  Value<String> projectId,
  Value<String> day,
  Value<int> weighted,
  Value<int> rowid,
});

class $$TokenLedgerTableFilterComposer extends Composer<_$AppDatabase, $TokenLedgerTable> {
  $$TokenLedgerTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get runId =>
      $composableBuilder(column: $table.runId, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get projectId =>
      $composableBuilder(column: $table.projectId, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get day =>
      $composableBuilder(column: $table.day, builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get weighted =>
      $composableBuilder(column: $table.weighted, builder: (column) => ColumnFilters(column));
}

class $$TokenLedgerTableOrderingComposer extends Composer<_$AppDatabase, $TokenLedgerTable> {
  $$TokenLedgerTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get runId =>
      $composableBuilder(column: $table.runId, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get projectId =>
      $composableBuilder(column: $table.projectId, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get day =>
      $composableBuilder(column: $table.day, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get weighted =>
      $composableBuilder(column: $table.weighted, builder: (column) => ColumnOrderings(column));
}

class $$TokenLedgerTableAnnotationComposer extends Composer<_$AppDatabase, $TokenLedgerTable> {
  $$TokenLedgerTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get runId => $composableBuilder(column: $table.runId, builder: (column) => column);

  GeneratedColumn<String> get projectId =>
      $composableBuilder(column: $table.projectId, builder: (column) => column);

  GeneratedColumn<String> get day => $composableBuilder(column: $table.day, builder: (column) => column);

  GeneratedColumn<int> get weighted =>
      $composableBuilder(column: $table.weighted, builder: (column) => column);
}

class $$TokenLedgerTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $TokenLedgerTable,
          TokenLedgerRow,
          $$TokenLedgerTableFilterComposer,
          $$TokenLedgerTableOrderingComposer,
          $$TokenLedgerTableAnnotationComposer,
          $$TokenLedgerTableCreateCompanionBuilder,
          $$TokenLedgerTableUpdateCompanionBuilder,
          (TokenLedgerRow, BaseReferences<_$AppDatabase, $TokenLedgerTable, TokenLedgerRow>),
          TokenLedgerRow,
          PrefetchHooks Function()
        > {
  $$TokenLedgerTableTableManager(_$AppDatabase db, $TokenLedgerTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () => $$TokenLedgerTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () => $$TokenLedgerTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () => $$TokenLedgerTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> runId = const Value.absent(),
                Value<String> projectId = const Value.absent(),
                Value<String> day = const Value.absent(),
                Value<int> weighted = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => TokenLedgerCompanion(
                runId: runId,
                projectId: projectId,
                day: day,
                weighted: weighted,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String runId,
                required String projectId,
                required String day,
                required int weighted,
                Value<int> rowid = const Value.absent(),
              }) => TokenLedgerCompanion.insert(
                runId: runId,
                projectId: projectId,
                day: day,
                weighted: weighted,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$TokenLedgerTable, TokenLedgerRow>(table),
                  BaseReferences<_$AppDatabase, $TokenLedgerTable, TokenLedgerRow>(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$TokenLedgerTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $TokenLedgerTable,
      TokenLedgerRow,
      $$TokenLedgerTableFilterComposer,
      $$TokenLedgerTableOrderingComposer,
      $$TokenLedgerTableAnnotationComposer,
      $$TokenLedgerTableCreateCompanionBuilder,
      $$TokenLedgerTableUpdateCompanionBuilder,
      (TokenLedgerRow, BaseReferences<_$AppDatabase, $TokenLedgerTable, TokenLedgerRow>),
      TokenLedgerRow,
      PrefetchHooks Function()
    >;
typedef $$LessonsTableCreateCompanionBuilder = LessonsCompanion Function({
  required String id,
  Value<String?> projectId,
  Value<String?> roleId,
  required String status,
  required String ruleKey,
  required String json,
  Value<int> rowid,
});
typedef $$LessonsTableUpdateCompanionBuilder = LessonsCompanion Function({
  Value<String> id,
  Value<String?> projectId,
  Value<String?> roleId,
  Value<String> status,
  Value<String> ruleKey,
  Value<String> json,
  Value<int> rowid,
});

class $$LessonsTableFilterComposer extends Composer<_$AppDatabase, $LessonsTable> {
  $$LessonsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get projectId =>
      $composableBuilder(column: $table.projectId, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get roleId =>
      $composableBuilder(column: $table.roleId, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get status =>
      $composableBuilder(column: $table.status, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get ruleKey =>
      $composableBuilder(column: $table.ruleKey, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get json =>
      $composableBuilder(column: $table.json, builder: (column) => ColumnFilters(column));
}

class $$LessonsTableOrderingComposer extends Composer<_$AppDatabase, $LessonsTable> {
  $$LessonsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get projectId =>
      $composableBuilder(column: $table.projectId, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get roleId =>
      $composableBuilder(column: $table.roleId, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get status =>
      $composableBuilder(column: $table.status, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get ruleKey =>
      $composableBuilder(column: $table.ruleKey, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get json =>
      $composableBuilder(column: $table.json, builder: (column) => ColumnOrderings(column));
}

class $$LessonsTableAnnotationComposer extends Composer<_$AppDatabase, $LessonsTable> {
  $$LessonsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id => $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get projectId =>
      $composableBuilder(column: $table.projectId, builder: (column) => column);

  GeneratedColumn<String> get roleId =>
      $composableBuilder(column: $table.roleId, builder: (column) => column);

  GeneratedColumn<String> get status =>
      $composableBuilder(column: $table.status, builder: (column) => column);

  GeneratedColumn<String> get ruleKey =>
      $composableBuilder(column: $table.ruleKey, builder: (column) => column);

  GeneratedColumn<String> get json => $composableBuilder(column: $table.json, builder: (column) => column);
}

class $$LessonsTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $LessonsTable,
          LessonRow,
          $$LessonsTableFilterComposer,
          $$LessonsTableOrderingComposer,
          $$LessonsTableAnnotationComposer,
          $$LessonsTableCreateCompanionBuilder,
          $$LessonsTableUpdateCompanionBuilder,
          (LessonRow, BaseReferences<_$AppDatabase, $LessonsTable, LessonRow>),
          LessonRow,
          PrefetchHooks Function()
        > {
  $$LessonsTableTableManager(_$AppDatabase db, $LessonsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () => $$LessonsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () => $$LessonsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () => $$LessonsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<String?> projectId = const Value.absent(),
                Value<String?> roleId = const Value.absent(),
                Value<String> status = const Value.absent(),
                Value<String> ruleKey = const Value.absent(),
                Value<String> json = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => LessonsCompanion(
                id: id,
                projectId: projectId,
                roleId: roleId,
                status: status,
                ruleKey: ruleKey,
                json: json,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                Value<String?> projectId = const Value.absent(),
                Value<String?> roleId = const Value.absent(),
                required String status,
                required String ruleKey,
                required String json,
                Value<int> rowid = const Value.absent(),
              }) => LessonsCompanion.insert(
                id: id,
                projectId: projectId,
                roleId: roleId,
                status: status,
                ruleKey: ruleKey,
                json: json,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$LessonsTable, LessonRow>(table),
                  BaseReferences<_$AppDatabase, $LessonsTable, LessonRow>(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$LessonsTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $LessonsTable,
      LessonRow,
      $$LessonsTableFilterComposer,
      $$LessonsTableOrderingComposer,
      $$LessonsTableAnnotationComposer,
      $$LessonsTableCreateCompanionBuilder,
      $$LessonsTableUpdateCompanionBuilder,
      (LessonRow, BaseReferences<_$AppDatabase, $LessonsTable, LessonRow>),
      LessonRow,
      PrefetchHooks Function()
    >;

class $AppDatabaseManager {
  final _$AppDatabase _db;
  $AppDatabaseManager(this._db);
  $$SettingsTableTableManager get settings => $$SettingsTableTableManager(_db, _db.settings);
  $$RuntimeStateTableTableManager get runtimeState => $$RuntimeStateTableTableManager(_db, _db.runtimeState);
  $$ApiCacheEntriesTableTableManager get apiCacheEntries =>
      $$ApiCacheEntriesTableTableManager(_db, _db.apiCacheEntries);
  $$OutboxEntriesTableTableManager get outboxEntries =>
      $$OutboxEntriesTableTableManager(_db, _db.outboxEntries);
  $$ServersTableTableManager get servers => $$ServersTableTableManager(_db, _db.servers);
  $$NoteRowsTableTableManager get noteRows => $$NoteRowsTableTableManager(_db, _db.noteRows);
  $$StickyRowsTableTableManager get stickyRows => $$StickyRowsTableTableManager(_db, _db.stickyRows);
  $$TodoRowsTableTableManager get todoRows => $$TodoRowsTableTableManager(_db, _db.todoRows);
  $$NotificationRowsTableTableManager get notificationRows =>
      $$NotificationRowsTableTableManager(_db, _db.notificationRows);
  $$ConfigSyncStatesTableTableManager get configSyncStates =>
      $$ConfigSyncStatesTableTableManager(_db, _db.configSyncStates);
  $$PipelineProjectsTableTableManager get pipelineProjects =>
      $$PipelineProjectsTableTableManager(_db, _db.pipelineProjects);
  $$DeploySecretBindingsTableTableManager get deploySecretBindings =>
      $$DeploySecretBindingsTableTableManager(_db, _db.deploySecretBindings);
  $$RunnerHostsTableTableManager get runnerHosts => $$RunnerHostsTableTableManager(_db, _db.runnerHosts);
  $$ProjectHostPinsTableTableManager get projectHostPins =>
      $$ProjectHostPinsTableTableManager(_db, _db.projectHostPins);
  $$LocalDeployRunsTableTableManager get localDeployRuns =>
      $$LocalDeployRunsTableTableManager(_db, _db.localDeployRuns);
  $$AgentRunsTableTableManager get agentRuns => $$AgentRunsTableTableManager(_db, _db.agentRuns);
  $$AgentRunEventsTableTableManager get agentRunEvents =>
      $$AgentRunEventsTableTableManager(_db, _db.agentRunEvents);
  $$AgentThreadsTableTableManager get agentThreads => $$AgentThreadsTableTableManager(_db, _db.agentThreads);
  $$AgentMessagesTableTableManager get agentMessages =>
      $$AgentMessagesTableTableManager(_db, _db.agentMessages);
  $$TokenLedgerTableTableManager get tokenLedger => $$TokenLedgerTableTableManager(_db, _db.tokenLedger);
  $$LessonsTableTableManager get lessons => $$LessonsTableTableManager(_db, _db.lessons);
}
