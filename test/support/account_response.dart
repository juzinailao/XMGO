import 'dart:typed_data';

import 'package:dio/dio.dart';

/// Intercepts the request before any connection. Never sends or records headers.
Dio accountResponse(int status, {String body = '{}'}) =>
    Dio()..httpClientAdapter = _Response(status, body);

class _Response implements HttpClientAdapter {
  _Response(this.status, this.body);
  final int status;
  final String body;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async => ResponseBody.fromString(body, status);

  @override
  void close({bool force = false}) {}
}
