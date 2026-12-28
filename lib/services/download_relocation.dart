// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:io';

import 'package:path/path.dart' as p;

import '../models/download_task.dart';
import 'file_paths.dart';

/// Rebind only app-owned paths. Never search other directories by filename.
class DownloadRelocation {
  DownloadRelocation(this.root, List tasks) {
    if (root == null) return;
    for (final task in tasks.whereType<Map>()) {
      final old = task['rootDirectory'], file = task['finalPath'];
      if (old is! String || file is! String || !_owned(old)) continue;
      final rel = relative(old, file)?.toLowerCase();
      if (rel != null && !_seen.add(rel)) _ambiguous.add(rel);
    }
  }

  final String? root;
  final _seen = <String>{}, _ambiguous = <String>{};
  static final _ios = RegExp(
    r'^(?:/private)?/var/mobile/Containers/Data/Application/[a-fA-F0-9]{8}-(?:[a-fA-F0-9]{4}-){3}[a-fA-F0-9]{12}/Documents/XMGO$',
  );

  bool _owned(String old) =>
      root != null && (old == root || _ios.hasMatch(old));

  static String? relative(String old, String? path) {
    if (path == null ||
        !p.isAbsolute(old) ||
        p.normalize(old) != old ||
        p.normalize(path) != path ||
        !p.isWithin(old, path))
      return null;
    final rel = p.relative(path, from: old);
    return p.isRelative(rel) && !p.split(rel).contains('..') ? rel : null;
  }

  Map album(Map job) {
    final old = job['rootDirectory'];
    return old is String && _owned(old) ? {...job, 'rootDirectory': root} : job;
  }

  Future<DownloadTask> resolve(DownloadTask item, Map serialized) async {
    final old = item.rootDirectory, current = root;
    if (current == null ||
        !_owned(old) ||
        item.outputDeleted ||
        item.state == DownloadState.cancelled)
      return item;
    if (item.state != DownloadState.completed && !item.outputMissing) {
      return item.finalPath == null
          ? item.copyWith(rootDirectory: current)
          : item;
    }
    // A missing file at the current root can have been replaced by an
    // unrelated file of the same name. Repair only a genuine container move.
    if (old == current) return item;
    final rel = relative(old, item.finalPath);
    if (rel == null ||
        _ambiguous.contains(rel.toLowerCase()) ||
        (serialized.containsKey('appRelativePath') &&
            serialized['appRelativePath'] != rel))
      return item;
    try {
      var candidate = current;
      if (await FileSystemEntity.type(current, followLinks: false) !=
          FileSystemEntityType.directory)
        return item;
      for (final segment in p.split(rel)) {
        candidate = p.join(candidate, segment);
        if (await FileSystemEntity.isLink(candidate)) return item;
      }
      if (!p.isWithin(current, candidate) || !await hasAudioFile(candidate))
        return item;
      return item.copyWith(
        rootDirectory: current,
        finalPath: candidate,
        state: DownloadState.completed,
        outputMissing: false,
        error: null,
        retryAt: null,
        bytesPerSecond: 0,
      );
    } on FileSystemException {
      return item;
    }
  }
}
