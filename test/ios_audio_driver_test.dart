import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xmgo/services/audio_driver.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('iOS 驱动与原生边界校验来源、章节时长和音量', () async {
    const channel = MethodChannel('com.xmgo.player/audio');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final events = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      events.add(call);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final driver = IosAudioDriver();
    expect(
      () => driver.open(Uri.parse('https://audio.xmcdn.com/a.mp3'), epoch: 1),
      throwsArgumentError,
    );
    await driver.open(
      Uri.parse('http://127.0.0.1:15100/fixture'),
      epoch: 8,
      startPosition: 12,
      expectedDuration: 98,
    );
    await driver.setVolume(70);
    expect(events.map((event) => event.method), ['open', 'volume']);
    expect(events.first.arguments, {
      'uri': 'http://127.0.0.1:15100/fixture',
      'epoch': 8,
      'start': 12.0,
      'expectedDuration': 98.0,
    });
    expect(events.last.arguments, .7);
  });

  test('手动播放和自动连播向 iOS 传递不同的播放意图', () async {
    const channel = MethodChannel('com.xmgo.player/audio');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final commands = <Object?>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'play');
      commands.add(call.arguments);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final driver = IosAudioDriver();
    await driver.play(userInitiated: true);
    await driver.play(userInitiated: false);
    expect(commands, [true, false]);
  });
}
