// Shared by backup preflight, startup repair and the download settings form.
// Unknown options belong to other versions and are preserved verbatim.
abstract final class DownloadPreferences {
  static Set<String> invalidKeys(Map settings) {
    bool valid(String key, Object? value) {
      switch (key) {
        case 'parallelism':
          return value is int && value >= 1 && value <= 6;
        case 'retryLimit':
          return value is int && value >= 0 && value <= 1000;
        case 'minimumFreeMiB':
          return value is int && value >= 512 && value <= 1048576;
        case 'albumFolders':
        case 'pauseDownloadWithPlayback':
        case 'continueDownloadAfterSleep':
        case 'polling':
          return value is bool;
        case 'quality':
          return const {
            'auto',
            'm4a_128',
            'm4a_64',
            'mp3_64',
            'mp3_32',
            'm4a_24',
          }.contains(value);
        case 'conflict':
          return const {'skip', 'overwrite', 'number'}.contains(value);
        case 'filenamePattern':
          return value is String && filenameError(value) == null;
        default:
          return true;
      }
    }

    return {
      for (final key in settings.keys.whereType<String>())
        if (!valid(key, settings[key])) key,
    };
  }

  static String? filenameError(String? text) {
    final value = text ?? '';
    if (value.contains('/') ||
        value.contains(r'\') ||
        value == '.' ||
        value == '..') {
      return '文件名不能包含目录路径，请使用“按专辑建立文件夹”';
    }
    final tokens = RegExp(r'\{([^{}]+)\}').allMatches(value).map((match) {
      return match[1]!;
    });
    if (value.trim().isEmpty ||
        tokens.any((token) {
          return !const {
            'index',
            'title',
            'trackId',
            'album',
            'albumId',
          }.contains(token);
        }) ||
        value.replaceAll(RegExp(r'\{[^{}]+\}'), '').contains(RegExp(r'[{}]'))) {
      return '文件名格式包含无效变量，尚未保存';
    }
    return null;
  }
}
