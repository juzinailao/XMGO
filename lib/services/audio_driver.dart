import 'dart:async';

import 'package:flutter/services.dart';

import 'app_log.dart';

/// Device observations, not requested commands. Epoch rejects old-source events.
class AudioSnapshot {
  const AudioSnapshot({
    required this.epoch,
    this.playing = false,
    this.buffering = false,
    this.completed = false,
    this.position = 0,
    this.duration = 0,
    this.error,
    this.failure,
    this.stackTrace,
    this.failureRecorded = false,
    this.retryInPlace = false,
  });
  final int epoch;
  final bool playing, buffering, completed;
  final double position, duration;
  final String? error;
  final Object? failure;
  final StackTrace? stackTrace;
  final bool failureRecorded;

  /// An error reports an already stopped driver. Only an audio session
  /// activation failure can reuse the current item on the next play request.
  final bool retryInPlace;
}

/// The only sound-device boundary. Tests implement this with recorded commands.
abstract class AudioDriver {
  Stream<AudioSnapshot> get snapshots;
  Future<void> open(
    Uri localUri, {
    required int epoch,
    double startPosition = 0,
    double expectedDuration = 0,
  });
  Future<void> play({required bool userInitiated});
  Future<void> pause();
  Future<void> stop();
  Future<void> seek(double seconds);
  Future<void> setRate(double rate);
  Future<void> setVolume(double volume);
  Future<void> close();
}

void requireLocalAudio(Uri uri) {
  AppLog.instance.trace("lib/services/audio_driver.dart::requireLocalAudio");

  if (uri.scheme == 'file' &&
      uri.host.isEmpty &&
      uri.userInfo.isEmpty &&
      !uri.hasPort &&
      uri.hasAbsolutePath &&
      !uri.hasQuery &&
      !uri.hasFragment) {
    try {
      uri.toFilePath();
      return;
    } on UnsupportedError {
      // Malformed file URIs must not become a different native media resource.
    }
  }
  if (uri.scheme == 'http' &&
      uri.host == '127.0.0.1' &&
      uri.hasPort &&
      uri.userInfo.isEmpty &&
      !uri.hasQuery &&
      !uri.hasFragment)
    return;
  throw ArgumentError('播放器仅接受本机缓存或已下载文件');
}

/// AVPlayer is the source of playback state used by the listening ledger.
class IosAudioDriver implements AudioDriver {
  static const _commands = MethodChannel('com.xmgo.player/audio');
  static const _events = EventChannel('com.xmgo.player/audio-events');

  @override
  late final snapshots = _events.receiveBroadcastStream().map((value) {
    final state = Map<Object?, Object?>.from(value as Map);
    return AudioSnapshot(
      epoch: state['epoch'] as int,
      playing: state['playing'] == true,
      buffering: state['buffering'] == true,
      completed: state['completed'] == true,
      position: (state['position'] as num).toDouble(),
      duration: (state['duration'] as num).toDouble(),
      error: state['error'] as String?,
      retryInPlace: state['retryInPlace'] == true,
    );
  });

  @override
  Future<void> open(
    Uri localUri, {
    required int epoch,
    double startPosition = 0,
    double expectedDuration = 0,
  }) {
    requireLocalAudio(localUri);
    return _commands.invokeMethod<void>('open', {
      'uri': localUri.toString(),
      'epoch': epoch,
      'start': startPosition,
      'expectedDuration': expectedDuration,
    });
  }

  @override
  Future<void> play({required bool userInitiated}) =>
      _commands.invokeMethod<void>('play', userInitiated);

  @override
  Future<void> pause() => _commands.invokeMethod<void>('pause');

  @override
  Future<void> stop() => _commands.invokeMethod<void>('stop');

  @override
  Future<void> seek(double seconds) =>
      _commands.invokeMethod<void>('seek', seconds);

  @override
  Future<void> setRate(double rate) =>
      _commands.invokeMethod<void>('rate', rate);

  @override
  Future<void> setVolume(double volume) =>
      _commands.invokeMethod<void>('volume', volume / 100);

  @override
  Future<void> close() => stop();
}
