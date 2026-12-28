import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:xmgo/services/app_log.dart';
import 'package:xmgo/services/http_log_attempt.dart';

void main() {
  test(
    'nested JSON, forms, headers and URL parameters omit sensitive values',
    () {
      for (final sample in [
        {
          'body': jsonEncode({
            'smsKey': 'marker',
            'code': 123456,
            'access_token': 'marker',
          }),
        },
        'smsKey=marker&code=marker&x-tk=marker',
        'Authorization: Bearer marker',
        'request https://example.invalid/route?q=marker',
        'data=%7B%22code%22%3A%22marker%22%7D',
      ]) {
        final text = AppLog.redact(sample).toString();
        expect(text, isNot(contains('marker')));
        expect(text, isNot(contains('123456')));
      }
    },
  );
  test('audit failed request fields in a local diagnostic log', () async {
    final dir = await Directory.systemTemp.createTemp('xmgo-qa-review-');
    try {
      final log = AppLog.instance;
      await log.initialize(directory: dir);
      log.level = AppLogLevel.warning;
      final req = HttpLogAttempt(
        account: 'test',
        method: 'POST',
        url: 'https://example.invalid/offline',
      );
      req.requestHeaders = {
        'Cookie': 'qa-cookie-marker',
        'x-tk': 'qa-header-marker',
      };
      req.requestBodyCapture = () =>
          jsonEncode({'code': 'qa-code-marker', 'smsKey': 'qa-key-marker'});
      req.responseBytes = () =>
          utf8.encode(jsonEncode({'token': 'qa-response-marker'}));
      req.status = 400;
      await req.fail(StateError('qa-secret-marker'), StackTrace.current);
      final name = log.currentFileName!;
      final snapshot = await log.snapshot(name);
      try {
        final exported = await utf8.decoder.bind(snapshot.openRead()).join();
        expect(exported, contains('HTTP request failed'));
        expect(exported, isNot(contains('qa-')));
      } finally {
        await snapshot.dispose();
      }
      const legacyName = 'XMPlus-1-1-legacy.log';
      final legacyFile = File('${dir.path}/$legacyName');
      await legacyFile.writeAsString(
        jsonEncode({
              'category': 'network',
              'message': 'HTTP request failed',
              'error': 'qa-legacy-error',
              'data': {
                'url': 'qa-legacy-url',
                'requestBody': 'qa-body',
                'responseBody': 'qa-response',
                'status': 401,
              },
            }) +
            '\n',
      );
      final legacy = await log.snapshot(legacyName);
      try {
        final exported = await utf8.decoder.bind(legacy.openRead()).join();
        expect(exported, contains('401'));
        expect(exported, isNot(contains('qa-')));
        expect(await legacyFile.readAsString(), contains('qa-legacy-error'));
      } finally {
        await legacy.dispose();
        await legacyFile.delete();
      }
      await log.close();
      final file = dir.listSync().whereType<File>().singleWhere(
        (f) => f.path.endsWith('.log'),
      );
      final lines = await file.readAsString();
      final found = [
        'cookie',
        'code',
        'key',
        'header',
        'response',
        'secret',
      ].where((k) => lines.contains('qa-$k-marker')).toList();

      expect(lines, contains('HTTP request failed'));
      expect(found, isEmpty);
    } finally {
      await dir.delete(recursive: true);
    }
  });
}
