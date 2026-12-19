// SPDX-License-Identifier: AGPL-3.0-or-later
import '../models/xmly_models.dart';

class ListeningRecord {
  const ListeningRecord(
    this.track,
    this.position,
    this.updatedAt,
    this.identity, {
    required this.fromCloud,
    this.completed = false,
  });

  final Track track;
  final double position;
  final int updatedAt;
  final String identity;
  final bool fromCloud;
  final bool completed;
}

abstract final class ListeningHistory {
  static const _limit = 5000;

  /// Called in the same transaction as resume progress, independently of
  /// upload consent. Keep the old progress format for queue and album resume.
  static void save(
    Map library,
    Track track,
    double position,
    int updatedAt,
    double duration, {
    bool completed = false,
    int? cloudBaseMs,
  }) {
    final observation = {
      'position': position,
      'updatedAt': updatedAt,
      if (completed) 'completed': true,
      if (cloudBaseMs != null) 'cloudBaseMs': cloudBaseMs,
    };
    void replace(String key, Map<String, dynamic> value) {
      final entries = xmlyMap(library[key]);
      entries.remove(track.id);
      entries[track.id] = value;
      while (entries.length > _limit) {
        entries.remove(entries.keys.first);
      }
      library[key] = entries;
    }

    replace('playbackProgress', observation);
    if (updatedAt <= 0) return;
    final price = MediaPrice.fields(track.raw, paid: track.isPaid);
    replace('listeningHistory', {
      if (price.isNotEmpty) 'raw': price,
      ...observation,
      'title': track.title,
      'album': track.album,
      'album_id': track.albumId,
      'artist': track.artist,
      'duration': duration.isFinite && duration > 0 ? duration : track.duration,
      if (track.orderNo != null) 'order_no': track.orderNo,
      if (track.episode != null) 'episode': track.episode,
      if (track.coverUrl != null) 'cover_url': track.coverUrl.toString(),
    });
  }

  static bool _valid(Object? value) {
    if (value is! Map) return false;
    final position = value['position'], time = value['updatedAt'];
    return position is num &&
        position.isFinite &&
        position >= 0 &&
        position <= 2147483647 &&
        time is int &&
        time > 0 &&
        time <= 8640000000000000;
  }

  // Restore replaces bookmarks, but a backup is only one source of listening
  // observations. Keep the most recent position, even after a rewind.
  static Map<String, dynamic> restore(Map current, Map incoming) {
    final result = xmlyMap(incoming);
    for (final identity in {...incoming.keys, ...current.keys}) {
      final target = xmlyMap(incoming[identity]);
      final observations = <String, Map>{};
      final metadata = <String, Map>{};
      for (final library in [incoming[identity], current[identity]]) {
        if (library is! Map) continue;
        for (final key in ['playbackProgress', 'listeningHistory']) {
          final rows = library[key];
          if (rows is! Map) continue;
          for (final entry in rows.entries) {
            final id = entry.key, value = entry.value;
            if (id is! String || value is! Map || !_valid(value)) continue;
            final previous = observations[id];
            if (previous == null ||
                value['updatedAt'] >= previous['updatedAt']) {
              observations[id] = value;
            }
            if (key == 'listeningHistory' &&
                (metadata[id] == null ||
                    value['updatedAt'] >= metadata[id]!['updatedAt'])) {
              metadata[id] = value;
            }
          }
        }
      }
      if (observations.isEmpty) continue;
      final ids = observations.keys.toList()
        ..sort(
          (a, b) => (observations[a]!['updatedAt'] as int).compareTo(
            observations[b]!['updatedAt'],
          ),
        );
      final progress = <String, dynamic>{}, history = <String, dynamic>{};
      for (final id in ids.skip(
        ids.length > _limit ? ids.length - _limit : 0,
      )) {
        final row = observations[id]!;
        final value = {
          'position': row['position'],
          'updatedAt': row['updatedAt'],
          if (row['cloudBaseMs'] is int) 'cloudBaseMs': row['cloudBaseMs'],
          if (row['completed'] == true) 'completed': true,
        };
        progress[id] = value;
        if (metadata[id] case final track?) {
          history[id] = {
            ...(Map.of(track)..remove('cloudBaseMs')),
            ...value,
            'completed': row['completed'] == true,
          };
        }
      }
      result[identity] = {
        ...target,
        'playbackProgress': progress,
        'listeningHistory': history,
      };
    }
    return result;
  }

  /// The newest chapter can be outside the visible page and the active queue.
  static ListeningRecord? latestForAlbum(
    Object? library,
    String identity,
    String albumId,
    Map<String, Track> known, {
    bool onlyKnown = false,
  }) {
    if (library is! Map) return null;
    String? newestId;
    Map? newest;
    final history = library['listeningHistory'];
    final validId = RegExp(r'^(?:xmly:)?[1-9][0-9]{0,18}$');
    for (final rows in [history, library['playbackProgress']]) {
      if (rows is! Map) continue;
      for (final entry in rows.entries) {
        final id = entry.key, value = entry.value;
        if (id is! String || value is! Map || !_valid(value)) continue;
        if (onlyKnown && !known.containsKey(id)) continue;
        if (newest != null && value['updatedAt'] <= newest['updatedAt'])
          continue;
        final metadata = history is Map ? history[id] : null;
        if (known[id]?.albumId != albumId &&
            (metadata is! Map || metadata['album_id'] != albumId))
          continue;
        if (!validId.hasMatch(id)) continue;
        newestId = id;
        newest = value;
      }
    }
    if (newestId == null || newest == null) return null;
    // Decode only one chapter even for a full library in chronological order.
    final track =
        known[newestId] ??
        Track.fromJson({...xmlyMap(history[newestId]), 'id': newestId});
    return ListeningRecord(
      track,
      (newest['position'] as num).toDouble(),
      newest['updatedAt'] as int,
      identity,
      fromCloud: false,
      completed: newest['completed'] == true,
    );
  }

  static List<ListeningRecord> merge({
    required Map libraries,
    required Iterable<String> accounts,
    required Iterable<Map<String, dynamic>> cloud,
    required Iterable<Track> knownTracks,
  }) {
    final rows = <String, ListeningRecord>{};
    final visible = {...accounts, 'anonymous'};
    final metadata = <String, Track>{};
    void add(ListeningRecord row) {
      final previous = rows[row.track.id];
      if (previous == null ||
          row.updatedAt > previous.updatedAt ||
          (row.updatedAt == previous.updatedAt &&
              previous.fromCloud &&
              !row.fromCloud)) {
        rows[row.track.id] = row;
      }
    }

    for (final raw in cloud) {
      final identity = raw['accountIdentity'] as String;
      if (!visible.contains(identity)) continue;
      var track = Track.fromApi({
        'trackId': raw['track_id'],
        'albumId': raw['album_id'],
        'title': raw['title'],
        'albumTitle': raw['album_title'],
        'duration': raw['duration'],
        'cover_url': raw['cover_url'],
      });
      // A history refresh may omit public pricing. Never copy authorization,
      // playback position or another account's entry into the cloud row.
      var price = MediaPrice.fields(raw);
      if (price.isEmpty) {
        final library = libraries[identity];
        final history = library is Map ? library['listeningHistory'] : null;
        final local = history is Map ? history[track.id] : null;
        if (local is Map && local['album_id'] == track.albumId) {
          price = MediaPrice.fields(xmlyMap(local['raw']));
        }
      }
      if (price.isNotEmpty) {
        track = Track.fromJson({
          ...track.toJson(),
          'raw': {...track.raw, ...price},
        });
      }
      add(
        ListeningRecord(
          track,
          (raw['position'] as num).toDouble(),
          ((raw['updated_at'] as num) * 1000).round(),
          identity,
          fromCloud: true,
        ),
      );
    }
    // Older builds saved only chapter IDs and progress. Fill in names from
    // the queue, downloads or the cloud without making a request per chapter.
    for (final track in knownTracks) {
      if (track.title.isNotEmpty) metadata[track.id] = track;
    }
    for (final identity in visible) {
      final library = libraries[identity];
      if (library is! Map) continue;
      final history = library['listeningHistory'];
      final progress = library['playbackProgress'];
      void read(Object? id, Object? entry, {required bool legacy}) {
        if (id is! String || entry is! Map) return;
        final position = entry['position'], time = entry['updatedAt'];
        if (!_valid(entry)) return;
        try {
          final saved = legacy
              ? null
              : Track.fromJson({...xmlyMap(entry), 'id': id});
          final track = saved != null && saved.title.isNotEmpty
              ? saved
              : metadata[id] ?? rows[id]?.track ?? saved ?? Track(id: id);
          add(
            ListeningRecord(
              track,
              (position as num).toDouble(),
              time as int,
              identity,
              fromCloud: false,
              completed: entry['completed'] == true,
            ),
          );
        } on XmlyException {
          // An invalid chapter in an imported library cannot hide other rows.
        }
      }

      if (history is Map) {
        history.forEach((id, entry) => read(id, entry, legacy: false));
      }
      if (progress is Map) {
        progress.forEach((id, entry) {
          if (history is! Map || !history.containsKey(id)) {
            read(id, entry, legacy: true);
          }
        });
      }
    }
    return rows.values.toList()..sort((a, b) {
      final order = b.updatedAt.compareTo(a.updatedAt);
      return order != 0 ? order : a.track.id.compareTo(b.track.id);
    });
  }
}
