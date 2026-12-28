import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:uuid/uuid.dart';

import 'app_log.dart';
import 'http_log_operation.dart';

export 'http_log_operation.dart';

/// One observation per actual HTTP attempt, including redirects and retries.
class HttpLogAttempt {
  HttpLogAttempt({
    required this.account,
    required this.method,
    required this.url,
    this.reportFailure = true,
  }) {
    AppLog.instance.trace(
      "lib/services/http_log_attempt.dart::HttpLogAttempt.new",
    );
    _operation = reportFailure ? HttpLogOperation.current : null;
    _attempt = _operation?.startAttempt();
  }

  final DateTime timestamp = DateTime.now().toUtc();
  final String requestId = const Uuid().v4();
  final String account, method;
  final bool reportFailure;
  late final HttpLogOperation? _operation;
  late final int? _attempt;
  final Stopwatch _elapsed = Stopwatch()..start();
  String url;
  String requestHeaderAvailability =
      '完整的 HTTP 库请求头；底层连接自动生成的头（如 Host / Connection）可能不向调用方暴露';
  Map<String, dynamic> requestHeaders = {};
  String requestBody = '(无请求体)';
  String Function()? requestBodyCapture;
  int? status;
  int? apiCode;
  bool apiRejected = false;
  String? transportError;
  Map<String, dynamic> responseHeaders = {};
  List<int> Function()? responseBytes;
  String completeness = '未接收到响应体';
  bool responseIsBinary = false;
  int? responseByteCount;
  bool _started = false,
      _responded = false,
      _failed = false,
      _cancelled = false;

  void started() {
    AppLog.instance.trace(
      "lib/services/http_log_attempt.dart::HttpLogAttempt.started",
    );

    if (_started || _cancelled) return;
    _started = true;
    if (AppLog.instance.level != AppLogLevel.debug) return;
    AppLog.instance.write(
      AppLogLevel.debug,
      'network',
      'HTTP request',
      requestId: requestId,
      data: _requestData(),
      localOnly: !reportFailure || _operation != null,
    );
  }

  void succeeded() {
    AppLog.instance.trace(
      "lib/services/http_log_attempt.dart::HttpLogAttempt.succeeded",
    );

    if (_responded || _cancelled) return;
    _responded = true;
    if (AppLog.instance.level != AppLogLevel.debug) return;
    AppLog.instance.write(
      AppLogLevel.debug,
      'network',
      'HTTP response',
      requestId: requestId,
      data: _responseData(),
      localOnly: !reportFailure || _operation != null,
    );
  }

  Future<void> fail(
    Object error,
    StackTrace stackTrace, {
    bool promptUser = true,
  }) {
    AppLog.instance.trace(
      "lib/services/http_log_attempt.dart::HttpLogAttempt.fail",
    );

    if (_failed || _cancelled) return Future<void>.value();
    _failed = true;
    if (status != null) succeeded();
    _operation?.failedAttempt(
      _attempt!,
      error,
      kind: _failureKind(error),
      promptUser: promptUser,
      status: status,
      apiCode: apiCode,
    );
    final localOnly = !reportFailure || _operation != null;
    AppLog.instance.write(
      AppLogLevel.error,
      'network',
      'HTTP request failed',
      requestId: requestId,
      data: _responseData(),
      error: error,
      stackTrace: stackTrace,
      networkError: true,
      promptUser: !localOnly && promptUser,
      localOnly: localOnly,
    );
    return AppLog.instance.flush();
  }

  String _failureKind(Object error) {
    AppLog.instance.trace(
      'lib/services/http_log_attempt.dart::HttpLogAttempt._failureKind',
    );
    if (apiRejected) return 'api';
    if (error is TimeoutException ||
        error is DioException &&
            const {
              DioExceptionType.connectionTimeout,
              DioExceptionType.sendTimeout,
              DioExceptionType.receiveTimeout,
            }.contains(error.type))
      return 'timeout';
    if (error is SocketException ||
        error is HandshakeException ||
        error is HttpException ||
        error is DioException && error.type != DioExceptionType.badResponse) {
      return 'transport';
    }
    if (status != null && (status! < 200 || status! >= 400)) return 'http';
    return 'validation';
  }

  void cancelled([Object? reason]) {
    AppLog.instance.trace(
      "lib/services/http_log_attempt.dart::HttpLogAttempt.cancelled",
    );

    if (_cancelled || _failed) return;
    _cancelled = true;
    if (AppLog.instance.level != AppLogLevel.debug) return;
    AppLog.instance.write(
      AppLogLevel.debug,
      'network',
      'HTTP request cancelled',
      requestId: requestId,
      data: {
        ..._requestData(),
        'elapsedMs': _elapsed.elapsedMilliseconds,
        if (reason != null) 'reason': reason.runtimeType.toString(),
      },
      localOnly: !reportFailure || _operation != null,
    );
  }

  // Never execute body captures for diagnostics, including failed logins.
  Map<String, Object?> _requestData() => {'method': method};

  Map<String, Object?> _responseData() => {
    ..._requestData(),
    if (status != null) 'status': status,
    if (apiCode != null) 'apiCode': apiCode,
    'elapsedMs': _elapsed.elapsedMilliseconds,
  };
}
