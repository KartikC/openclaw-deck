import Foundation

enum Tailnet {
  static func address(_ raw: String) throws -> URL {
    let input = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let parts = URLComponents(string: input), parts.scheme?.lowercased() == "https",
      let hostname = parts.host?.lowercased(), parts.percentEncodedHost?.lowercased() == hostname,
      hostname.range(
        of: #"^(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.){2}ts\.net$"#, options: .regularExpression)
        != nil,
      parts.user == nil, parts.password == nil, parts.fragment == nil, parts.query == nil,
      parts.path.isEmpty || parts.path == "/", (1...65535).contains(parts.port ?? 443),
      let url = parts.url
    else {
      throw LocalIssue.connection(
        "Use the full HTTPS address ending in .ts.net, including the port.")
    }
    return url
  }

  private final class NoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(
      _ session: URLSession, task: URLSessionTask,
      willPerformHTTPRedirection response: HTTPURLResponse,
      newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void
    ) {
      completionHandler(nil)
    }
  }
  private static let session: URLSession = {
    let config = URLSessionConfiguration.ephemeral
    config.httpShouldSetCookies = false
    config.urlCache = nil
    config.urlCredentialStorage = nil
    config.timeoutIntervalForRequest = 22
    config.timeoutIntervalForResource = 50
    return URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
  }()

  static func request(_ address: URL, _ key: UUID?, _ path: String, data: Data? = nil) async throws
    -> Data
  {
    let base = try Self.address(address.absoluteString)
    var request = URLRequest(url: base.appending(path: "v1/" + path))
    request.setValue("1", forHTTPHeaderField: "X-Deck-Client")
    if let key {
      request.setValue(key.uuidString.lowercased(), forHTTPHeaderField: "X-Deck-Notebook")
    }
    if let data {
      request.httpMethod = "POST"
      request.httpBody = data
      request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    }
    let (reply, response) = try await session.data(for: request)
    guard let http = response as? HTTPURLResponse, http.url == request.url else {
      throw LocalIssue.invalid
    }
    guard (200...299).contains(http.statusCode) else {
      switch http.statusCode {
      case 403: throw LocalIssue.connection("Check the Tailscale account on this iPhone.")
      case 409:
        throw LocalIssue.connection("Notebook or recording ID changed. Check the connection.")
      case 400, 413, 415:
        throw LocalIssue.rejected("Check the recording or note. The original is still here.")
      case 422:
        throw LocalIssue.rejected(
          "Voice input is off on the host. Reconnect after enabling Whisper.")
      case 429: throw LocalIssue.connection("Notebook busy. Retry in a little while.")
      default: throw LocalIssue.connection("The bridge returned HTTP \(http.statusCode).")
      }
    }
    let audio = path.hasSuffix("/audio")
    guard http.mimeType == (audio ? "audio/mp4" : "application/json"),
      reply.count <= (audio ? 1_200_000 : 200_000)
    else { throw LocalIssue.invalid }
    return reply
  }
}

struct Upload: Encodable {
  let id: UUID, bridge: UUID, when: String, source: String, voice: Bool
  let text: String?, audio: Data?, example: Bool?, parent: UUID?
  init(_ item: Entry) throws {
    id = item.id
    bridge = item.bridge
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    when = formatter.string(from: item.created)
    source = item.source
    voice = item.voiceRequested
    text = item.original
    parent = item.parent
    audio = item.recording ? try Data(contentsOf: Shelf.sound(item, reply: false)) : nil
    example = item.example ? true : nil
  }
}
struct Update: Decodable {
  let id: UUID
  let state: Phase
  let title: String?, answer: String?, transcript: String?, problem: String?
  let voice: Bool
  let deck: Example?
}

extension Notebook {
  func connect(_ raw: String) async throws {
    guard !loading else { return }
    loading = true
    defer { loading = false }
    let address = try Tailnet.address(raw)
    let data = try await Tailnet.request(address, nil, "info")
    let info = try JSONDecoder().decode(BridgeInfo.self, from: data)
    try join(
      Connection(
        info: info, address: address,
        wantsVoice: info.bridge == key ? (connection?.wantsVoice ?? true) : true))
    offline = false
    sync()
  }

  func setVoice(_ enabled: Bool) {
    guard var config = connection else { return }
    config.wantsVoice = enabled
    do { try join(config) } catch { issue = error.localizedDescription }
  }

  func sync(retry: UUID? = nil) {
    guard let host = connection?.address, let key, !loading else { return }
    if let retry, let entry = entries.first(where: { $0.id == retry }),
      entry.phase == .failed || entry.phase == .rejected, !activeTasks.contains(retry)
    {
      activeTasks.insert(retry)
      Task {
        defer { activeTasks.remove(retry) }
        await send(entry, to: host, retry: entry.phase == .failed)
      }
      return
    }
    // Serialize first uploads, including multiple notes saved while offline.
    // Poll already accepted items independently so a long answer can't
    // prevent the next recording from reaching the durable queue.
    let waiting = entries.reversed().filter { $0.phase == .saved && $0.bridge == key }
    if let next = waiting.first, !waiting.contains(where: { activeTasks.contains($0.id) }) {
      activeTasks.insert(next.id)
      Task {
        await send(next, to: host, retry: false)
        activeTasks.remove(next.id)
        if self.key == key && entries.first(where: { $0.id == next.id })?.phase != .saved
          && waiting.count > 1
        {
          sync()
        }
      }
    }
    for item in entries
    where item.phase.pending && item.phase != .saved && !activeTasks.contains(item.id) {
      activeTasks.insert(item.id)
      Task {
        defer { activeTasks.remove(item.id) }
        await send(item, to: host, retry: false)
      }
    }
  }

  private func send(_ item: Entry, to host: URL, retry: Bool) async {
    do {
      let path = "captures/" + item.id.uuidString.lowercased()
      let upload = item.phase == .saved || item.phase == .rejected
      var body: Data? = nil
      if upload { body = try JSONEncoder().encode(Upload(item)) }
      if retry { body = Data("{}".utf8) }
      let data = try await Tailnet.request(
        host, item.bridge, upload ? "captures" : path + (retry ? "/retry" : ""), data: body)
      guard key == item.bridge, host == connection?.address else { return }
      let response = try JSONDecoder().decode(Update.self, from: data)
      guard response.id == item.id, ![Phase.saved, .copied, .rejected].contains(response.state)
      else { throw LocalIssue.invalid }
      var next = item
      next.phase = response.state
      next.title = response.title
      next.answer = response.answer
      next.transcript = response.transcript
      next.problem = response.problem
      next.deck = response.deck
      if response.voice && item.voiceRequested {
        next.phase = .speaking
        try put(next)
        let bytes = try await Tailnet.request(host, item.bridge, path + "/audio")
        guard bytes.count > 256, bytes[4..<8] == Data("ftyp".utf8), key == item.bridge else {
          throw LocalIssue.invalid
        }
        try Shelf.save(bytes, at: Shelf.sound(item, reply: true))
        next.voice = true
        next.phase = response.state
      }
      try put(next)
      if next.phase != item.phase || response.voice != item.voice || next.answer != item.answer {
        link.send(next)
      }
      offline = false
      if lastStatus == "Waiting for the bridge" { lastStatus = nil }
    } catch {
      guard key == item.bridge, host == connection?.address else { return }
      if case LocalIssue.rejected(let reason) = error {
        var original = item
        original.phase = .rejected
        original.problem = reason
        do {
          try put(original)
          link.send(original)
        } catch { issue = error.localizedDescription }
        return
      }
      offline = true
      lastStatus = "Waiting for the bridge"
      if let e = error as? LocalIssue { issue = e.localizedDescription }
    }
  }
}
