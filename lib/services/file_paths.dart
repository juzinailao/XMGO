import 'dart:io';

import 'package:path/path.dart' as p;

import "app_log.dart";

/// Preserve the Windows share prefix before package:path normalizes separators.
String absoluteFilePath(String value) {
  AppLog.instance.trace("lib/services/file_paths.dart::absoluteFilePath");
  return p.normalize(
    p.absolute(Platform.isWindows ? value.replaceAll('/', r'\') : value),
  );
}

/// The download can disappear or be truncated after its task was completed.
Future<bool> hasAudioFile(String? path) async {
  if (path == null || path.isEmpty) return false;
  final stat = await FileStat.stat(path);
  return stat.type == FileSystemEntityType.file && stat.size > 0;
}
