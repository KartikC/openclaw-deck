import Foundation
import WatchConnectivity

// Live messages travel in pieces small enough for WatchConnectivity. On a real
// pair, file transfer also works while the other side is out of reach.
private struct Piece: Codable {
  let id: UUID
  let index: Int
  let count: Int
  let bytes: Data
}

@MainActor
final class Courier: NSObject, WCSessionDelegate {
  private weak var book: Notebook?
  private var parts: [UUID: (saved: Date, blocks: [Data])] = [:]
  private var sending = Set<UUID>()
  private var again = Set<UUID>()
  private var pulling = Set<UUID>()
  private var active: WCSession? {
    guard WCSession.isSupported(), WCSession.default.activationState == .activated else {
      return nil
    }
    return .default
  }

  func start(_ book: Notebook) {
    self.book = book
    guard WCSession.isSupported() else { return }
    WCSession.default.delegate = self
    WCSession.default.activate()
  }

  func shareSettings() {
    #if os(iOS)
      guard let active, active.isPaired, active.isWatchAppInstalled, var config = book?.connection
      else { return }
      config.address = nil
      if let payload = try? JSONEncoder().encode(config) {
        try? active.updateApplicationContext(["notebook": payload])
      }
    #endif
  }

  func refresh() {
    guard let active, let book else { return }
    #if os(iOS)
      shareSettings()
      for entry in book.entries.filter({ $0.onWatch }).prefix(3) { send(entry) }
    #else
      if let payload = active.receivedApplicationContext["notebook"] as? Data { configure(payload) }
      for entry in book.entries.reversed() where entry.phase == .saved { send(entry) }
      requestMissing()
    #endif
  }

  private func configure(_ data: Data) {
    #if os(watchOS)
      do {
        let next = try JSONDecoder().decode(Connection.self, from: data)
        if next.address == nil, next != book?.connection { try book?.join(next) }
      } catch { book?.issue = error.localizedDescription }
    #endif
  }

  func send(_ item: Entry) {
    guard item.onWatch, let active, item.bridge == book?.key else { return }
    if sending.contains(item.id) {
      again.insert(item.id)
      return
    }
    var note = item
    #if os(iOS)
      if note.phase == .saved { note.phase = .copied }
      let url = item.voice ? Shelf.sound(item, reply: true) : nil
    #else
      guard item.phase == .saved else { return }
      let url: URL? = Shelf.sound(item, reply: false)
    #endif
    do {
      let file = try url.map { try Data(contentsOf: $0) }
      let bytes = try JSONEncoder().encode(Packet(entry: note, data: file))
      if !active.isReachable {
        try background(note, bytes)
        return
      }
      sending.insert(item.id)
      Task {
        defer {
          sending.remove(item.id)
          if again.remove(item.id) != nil,
            let latest = book?.entries.first(where: { $0.id == item.id })
          {
            send(latest)
          }
        }
        do {
          #if os(iOS)
            if note.voice {
              // Send the text at once. The Watch pulls the prepared
              // audio in small pieces and can restart after a disconnect.
              var text = note
              text.voice = false
              text.phase = .speaking
              try await sendNow(JSONEncoder().encode(Packet(entry: text, data: nil)), via: active)
            } else {
              try await sendNow(bytes, via: active)
            }
          #else
            try await sendNow(bytes, via: active)
          #endif
        } catch { try? background(note, bytes) }
      }
    } catch { book?.issue = "Couldn’t prepare the transfer." }
  }

  #if os(watchOS)
    func requestMissing() {
      guard let active, active.isReachable, let book else { return }
      for item in book.entries.filter({ $0.phase.pending && $0.phase != .saved }).reversed().prefix(
        3)
      {
        if pulling.contains(item.id) { continue }
        pulling.insert(item.id)
        Task { @MainActor in
          defer { pulling.remove(item.id) }
          do {
            var file = Data()
            while active.isReachable && file.count < 1_200_000 && book.key == item.bridge {
              let query: [String: Any] = [
                "entry": item.id.uuidString, "notebook": item.bridge.uuidString,
                "offset": file.count,
              ]
              let result: [String: Any] = try await withCheckedThrowingContinuation {
                continuation in
                active.sendMessage(
                  query, replyHandler: { continuation.resume(returning: $0) },
                  errorHandler: { continuation.resume(throwing: $0) })
              }
              guard let header = result["item"] as? Data else { return }
              let fresh = try JSONDecoder().decode(Entry.self, from: header)
              guard item.sameCapture(as: fresh) else { return }
              if fresh.voice {
                if file.isEmpty {
                  var partial = fresh
                  partial.voice = false
                  partial.phase = .speaking
                  try book.receive(Packet(entry: partial, data: nil))
                }
                guard let part = result["bytes"] as? Data, !part.isEmpty, part.count <= 30_000
                else { return }
                file.append(part)
                if result["more"] as? Bool == true { continue }
              }
              try book.receive(Packet(entry: fresh, data: fresh.voice ? file : nil))
              return
            }
          } catch { return }  // Foreground sync retries missed pieces.
        }
      }
    }
  #endif

  private func background(_ entry: Entry, _ bytes: Data) throws {
    #if !targetEnvironment(simulator)
      guard let active else { return }
      let nonce = entry.id.uuidString + "-" + entry.phase.rawValue
      guard
        !active.outstandingFileTransfers.contains(where: {
          $0.file.metadata?["key"] as? String == nonce
        })
      else { return }
      let url = Shelf.file(entry.id, key: entry.bridge, ext: entry.phase.rawValue + ".transfer")
      try Shelf.save(bytes, at: url)
      active.transferFile(url, metadata: ["key": nonce])
    #endif
  }

  private func sendNow(_ data: Data, via session: WCSession) async throws {
    let key = UUID()
    let stride = 28_000
    let count = (data.count + stride - 1) / stride
    for i in 0..<count {
      let portion = data.subdata(in: (i * stride)..<min(data.count, (i + 1) * stride))
      let blob = try JSONEncoder().encode(Piece(id: key, index: i, count: count, bytes: portion))
      let ack: Data = try await withCheckedThrowingContinuation { continuation in
        session.sendMessageData(
          blob, replyHandler: { continuation.resume(returning: $0) },
          errorHandler: { continuation.resume(throwing: $0) })
      }
      guard ack == Data([1]) else { throw LocalIssue.invalid }
    }
  }

  private func accept(_ bytes: Data) throws {
    guard let book, bytes.count <= 2_000_000 else { throw LocalIssue.invalid }
    try book.receive(JSONDecoder().decode(Packet.self, from: bytes))
  }

  private func append(_ piece: Piece) throws {
    parts = parts.filter { Date().timeIntervalSince($0.value.saved) < 120 }
    guard piece.count > 0, piece.count <= 72, piece.bytes.count <= 28_000, piece.index >= 0,
      piece.index < piece.count, parts.count < 12 || parts[piece.id] != nil
    else { throw LocalIssue.invalid }
    var blocks = parts[piece.id]?.blocks ?? []
    guard blocks.count == piece.index else { throw LocalIssue.invalid }
    blocks.append(piece.bytes)
    if blocks.count == piece.count {
      parts[piece.id] = nil
      try accept(Data(blocks.joined()))
    } else {
      parts[piece.id] = (Date(), blocks)
    }
  }

  nonisolated func session(
    _ session: WCSession, didReceiveMessageData messageData: Data,
    replyHandler: @escaping (Data) -> Void
  ) {
    Task { @MainActor in
      do {
        try append(JSONDecoder().decode(Piece.self, from: messageData))
        replyHandler(Data([1]))
      } catch { replyHandler(Data([0])) }
    }
  }
  nonisolated func session(_ session: WCSession, didReceive file: WCSessionFile) {
    guard let data = try? Data(contentsOf: file.fileURL) else { return }
    Task { @MainActor in
      do { try accept(data) } catch { book?.issue = "Check the paired notebook." }
    }
  }
  nonisolated func session(
    _ session: WCSession, didFinish fileTransfer: WCSessionFileTransfer, error: Error?
  ) {
    let url = fileTransfer.file.fileURL
    if url.pathExtension == "transfer", url.path.hasPrefix(Shelf.base.path + "/") {
      try? FileManager.default.removeItem(at: url)
    }
  }
  nonisolated func session(
    _ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]
  ) {
    if let data = applicationContext["notebook"] as? Data {
      Task { @MainActor in
        configure(data)
        refresh()
      }
    }
  }
  nonisolated func session(
    _ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState,
    error: Error?
  ) {
    Task { @MainActor in refresh() }
  }
  nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
    if session.isReachable { Task { @MainActor in refresh() } }
  }
  #if os(iOS)
    nonisolated func session(
      _ session: WCSession, didReceiveMessage message: [String: Any],
      replyHandler: @escaping ([String: Any]) -> Void
    ) {
      guard let key = message["notebook"] as? String, let id = message["entry"] as? String,
        let offset = message["offset"] as? Int, offset >= 0
      else {
        replyHandler([:])
        return
      }
      Task { @MainActor in
        guard let book, book.key?.uuidString == key,
          var item = book.entries.first(where: { $0.onWatch && $0.id.uuidString == id })
        else {
          replyHandler([:])
          return
        }
        do {
          if item.phase == .saved { item.phase = .copied }
          var response: [String: Any] = ["item": try JSONEncoder().encode(item)]
          if item.voice {
            let bytes = try Data(contentsOf: Shelf.sound(item, reply: true))
            guard offset < bytes.count else {
              replyHandler([:])
              return
            }
            let end = min(bytes.count, offset + 28_000)
            response["bytes"] = bytes.subdata(in: offset..<end)
            response["more"] = end < bytes.count
          }
          replyHandler(response)
          if item.phase.pending { book.sync() }
        } catch { replyHandler([:]) }
      }
    }
    nonisolated func sessionWatchStateDidChange(_ session: WCSession) {
      Task { @MainActor in refresh() }
    }
    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}
    nonisolated func sessionDidDeactivate(_ session: WCSession) { session.activate() }
  #endif
}
