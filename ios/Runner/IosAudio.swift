import AVFoundation
import Flutter

final class IosAudio: NSObject, FlutterStreamHandler {
  private let player = AVPlayer()
  private var event: FlutterEventSink?
  private var observations = [NSKeyValueObservation]()
  private var itemObservations = [NSKeyValueObservation]()
  private var notifications = [NSObjectProtocol]()
  private var itemNotifications = [NSObjectProtocol]()
  private var timeToken: Any?
  private var epoch = 0
  private var speed: Float = 1
  private var wantsPlayback = false
  private var interrupted = false
  // Keep a denied resume or a disconnected output blocked across item changes.
  private var requiresManualPlay = false
  private var completed = false
  private var startPosition: Double?
  private var motion = 0
  private var seeking = false
  private var minimumDuration = 0.0
  private var itemFailed = false
  private var loadingTimeout: DispatchWorkItem?
  private var ownsSession = false

  init(messenger: FlutterBinaryMessenger) {
    super.init()
    FlutterMethodChannel(name: "com.xmgo.player/audio", binaryMessenger: messenger)
      .setMethodCallHandler { [weak self] call, result in
        guard let self else { result(FlutterMethodNotImplemented); return }
        self.handle(call, result: result)
      }
    FlutterEventChannel(name: "com.xmgo.player/audio-events", binaryMessenger: messenger)
      .setStreamHandler(self)
    observations.append(player.observe(\.timeControlStatus, options: [.new]) { [weak self] _, _ in
      DispatchQueue.main.async { self?.emit() }
    })
    timeToken = player.addPeriodicTimeObserver(
      forInterval: CMTime(seconds: 0.5, preferredTimescale: 600), queue: .main
    ) { [weak self] _ in
      self?.emit()
    }
    let center = NotificationCenter.default
    notifications.append(center.addObserver(
      forName: AVAudioSession.interruptionNotification, object: nil, queue: .main
    ) { [weak self] notice in self?.interruption(notice) })
    notifications.append(center.addObserver(
      forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main
    ) { [weak self] notice in
      guard notice.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
        == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue else { return }
      self?.requiresManualPlay = true
      self?.pause(deactivate: true)
    })
  }

  deinit {
    if let timeToken { player.removeTimeObserver(timeToken) }
    for token in itemNotifications { NotificationCenter.default.removeObserver(token) }
    for token in notifications { NotificationCenter.default.removeObserver(token) }
  }

  func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
    event = events
    emit()
    return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    event = nil
    return nil
  }

  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "open":
      guard let args = call.arguments as? [String: Any],
            let address = args["uri"] as? String, let url = URL(string: address),
            Self.isLocal(url), let id = args["epoch"] as? Int,
            let position = args["start"] as? Double, position.isFinite, position >= 0,
            let expected = args["expectedDuration"] as? Double,
            expected.isFinite, expected >= 0 else {
        result(FlutterError(code: "bad_source", message: "音频来源无效", details: nil))
        return
      }
      open(url, epoch: id, position: position, duration: expected)
    case "play":
      let userInitiated = call.arguments as? Bool == true
      if userInitiated {
        // iOS may omit the interruption end. Only a user action can retry early.
        interrupted = false
        requiresManualPlay = false
      }
      wantsPlayback = !requiresManualPlay
      activateIfReady(recheckSession: userInitiated)
    case "pause":
      pause(deactivate: true)
      result(nil)
      return
    case "stop":
      reset()
    case "seek":
      guard let seconds = call.arguments as? Double, seconds.isFinite, seconds >= 0 else {
        result(FlutterError(code: "bad_position", message: "无效播放位置", details: nil))
        return
      }
      if let item = player.currentItem, item.status == .readyToPlay {
        seek(seconds, item: item)
      } else {
        startPosition = seconds
      }
    case "rate":
      guard let value = call.arguments as? Double, (0.5...3).contains(value) else {
        result(FlutterError(code: "bad_rate", message: "无效播放倍速", details: nil))
        return
      }
      speed = Float(value)
      activateIfReady()
    case "volume":
      guard let value = call.arguments as? Double, (0...1).contains(value) else {
        result(FlutterError(code: "bad_volume", message: "无效音量", details: nil))
        return
      }
      player.volume = Float(value)
    default:
      result(FlutterMethodNotImplemented)
      return
    }
    emit()
    result(nil)
  }

  private static func isLocal(_ url: URL) -> Bool {
    guard url.user == nil, url.password == nil, url.query == nil, url.fragment == nil else {
      return false
    }
    return (url.isFileURL && (url.host ?? "").isEmpty)
      || (url.scheme == "http" && url.host == "127.0.0.1" && url.port != nil)
  }

  private func open(_ url: URL, epoch: Int, position: Double, duration: Double) {
    reset(deactivate: false)
    self.epoch = epoch
    startPosition = position > 0 ? position : nil
    minimumDuration = duration > 0 ? max(0, duration - max(5, duration * 0.05)) : 0
    let item = AVPlayerItem(url: url)
    player.replaceCurrentItem(with: item)
    itemObservations = [
      item.observe(\.status, options: [.initial, .new]) { [weak self, weak item] _, _ in
        DispatchQueue.main.async { if let item { self?.ready(item) } }
      },
      item.observe(\.duration, options: [.new]) { [weak self, weak item] _, _ in
        DispatchQueue.main.async { if let item { self?.ready(item) } }
      },
    ]
    itemNotifications.append(NotificationCenter.default.addObserver(
      forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main
    ) { [weak self, weak item] _ in
      guard let self, let item, self.player.currentItem === item else { return }
      self.completed = true
      self.wantsPlayback = false
      self.emit()
    })
    itemNotifications.append(NotificationCenter.default.addObserver(
      forName: .AVPlayerItemFailedToPlayToEndTime, object: item, queue: .main
    ) { [weak self, weak item] _ in
      guard let self, let item, self.player.currentItem === item else { return }
      self.fail("音频读取中断，请重试")
    })
    let timeout = DispatchWorkItem { [weak self, weak item] in
      guard let self, let item, self.player.currentItem === item else { return }
      self.fail("未能确认完整音频时长，请重试")
    }
    loadingTimeout = timeout
    DispatchQueue.main.asyncAfter(deadline: .now() + 35, execute: timeout)
  }

  private func ready(_ item: AVPlayerItem) {
    guard player.currentItem === item, !itemFailed else { return }
    if item.status == .failed {
      fail("载入音频失败")
      return
    }
    guard item.status == .readyToPlay else { return }
    let duration = seconds(item.duration)
    if minimumDuration > 0 && duration == 0 { return }
    loadingTimeout?.cancel()
    loadingTimeout = nil
    guard duration >= minimumDuration else {
      fail("音频时长短于章节时长，无法确认完整播放")
      return
    }
    if let startPosition {
      self.startPosition = nil
      seek(startPosition, item: item)
    } else {
      activateIfReady()
    }
    emit()
  }

  private func seek(_ seconds: Double, item: AVPlayerItem) {
    completed = false
    seeking = true
    motion += 1
    let revision = motion
    player.pause()
    let target = CMTime(seconds: seconds, preferredTimescale: 600)
    player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self, weak item] _ in
      DispatchQueue.main.async {
        guard let self, let item, self.player.currentItem === item, self.motion == revision else { return }
        self.seeking = false
        self.activateIfReady()
        self.emit()
      }
    }
  }

  private func activateIfReady(recheckSession: Bool = false) {
    guard wantsPlayback, !interrupted, !completed, !seeking, startPosition == nil,
          !itemFailed, loadingTimeout == nil, player.currentItem?.status == .readyToPlay else { return }
    do {
      if !ownsSession || recheckSession {
        let session = AVAudioSession.sharedInstance()
        if !ownsSession { try session.setCategory(.playback, mode: .spokenAudio) }
        try session.setActive(true)
        ownsSession = true
      }
      if recheckSession || player.rate != speed { player.playImmediately(atRate: speed) }
    } catch {
      // A busy route is retryable. Do not mark the current item as failed.
      wantsPlayback = false
      player.pause()
      releaseSession()
      emit(error: "无法启用音频输出，请重试")
    }
  }

  private func pause(deactivate: Bool, error: String? = nil) {
    wantsPlayback = false
    player.pause()
    if deactivate { releaseSession() }
    emit(error: error)
  }

  private func releaseSession() {
    guard ownsSession else { return }
    try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    ownsSession = false
  }

  private func reset(deactivate: Bool = true) {
    wantsPlayback = false
    player.pause()
    loadingTimeout?.cancel()
    loadingTimeout = nil
    itemObservations.removeAll()
    for token in itemNotifications { NotificationCenter.default.removeObserver(token) }
    itemNotifications.removeAll()
    player.replaceCurrentItem(with: nil)
    completed = false
    seeking = false
    itemFailed = false
    startPosition = nil
    motion += 1
    if deactivate { releaseSession() }
  }

  private func interruption(_ notice: Notification) {
    switch notice.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt {
    case AVAudioSession.InterruptionType.began.rawValue:
      interrupted = true
      ownsSession = false
      if #available(iOS 17, *),
         notice.userInfo?[AVAudioSessionInterruptionReasonKey] as? UInt
           == AVAudioSession.InterruptionReason.routeDisconnected.rawValue {
        // Don't resume on the speaker, even if an end notification arrives first.
        requiresManualPlay = true
        wantsPlayback = false
      }
      player.pause()
    case AVAudioSession.InterruptionType.ended.rawValue:
      guard interrupted else { return } // A newer play request already took over.
      interrupted = false
      let value = notice.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
      if !AVAudioSession.InterruptionOptions(rawValue: value).contains(.shouldResume) {
        requiresManualPlay = true
        wantsPlayback = false
      }
      activateIfReady()
    default:
      return
    }
    emit()
  }

  private func fail(_ message: String) {
    // Several AVPlayer callbacks can report the same failed item. Keep the
    // item stopped, but send the error only on the transition into failure.
    guard !itemFailed else { return }
    itemFailed = true
    loadingTimeout?.cancel()
    loadingTimeout = nil
    pause(deactivate: true, error: message)
  }

  private func seconds(_ time: CMTime) -> Double {
    let value = time.seconds
    return value.isFinite && value >= 0 ? value : 0
  }

  private func emit(error: String? = nil) {
    guard let event else { return }
    let playing = !seeking && !interrupted && !itemFailed
      && player.timeControlStatus == .playing && player.rate > 0
    let buffering = wantsPlayback && !interrupted && !playing && !itemFailed && !completed
    var state: [String: Any] = [
      "epoch": epoch,
      "playing": playing,
      "buffering": buffering,
      "completed": completed,
      "position": seconds(player.currentTime()),
      "duration": seconds(player.currentItem?.duration ?? .zero),
    ]
    if let error {
      state["error"] = error
      state["retryInPlace"] = !itemFailed
    }
    event(state)
  }
}
