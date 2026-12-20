import SwiftUI
import WatchKit

@main
struct OpenWatchApp: App {
  @State private var book = Notebook.shared
  @State private var page = 0
  @Environment(\.scenePhase) private var phase
  var body: some Scene {
    WindowGroup {
      TabView(selection: $page) {
        History(replies: false).tag(-1)
        RecordPage().tag(0)
        History(replies: true).tag(1)
      }
      .tabViewStyle(.page(indexDisplayMode: .always))
      .environment(book)
      .onChange(of: phase) { _, value in if value == .active { book.link.refresh() } }
      .task(id: phase) {
        guard phase == .active else { return }
        while !Task.isCancelled {
          try? await Task.sleep(for: .seconds(10))
          if Task.isCancelled { return }
          if book.entries.contains(where: { $0.phase == .saved }) {
            book.link.refresh()
          } else {
            book.link.requestMissing()
          }
        }
      }
      .task {
        book.start()
        #if DEBUG && targetEnvironment(simulator)
          let args = ProcessInfo.processInfo.arguments
          if args.contains("--replies") || args.contains("--detail") { page = 1 }
          if args.contains("--originals") { page = -1 }
          if args.contains("--test-santa") {
            for _ in 0..<90 where book.key == nil { try? await Task.sleep(for: .milliseconds(300)) }
            if let url = Bundle.main.url(forResource: "w4", withExtension: "m4a") {
              do { try book.capture(audio: Data(contentsOf: url)) } catch {
                book.issue = error.localizedDescription
              }
            }
          }
        #endif
      }
    }
  }
}

private struct RecordPage: View {
  @Environment(Notebook.self) private var book
  @Environment(\.isLuminanceReduced) private var dimmed
  @Environment(\.accessibilityReduceTransparency) private var opaque
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.scenePhase) private var phase
  @State private var recentlySaved = false
  private var isRecording: Bool { book.mic.recording }
  private var animated: Bool { !reduceMotion && !dimmed && phase == .active }
  private var status: String? {
    if let issue = book.issue { return issue }
    if book.key == nil { return "Connect on iPhone" }
    if book.connection?.info.speech == false { return "Voice input is off" }
    if recentlySaved { return book.lastStatus }
    return nil
  }

  var body: some View {
    GeometryReader { geo in
      let size = min(geo.size.width, geo.size.height)
      let diameter = size * RecorderLight.diameterRatio
      let strength = book.mic.level
      ZStack {
        Color.black
        RecorderLight(active: isRecording ? 1 : 0, level: animated && isRecording ? strength : 0)
          .frame(width: geo.size.width, height: geo.size.height)
          .animation(animated ? .linear(duration: 0.12) : nil, value: strength)
          .animation(animated ? .easeInOut(duration: 0.34) : nil, value: isRecording)
          .opacity(dimmed ? 0.24 : opaque ? 0.5 : 1)
          .allowsHitTesting(false).accessibilityHidden(true)
        if animated {
          RecorderPulse(trigger: book.lastSignal, opening: isRecording)
            .frame(width: diameter, height: diameter)
            .allowsHitTesting(false).accessibilityHidden(true)
        }
        Button {
          Task { await book.toggleRecording() }
        } label: {
          RoundedRectangle(
            cornerRadius: diameter * (isRecording ? 0.035 : 0.175), style: .continuous
          )
          .fill(.white).frame(width: diameter * 0.35, height: diameter * 0.35)
          .scaleEffect(isRecording ? 0.8 : 1)
          .animation(reduceMotion ? nil : .smooth(duration: 0.32), value: isRecording)
          .frame(width: diameter, height: diameter)
          .contentShape(Circle())
          .modifier(RecordGlass(opaque: opaque))
          .scaleEffect(animated && isRecording ? 1 + strength * 0.035 : 1)
          .animation(animated ? .easeOut(duration: 0.14) : nil, value: strength)
        }
        .buttonStyle(RecorderPress())
        .opacity(dimmed ? 0.6 : 1)
        .disabled(book.mic.preparing || book.key == nil || book.connection?.info.speech == false)
        .accessibilityLabel(isRecording ? "Stop and save" : "Record")
        .accessibilityIdentifier("watch.record")
        if !isRecording, let status {
          HStack(spacing: 4) {
            if recentlySaved && book.issue == nil { Image(systemName: "checkmark") }
            Text(status)
          }
          .font(.footnote.weight(.medium)).multilineTextAlignment(.center)
          .minimumScaleFactor(0.7).lineLimit(2)
          .frame(maxWidth: geo.size.width * 0.9)
          .offset(y: diameter / 2 + 20)
        }
      }.frame(width: geo.size.width, height: geo.size.height).clipped()
    }.ignoresSafeArea()
      .task(id: book.lastSaved) {
        guard book.lastSaved != nil else { return }
        recentlySaved = true
        try? await Task.sleep(for: .seconds(6))
        if !Task.isCancelled { recentlySaved = false }
      }
  }
}

private struct History: View {
  let replies: Bool
  @State private var path = [UUID]()
  @Environment(Notebook.self) private var book
  var body: some View {
    NavigationStack(path: $path) {
      let recent = replies ? Array(book.entries.prefix(3)) : book.entries
      List {
        if recent.isEmpty {
          Text(replies ? "No replies yet" : "No recordings yet").foregroundStyle(.secondary)
        }
        ForEach(recent) { entry in
          NavigationLink(value: entry.id) {
            VStack(alignment: .leading, spacing: 4) {
              Text(
                replies && !entry.ready
                  ? entry.phase.label : (replies ? entry.summary : entry.words)
              ).lineLimit(2)
              HStack {
                Image(
                  systemName: replies ? (entry.voice ? "waveform" : "text.alignleft") : "mic.fill")
                Text(entry.created, style: .time)
                if !replies && !entry.ready { Text(entry.phase.label) }
              }.font(.caption2).foregroundStyle(WadaPalette.salvia)
            }
          }
        }
        Button("Sync with iPhone", systemImage: "arrow.triangle.2.circlepath") {
          book.link.refresh()
        }
        if !replies {
          Section {
            Link("By @sathaxe", destination: DeckAbout.creator)
              .accessibilityLabel("Kartik Sathappan, @sathaxe on X")
          } header: {
            Text(book.displayName)
          }
        }
      }
      .navigationTitle(replies ? "Replies" : "Recordings")
      #if DEBUG && targetEnvironment(simulator)
        .task {
          if replies, ProcessInfo.processInfo.arguments.contains("--detail"),
            let entry = book.entries.first
          {
            path = [entry.id]
          }
        }
      #endif
      .navigationDestination(for: UUID.self) { id in
        if let item = book.entries.first(where: { $0.id == id }) {
          ScrollView {
            VStack(alignment: .leading, spacing: 6) {
              let playing = book.player.current == Shelf.sound(item, reply: replies)
              if !replies || item.voice {
                Button {
                  book.play(item, reply: replies)
                } label: {
                  Label(
                    playing ? "Stop" : "Listen", systemImage: playing ? "stop.fill" : "play.fill"
                  )
                  .font(.callout.weight(.medium))
                  .frame(maxWidth: .infinity, minHeight: 36)
                  .foregroundStyle(WadaPalette.salvia)
                  .background(WadaPalette.salvia.opacity(0.22), in: Capsule())
                  .padding(.vertical, 2)
                  .contentShape(Rectangle())
                }.buttonStyle(.plain)
              }
              if playing {
                ProgressView(value: book.player.position, total: max(0.1, book.player.length))
                  .tint(WadaPalette.salvia)
                HStack {
                  Text(
                    Duration.seconds(book.player.position).formatted(.time(pattern: .minuteSecond)))
                  Spacer()
                  Text(
                    Duration.seconds(book.player.length).formatted(.time(pattern: .minuteSecond)))
                }.monospacedDigit().font(.caption2)
              }
              Text(replies ? (item.answer ?? item.phase.label) : item.words)
                .font(.footnote).frame(maxWidth: .infinity, alignment: .leading).fixedSize(
                  horizontal: false, vertical: true)
              if let problem = item.problem {
                Text(problem).font(.footnote).foregroundStyle(.secondary)
              } else if replies && !item.ready && item.phase == .failed {
                Text("Retry in the iPhone app.").font(.footnote).foregroundStyle(.secondary)
              } else if item.ready && item.phase != .done {
                Text(item.phase.label).font(.footnote).foregroundStyle(.secondary)
              }
              if let issue = book.issue { Text(issue).font(.footnote) }
            }.padding(.horizontal, 3).padding(.bottom, 20)
          }.navigationTitle(replies ? "Reply" : "Original")
        }
      }
    }
  }
}
