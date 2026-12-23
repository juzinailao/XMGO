import 'dart:async';

import 'package:flutter/foundation.dart';

import '../api/xmly_client.dart';
import '../api/xmly_profile.dart';
import 'account_service.dart';
import 'app_log.dart';

/// Shares optional public profile data between the account page and the shell.
class AccountProfiles extends ChangeNotifier {
  AccountProfiles(this.accounts) {
    _sessionEvents = accounts.sessionChanges.listen((_) {
      if (_disposed) return;
      refresh();
      notifyListeners();
    });
  }

  late final StreamSubscription<XmlyClient> _sessionEvents;

  final AccountService accounts;
  final _profiles = <String, PublicProfile>{};
  final _requested = <String, XmlyClient>{};
  final _pending = <String, XmlyClient>{};
  bool _disposed = false;

  PublicProfile? operator [](String id) => _profiles[id];

  void refresh({String? retry}) {
    if (_disposed) return;
    final ids = accounts.accountIds.toSet();
    final visible = {...ids, ...accounts.missingCredentialAccountIds};
    _profiles.removeWhere((id, _) => !visible.contains(id));
    _requested.removeWhere((id, _) => !ids.contains(id));
    _pending.removeWhere((id, _) => !ids.contains(id));
    final records = accounts.storage.state['accounts'] as Map;
    for (final id in ids) {
      final record = records[id];
      final uid = record is Map ? record['uid'] : null;
      if (uid is! String) continue;
      final client = accounts.clientFor(id);
      if (identical(_requested[id], client) &&
          (retry != id || identical(_pending[id], client))) {
        continue;
      }
      _requested[id] = client;
      _pending[id] = client;
      unawaited(_load(id, uid, client));
    }
  }

  Future<void> _load(String id, String uid, XmlyClient client) async {
    try {
      final profile = await XmlyProfile(client).load(uid);
      if (_disposed || !identical(_pending[id], client)) return;
      final record = (accounts.storage.state['accounts'] as Map)[id];
      if (record is! Map || record['uid'] != profile.uid) return;
      final previous = _profiles[id];
      _profiles[id] = PublicProfile(
        uid: profile.uid,
        nickname: profile.nickname ?? previous?.nickname,
        avatarUrl: profile.avatarUrl ?? previous?.avatarUrl,
      );
      notifyListeners();
    } catch (error, stack) {
      if (!AppLog.instance.errorWasRecorded(error)) {
        AppLog.instance.write(
          AppLogLevel.warning,
          'account',
          'Optional public account profile unavailable',
          error: error,
          stackTrace: stack,
          promptUser: false,
        );
      }
    } finally {
      if (identical(_pending[id], client)) _pending.remove(id);
    }
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_sessionEvents.cancel());
    _pending.clear();
    super.dispose();
  }
}
