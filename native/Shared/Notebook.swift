import Foundation
import SwiftUI

enum WadaPalette {
  static let salvia = Color(red: 150 / 255, green: 191 / 255, blue: 230 / 255)
  static let carmine = Color(red: 161 / 255, green: 11 / 255, blue: 43 / 255)
  static let mist = Color(red: 237 / 255, green: 244 / 255, blue: 243 / 255)
}

enum DeckAbout {
  static let creator = URL(string: "https://x.com/sathaxe")!
  static let source = URL(string: "https://github.com/KartikC/openclaw-deck/tree/main/native")!
}

enum DeckStyle {
  static let paper = Color(red: 252 / 255, green: 253 / 255, blue: 253 / 255)
  static let ink = Color(red: 40 / 255, green: 46 / 255, blue: 45 / 255)
  static let readingCardShape = RoundedRectangle(cornerRadius: 24, style: .continuous)
}

struct BridgeInfo: Codable, Equatable {
  let version: Int
  let deckName: String?
  let bridge: UUID
  let speech: Bool
  let voice: Bool
}

struct Connection: Codable, Equatable {
  var info: BridgeInfo
  var address: URL?  // The watch only needs a notebook ID and capabilities.
  var wantsVoice: Bool
}

struct Example: Codable {
  struct Recording: Codable {
    let time: String
    let text: String
  }
  struct Card: Codable {
    let gift: String
    let place: String
    let sources: [String]
  }
  let captures: [String: Recording]
  let results: [Card]
  static var santa: Example? {
    guard let url = Bundle.main.url(forResource: "Santa", withExtension: "json"),
      let data = try? Data(contentsOf: url)
    else { return nil }
    return try? JSONDecoder().decode(Self.self, from: data)
  }
}

enum Phase: String, Codable {
  case saved, copied, queued, working, speaking, done, failed, rejected
  var label: String {
    switch self {
    case .saved: return "Saved here"
    case .copied: return "On iPhone"
    case .queued: return "Sent"
    case .working: return "Thinking"
    case .speaking: return "Preparing audio"
    case .done: return "Ready"
    case .failed, .rejected: return "Needs attention"
    }
  }
  var pending: Bool { self != .done && self != .failed && self != .rejected }
  var rank: Int {
    switch self {
    case .saved: 0
    case .copied: 1
    case .queued: 2
    case .working: 3
    case .speaking: 4
    case .failed, .rejected: 5
    case .done: 6
    }
  }
}

struct Entry: Codable, Identifiable {
  let id: UUID
  let bridge: UUID
  let created: Date
  let source: String
  let original: String?
  let recording: Bool
  let example: Bool
  let voiceRequested: Bool
  let parent: UUID?
  var phase: Phase = .saved
  var transcript: String?
  var title: String?
  var answer: String?
  var problem: String?
  var voice = false
  var deck: Example?
  var summary: String { title ?? original ?? (example ? "Where’s the train?" : "Voice note") }
  var words: String {
    transcript ?? original ?? (example ? "Santa and Alice’s four recordings" : "Voice note")
  }
  var onWatch: Bool { source == "watch" }
  var dateLabel: String { created.formatted(date: .abbreviated, time: .shortened) }
  var ready: Bool { answer != nil }
  func sameCapture(as other: Entry) -> Bool {
    id == other.id && bridge == other.bridge && source == other.source
      && abs(created.timeIntervalSince(other.created)) < 0.001 && original == other.original
      && recording == other.recording && example == other.example && parent == other.parent
      && voiceRequested == other.voiceRequested
  }
}

struct Packet: Codable {
  let entry: Entry
  let data: Data?
}

enum Shelf {
  static var base: URL {
    URL.applicationSupportDirectory.appendingPathComponent("Deck", isDirectory: true)
  }
  static func folder(_ key: UUID) -> URL {
    base.appendingPathComponent(key.uuidString, isDirectory: true)
  }
  static func file(_ id: UUID, key: UUID, ext: String) -> URL {
    folder(key).appendingPathComponent(id.uuidString + "." + ext)
  }
  static func sound(_ item: Entry, reply: Bool) -> URL {
    file(item.id, key: item.bridge, ext: reply ? "reply.m4a" : "m4a")
  }
  static func save(_ data: Data, at url: URL) throws {
    try FileManager.default.createDirectory(
      at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try data.write(
      to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
  }
  static func store(_ entry: Entry) throws {
    try save(JSONEncoder().encode(entry), at: file(entry.id, key: entry.bridge, ext: "json"))
  }
  static func read(_ key: UUID) throws -> [Entry] {
    let directory = folder(key)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let files = try FileManager.default.contentsOfDirectory(
      at: directory, includingPropertiesForKeys: nil)
    return try files.filter { $0.pathExtension == "json" }.map { url in
      let item = try JSONDecoder().decode(Entry.self, from: Data(contentsOf: url))
      guard
        item.bridge == key && item.id.uuidString == url.deletingPathExtension().lastPathComponent
      else { throw LocalIssue.invalid }
      return item
    }.sorted { $0.created > $1.created }
  }
}

enum LocalIssue: LocalizedError {
  case invalid, disconnected, audio, wrongHost, noMic, silent
  case connection(String)
  case rejected(String)
  var errorDescription: String? {
    switch self {
    case .invalid: "This item couldn’t be read."
    case .disconnected: "Connect on iPhone first."
    case .audio: "Check the audio route and try again."
    case .wrongHost: "This belongs to a different notebook."
    case .noMic: "Allow microphone access in Settings."
    case .silent: "No speech detected."
    case .connection(let s), .rejected(let s): s
    }
  }
}

@MainActor @Observable
final class Notebook {
  static let shared = Notebook()
  var displayName: String {
    if let title = connection?.info.deckName, !title.isEmpty && title.count <= 50 { return title }
    return Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "Deck"
  }
  var connection: Connection?
  var entries: [Entry] = []
  var selection: UUID?
  var issue: String?
  var lastSaved: UUID?
  var lastSignal = UUID()
  var loading = false
  var link = Courier()
  let mic = Microphone()
  let player = Player()
  var lastStatus: String?
  var canSpeak: Bool { connection?.info.voice == true && connection?.wantsVoice == true }
  var key: UUID? { connection?.info.bridge }
  var current: Entry? { entries.first(where: { $0.id == selection }) ?? entries.first }
  var connectionURL: URL { Shelf.base.appendingPathComponent("connection.plist") }
  #if os(iOS)
    @ObservationIgnored var activeTasks = Set<UUID>()
    var offline = false
  #endif

  func start() {
    if let data = try? Data(contentsOf: connectionURL) {
      do {
        try join(PropertyListDecoder().decode(Connection.self, from: data), persist: false)
      } catch { issue = error.localizedDescription }
    }
    link.start(self)
  }

  func join(_ next: Connection, persist: Bool = true) throws {
    guard next.info.version == 1 else { throw LocalIssue.invalid }
    let changed = next.info.bridge != key
    if changed && (mic.recording || mic.preparing) {
      throw LocalIssue.connection("Finish the current recording first.")
    }
    let saved = changed ? try Shelf.read(next.info.bridge) : entries
    if persist { try Shelf.save(PropertyListEncoder().encode(next), at: connectionURL) }
    if changed {
      player.stop()
      selection = saved.first?.id
      lastSaved = nil
      entries = saved
      #if os(iOS)
        offline = false
      #endif
    }
    connection = next
    issue = nil
    #if os(iOS)
      if persist { link.shareSettings() }
    #endif
  }

  func put(_ entry: Entry) throws {
    guard entry.bridge == key else { throw LocalIssue.wrongHost }
    if let old = entries.first(where: { $0.id == entry.id }), !old.sameCapture(as: entry) {
      throw LocalIssue.invalid
    }
    try Shelf.store(entry)
    if let index = entries.firstIndex(where: { $0.id == entry.id }) {
      entries[index] = entry
    } else {
      entries.append(entry)
      entries.sort { $0.created > $1.created }
    }
  }

  @discardableResult
  func capture(
    text: String? = nil, audio: Data? = nil, example: Bool = false,
    parent: UUID? = nil, id: UUID = UUID(), date: Date = Date()
  ) throws -> Entry {
    guard let connection else { throw LocalIssue.disconnected }
    if let text,
      text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        || text.unicodeScalars.count > 5000 || text.utf8.contains(0)
    {
      throw LocalIssue.invalid
    }
    guard [text != nil, audio != nil, example].filter({ $0 }).count == 1 else {
      throw LocalIssue.invalid
    }
    #if os(watchOS)
      let source = "watch"
    #else
      let source = "phone"
    #endif
    let item = Entry(
      id: id, bridge: connection.info.bridge, created: date, source: source, original: text,
      recording: audio != nil, example: example, voiceRequested: canSpeak, parent: parent)
    guard !entries.contains(where: { $0.id == id }) else { throw LocalIssue.invalid }
    if let audio {
      guard audio.count <= 1_200_000 && audio.count > 256 else { throw LocalIssue.invalid }
      try Shelf.save(audio, at: Shelf.sound(item, reply: false))
    }
    try put(item)
    confirm(item)
    return item
  }

  func confirm(_ item: Entry) {
    selection = item.id
    lastSaved = item.id
    lastSignal = UUID()
    issue = nil
    #if os(watchOS)
      lastStatus = "Saved on Watch"
      link.send(item)
    #else
      sync()
    #endif
  }

  func toggleRecording(parent: UUID? = nil) async {
    do {
      if mic.recording {
        try finishRecording()
      } else {
        guard let connection else { throw LocalIssue.disconnected }
        guard connection.info.speech else {
          throw LocalIssue.connection("This host accepts typed notes.")
        }
        issue = nil
        lastStatus = nil
        guard !player.preparing else {
          throw LocalIssue.connection("Finish choosing an audio output first.")
        }
        player.stop()
        try await mic.begin(key: connection.info.bridge, parent: parent) { [weak self] in
          do { try self?.finishRecording() } catch { self?.issue = error.localizedDescription }
        }
        lastSignal = UUID()
      }
    } catch { issue = error.localizedDescription }
  }

  private func finishRecording() throws {
    let draft = try mic.finish()
    guard draft.key == key else { throw LocalIssue.wrongHost }
    let data = try Data(contentsOf: draft.url)
    try capture(audio: data, parent: draft.parent, id: draft.id, date: draft.began)
    try? FileManager.default.removeItem(at: draft.url)
  }

  func play(_ entry: Entry, reply: Bool = true) {
    guard !mic.recording && !mic.preparing && entry.bridge == key else { return }
    let url = Shelf.sound(entry, reply: reply)
    if player.current == url {
      player.stop()
      return
    }
    Task {
      do { try await player.play(url) } catch { issue = error.localizedDescription }
    }
  }

  func receive(_ packet: Packet) throws {
    let item = packet.entry
    guard item.bridge == key, item.onWatch, item.recording, !item.example, item.original == nil,
      item.parent == nil, packet.data?.count ?? 0 <= 1_200_000
    else { throw LocalIssue.invalid }
    let old = entries.first { $0.id == item.id }
    if let old, !old.sameCapture(as: item) { throw LocalIssue.invalid }
    #if os(iOS)
      if let old {
        guard try Data(contentsOf: Shelf.sound(old, reply: false)) == packet.data else {
          throw LocalIssue.invalid
        }
        link.send(old)
        return
      }
      guard let bytes = packet.data, bytes.count > 256, item.phase == .saved, !item.ready else {
        throw LocalIssue.invalid
      }
      try Shelf.save(bytes, at: Shelf.sound(item, reply: false))
      try put(item)
      selection = item.id
      link.send(item)
      sync()
    #else
      guard let old,
        old.phase.rank <= item.phase.rank || old.phase == .failed || old.phase == .rejected
      else { return }
      if item.voice {
        guard let audio = packet.data else { throw LocalIssue.invalid }
        try Shelf.save(audio, at: Shelf.sound(item, reply: true))
      }
      try put(item)
      if item.id == lastSaved { lastStatus = item.phase.label }
      if item.phase == .speaking { link.requestMissing() }
    #endif
  }
}
