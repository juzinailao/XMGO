import AudioToolbox
import AVFoundation
import Flutter

final class IosFiles {
  private let work = DispatchQueue(label: "com.xmgo.player.files", qos: .utility)

  init(messenger: FlutterBinaryMessenger) {
    FlutterMethodChannel(name: "com.xmgo.player/files", binaryMessenger: messenger)
      .setMethodCallHandler { [weak self] call, result in
        guard let self else { result(FlutterMethodNotImplemented); return }
        self.handle(call, result: result)
      }
  }

  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let respond: FlutterResult = { value in DispatchQueue.main.async { result(value) } }
    switch call.method {
    case "availableBytes":
      guard let path = call.arguments as? String, let url = local(path) else {
        result(error("download_directory", "下载目录无效"))
        return
      }
      work.async {
        let values = try? url.resourceValues(forKeys: [
          .volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey,
        ])
        if let capacity = values?.volumeAvailableCapacityForImportantUsage {
          respond(capacity)
        } else if let capacity = values?.volumeAvailableCapacity {
          respond(capacity)
        } else {
          respond(self.error("disk_space_unavailable", "无法查询存储空间"))
        }
      }
    case "probe":
      guard let path = call.arguments as? String, let url = local(path) else {
        result(error("media_probe", "本机音频路径无效"))
        return
      }
      work.async {
        do { respond(try self.probe(url)) }
        catch { respond(self.error("media_probe", "无法识别本机音频")) }
      }
    case "encodeM4a":
      guard let args = call.arguments as? [String: Any],
            let source = args["source"] as? String, let input = local(source),
            let target = args["target"] as? String, let output = local(target),
            output.pathExtension.lowercased() == "m4a",
            let tags = args["tags"] as? [String: String] else {
        result(error("media_output", "音频处理路径无效"))
        return
      }
      work.async { self.encode(input, output: output, tags: tags, respond: respond) }
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func local(_ path: String) -> URL? {
    guard path.hasPrefix("/"), !path.contains("\0") else { return nil }
    let url = URL(fileURLWithPath: path).resolvingSymlinksInPath()
    let root = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
      .resolvingSymlinksInPath().path
    return url.path.hasPrefix(root + "/") ? url : nil
  }

  private func probe(_ url: URL) throws -> [String: Any] {
    var audio: AudioFileID?
    guard AudioFileOpenURL(url as CFURL, .readPermission, 0, &audio) == noErr, let audio else {
      throw CocoaError(.fileReadCorruptFile)
    }
    defer { AudioFileClose(audio) }
    var info = AudioStreamBasicDescription()
    var size = UInt32(MemoryLayout.size(ofValue: info))
    guard AudioFileGetProperty(audio, kAudioFilePropertyDataFormat, &size, &info) == noErr,
          info.mSampleRate > 0, info.mChannelsPerFrame > 0 else {
      throw CocoaError(.fileReadCorruptFile)
    }
    var type: AudioFileTypeID = 0
    size = UInt32(MemoryLayout.size(ofValue: type))
    guard AudioFileGetProperty(audio, kAudioFilePropertyFileFormat, &size, &type) == noErr else {
      throw CocoaError(.fileReadCorruptFile)
    }
    var duration = 0.0
    size = UInt32(MemoryLayout.size(ofValue: duration))
    guard AudioFileGetProperty(audio, kAudioFilePropertyEstimatedDuration, &size, &duration) == noErr,
          duration.isFinite, duration > 0 else { throw CocoaError(.fileReadCorruptFile) }
    let ext: String
    switch type {
    case kAudioFileMP3Type: ext = "mp3"
    case kAudioFileM4AType, kAudioFileMPEG4Type: ext = "m4a"
    case kAudioFileAAC_ADTSType: ext = "aac"
    case kAudioFileFLACType: ext = "flac"
    case kAudioFileWAVEType: ext = "wav"
    default: throw CocoaError(.fileReadUnknown)
    }
    return [
      "extension": ext,
      "format": ["format_name": ext, "duration": String(duration)],
      "streams": [[
        "codec_type": "audio",
        "codec_name": ext,
        "sample_rate": String(info.mSampleRate),
        "channels": Int(info.mChannelsPerFrame),
      ]],
    ]
  }

  private func encode(
    _ input: URL, output: URL, tags: [String: String], respond: @escaping FlutterResult
  ) {
    let asset = AVURLAsset(url: input)
    guard let export = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else {
      respond(error("media_format", "iOS 无法转码此音频"))
      return
    }
    export.outputFileType = .m4a
    export.outputURL = output
    let keys: [String: AVMetadataIdentifier] = [
      "title": .commonIdentifierTitle,
      "album": .commonIdentifierAlbumName,
      "artist": .commonIdentifierArtist,
      "description": .commonIdentifierDescription,
      "genre": .iTunesMetadataUserGenre,
    ]
    export.metadata = tags.compactMap { key, value in
      guard let identifier = keys[key], !value.isEmpty else { return nil }
      let item = AVMutableMetadataItem()
      item.identifier = identifier
      item.value = value as NSString
      return item
    }
    export.exportAsynchronously {
      if export.status == .completed {
        respond(nil)
      } else {
        respond(self.error("media_encode", "音频转码失败，已保留下载缓存"))
      }
    }
  }

  private func error(_ code: String, _ message: String) -> FlutterError {
    FlutterError(code: code, message: message, details: nil)
  }
}
