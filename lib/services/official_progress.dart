// SPDX-License-Identifier: AGPL-3.0-or-later
// Port of xmly/progress.py. Never uses listening-time debit or reward issuance.
import 'dart:async';
import 'dart:convert';

import 'package:synchronized/synchronized.dart';

import '../api/xmly_client.dart';
import '../api/xmly_history.dart';
import '../models/xmly_models.dart';
import 'app_log.dart';

class _Session {
  _Session(this.identity, this.track, this.started) {
    AppLog.instance.trace("lib/services/official_progress.dart::_Session.new");
  }
  final String identity;
  final Track track;
  final int started;
  (double, int)? recorded;
}

/// Coalesces only actual playback observations, one newest record per chapter.
/// readPending/savePending must address the specified account's persistent map.
/// Automatic sync is disabled until the caller supplies an enabled consent flag.
class OfficialProgress {
  OfficialProgress({
    required XmlyClient? Function() client,
    required Map<String, dynamic> Function(String identity) readPending,
    required Future<void> Function(String identity, Map<String, dynamic>)
    savePending,
    bool Function()? enabled,
    DateTime Function()? clock,
    Duration Function()? monotonic,
    Iterable<XmlyClient> Function()? retryClients,
    XmlyHistory Function(XmlyClient)? historyFor,
  }) : _client = client,
       _retryClients = retryClients,
       _historyFor = historyFor,
       _readPending = readPending,
       _savePending = savePending,
       _enabled =
           enabled ??
           (() {
             AppLog.instance.trace(
               "lib/services/official_progress.dart::OfficialProgress.new.closure#1",
             );
             return false;
           }),
       _clock = clock ?? DateTime.now {
    AppLog.instance.trace(
      "lib/services/official_progress.dart::OfficialProgress.new",
    );

    final watch = Stopwatch()..start();
    _monotonic =
        monotonic ??
        (() {
          AppLog.instance.trace(
            "lib/services/official_progress.dart::OfficialProgress.new.closure#2",
          );
          return watch.elapsed;
        });
  }

  final XmlyClient? Function() _client;
  final Iterable<XmlyClient> Function()? _retryClients;
  final XmlyHistory Function(XmlyClient)? _historyFor;
  final Map<String, dynamic> Function(String identity) _readPending;
  final Future<void> Function(String identity, Map<String, dynamic>)
  _savePending;
  final bool Function() _enabled;
  final DateTime Function() _clock;
  late final Duration Function() _monotonic;
  final _stateLock = Lock(), _flushLock = Lock();
  final Map<String, _Session> _sessions = {};
  final Map<String, (double, int)> _observed = {};
  Future<void>? _running;
  Duration _lastSent = const Duration(seconds: -30);
  int _lastSyncedAt = 0;
  String _error = '';
  bool _closing = false;

  bool _recordFailure(Object error, StackTrace stack) {
    AppLog.instance.trace(
      "lib/services/official_progress.dart::OfficialProgress._recordFailure",
    );

    if (error is XmlyException &&
        const {
          'history_unavailable',
          'history_interrupted',
          'login_required',
          'login_expired',
          'confirmation_required',
          'usage_uncertain',
          'insufficient_quota',
          'cancelled',
          'client_closed',
        }.contains(error.code))
      return false;
    AppLog.instance.requestUploadPrompt();
    if (!AppLog.instance.errorWasRecorded(error)) {
      AppLog.instance.write(
        AppLogLevel.error,
        'history',
        'Playback progress synchronization failed',
        error: error,
        stackTrace: stack,
        promptUser: true,
      );
    }
    return AppLog.instance.errorWasRecorded(error);
  }

  static Map<String, dynamic> _copy(Map<String, dynamic> value) {
    AppLog.instance.trace(
      "lib/services/official_progress.dart::OfficialProgress._copy",
    );
    return jsonDecode(jsonEncode(value)) as Map<String, dynamic>;
  }

  void start(String device, Track track, String identity) {
    AppLog.instance.trace(
      "lib/services/official_progress.dart::OfficialProgress.start",
    );

    if (_closing) return;
    _sessions[device] = _Session(
      identity,
      track,
      _clock().millisecondsSinceEpoch,
    );
    _observed.remove(device);
  }

  Future<void> observe(
    String device,
    double position, {
    bool terminal = false,
    bool actual = false,
    int? observedAtMs,
    int? cloudBaseMs,
  }) async {
    AppLog.instance.trace(
      "lib/services/official_progress.dart::OfficialProgress.observe",
    );

    if (!position.isFinite || position < 0 || position > 2147483647) {
      throw ArgumentError('播放位置无效');
    }
    final session = _sessions[device];
    final client = _client();
    if (session == null || client == null || _closing) return;
    if (session.identity != client.identity) {
      _sessions.remove(device);
      _observed.remove(device);
      return;
    }
    if (actual) {
      final now = observedAtMs ?? _clock().millisecondsSinceEpoch;
      _observed[device] = (
        position,
        now < session.started ? session.started : now,
      );
    }
    final observed = _observed[device];
    if (observed == null || observed.$2 <= session.started || !_enabled()) {
      if (terminal) {
        _sessions.remove(device);
        _observed.remove(device);
      }
      return;
    }
    final track = session.track;
    final album = track.albumId.isNotEmpty
        ? track.albumId
        : '${track.raw['album_id'] ?? track.raw['albumId'] ?? ''}';
    await _stateLock.synchronized(() async {
      AppLog.instance.trace(
        "lib/services/official_progress.dart::OfficialProgress.observe.closure#1",
      );

      final pending = _copy(_readPending(session.identity));
      // Older builds keyed by album. Keep an existing chapter's key stable
      // until its in-flight acknowledgement has been handled.
      final legacy = pending[album];
      final key =
          legacy is Map &&
              legacy['track'] is Map &&
              legacy['track']['id'] == track.id
          ? album
          : track.id;
      if (!pending.containsKey(key) && pending.length >= 256) {
        _error = '待同步进度已达上限，请连接网络后重试';
        return;
      }
      final previous = pending[key];
      if (previous is Map &&
          previous['ended_at_ms'] is int &&
          (previous['ended_at_ms'] as int) > observed.$2)
        return;
      final sameObservation =
          previous is Map &&
          previous['identity'] == session.identity &&
          previous['track'] is Map &&
          (previous['track'] as Map)['id'] == track.id &&
          previous['position'] == observed.$1 &&
          previous['started_at_ms'] == session.started &&
          previous['ended_at_ms'] == observed.$2;
      // Pause/buffer cannot replay an ambiguous POST or recreate an ACKed record.
      // Keep in-flight snapshots unchanged so their ACK can still remove them.
      if (!actual && !sameObservation) return;
      if (sameObservation) {
        if (previous['attempted'] == true ||
            previous['terminal'] == true ||
            !terminal)
          return;
        pending[key] = {...previous, 'terminal': true};
        await _savePending(session.identity, pending);
        return;
      }
      if (session.recorded == observed) return;
      final safeTrack = track.toJson();
      safeTrack['raw'] = {
        'album_id': album,
        if (track.raw.containsKey('direction'))
          'direction': track.raw['direction'],
      };
      // Flush in listening order even when a previous chapter is revisited.
      pending.remove(key);
      pending[key] = {
        'identity': session.identity,
        'track': safeTrack,
        'position': observed.$1,
        'started_at_ms': session.started,
        'ended_at_ms': observed.$2,
        if (cloudBaseMs != null) 'cloudBaseMs': cloudBaseMs,
        'terminal': terminal,
        'attempted': false,
      };
      // Durable before any history POST; account switching cannot lose records.
      await _savePending(session.identity, pending);
      session.recorded = observed;
    });
    if (terminal) {
      _sessions.remove(device);
      _observed.remove(device);
    }
    if (terminal || _monotonic() - _lastSent >= const Duration(seconds: 30))
      schedule();
  }

  void schedule() {
    AppLog.instance.trace(
      "lib/services/official_progress.dart::OfficialProgress.schedule",
    );

    if (_closing || !_enabled() || _running != null) return;
    _running = AppLog.instance
        .runWithErrorScope(() {
          AppLog.instance.trace(
            "lib/services/official_progress.dart::OfficialProgress.schedule.closure#1",
          );
          return flush().catchError((Object error, StackTrace stack) {
            AppLog.instance.trace(
              "lib/services/official_progress.dart::OfficialProgress.schedule.closure#1.closure#1",
            );

            _recordFailure(error, stack);
            _error = '进度保存或同步失败，已保留待同步云进度';
          });
        })
        .whenComplete(() {
          AppLog.instance.trace(
            "lib/services/official_progress.dart::OfficialProgress.schedule.closure#2",
          );

          _running = null;
          final client = _client();
          if (_closing || !_enabled() || client == null) return;
          if (_error.isNotEmpty) return;
          final eligible = _readPending(client.identity).values
              .whereType<Map>()
              .any((entry) {
                AppLog.instance.trace(
                  "lib/services/official_progress.dart::OfficialProgress.schedule.closure#2.closure#1",
                );
                return entry['identity'] == client.identity &&
                    entry['attempted'] != true &&
                    (entry['terminal'] == true ||
                        _monotonic() - _lastSent >=
                            const Duration(seconds: 30));
              });
          if (eligible) schedule();
        });
  }

  Map<String, dynamic> snapshot() {
    AppLog.instance.trace(
      "lib/services/official_progress.dart::OfficialProgress.snapshot",
    );

    final client = _client();
    final pending = client == null ? 0 : _readPending(client.identity).length;
    return {
      'status': _running != null
          ? 'syncing'
          : _error.isNotEmpty
          ? 'failed'
          : pending > 0
          ? 'pending'
          : 'synced',
      'pending': pending,
      'error': _error,
      'last_synced_at': _lastSyncedAt,
      'enabled': _enabled(),
    };
  }

  /// Failed/possibly delivered records are never replayed by observation,
  /// shutdown or restart. Only an explicit retry=true permits re-submission.
  Future<void> flush({bool retry = false, void Function()? onSuperseded}) {
    AppLog.instance.trace(
      "lib/services/official_progress.dart::OfficialProgress.flush",
    );
    return AppLog.instance.runWithErrorScope(() {
      AppLog.instance.trace(
        "lib/services/official_progress.dart::OfficialProgress.flush.closure#1",
      );
      return _flushLock.synchronized(() async {
        AppLog.instance.trace(
          "lib/services/official_progress.dart::OfficialProgress.flush.closure#1.closure#1",
        );

        final all = _retryClients;
        if (retry && all != null) {
          if (!_enabled() || _closing) {
            throw const XmlyException('history_unavailable', '请先登录并开启历史同步');
          }
          final clients = all().toList();
          if (clients.isEmpty) {
            throw const XmlyException('history_unavailable', '请先登录并开启历史同步');
          }
          XmlyException? failure;
          for (final client in clients) {
            if (_readPending(client.identity).isEmpty) continue;
            bool present() =>
                !_closing && all().any((item) => identical(item, client));
            if (!_enabled() || !present()) {
              throw const XmlyException('history_interrupted', '账号或同步设置已变更');
            }
            try {
              await _flushClient(
                client,
                retry: true,
                present: present,
                onSuperseded: onSuperseded,
              );
            } on XmlyException catch (error) {
              if (error.code == 'history_interrupted') rethrow;
              failure ??= error;
            }
          }
          if (failure != null) throw failure;
          if (clients.any(
            (client) => _readPending(client.identity).isNotEmpty,
          )) {
            throw const XmlyException('history_pending', '仍有待同步的收听进度');
          }
          return;
        }
        await _flushClient(_client(), retry: retry, onSuperseded: onSuperseded);
      });
    });
  }

  Future<void> _flushClient(
    XmlyClient? client, {
    required bool retry,
    bool Function()? present,
    void Function()? onSuperseded,
  }) async {
    if (client == null || !_enabled()) {
      if (retry) {
        throw const XmlyException('history_unavailable', '请先登录并开启历史同步');
      }
      return;
    }
    bool sameClient() {
      AppLog.instance.trace(
        "lib/services/official_progress.dart::OfficialProgress.flush.closure#1.closure#1.sameClient",
      );
      return present?.call() ?? identical(client, _client());
    }

    bool active() {
      AppLog.instance.trace(
        "lib/services/official_progress.dart::OfficialProgress.flush.closure#1.closure#1.active",
      );
      return _enabled() && sameClient();
    }

    final identity = client.identity;
    final history =
        _historyFor?.call(client) ?? XmlyHistory(client, clock: _clock);
    _lastSent = _monotonic();
    final pending = _copy(_readPending(identity));
    var failed = false, unconfirmed = false;
    Object? recordedFailure;
    for (final key in pending.keys) {
      if (!active()) break;
      final raw = pending[key];
      if (raw is! Map<String, dynamic> || raw['identity'] != identity) {
        failed = true;
        _error = '待同步云进度格式无效，已保留记录';
        continue;
      }
      if (!retry && raw['attempted'] == true) continue;
      var entry = _copy(raw);
      try {
        // Mark even read failures: only explicit retry may repeat this entry.
        final marked = await _stateLock.synchronized(() async {
          AppLog.instance.trace(
            "lib/services/official_progress.dart::OfficialProgress.flush.closure#1.closure#1.closure#1",
          );

          final current = _copy(_readPending(identity));
          if (jsonEncode(current[key]) != jsonEncode(entry)) return false;
          entry = {...entry, 'attempted': true};
          current[key] = entry;
          await _savePending(identity, current);
          return true;
        });
        if (!active()) break;
        if (!marked) continue;
        final track = Track.fromJson(entry['track'] as Map<String, dynamic>);
        final position = (entry['position'] as num).toDouble();
        final started = entry['started_at_ms'] as int;
        final ended = entry['ended_at_ms'] as int;
        final album = track.albumId.isNotEmpty
            ? track.albumId
            : '${track.raw['album_id'] ?? ''}';
        if (album.isEmpty) {
          failed = true;
          _error = '部分声音缺少专辑信息，已保留待同步记录；其他进度继续同步';
          continue;
        }
        // Only a newer record for this exact chapter supersedes the upload.
        final official = await history.progress(
          albumId: album,
          trackId: track.id,
        );
        if (!active()) break;
        // A timed-out resume can make an old fallback look newer than
        // another device's progress. Keep this guard through offline retries.
        final base = entry['cloudBaseMs'];
        final remoteTime = official == null
            ? 0
            : (official['updated_at'] as num) * 1000;
        if (official != null &&
            official['track_id'] == track.id &&
            (remoteTime > ended ||
                (base is int &&
                    remoteTime > base &&
                    official['position'] is num &&
                    (official['position'] as num) > position))) {
          await _removeIfUnchanged(identity, key, entry);
          onSuperseded?.call();
          continue;
        }
        // A zero-length sample would otherwise be stamped with the retry
        // time by the API, moving an old chapter ahead of newer listening.
        await history.sync(
          track,
          position,
          started == ended && started > 1 ? started - 1 : started,
          ended,
        );
        // Revoking consent blocks new writes, not cleanup of an existing ACK.
        if (!sameClient()) break;
        await _removeIfUnchanged(identity, key, entry);
        _lastSyncedAt = ended;
      } on Exception catch (error, stack) {
        if (_recordFailure(error, stack)) recordedFailure = error;
        // Preserve the original absolute wall-clock bounds and pending record.
        failed = true;
        unconfirmed |=
            error is XmlyException && error.code == 'history_unconfirmed';
        _error = '收听进度同步失败，已保留待同步云进度';
      } on TypeError catch (error, stack) {
        if (_recordFailure(error, stack)) recordedFailure = error;
        failed = true;
        _error = '待同步云进度格式无效，已保留记录';
      } on ArgumentError catch (error, stack) {
        if (_recordFailure(error, stack)) recordedFailure = error;
        failed = true;
        _error = '待同步声音或进度信息无效，已保留记录；其他进度继续同步';
      }
    }
    if (sameClient() && _readPending(identity).isEmpty) _error = '';
    if (!active()) {
      if (retry) {
        throw const XmlyException('history_interrupted', '账号或同步设置已变更，请重新操作');
      }
      return;
    }
    if (retry && failed) {
      final failure = XmlyException(
        unconfirmed ? 'history_unconfirmed' : 'history_sync_failed',
        '历史同步失败，进度已保留',
      );
      if (recordedFailure != null) {
        AppLog.instance.linkError(failure, recordedFailure);
      }
      throw failure;
    }
  }

  Future<void> _removeIfUnchanged(
    String identity,
    String key,
    Map<String, dynamic> entry,
  ) {
    AppLog.instance.trace(
      "lib/services/official_progress.dart::OfficialProgress._removeIfUnchanged",
    );
    return _stateLock.synchronized(() async {
      AppLog.instance.trace(
        "lib/services/official_progress.dart::OfficialProgress._removeIfUnchanged.closure#1",
      );

      final pending = _copy(_readPending(identity));
      if (jsonEncode(pending[key]) != jsonEncode(entry)) return;
      pending.remove(key);
      await _savePending(identity, pending);
    });
  }

  Future<void> close() async {
    AppLog.instance.trace(
      "lib/services/official_progress.dart::OfficialProgress.close",
    );

    _closing = true;
    await _running;
    await flush();
    _sessions.clear();
    _observed.clear();
  }
}
