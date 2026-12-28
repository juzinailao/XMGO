import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:path/path.dart' as p;
import 'package:synchronized/synchronized.dart';
import 'package:uuid/uuid.dart';

import '../models/download_preferences.dart';
import '../services/app_log.dart';

class StorageException implements Exception {
  const StorageException(this.code, this.message);
  final String code;
  final String message;
  @override
  String toString() {
    AppLog.instance.trace(
      "lib/storage/app_storage.dart::StorageException.toString",
    );
    return message;
  }
}

/// A single writer owns the OS lock for the complete lifetime of this object.
class AppStorage {
  AppStorage._(this.directory, this._lockFile, this._state) {
    AppLog.instance.trace("lib/storage/app_storage.dart::AppStorage._");
  }

  static const maxStateBytes = 64 * 1024 * 1024;
  static final Set<String> _openDirectories = {};
  final String directory;
  final RandomAccessFile _lockFile;
  final Lock _writes = Lock();
  Map<String, dynamic> _state;
  bool _closed = false;
  bool _lockClosed = false, _lockUnlocked = false;

  Map<String, dynamic> get state {
    AppLog.instance.trace("lib/storage/app_storage.dart::AppStorage.state.get");
    return _state;
  }

  static Future<AppStorage> open(String absoluteDirectory) {
    AppLog.instance.trace("lib/storage/app_storage.dart::AppStorage.open");
    return AppLog.instance.runWithErrorScope(() async {
      AppLog.instance.trace(
        "lib/storage/app_storage.dart::AppStorage.open.closure#1",
      );

      AppLog.instance.write(
        AppLogLevel.info,
        'storage',
        'Opening profile',
        data: {'directory': absoluteDirectory},
      );
      if (!p.isAbsolute(absoluteDirectory)) {
        throw const StorageException('directory', '请选择绝对路径的资料目录');
      }
      final Directory folder;
      String canonical;
      try {
        folder = await Directory(absoluteDirectory).create(recursive: true);
        canonical = p.normalize(await folder.resolveSymbolicLinks());
      } catch (error, stack) {
        AppLog.instance.write(
          AppLogLevel.error,
          'storage',
          'Opening profile failed',
          error: error,
          stackTrace: stack,
          promptUser: true,
        );
        rethrow;
      }
      if (Platform.isWindows) canonical = canonical.toLowerCase();
      if (!_openDirectories.add(canonical)) {
        throw const StorageException('locked', '数据目录已被另一实例使用');
      }
      RandomAccessFile? lock;
      try {
        lock = await File(p.join(canonical, 'state.lock'))
            .open(mode: FileMode.append);
        try {
          await lock.lock(FileLock.exclusive, 0, 1);
        } on FileSystemException catch (error, stack) {
          AppLog.instance.write(
            AppLogLevel.warning,
            'storage',
            'Acquiring profile lock failed',
            error: error,
            stackTrace: stack,
          );
          throw const StorageException('locked', '数据目录已被另一实例使用');
        }
        final file = File(p.join(canonical, 'state.json'));
        Map<String, dynamic> state;
        if (await file.exists()) {
          try {
            if (await file.length() > maxStateBytes)
              throw const FormatException();
            final decoded = jsonDecode(await file.readAsString());
            if (decoded is! Map<String, dynamic>) throw const FormatException();
            _validate(decoded);
            state = decoded;
          } catch (error, stack) {
            AppLog.instance.write(
              AppLogLevel.error,
              'storage',
              'Reading profile failed',
              error: error,
              stackTrace: stack,
              promptUser: true,
            );
            const replacement = StorageException(
              'corrupt',
              '资料文件损坏，请恢复备份或选择其他资料目录',
            );
            AppLog.instance.linkError(replacement, error);
            throw replacement;
          }
        } else {
          if (await File(p.join(canonical, 'state.backup')).exists()) {
            const error = StorageException(
              'recovery_required',
              '资料提交未完成，请保留资料目录并恢复备份',
            );
            AppLog.instance.write(
              AppLogLevel.error,
              'storage',
              'Profile recovery required',
              error: error,
              stackTrace: StackTrace.current,
              promptUser: true,
            );
            throw error;
          }
          state = {
            'schemaVersion': 1,
            'activeAccountId': null,
            'primaryAccountId': null,
            'settings': <String, dynamic>{},
            'accounts': <String, dynamic>{},
            'downloads': <dynamic>[],
            'library': <String, dynamic>{},
            'officialProgress': <String, dynamic>{},
            'queue': <String, dynamic>{},
          };
        }
        // Only sweep session data while holding the instance lock, before services start.
        for (final name in const ['captcha', 'playback-cache']) {
          final temporary = Directory(p.join(canonical, name));
          try {
            if (await temporary.exists())
              await temporary.delete(recursive: true);
          } on FileSystemException catch (error, stack) {
            AppLog.instance.write(
              AppLogLevel.warning,
              'storage',
              'Removing old session files failed',
              error: error,
              stackTrace: stack,
            );
          }
        }
        final storage = AppStorage._(canonical, lock, _freezeMap(state));
        final settings = storage.state['settings'] as Map;
        final download = settings['download'];
        final invalid = download is Map
            ? DownloadPreferences.invalidKeys(download)
            : <String>{};
        final brokenGroup =
            settings.containsKey('download') && download is! Map;
        if (settings.containsKey('showRequestFailureBanner') ||
            brokenGroup ||
            invalid.isNotEmpty) {
          await storage.transaction((next) {
            AppLog.instance.trace(
              "lib/storage/app_storage.dart::AppStorage.open.closure#1.closure#1",
            );

            final preferences = next['settings'] as Map;
            preferences.remove('showRequestFailureBanner');
            if (brokenGroup) preferences.remove('download');
            for (final key in invalid) {
              (preferences['download'] as Map).remove(key);
            }
          });
        }
        AppLog.instance.write(AppLogLevel.info, 'storage', 'Profile opened');
        return storage;
      } catch (error, stack) {
        if (!AppLog.instance.errorWasRecorded(error) &&
            !(error is StorageException && error.code == 'locked')) {
          AppLog.instance.write(
            AppLogLevel.error,
            'storage',
            'Opening profile failed',
            error: error,
            stackTrace: stack,
            promptUser: true,
          );
        }
        try {
          await lock?.close();
        } catch (cleanupError, cleanupStack) {
          AppLog.instance.write(
            AppLogLevel.error,
            'storage',
            'Closing profile lock failed',
            error: cleanupError,
            stackTrace: cleanupStack,
            promptUser: true,
          );
        }
        _openDirectories.remove(canonical);
        rethrow;
      }
    });
  }

  Future<void> transaction(void Function(Map<String, dynamic>) update) =>
      _transaction(update);

  /// Only the selected library's top-level entries can be replaced. All
  /// nested values remain immutable until ListeningHistory copies its indexes.
  Future<void> updateProgress(
    String owner,
    void Function(Map<String, dynamic>) update,
  ) => _transaction(update, progressOwner: owner);

  static bool _large(Map<String, dynamic> state) {
    if (state['library'] is! Map || state['downloads'] is! List) return false;
    if ((state['downloads'] as List).length >= 200) return true;
    var count = 0;
    for (final item in (state['library'] as Map).values) {
      if (item is! Map) continue;
      for (final key in ['playbackProgress', 'listeningHistory']) {
        final entries = item[key];
        if (entries is Map) count += entries.length;
      }
      if (count >= 500) return true;
    }
    return false;
  }

  static (List<int>, Map<String, dynamic>) _prepare(
    Map<String, dynamic> value,
  ) {
    _validate(value);
    final bytes = utf8.encode(jsonEncode(value));
    if (bytes.length > maxStateBytes) {
      throw const StorageException('too_large', '资料超过大小限制，未保存更改');
    }
    return (bytes, _freezeMap(value));
  }

  // Keep storage handles, locks and the caller's update closure out of the worker.
  static Future<(List<int>, Map<String, dynamic>)> _prepareAsync(
    Map<String, dynamic> value,
  ) => Isolate.run(() => _prepare(value));

  static Future<Map<String, dynamic>> _copyAsync(Map<String, dynamic> value) =>
      Isolate.run(() => jsonDecode(jsonEncode(value)) as Map<String, dynamic>);

  Future<void> _transaction(
    void Function(Map<String, dynamic>) update, {
    String? progressOwner,
  }) {
    AppLog.instance.trace(
      "lib/storage/app_storage.dart::AppStorage.transaction",
    );
    return _writes.synchronized(() {
      AppLog.instance.trace(
        "lib/storage/app_storage.dart::AppStorage.transaction.closure#1",
      );
      return AppLog.instance.runWithErrorScope(() async {
        AppLog.instance.trace(
          "lib/storage/app_storage.dart::AppStorage.transaction.closure#1.closure#1",
        );

        if (AppLog.instance.level == AppLogLevel.debug) {
          AppLog.instance.write(
            AppLogLevel.debug,
            'storage',
            'Profile transaction',
            data: {'directory': directory, 'action': update.toString()},
          );
        }
        if (_closed) {
          const error = StorageException('closed', '资料目录已关闭');
          AppLog.instance.write(
            AppLogLevel.error,
            'storage',
            'Writing closed profile',
            error: error,
            stackTrace: StackTrace.current,
            promptUser: true,
          );
          throw error;
        }
        final large = _large(_state);
        final Map<String, dynamic> next;
        if (progressOwner == null) {
          next = large
              ? await _copyAsync(_state)
              : jsonDecode(jsonEncode(_state)) as Map<String, dynamic>;
          update(next);
        } else {
          final libraries = Map<String, dynamic>.from(_state['library'] as Map);
          final current = Map<String, dynamic>.from(
            libraries[progressOwner] as Map? ?? {},
          );
          libraries[progressOwner] = current;
          next = {..._state, 'library': libraries};
          update(current);
        }
        final List<int> bytes;
        final Map<String, dynamic> snapshot;
        try {
          (bytes, snapshot) = large || _large(next)
              ? await _prepareAsync(next)
              : _prepare(next);
        } catch (error, stack) {
          if (!(error is StorageException && error.code == 'secret_in_state')) {
            AppLog.instance.write(
              AppLogLevel.error,
              'storage',
              'Encoding profile failed',
              error: error,
              stackTrace: stack,
              promptUser: true,
            );
          } else {
            AppLog.instance.write(
              AppLogLevel.warning,
              'storage',
              'Rejected credentials in profile data',
              error: error,
              stackTrace: stack,
            );
          }
          rethrow;
        }
        final temporary = File(
          p.join(directory, 'state.${const Uuid().v4()}.tmp'),
        );
        try {
          final output = await temporary.open(mode: FileMode.writeOnly);
          var writeFailed = false;
          try {
            await output.writeFrom(bytes);
            await output.flush();
          } catch (_) {
            writeFailed = true;
            rethrow;
          } finally {
            try {
              await output.close();
            } catch (error, stack) {
              if (!writeFailed) rethrow;
              AppLog.instance.write(
                AppLogLevel.error,
                'storage',
                'Closing failed profile write failed',
                error: error,
                stackTrace: stack,
                promptUser: true,
              );
            }
          }
          await _replaceFile(temporary.path, p.join(directory, 'state.json'));
          _state = snapshot;
        } on StorageException {
          rethrow;
        } catch (error, stack) {
          AppLog.instance.write(
            AppLogLevel.error,
            'storage',
            'Writing profile failed',
            error: error,
            stackTrace: stack,
            promptUser: true,
          );
          const replacement = StorageException(
            'write_failed',
            '资料保存失败，原有资料未被替换',
          );
          AppLog.instance.linkError(replacement, error);
          throw replacement;
        } finally {
          // A failed recovery leaves the backup intact, never delete that file.
          try {
            if (await temporary.exists()) await temporary.delete();
          } on FileSystemException catch (error, stack) {
            AppLog.instance.write(
              AppLogLevel.warning,
              'storage',
              'Removing uncommitted profile file failed',
              error: error,
              stackTrace: stack,
            );
          }
        }
      });
    });
  }

  Future<void> close() {
    AppLog.instance.trace("lib/storage/app_storage.dart::AppStorage.close");
    return _writes.synchronized(() {
      AppLog.instance.trace(
        "lib/storage/app_storage.dart::AppStorage.close.closure#1",
      );
      return AppLog.instance.runWithErrorScope(() async {
        AppLog.instance.trace(
          "lib/storage/app_storage.dart::AppStorage.close.closure#1.closure#1",
        );

        if (_lockClosed) return;
        _closed = true;
        var unlockFailed = false;
        try {
          if (!_lockUnlocked) {
            await _lockFile.unlock(0, 1);
            _lockUnlocked = true;
          }
        } catch (error, stack) {
          unlockFailed = true;
          AppLog.instance.write(
            AppLogLevel.error,
            'storage',
            'Unlocking profile failed',
            error: error,
            stackTrace: stack,
            promptUser: true,
          );
          rethrow;
        } finally {
          try {
            await _lockFile.close();
            _lockClosed = true;
            _openDirectories.remove(directory);
          } catch (error, stack) {
            AppLog.instance.write(
              AppLogLevel.error,
              'storage',
              'Closing profile failed',
              error: error,
              stackTrace: stack,
              promptUser: true,
            );
            if (!unlockFailed) rethrow;
          }
        }
      });
    });
  }

  static void _validate(Map<String, dynamic> value) {
    AppLog.instance.trace("lib/storage/app_storage.dart::AppStorage._validate");

    if (value['schemaVersion'] != 1 ||
        value['settings'] is! Map ||
        value['accounts'] is! Map ||
        value['downloads'] is! List ||
        value['library'] is! Map ||
        (value.containsKey('history') && value['history'] is! Map) ||
        (value.containsKey('officialProgress') &&
            value['officialProgress'] is! Map) ||
        value['queue'] is! Map ||
        (value['activeAccountId'] != null &&
            value['activeAccountId'] is! String) ||
        (value['primaryAccountId'] != null &&
            value['primaryAccountId'] is! String)) {
      throw const StorageException('corrupt', '资料格式无效，未保存更改');
    }
    final cleanup = value['credentialCleanup'];
    if (cleanup != null &&
        (cleanup is! List ||
            cleanup.any((key) {
              // Trace-exempt hot path: one invocation per cleanup entry.
              return key is! String;
            }))) {
      throw const StorageException('corrupt', '凭据清理记录格式无效');
    }
    void inspect(Object? node) {
      // Trace-exempt hot path: validation visits every persisted value.

      if (node is Map) {
        for (final entry in node.entries) {
          if (entry.key is! String ||
              const {
                'token',
                'device_id',
                'deviceId',
                'cookie',
                'cookie2',
                'x-tk',
                'headers',
                'password',
                'verificationCode',
              }.contains(entry.key)) {
            throw const StorageException('secret_in_state', '登录秘密不能写入资料文件');
          }
          inspect(entry.value);
        }
      } else if (node is List) {
        for (final item in node) {
          inspect(item);
        }
      } else if (node is num && !node.isFinite) {
        throw const StorageException('corrupt', '资料包含无效数字');
      }
    }

    inspect(value);
    // Accept legacy libraries, but never retain their local favorites.
    for (final library in (value['library'] as Map).values) {
      if (library is Map && library.containsKey('favorites'))
        library.remove('favorites');
    }
    // Keep the cloud-report outbox, not the legacy local history/read model.
    final progress = value.putIfAbsent('officialProgress', () {
      AppLog.instance.trace(
        "lib/storage/app_storage.dart::AppStorage._validate.closure#2",
      );
      return <String, dynamic>{};
    }) as Map;
    final history = value.remove('history') as Map?;
    for (final entry in history?.entries ?? const <MapEntry>[]) {
      final pending = entry.value is Map ? entry.value['pending'] : null;
      if (pending is! Map) continue;
      final current = progress.putIfAbsent(entry.key, () {
        // Trace-exempt hot path: one invocation per legacy progress entry.
        return <String, dynamic>{};
      }) as Map;
      for (final report in pending.entries) {
        current.putIfAbsent(report.key, () {
          // Trace-exempt hot path: one invocation per pending report.
          return report.value;
        });
      }
    }
  }

  static Map<String, dynamic> _freezeMap(Map<String, dynamic> value) {
    // Trace-exempt hot path: recursive freezing is covered by operation traces.
    return Map.unmodifiable(
      value.map((key, item) {
        // Trace-exempt hot path: one invocation per map field.
        return MapEntry(key, _freeze(item));
      }),
    );
  }

  static Object? _freeze(Object? value) {
    // Trace-exempt hot path: one invocation per persisted value.
    return value is Map<String, dynamic>
        ? _freezeMap(value)
        : value is List
        ? List.unmodifiable(value.map(_freeze))
        : value;
  }

  static Future<void> _replaceFile(String temporary, String destination) async {
    AppLog.instance.trace(
      "lib/storage/app_storage.dart::AppStorage._replaceFile",
    );

    await File(temporary).rename(destination);
  }
}
