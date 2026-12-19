// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xmgo/common/widgets/media_title.dart';
import 'package:xmgo/models/xmly_models.dart';
import 'package:xmgo/services/album_cache.dart';
import 'package:xmgo/services/listening_history.dart';

void main() {
  final vip = Album.fromApi({
    'albumId': 21,
    'title': '雾港来信',
    'vipType': 1,
    'isPaid': true,
    'tracks': 3,
  });
  final chapters = [
    for (final (index, flags) in <Map<String, dynamic>>[
      {'is_free': true, 'vipType': 1, 'isPaid': true},
      {'vipType': 2, 'is_paid': true},
      {'isPaid': true, 'isAuthorized': true},
    ].indexed)
      Track.fromApi(
        {'trackId': 81 + index, 'title': '第${index + 1}集', ...flags},
        album: vip,
        position: index + 1,
      ),
  ];
  MediaPrice? price(Track t) =>
      MediaPrice.from(t.raw, chapter: true, paid: t.isPaid);
  test('keeps search VIP types, paid and free distinct even with scalar flag formats', () {
    expect(MediaPrice.from(vip.raw), MediaPrice.vip);
    expect(MediaPrice.from({'vipType': '2', 'isPaid': false}), MediaPrice.vip);
    expect(MediaPrice.from({'is_paid': 1}), MediaPrice.paid);
    expect(MediaPrice.from({'isPaid': 'false'}), MediaPrice.free);
    expect(MediaPrice.from({'isFree': true}), MediaPrice.free);
    expect(MediaPrice.from({'isPaid': 'unknown', 'vipType': 0}), isNull);
  });
  test('chapter prices are independent of album pricing and authorization', () {
    expect(chapters.map(price), [
      MediaPrice.free,
      MediaPrice.vip,
      MediaPrice.paid,
    ]);
    expect(
      price(
        Track.fromApi({
          'trackId': 9,
          'vipType': 1,
          'isPaid': false,
        }, album: vip),
      ),
      MediaPrice.free,
    );
    expect(
      price(Track.fromApi({'trackId': 10, 'isAuthorized': true}, album: vip)),
      isNull,
    );
    expect(chapters.first.isPaid, isTrue);
    expect(chapters.last.isAuthorized, isTrue);
    expect(Track.fromApi({'trackId': 11, 'isPaid': '0'}).isPaid, isNull);
  });
  test('offline cache restores prices without account permissions', () async {
    final dir = await Directory.systemTemp.createTemp('xmgo-title-');
    addTearDown(() => dir.delete(recursive: true));
    final cache = AlbumCache(dir.path);
    await cache.load();
    await cache.remember(
      AlbumPage(
        album: vip,
        tracks: chapters,
        page: 1,
        pageSize: 200,
        total: 3,
        ascending: true,
      ),
    );
    await cache.close();
    final back = AlbumCache(dir.path);
    addTearDown(back.close);
    await back.load();
    final row = back[vip.id]!;
    expect(MediaPrice.from(row.album.raw), MediaPrice.vip);
    expect(row.tracks.map(price), [
      MediaPrice.free,
      MediaPrice.vip,
      MediaPrice.paid,
    ]);
    expect(row.tracks.last.isAuthorized, isNull);
    expect(row.tracks.last.raw, isNot(contains('isAuthorized')));
  });
  test('local history preserves label independently of title and progress', () {
    final lib = <String, dynamic>{};
    ListeningHistory.save(lib, chapters.last, 12, 2000, 60);
    final row = ListeningHistory.merge(
      libraries: {'anonymous': lib},
      accounts: [],
      cloud: [],
      knownTracks: [],
    ).single;
    expect(row.position, 12);
    expect(row.track.title, chapters.last.title);
    expect(price(row.track), MediaPrice.paid);
    expect(row.track.isAuthorized, isNull);
  });
  test(
    'cloud label fallback is scoped to the same chapter, album and account',
    () {
      final lib = <String, dynamic>{};
      ListeningHistory.save(lib, chapters[1], 12, 1000, 60);
      ListeningRecord refresh({
        String owner = 'one',
        String album = '21',
        String id = '82',
        bool? free,
      }) => ListeningHistory.merge(
        libraries: {'one': lib},
        accounts: [owner],
        knownTracks: [],
        cloud: [
          {
            'track_id': 'xmly:$id',
            'album_id': album,
            'accountIdentity': owner,
            'position': 35,
            'updated_at': 3,
            'title': '云端标题',
            if (free != null) 'isFree': free,
          },
        ],
      ).first;
      final row = refresh();
      expect(row.position, 35);
      expect(row.track.title, '云端标题');
      expect(row.track.isAuthorized, isNull);
      expect(row.track.isPaid, isNull);
      expect(price(row.track), MediaPrice.vip);
      expect(price(refresh(free: true).track), MediaPrice.free);
      expect(price(refresh(owner: 'two').track), isNull);
      expect(price(refresh(album: '22').track), isNull);
      expect(price(refresh(id: '85').track), isNull);
    },
  );
  for (final brightness in Brightness.values) {
    testWidgets('titles share search typography in $brightness', (
      tester,
    ) async {
      final theme = ThemeData(brightness: brightness);
      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          home: Scaffold(
            body: Column(
              children: [
                MediaTitle(vip.title, album: vip),
                MediaTitle(
                  '另一本书',
                  album: Album(id: '4', raw: {'isPaid': true}),
                ),
                MediaTitle(
                  '免费书籍',
                  album: Album(id: '5', raw: {'isPaid': false}),
                ),
                for (final t in chapters) MediaTitle(t.title, track: t),
                MediaTitle('未知', track: Track(id: '90')),
              ],
            ),
          ),
        ),
      );
      for (final (title, badge) in [
        (vip.title, 'VIP'),
        ('另一本书', '付费'),
        ('免费书籍', '免费'),
        (chapters.first.title, null),
        (chapters[1].title, 'VIP'),
        (chapters.last.title, '付费'),
        ('未知', null),
      ]) {
        final row = find.widgetWithText(MediaTitle, title);
        final texts = find.descendant(of: row, matching: find.byType(Text));
        expect(tester.widgetList<Text>(texts).map((text) => text.data), [
          if (badge != null) badge,
          title,
        ]);
        if (badge == null) continue;
        final label = tester.widget<Text>(texts.first);
        expect(label.style?.color, theme.colorScheme.tertiary);
        expect(label.style?.fontWeight, FontWeight.w600);
        expect(label.style?.fontSize, 12);
      }
      expect(tester.takeException(), isNull);
    });
  }
  testWidgets(
    'large type and compact adaptive titles keep the original tap target',
    (tester) async {
      var taps = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MediaQuery(
              data: const MediaQueryData(textScaler: TextScaler.linear(2)),
              child: Column(
                children: [
                  for (final width in [72.0, 158.0, 320.0])
                    SizedBox(
                      width: width,
                      child: InkWell(
                        onTap: () => taps++,
                        child: MediaTitle(
                          '一段非常长的章节标题' * 5,
                          track: chapters[1],
                          adaptive: true,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('VIP').first);
      expect(taps, 1);
      expect(tester.takeException(), isNull);
    },
  );
}
