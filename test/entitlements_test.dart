import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:xmgo/api/xmly_client.dart';
import 'package:xmgo/models/xmly_models.dart';
import 'package:xmgo/services/download_service.dart';
import 'package:xmgo/services/usage_ledger.dart';
import 'package:xmgo/storage/app_storage.dart';

class _TrackClient extends XmlyClient {
  _TrackClient(this.response);

  final Map<String, dynamic> response;

  @override
  Future<Map<String, dynamic>> request(
    String method,
    String origin,
    String path, {
    Map<String, dynamic>? query,
    Map<String, dynamic>? data,
    bool account = true,
    bool signed = false,
    bool form = false,
  }) async {
    expect(path, '/mobile/track/42');
    expect(account, isFalse);
    return response;
  }
}

class _QuotaClient extends XmlyClient {
  _QuotaClient(this.remaining, {this.newDevice = false, this.applyDebit = true})
    : super(
        credentials: Credentials(token: '100&fixture', deviceId: 'fixture'),
      );

  int remaining;
  final bool newDevice, applyDebit;
  final debits = <int>[];

  @override
  Future<Quota> queryQuota() async => Quota(
    remainingSeconds: remaining,
    newDevice: newDevice,
    checkedAt: DateTime.utc(2026),
  );

  @override
  Future<Quota> debitSeconds(int seconds) {
    debits.add(seconds);
    if (applyDebit) remaining -= seconds;
    return queryQuota();
  }
}

void main() {
  final freeTrack = <String, dynamic>{
    'trackId': 42,
    'title': '测试章节',
    'duration': 90,
    'isPaid': false,
    'playUrl64': 'https://audio.xmcdn.com/audio-42.mp3',
  };

  test('明确免费的公开章节允许播放，下载需要单独的明确授权', () async {
    final client = _TrackClient(freeTrack);
    addTearDown(client.close);
    final audio = await client.resolve('42');
    expect(audio.requiresReward, isFalse);
    expect(audio.uri.scheme, 'https');
    expect(
      () => requireDownloadGrant(audio),
      throwsA(
        isA<XmlyException>().having(
          (error) => error.code,
          'code',
          'download_permission_required',
        ),
      ),
    );
  });

  test('显式下载权限随已授权音频保留，冲突权限以拒绝为准', () async {
    final allowed = _TrackClient({...freeTrack, 'canDownload': true});
    final denied = _TrackClient({
      ...freeTrack,
      'canDownload': true,
      'isDownloadable': false,
    });
    addTearDown(allowed.close);
    addTearDown(denied.close);
    requireDownloadGrant(await allowed.resolve('42'));
    final audio = await denied.resolve('42');
    expect(() => requireDownloadGrant(audio), throwsA(isA<XmlyException>()));
  });

  test('即使返回媒体 URL，试听标记和试听路径均拒绝', () async {
    final clients = [
      _TrackClient({...freeTrack, 'isTrial': true}),
      _TrackClient({
        ...freeTrack,
        'playUrl64': 'https://audio.xmcdn.com/audio_preview_42.mp3',
      }),
    ];
    for (final client in clients) {
      addTearDown(client.close);
      await expectLater(
        client.resolve('42'),
        throwsA(
          isA<XmlyException>().having(
            (error) => error.code,
            'code',
            'preview_only',
          ),
        ),
      );
    }
  });

  test('新设备标志无法替代服务端听时余额', () async {
    final directory = await Directory.systemTemp.createTemp('xmgo-ledger-test');
    final storage = await AppStorage.open(directory.path);
    final client = _QuotaClient(0, newDevice: true);
    addTearDown(() async {
      client.close();
      await storage.close();
      await directory.delete(recursive: true);
    });
    await storage.transaction((state) {
      (state['accounts'] as Map)[client.identity] = <String, dynamic>{};
    });
    final ledger = UsageLedger(storage: storage, clientFor: (_) => client);
    await expectLater(
      ledger.startWatch(
        identity: client.identity,
        trackId: '42',
        requiresReward: true,
      ),
      throwsA(
        isA<XmlyException>().having(
          (error) => error.code,
          'code',
          'insufficient_quota',
        ),
      ),
    );
    expect(client.debits, isEmpty);
  });

  test('暂停和缓冲不扣时，倍速采用已实际生效的设备状态', () async {
    final directory = await Directory.systemTemp.createTemp('xmgo-ledger-test');
    final storage = await AppStorage.open(directory.path);
    final client = _QuotaClient(120);
    addTearDown(() async {
      client.close();
      await storage.close();
      await directory.delete(recursive: true);
    });
    var elapsed = Duration.zero;
    final ledger = UsageLedger(
      storage: storage,
      clientFor: (_) => client,
      monotonic: () => elapsed,
    );
    await storage.transaction((state) {
      (state['accounts'] as Map)[client.identity] = <String, dynamic>{};
    });
    await ledger.startWatch(
      identity: client.identity,
      trackId: '42',
      requiresReward: true,
    );
    await ledger.observe(playing: true, buffering: false, speed: 1);
    elapsed += const Duration(seconds: 7);
    await ledger.observe(playing: true, buffering: true);
    elapsed += const Duration(seconds: 15);
    await ledger.observe(playing: true, buffering: false, speed: 2);
    elapsed += const Duration(seconds: 3);
    await ledger.observe(playing: false, buffering: false);
    expect(client.debits, [13]);
    expect(client.remaining, 107);
  });
  test('余额较高仍提交真实扣时，未变化的余额会保留待核对记录', () async {
    final directory = await Directory.systemTemp.createTemp('xmgo-ledger-test');
    final storage = await AppStorage.open(directory.path);
    final client = _QuotaClient(80000, applyDebit: false);
    addTearDown(() async {
      client.close();
      await storage.close();
      await directory.delete(recursive: true);
    });
    var elapsed = Duration.zero;
    final ledger = UsageLedger(
      storage: storage,
      clientFor: (_) => client,
      monotonic: () => elapsed,
    );
    await storage.transaction((state) {
      (state['accounts'] as Map)[client.identity] = <String, dynamic>{};
    });
    await ledger.startWatch(
      identity: client.identity,
      trackId: '42',
      requiresReward: true,
    );
    await ledger.observe(playing: true, buffering: false);
    elapsed += const Duration(seconds: 6);
    await ledger.observe(playing: false, buffering: false);
    expect(client.debits, [6]);
    expect(ledger.isBlocked(client.identity), isTrue);
    expect(ledger.debt(client.identity), 6);
    expect((await ledger.queryQuota(client.identity)).remainingSeconds, 80000);
    expect(ledger.isBlocked(client.identity), isTrue);
    expect(client.debits, [6]);
  });

  test('耗尽额度时按已授予时长结算并停止免费听', () async {
    final directory = await Directory.systemTemp.createTemp('xmgo-ledger-test');
    final storage = await AppStorage.open(directory.path);
    final client = _QuotaClient(3);
    addTearDown(() async {
      client.close();
      await storage.close();
      await directory.delete(recursive: true);
    });
    var elapsed = Duration.zero;
    final ledger = UsageLedger(
      storage: storage,
      clientFor: (_) => client,
      monotonic: () => elapsed,
    );
    await storage.transaction((state) {
      (state['accounts'] as Map)[client.identity] = <String, dynamic>{};
    });
    await ledger.startWatch(
      identity: client.identity,
      trackId: '42',
      requiresReward: true,
    );
    await ledger.observe(playing: true, buffering: false);
    elapsed += const Duration(milliseconds: 3200);
    await expectLater(
      ledger.observe(playing: true, buffering: false),
      throwsA(
        isA<XmlyException>().having(
          (error) => error.code,
          'code',
          'insufficient_quota',
        ),
      ),
    );
    expect(client.debits, [3]);
    expect(client.remaining, 0);
    expect(ledger.debt(client.identity), 0);
  });
}
