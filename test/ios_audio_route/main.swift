import AVFoundation
import Flutter

// Exercise the production channel and AVPlayer on an iOS simulator, without
// external audio files, a Flutter UI, network access, or an actual headset.
final class Messenger: NSObject, FlutterBinaryMessenger {
  var command: FlutterBinaryMessageHandler?
  func send(onChannel channel: String, message: Data?) {}
  func send(onChannel channel: String, message: Data?, binaryReply callback: FlutterBinaryReply?) {}
  func cleanUpConnection(_ connection: FlutterBinaryMessengerConnection) {}
  func setMessageHandlerOnChannel(_ channel: String,
                                  binaryMessageHandler handler: FlutterBinaryMessageHandler?) -> FlutterBinaryMessengerConnection {
    if channel == "com.xmgo.player/audio" { command = handler }
    return 1
  }

  func call(_ name: String, _ arguments: Any? = nil) {
    let codec = FlutterStandardMethodCodec.sharedInstance()
    let payload = codec.encode(FlutterMethodCall(methodName: name, arguments: arguments))
    command!(payload) { data in
      precondition(data != nil && !(codec.decodeEnvelope(data!) is FlutterError), name)
    }
  }
}

let messenger = Messenger()
let audio = IosAudio(messenger: messenger)
var state: [String: Any] = [:]
var itemFailures = 0
_ = audio.onListen(withArguments: nil) {
  state = $0 as! [String: Any]
  if state["error"] != nil && state["retryInPlace"] as? Bool == false {
    itemFailures += 1
  }
}
let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".wav")
defer { try? FileManager.default.removeItem(at: url) }
do {
  let format = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 1)!
  let file = try AVAudioFile(forWriting: url, settings: format.settings)
  let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 44100)!
  buffer.frameLength = buffer.frameCapacity
  memset(buffer.floatChannelData![0], 0, Int(buffer.frameLength) * MemoryLayout<Float>.size)
  for _ in 0..<60 { try file.write(from: buffer) }
}

func post(_ name: Notification.Name, _ data: [String: UInt]) {
  NotificationCenter.default.post(name: name, object: AVAudioSession.sharedInstance(), userInfo: data)
}
func begin(disconnect: Bool = false) {
  var data = [AVAudioSessionInterruptionTypeKey: AVAudioSession.InterruptionType.began.rawValue]
  if #available(iOS 17, *), disconnect {
    data[AVAudioSessionInterruptionReasonKey] = AVAudioSession.InterruptionReason.routeDisconnected.rawValue
  }
  post(AVAudioSession.interruptionNotification, data)
}
func end(resume: Bool) {
  post(AVAudioSession.interruptionNotification, [
    AVAudioSessionInterruptionTypeKey: AVAudioSession.InterruptionType.ended.rawValue,
    AVAudioSessionInterruptionOptionKey: resume ? AVAudioSession.InterruptionOptions.shouldResume.rawValue : 0,
  ])
}
func route(_ reason: AVAudioSession.RouteChangeReason) {
  post(AVAudioSession.routeChangeNotification, [AVAudioSessionRouteChangeReasonKey: reason.rawValue])
}
func check(_ name: String, playing: Bool, timeout: TimeInterval = 6) {
  let start = state["position"] as? Double ?? 0
  let deadline = Date().addingTimeInterval(playing ? timeout : 0.3)
  repeat {
    RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    if playing && (state["position"] as? Double ?? 0) > start + 0.1 { break }
  } while Date() < deadline
  let moved = (state["position"] as? Double ?? 0) > start + 0.1
  guard state["playing"] as? Bool == playing, moved == playing,
        state["buffering"] as? Bool == false, state["error"] == nil else {
    print("FAIL", name, state)
    exit(1)
  }
  print("PASS", name)
}
messenger.call("open", ["epoch": 1, "uri": url.absoluteString, "start": 0.0, "expectedDuration": 60.0] as [String: Any])
messenger.call("play", true)
check("initial playback", playing: true, timeout: 35)
route(.oldDeviceUnavailable)
begin(disconnect: true)
check("disconnect pauses", playing: false)
messenger.call("play", true)
check("manual resume without interruption end", playing: true)
end(resume: false)
route(.newDeviceAvailable)
check("late end and reconnect", playing: true)
begin()
end(resume: true)
check("late end did not cancel the newer play request", playing: true)
if #available(iOS 17, *) {
  begin(disconnect: true)
  end(resume: true)
  check("disconnect interruption alone prevents speaker autoplay", playing: false)
  messenger.call("play", true)
  check("manual resume after disconnect interruption", playing: true)
}
begin()
route(.newDeviceAvailable)
check("no autoplay during interruption", playing: false)
messenger.call("play", true)
check("manual play after missing end on reconnect", playing: true)
begin()
end(resume: true)
check("normal interruption resume", playing: true)
begin()
end(resume: false)
check("no permission to resume", playing: false)
messenger.call("play", true)
check("manual play after normal end", playing: true)
begin()
messenger.call("pause")
end(resume: true)
check("respect manual pause", playing: false)
messenger.call("play", true)
begin(disconnect: true)
route(.oldDeviceUnavailable)
route(.newDeviceAvailable)
end(resume: true)
check("disconnect then reconnect stays paused", playing: false)
messenger.call("play", true)
check("play after reconnect", playing: true)
messenger.call("pause")
route(.oldDeviceUnavailable)
route(.newDeviceAvailable)
check("changing output while paused", playing: false)
messenger.call("play", true)
check("play after changing output while paused", playing: true)

// Mirror automatic chapter loading. Wait for AVPlayerItem readiness so that a
// pending load cannot accidentally satisfy the paused assertion.
func autoNext(_ epoch: Int) {
  messenger.call("stop")
  messenger.call("open", ["epoch": epoch, "uri": url.absoluteString, "start": 0.0,
                          "expectedDuration": 60.0] as [String: Any])
  messenger.call("play", false)
  let limit = Date().addingTimeInterval(15)
  while (state["duration"] as? Double ?? 0) == 0 && Date() < limit {
    RunLoop.main.run(until: Date().addingTimeInterval(0.05))
  }
  precondition(state["epoch"] as? Int == epoch && (state["duration"] as? Double ?? 0) > 0)
}
messenger.call("pause")
begin()
autoNext(2)
check("auto-next waits during interruption", playing: false)
end(resume: false)
check("no auto-next without resume permission", playing: false)
messenger.call("play", true)
check("explicit play after blocked auto-next", playing: true)
messenger.call("pause")
begin()
autoNext(3)
check("auto-next pending permission", playing: false)
end(resume: true)
check("auto-next continues with permission", playing: true)
autoNext(4)
check("uninterrupted auto-next", playing: true)
begin()
end(resume: false)
autoNext(5)
check("late auto-next respects denied resume", playing: false)
messenger.call("play", true)
check("manual play after late auto-next", playing: true)
route(.oldDeviceUnavailable)
autoNext(6)
check("pending auto-next cannot start on speaker", playing: false)
route(.newDeviceAvailable)
messenger.call("play", true)
check("explicit play after reconnecting during auto-next", playing: true)
begin()
autoNext(7)
messenger.call("pause")
end(resume: true)
check("user pause cancels waiting auto-next", playing: false)
messenger.call("stop")

// The sample is 60 s long. Reject it as an incomplete 300 s chapter, then
// exercise the same commands that used to send the error back indefinitely.
let initialFailures = itemFailures
messenger.call("open", ["epoch": 8, "uri": url.absoluteString, "start": 0.0,
                        "expectedDuration": 300.0] as [String: Any])
messenger.call("play", true)
let failureDeadline = Date().addingTimeInterval(40)
while itemFailures == initialFailures && Date() < failureDeadline {
  RunLoop.main.run(until: Date().addingTimeInterval(0.05))
}
precondition(itemFailures == initialFailures + 1)
for _ in 0..<3 { messenger.call("pause") }
messenger.call("rate", 1.5)
messenger.call("volume", 0.5)
check("failed item stays paused without repeating errors", playing: false)
precondition(itemFailures == initialFailures + 1)
messenger.call("open", ["epoch": 9, "uri": url.absoluteString, "start": 12.0,
                        "expectedDuration": 60.0] as [String: Any])
messenger.call("play", true)
// Measure real playback after the initial seek, not the seek itself.
let seekDeadline = Date().addingTimeInterval(15)
while (state["position"] as? Double ?? 0) < 12 && Date() < seekDeadline {
  RunLoop.main.run(until: Date().addingTimeInterval(0.05))
}
precondition((state["position"] as? Double ?? 0) >= 12)
check("manual retry plays a new item after failure", playing: true)
messenger.call("stop")
