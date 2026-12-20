import AVFoundation
import Foundation
import Observation

@MainActor @Observable
final class Microphone: NSObject, AVAudioRecorderDelegate {
  struct Draft {
    let key: UUID, id: UUID, began: Date, parent: UUID?, url: URL
  }
  var draft: Draft?
  var recording: Bool { draft != nil }
  var preparing = false
  var level = 0.0
  @ObservationIgnored private var recorder: AVAudioRecorder?
  @ObservationIgnored private var meter: Task<Void, Never>?
  @ObservationIgnored private var finishHandler: (() -> Void)?
  private var peak = -160.0

  func begin(key: UUID, parent: UUID?, ended: @escaping () -> Void) async throws {
    guard !preparing && !recording else { return }
    preparing = true
    defer { preparing = false }
    guard await AVAudioApplication.requestRecordPermission() else { throw LocalIssue.noMic }
    let id = UUID()
    let url = Shelf.file(id, key: key, ext: "draft.m4a")
    try FileManager.default.createDirectory(
      at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    let session = AVAudioSession.sharedInstance()
    try session.setCategory(.record, mode: .default, policy: .default, options: [])
    try session.setActive(true)
    do {
      let next = try AVAudioRecorder(
        url: url,
        settings: [
          AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 24000,
          AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 64000,
          AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue,
        ])
      next.delegate = self
      next.isMeteringEnabled = true
      guard next.record(forDuration: 60) else { throw LocalIssue.audio }
      recorder = next
      peak = -160
      draft = Draft(key: key, id: id, began: Date(), parent: parent, url: url)
      finishHandler = ended
      meter = Task { @MainActor [weak self] in
        while !Task.isCancelled, let self, self.recorder === next {
          next.updateMeters()
          let power = Double(next.averagePower(forChannel: 0))
          peak = max(peak, Double(next.peakPower(forChannel: 0)))
          let normalized = min(1, max(0, (power + 54) / 44))
          level += (normalized - level) * (normalized > level ? 0.74 : 0.34)
          try? await Task.sleep(for: .milliseconds(85))
        }
      }
    } catch {
      try? session.setActive(false, options: .notifyOthersOnDeactivation)
      throw error
    }
  }

  func finish() throws -> Draft {
    guard let draft, let recorder else { throw LocalIssue.audio }
    meter?.cancel()
    finishHandler = nil
    recorder.delegate = nil
    recorder.stop()
    self.recorder = nil
    self.draft = nil
    level = 0
    try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    let file = try AVAudioFile(forReading: draft.url)
    guard Double(file.length) / file.fileFormat.sampleRate > 0.5, peak > -55 else {
      try? FileManager.default.removeItem(at: draft.url)
      throw LocalIssue.silent
    }
    return draft
  }

  nonisolated func audioRecorderDidFinishRecording(
    _ recorder: AVAudioRecorder, successfully flag: Bool
  ) {
    let id = ObjectIdentifier(recorder)
    Task { @MainActor in
      if let active = self.recorder, ObjectIdentifier(active) == id { self.finishHandler?() }
    }
  }
  nonisolated func audioRecorderEncodeErrorDidOccur(_ recorder: AVAudioRecorder, error: Error?) {
    audioRecorderDidFinishRecording(recorder, successfully: false)
  }
}

@MainActor @Observable
final class Player: NSObject, AVAudioPlayerDelegate {
  var current: URL?
  var preparing = false
  var position = 0.0
  var length = 0.0
  @ObservationIgnored private var audio: AVAudioPlayer?
  @ObservationIgnored private var meter: Task<Void, Never>?
  private var generation = UUID()

  func stop() {
    generation = UUID()
    meter?.cancel()
    audio?.stop()
    if current != nil {
      try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
    audio = nil
    current = nil
    position = 0
  }

  func play(_ url: URL) async throws {
    guard !preparing else { return }
    stop()
    let token = generation
    preparing = true
    defer { preparing = false }
    let session = AVAudioSession.sharedInstance()
    try session.setCategory(.playback, mode: .default, policy: .default, options: [])
    do {
      #if os(watchOS)
        guard try await session.activate(options: []) else { throw LocalIssue.audio }
      #else
        try session.setActive(true)
      #endif
      guard token == generation else {
        try? session.setActive(false, options: .notifyOthersOnDeactivation)
        return
      }
      let player = try AVAudioPlayer(contentsOf: url)
      player.delegate = self
      guard player.play() else { throw LocalIssue.audio }
      audio = player
      current = url
      length = player.duration
      meter = Task { @MainActor [weak self] in
        while !Task.isCancelled, let self, self.current == url {
          position = player.currentTime
          try? await Task.sleep(for: .milliseconds(240))
        }
      }
    } catch {
      try? session.setActive(false, options: .notifyOthersOnDeactivation)
      throw error
    }
  }

  nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
    let id = ObjectIdentifier(player)
    Task { @MainActor in
      if let active = self.audio, ObjectIdentifier(active) == id { self.stop() }
    }
  }
  nonisolated func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
    audioPlayerDidFinishPlaying(player, successfully: false)
  }
}
