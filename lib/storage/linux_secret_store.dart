import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

import '../core/secret_store.dart';
import 'file_lock.dart';

const _schemaName = 'com.aimessoft.consmelt.session';
const _genericSchemaName = 'org.freedesktop.Secret.Generic';
const _secretSchemaNone = 0;
const _secretSchemaDontMatchName = 2; // SECRET_SCHEMA_DONT_MATCH_NAME
const _itemLabel = '我的世界开发者管理会话凭据';
const _collectionDefault = 'default';

final class _GError extends Struct {
  @Uint32()
  external int domain;

  @Int32()
  external int code;

  external Pointer<Utf8> message;
}

typedef _GHashTableNewNative =
    Pointer<Void> Function(Pointer<Void> hashFunc, Pointer<Void> keyEqualFunc);
typedef _GHashTableNewDart =
    Pointer<Void> Function(Pointer<Void> hashFunc, Pointer<Void> keyEqualFunc);

typedef _GHashTableInsertNative =
    Int32 Function(Pointer<Void> table, Pointer<Void> key, Pointer<Void> value);
typedef _GHashTableInsertDart =
    int Function(Pointer<Void> table, Pointer<Void> key, Pointer<Void> value);

typedef _GHashTableUnrefNative = Void Function(Pointer<Void> table);
typedef _GHashTableUnrefDart = void Function(Pointer<Void> table);

typedef _GErrorFreeNative = Void Function(Pointer<_GError> error);
typedef _GErrorFreeDart = void Function(Pointer<_GError> error);

typedef _SecretSchemaNewvNative =
    Pointer<Void> Function(
      Pointer<Utf8> name,
      Int32 flags,
      Pointer<Void> attributeNamesAndTypes,
    );
typedef _SecretSchemaNewvDart =
    Pointer<Void> Function(
      Pointer<Utf8> name,
      int flags,
      Pointer<Void> attributeNamesAndTypes,
    );

typedef _SecretSchemaUnrefNative = Void Function(Pointer<Void> schema);
typedef _SecretSchemaUnrefDart = void Function(Pointer<Void> schema);

typedef _SecretPasswordStorevSyncNative =
    Int32 Function(
      Pointer<Void> schema,
      Pointer<Void> attributes,
      Pointer<Utf8> collection,
      Pointer<Utf8> label,
      Pointer<Utf8> password,
      Pointer<Void> cancellable,
      Pointer<Pointer<_GError>> error,
    );
typedef _SecretPasswordStorevSyncDart =
    int Function(
      Pointer<Void> schema,
      Pointer<Void> attributes,
      Pointer<Utf8> collection,
      Pointer<Utf8> label,
      Pointer<Utf8> password,
      Pointer<Void> cancellable,
      Pointer<Pointer<_GError>> error,
    );

typedef _SecretPasswordLookupvSyncNative =
    Pointer<Utf8> Function(
      Pointer<Void> schema,
      Pointer<Void> attributes,
      Pointer<Void> cancellable,
      Pointer<Pointer<_GError>> error,
    );
typedef _SecretPasswordLookupvSyncDart =
    Pointer<Utf8> Function(
      Pointer<Void> schema,
      Pointer<Void> attributes,
      Pointer<Void> cancellable,
      Pointer<Pointer<_GError>> error,
    );

typedef _SecretPasswordClearvSyncNative =
    Int32 Function(
      Pointer<Void> schema,
      Pointer<Void> attributes,
      Pointer<Void> cancellable,
      Pointer<Pointer<_GError>> error,
    );
typedef _SecretPasswordClearvSyncDart =
    int Function(
      Pointer<Void> schema,
      Pointer<Void> attributes,
      Pointer<Void> cancellable,
      Pointer<Pointer<_GError>> error,
    );

typedef _SecretPasswordFreeNative = Void Function(Pointer<Utf8> password);
typedef _SecretPasswordFreeDart = void Function(Pointer<Utf8> password);

/// Low-level transport for Linux Secret Service operations.
abstract interface class LinuxSecretBackend {
  Future<String?> lookup({
    required String schemaName,
    required bool matchSchemaName,
    required Map<String, String> attributes,
  });

  Future<void> store({
    required String schemaName,
    required bool matchSchemaName,
    required String label,
    required Map<String, String> attributes,
    required String value,
  });

  Future<void> clear({
    required String schemaName,
    required bool matchSchemaName,
    required Map<String, String> attributes,
  });
}

/// Stores session credentials in the Linux Secret Service (GNOME Keyring /
/// KWallet) via runtime `libsecret-1.so.0` FFI, with `secret-tool` (stdin)
/// fallback when `libsecret` is not directly loadable. Never falls back to
/// plaintext files.
///
/// Both FFI and `secret-tool` use the same canonical attributes
/// (`service`, `scope`, `key`) under `org.freedesktop.Secret.Generic` with
/// `SECRET_SCHEMA_DONT_MATCH_NAME` so items written by either backend are
/// readable and deletable by the other. Legacy FFI entries stored under
/// `xdg:schema=com.aimessoft.consmelt.session` without `service` are read and
/// migrated transparently.
class LinuxSecretStore implements SecretStore {
  LinuxSecretStore({
    required this.scope,
    required this.lockPath,
    LinuxSecretBackend? backend,
  }) : _backendOverride = backend;

  final String scope;
  final String lockPath;
  final LinuxSecretBackend? _backendOverride;

  static _LibSecretBindings? _bindings;
  static bool _bindingsProbed = false;

  static _LibSecretBindings? _tryBindings() {
    if (!_bindingsProbed) {
      _bindingsProbed = true;
      try {
        _bindings = _LibSecretBindings();
      } catch (_) {
        _bindings = null;
      }
    }
    return _bindings;
  }

  LinuxSecretBackend _resolveBackend() {
    final override = _backendOverride;
    if (override != null) {
      return override;
    }
    final bindings = _tryBindings();
    if (bindings != null) {
      return _FfiLinuxSecretBackend(bindings);
    }
    return const _SecretToolLinuxSecretBackend();
  }

  Map<String, String> _canonicalAttributes(String key) => {
    'service': _schemaName,
    'scope': scope,
    'key': key,
  };

  Map<String, String> _legacyAttributes(String key) => {
    'scope': scope,
    'key': key,
  };

  @override
  Future<String?> read(String key) => withFileLock(lockPath, () async {
    final backend = _resolveBackend();
    final canonical = await backend.lookup(
      schemaName: _genericSchemaName,
      matchSchemaName: false,
      attributes: _canonicalAttributes(key),
    );
    if (canonical != null) {
      return canonical;
    }
    final legacy = await backend.lookup(
      schemaName: _schemaName,
      matchSchemaName: true,
      attributes: _legacyAttributes(key),
    );
    if (legacy != null) {
      try {
        await backend.store(
          schemaName: _genericSchemaName,
          matchSchemaName: false,
          label: _itemLabel,
          attributes: _canonicalAttributes(key),
          value: legacy,
        );
        await backend.clear(
          schemaName: _schemaName,
          matchSchemaName: true,
          attributes: _legacyAttributes(key),
        );
      } catch (_) {
        // Return the legacy secret even if best-effort migration fails.
      }
    }
    return legacy;
  });

  @override
  Future<void> write(String key, String value) =>
      withFileLock(lockPath, () async {
        final backend = _resolveBackend();
        await backend.store(
          schemaName: _genericSchemaName,
          matchSchemaName: false,
          label: _itemLabel,
          attributes: _canonicalAttributes(key),
          value: value,
        );
        try {
          await backend.clear(
            schemaName: _schemaName,
            matchSchemaName: true,
            attributes: _legacyAttributes(key),
          );
        } catch (_) {
          // Best-effort cleanup of any legacy entry after canonical write.
        }
      });

  @override
  Future<void> delete(String key) => withFileLock(lockPath, () async {
    final backend = _resolveBackend();
    await backend.clear(
      schemaName: _genericSchemaName,
      matchSchemaName: false,
      attributes: _canonicalAttributes(key),
    );
    try {
      await backend.clear(
        schemaName: _schemaName,
        matchSchemaName: true,
        attributes: _legacyAttributes(key),
      );
    } catch (_) {
      // Best-effort cleanup of any legacy entry.
    }
  });
}

class _FfiLinuxSecretBackend implements LinuxSecretBackend {
  const _FfiLinuxSecretBackend(this._bindings);

  final _LibSecretBindings _bindings;

  T _withAttributes<T>({
    required String schemaName,
    required bool matchSchemaName,
    required Map<String, String> attributes,
    required T Function(Pointer<Void> schema, Pointer<Void> attrs) action,
  }) {
    final nativeSchemaName = schemaName.toNativeUtf8();
    final allocated = <Pointer<Utf8>>[nativeSchemaName];
    final schemaTypes = _bindings.gHashTableNew(
      _bindings.gStrHash,
      _bindings.gStrEqual,
    );
    final attrs = _bindings.gHashTableNew(
      _bindings.gStrHash,
      _bindings.gStrEqual,
    );
    Pointer<Void> schema = nullptr;
    try {
      for (final entry in attributes.entries) {
        final nativeKey = entry.key.toNativeUtf8();
        final nativeVal = entry.value.toNativeUtf8();
        allocated
          ..add(nativeKey)
          ..add(nativeVal);
        // SECRET_SCHEMA_ATTRIBUTE_STRING == 0
        _bindings.gHashTableInsert(
          schemaTypes,
          nativeKey.cast(),
          Pointer.fromAddress(0),
        );
        _bindings.gHashTableInsert(attrs, nativeKey.cast(), nativeVal.cast());
      }
      final flags = matchSchemaName
          ? _secretSchemaNone
          : _secretSchemaDontMatchName;
      schema = _bindings.secretSchemaNewv(nativeSchemaName, flags, schemaTypes);
      if (schema == nullptr) {
        throw StateError('无法初始化 Linux Secret Service Schema');
      }
      return action(schema, attrs);
    } finally {
      if (schema != nullptr) _bindings.secretSchemaUnref(schema);
      _bindings.gHashTableUnref(attrs);
      _bindings.gHashTableUnref(schemaTypes);
      for (final ptr in allocated.reversed) {
        calloc.free(ptr);
      }
    }
  }

  Never _throwGError(String action, Pointer<_GError> err) {
    try {
      final msg = err.ref.message == nullptr
          ? 'unknown error'
          : err.ref.message.toDartString();
      throw StateError(
        '$action失败（需要运行中的系统密钥环如 GNOME Keyring / KWallet；无桌面环境请使用 MCDEV_COOKIE）：$msg',
      );
    } finally {
      _bindings.gErrorFree(err);
    }
  }

  @override
  Future<String?> lookup({
    required String schemaName,
    required bool matchSchemaName,
    required Map<String, String> attributes,
  }) async => _withAttributes(
    schemaName: schemaName,
    matchSchemaName: matchSchemaName,
    attributes: attributes,
    action: (schema, attrs) {
      final errPtr = calloc<Pointer<_GError>>();
      try {
        errPtr.value = nullptr;
        final result = _bindings.secretPasswordLookupvSync(
          schema,
          attrs,
          nullptr,
          errPtr,
        );
        if (errPtr.value != nullptr) {
          _throwGError('读取 Linux 密钥环', errPtr.value);
        }
        if (result == nullptr) return null;
        try {
          return result.toDartString();
        } finally {
          _bindings.secretPasswordFree(result);
        }
      } finally {
        calloc.free(errPtr);
      }
    },
  );

  @override
  Future<void> store({
    required String schemaName,
    required bool matchSchemaName,
    required String label,
    required Map<String, String> attributes,
    required String value,
  }) async => _withAttributes(
    schemaName: schemaName,
    matchSchemaName: matchSchemaName,
    attributes: attributes,
    action: (schema, attrs) {
      final collection = _collectionDefault.toNativeUtf8();
      final nativeLabel = label.toNativeUtf8();
      final secret = value.toNativeUtf8();
      final secretByteLen = utf8.encode(value).length;
      final errPtr = calloc<Pointer<_GError>>();
      try {
        errPtr.value = nullptr;
        final ok = _bindings.secretPasswordStorevSync(
          schema,
          attrs,
          collection,
          nativeLabel,
          secret,
          nullptr,
          errPtr,
        );
        if (errPtr.value != nullptr) {
          _throwGError('写入 Linux 密钥环', errPtr.value);
        }
        if (ok == 0) {
          throw StateError('写入 Linux 密钥环失败');
        }
      } finally {
        if (secretByteLen > 0) {
          secret
              .cast<Uint8>()
              .asTypedList(secretByteLen)
              .fillRange(0, secretByteLen, 0);
        }
        calloc.free(errPtr);
        calloc.free(secret);
        calloc.free(nativeLabel);
        calloc.free(collection);
      }
    },
  );

  @override
  Future<void> clear({
    required String schemaName,
    required bool matchSchemaName,
    required Map<String, String> attributes,
  }) async => _withAttributes(
    schemaName: schemaName,
    matchSchemaName: matchSchemaName,
    attributes: attributes,
    action: (schema, attrs) {
      final errPtr = calloc<Pointer<_GError>>();
      try {
        errPtr.value = nullptr;
        _bindings.secretPasswordClearvSync(schema, attrs, nullptr, errPtr);
        if (errPtr.value != nullptr) {
          _throwGError('删除 Linux 密钥环条目', errPtr.value);
        }
      } finally {
        calloc.free(errPtr);
      }
    },
  );
}

class _SecretToolLinuxSecretBackend implements LinuxSecretBackend {
  const _SecretToolLinuxSecretBackend();

  List<String> _attributeArgs({
    required String schemaName,
    required bool matchSchemaName,
    required Map<String, String> attributes,
  }) => [
    if (matchSchemaName) ...['xdg:schema', schemaName],
    for (final entry in attributes.entries) ...[entry.key, entry.value],
  ];

  @override
  Future<String?> lookup({
    required String schemaName,
    required bool matchSchemaName,
    required Map<String, String> attributes,
  }) async {
    try {
      final result = await Process.run('secret-tool', [
        'lookup',
        ..._attributeArgs(
          schemaName: schemaName,
          matchSchemaName: matchSchemaName,
          attributes: attributes,
        ),
      ]);
      if (result.exitCode == 0) {
        return result.stdout as String;
      }
      if (result.exitCode == 1 && (result.stderr as String).trim().isEmpty) {
        return null;
      }
      throw StateError(
        '读取 Linux 密钥环失败（需要运行中的系统密钥环；无桌面环境请使用 MCDEV_COOKIE）：${result.stderr}',
      );
    } on ProcessException {
      throw StateError(
        '系统未安装 libsecret 或 secret-tool，无法安全保存登录会话；请安装 libsecret 或使用 MCDEV_COOKIE 环境变量。',
      );
    }
  }

  @override
  Future<void> store({
    required String schemaName,
    required bool matchSchemaName,
    required String label,
    required Map<String, String> attributes,
    required String value,
  }) async {
    try {
      final process = await Process.start('secret-tool', [
        'store',
        '--label=$label',
        ..._attributeArgs(
          schemaName: schemaName,
          matchSchemaName: matchSchemaName,
          attributes: attributes,
        ),
      ]);
      process.stdin.write(value);
      await process.stdin.close();
      final stderrText = await process.stderr.transform(utf8.decoder).join();
      final exitCode = await process.exitCode;
      if (exitCode != 0) {
        throw StateError(
          '写入 Linux 密钥环失败（需要运行中的系统密钥环；无桌面环境请使用 MCDEV_COOKIE）：$stderrText',
        );
      }
    } on ProcessException {
      throw StateError(
        '系统未安装 libsecret 或 secret-tool，无法安全保存登录会话；请安装 libsecret 或使用 MCDEV_COOKIE 环境变量。',
      );
    }
  }

  @override
  Future<void> clear({
    required String schemaName,
    required bool matchSchemaName,
    required Map<String, String> attributes,
  }) async {
    try {
      final result = await Process.run('secret-tool', [
        'clear',
        ..._attributeArgs(
          schemaName: schemaName,
          matchSchemaName: matchSchemaName,
          attributes: attributes,
        ),
      ]);
      if (result.exitCode != 0) {
        throw StateError('删除 Linux 密钥环条目失败：${result.stderr}');
      }
    } on ProcessException {
      throw StateError('系统未安装 libsecret 或 secret-tool，无法访问系统密钥环。');
    }
  }
}

class _LibSecretBindings {
  _LibSecretBindings()
    : _glib = DynamicLibrary.open('libglib-2.0.so.0'),
      _secret = DynamicLibrary.open('libsecret-1.so.0') {
    gHashTableNew = _glib
        .lookup<NativeFunction<_GHashTableNewNative>>('g_hash_table_new')
        .asFunction();
    gHashTableInsert = _glib
        .lookup<NativeFunction<_GHashTableInsertNative>>('g_hash_table_insert')
        .asFunction();
    gHashTableUnref = _glib
        .lookup<NativeFunction<_GHashTableUnrefNative>>('g_hash_table_unref')
        .asFunction();
    gErrorFree = _glib
        .lookup<NativeFunction<_GErrorFreeNative>>('g_error_free')
        .asFunction();
    gStrHash = _glib.lookup<Void>('g_str_hash');
    gStrEqual = _glib.lookup<Void>('g_str_equal');

    secretSchemaNewv = _secret
        .lookup<NativeFunction<_SecretSchemaNewvNative>>('secret_schema_newv')
        .asFunction();
    secretSchemaUnref = _secret
        .lookup<NativeFunction<_SecretSchemaUnrefNative>>('secret_schema_unref')
        .asFunction();
    secretPasswordStorevSync = _secret
        .lookup<NativeFunction<_SecretPasswordStorevSyncNative>>(
          'secret_password_storev_sync',
        )
        .asFunction();
    secretPasswordLookupvSync = _secret
        .lookup<NativeFunction<_SecretPasswordLookupvSyncNative>>(
          'secret_password_lookupv_sync',
        )
        .asFunction();
    secretPasswordClearvSync = _secret
        .lookup<NativeFunction<_SecretPasswordClearvSyncNative>>(
          'secret_password_clearv_sync',
        )
        .asFunction();
    secretPasswordFree = _secret
        .lookup<NativeFunction<_SecretPasswordFreeNative>>(
          'secret_password_free',
        )
        .asFunction();
  }

  final DynamicLibrary _glib;
  final DynamicLibrary _secret;

  late final _GHashTableNewDart gHashTableNew;
  late final _GHashTableInsertDart gHashTableInsert;
  late final _GHashTableUnrefDart gHashTableUnref;
  late final _GErrorFreeDart gErrorFree;
  late final Pointer<Void> gStrHash;
  late final Pointer<Void> gStrEqual;

  late final _SecretSchemaNewvDart secretSchemaNewv;
  late final _SecretSchemaUnrefDart secretSchemaUnref;
  late final _SecretPasswordStorevSyncDart secretPasswordStorevSync;
  late final _SecretPasswordLookupvSyncDart secretPasswordLookupvSync;
  late final _SecretPasswordClearvSyncDart secretPasswordClearvSync;
  late final _SecretPasswordFreeDart secretPasswordFree;
}
