// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xmgo/api/xmly_client.dart';
import 'package:xmgo/common/widgets/media_title.dart';
import 'package:xmgo/models/xmly_models.dart';
import 'package:xmgo/services/album_cache.dart';
import 'package:xmgo/services/listening_history.dart';

// Public price flags only. No credentials, playback URLs or real requests.
const _book = {
  'albumId': 77071681,
  'title': '命案凶手',
  'vipFreeType': 1,
  'isVipFree': false,
  'isPaid': true,
  'isRecordDesc': false,
};
const _paid = {'isPaid': true, 'isFree': false};
MediaPrice? _badge(Track t) =>
    MediaPrice.from(t.raw, chapter: true, paid: t.isPaid);

class _Catalogue extends XmlyClient {
  final calls = <String>[];
  final update = <String, dynamic>{};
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
    calls.add(path);
    switch (path) {
      case '/mobile/v1/album/info':
        return {..._book};
      case '/mobile/v1/album/track/v2':
        final p = query!['pageId'] as int;
        return {
          'data': {
            'pageId': p,
            'pageSize': 200,
            'totalCount': 216,
            'maxPageId': 2,
            'list': [
              for (int i = (p - 1) * 200 + 1; i <= p * 200 && i <= 216; i++)
                {
                  'trackId': i,
                  'albumId': 77071681,
                  'title': '第$i集',
                  'isPaid': true,
                  'isFree': i <= 10,
                  'isAuthorized': i <= 10,
                },
            ],
          },
        };
      case '/front-vertical':
        return {
          'response': {
            'start': 0,
            'numFound': 1,
            'totalPage': 1,
            'docs': [
              {'trackId': 11, 'albumId': 77071681, 'title': '第11集', ..._paid},
            ],
          },
        };
      case '/mobile/track/11':
        return {
          'trackId': 11,
          'albumId': 77071681,
          'isPaid': true,
          'isAuthorized': true,
          ...update,
        };
      default:
        throw StateError('Unexpected request: $path');
    }
  }
}

void main() {
  final album = Album.fromApi({..._book});
  Track chapter(Map<String, dynamic> row) =>
      Track.fromApi({'trackId': 11, 'title': '第11集', ...row}, album: album);
  test('public album detail and search agree without treating every paid album as VIP', () {
    expect(MediaPrice.from(album.raw), MediaPrice.vip);
    expect(MediaPrice.from({..._book, 'vipType': 2}), MediaPrice.vip);
    expect(
      MediaPrice.from(MediaPrice.fields({'vipFreeType': '1', 'is_paid': 1})),
      MediaPrice.vip,
    );
    expect(
      MediaPrice.from({'vipFreeType': 0, 'isPaid': true}),
      MediaPrice.paid,
    );
    expect(
      MediaPrice.from({'vipFreeType': 0, 'isPaid': false}),
      MediaPrice.free,
    );
    expect(
      MediaPrice.from({'vipFreeType': 9, 'isPaid': true}),
      MediaPrice.paid,
    );
    expect(
      MediaPrice.from({'vipFreeType': 1, 'vipType': 0, 'isPaid': true}),
      MediaPrice.paid,
    );
  });
  test('two catalogue pages keep ten free chapters and 206 VIP labels with no extra requests', () async {
    final c = _Catalogue();
    addTearDown(c.close);
    final first = await c.album('77071681');
    final second = await c.album('77071681', page: 2);
    final all = [...first.tracks, ...second.tracks];
    expect(c.calls, [
      '/mobile/v1/album/info',
      '/mobile/v1/album/track/v2',
      '/mobile/v1/album/track/v2',
    ]);
    expect(all.length, 216);
    expect(all.take(10).map(_badge), everyElement(MediaPrice.free));
    expect(all.skip(10).map(_badge), everyElement(MediaPrice.vip));
    expect(all.every((t) => t.isPaid == true), isTrue);
    expect(all[10].isAuthorized, isFalse);
  });
  test(
    'chapter overrides, unknown prices and other albums cannot inherit VIP',
    () {
      expect(_badge(chapter({..._paid, 'isFree': true})), MediaPrice.free);
      expect(_badge(chapter({'isPaid': false})), MediaPrice.free);
      expect(_badge(chapter({..._paid, 'vipType': 0})), MediaPrice.paid);
      expect(_badge(chapter({..._paid, 'vipFreeType': 0})), MediaPrice.paid);
      expect(_badge(chapter({..._paid, 'albumId': 99})), MediaPrice.paid);
      expect(_badge(chapter({})), isNull);
      expect(
        _badge(
          Track.fromApi(
            {'trackId': 1, ..._paid},
            album: Album.fromApi({
              'albumId': 30890162,
              'isPaid': true,
              'vipFreeType': 0,
            }),
          ),
        ),
        MediaPrice.paid,
      );
    },
  );
  test('in-album search and metadata refresh use the matching catalogue without changing grants', () async {
    final c = _Catalogue();
    addTearDown(c.close);
    await c.album('77071681');
    final result = await c.searchAlbum('77071681', '11');
    expect(_badge(result.tracks.single), MediaPrice.vip);
    final fresh = await c.track('11', force: true);
    expect(fresh.isAuthorized, true);
    expect(fresh.isPaid, true);
    expect(_badge(fresh), MediaPrice.vip);
    expect(c.calls.length, 4);
  });
  test(
    'updated chapter flags or a different album supersede cached membership',
    () async {
      final c = _Catalogue();
      addTearDown(c.close);
      for (final (update, expected) in [
        ({'albumId': 30890162}, MediaPrice.paid),
        ({'vipType': 0}, MediaPrice.paid),
        ({'vipFreeType': 0}, MediaPrice.paid),
        ({'isFree': true}, MediaPrice.free),
        ({'isPaid': false}, MediaPrice.free),
      ]) {
        await c.album('77071681');
        c.update
          ..clear()
          ..addAll(update);
        expect(_badge(await c.track('11', force: true)), expected);
      }
    },
  );
  test('a VIP label alone cannot grant playback', () async {
    final c = _Catalogue();
    addTearDown(c.close);
    final page = await c.album('77071681');
    expect(_badge(page.tracks[10]), MediaPrice.vip);
    c.update['isAuthorized'] = false;
    await expectLater(
      c.resolve('11'),
      throwsA(
        isA<XmlyException>().having((e) => e.code, 'code', 'login_required'),
      ),
    );
  });
  test(
    'offline and continue listening preserve VIP but drop authorization',
    () async {
      final dir = await Directory.systemTemp.createTemp('xmgo-vip-');
      addTearDown(() => dir.delete(recursive: true));
      final client = _Catalogue();
      addTearDown(client.close);
      final cache = AlbumCache(dir.path);
      await cache.load();
      await cache.remember(await client.album('77071681'));
      await cache.close();
      final restored = AlbumCache(dir.path);
      addTearDown(restored.close);
      await restored.load();
      final row = restored[album.id]!;
      expect(MediaPrice.from(row.album.raw), MediaPrice.vip);
      final t = row.tracks[10];
      expect(_badge(t), MediaPrice.vip);
      expect(t.isAuthorized, isNull);
      final lib = <String, dynamic>{};
      ListeningHistory.save(lib, t, 20, 5000, 90);
      final saved = ListeningHistory.merge(
        libraries: {'anonymous': lib},
        accounts: [],
        cloud: [],
        knownTracks: [],
      ).single;
      expect(_badge(saved.track), MediaPrice.vip);
      expect(saved.track.isAuthorized, isNull);
      expect(saved.position, 20);
    },
  );
  testWidgets('titles hide free chapter badges and keep non-VIP paid labels', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              MediaTitle(album.title, album: album),
              MediaTitle('第10集', track: chapter({..._paid, 'isFree': true})),
              MediaTitle('第11集', track: chapter({..._paid})),
              MediaTitle('普通付费', track: chapter({..._paid, 'vipType': 0})),
            ],
          ),
        ),
      ),
    );
    expect(find.text('VIP'), findsNWidgets(2));
    expect(find.text('付费'), findsOneWidget);
    expect(find.text('免费'), findsNothing);
  });
}
