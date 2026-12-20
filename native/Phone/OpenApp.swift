import SwiftUI

@main
struct OpenPhoneApp: App {
  @State private var book = Notebook.shared
  @Environment(\.scenePhase) private var phase
  var body: some Scene {
    WindowGroup {
      Home()
        .environment(book)
        .preferredColorScheme(.light)
        .tint(WadaPalette.carmine)
        .task {
          book.start()
          #if DEBUG && targetEnvironment(simulator)
            await testInput()
          #endif
        }
        .task(id: phase) {
          guard phase == .active else { return }
          book.link.refresh()
          while !Task.isCancelled {
            book.sync()
            let delay =
              book.offline ? 12 : (book.entries.contains(where: { $0.phase.pending }) ? 2 : 9)
            try? await Task.sleep(for: .seconds(delay))
          }
        }
    }
  }

  #if DEBUG && targetEnvironment(simulator)
    private func testInput() async {
      let args = ProcessInfo.processInfo.arguments
      do {
        if let i = args.firstIndex(of: "--test-connect"), args.indices.contains(i + 1) {
          try await book.connect(args[i + 1])
        }
        if args.contains("--test-santa") { try book.capture(example: true) }
        if args.contains("--test-offline") {
          try book.capture(text: "Remember that the blue envelope is on the shelf.")
        }
        if args.contains("--test-note") {
          try book.capture(
            text: "The parcel is behind the red door. Please remember that for this conversation.")
        }
        if args.contains("--test-followup") {
          try book.capture(
            text: "Where is my parcel? Text only.",
            parent: book.entries.first(where: { $0.ready })?.id)
        }
        if let i = args.firstIndex(of: "--test-audio"), args.indices.contains(i + 1),
          ["w1", "w2", "w3", "w4"].contains(args[i + 1]),
          let url = Bundle.main.url(forResource: args[i + 1], withExtension: "m4a")
        {
          try book.capture(audio: Data(contentsOf: url))
        }
      } catch { book.issue = error.localizedDescription }
    }
  #endif
}

enum Sheet: String, Identifiable {
  case setup, write, notebook
  var id: Self { self }
}

struct Home: View {
  @Environment(Notebook.self) private var book
  @State private var sheet: Sheet?
  @State private var showingExample = false
  @State private var sampleIndex = 0
  @State private var expandedExample: UUID?
  @State private var replying: Entry?
  private let bundled = Example.santa

  private var deck: Example? {
    if showingExample || book.entries.isEmpty { return bundled }
    if expandedExample == book.current?.id { return book.current?.deck }
    return nil
  }

  var body: some View {
    ZStack {
      LinearGradient(
        colors: [WadaPalette.mist, Color(red: 0.94, green: 0.96, blue: 0.99)],
        startPoint: .topLeading, endPoint: .bottomTrailing
      )
      .ignoresSafeArea()
      if let deck, !deck.results.isEmpty {
        exampleHand(deck)
      } else if let item = book.current,
        let index = book.entries.firstIndex(where: { $0.id == item.id })
      {
        DuoHand(entries: book.entries, index: index, select: { book.selection = $0.id }) { entry in
          AnswerFace(
            entry: entry,
            reply: {
              replying = entry
              sheet = .write
            },
            openDeck: {
              sampleIndex = 0
              expandedExample = entry.id
            })
        }
        .id(book.key)
        .padding(.top, 54)
      }
      VStack(spacing: 8) {
        header
        Spacer()
        if let issue = book.issue {
          Button {
            book.issue = nil
          } label: {
            Label(issue, systemImage: "xmark.circle.fill")
              .font(.footnote.weight(.semibold)).multilineTextAlignment(.leading)
              .padding(12).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
          }.padding(.horizontal, 18)
        }
        controls
      }
      if book.mic.recording || book.mic.preparing {
        RecordingSurface()
          .transition(.opacity)
      }
    }
    .foregroundStyle(DeckStyle.ink)
    .sheet(item: $sheet) { section in
      switch section {
      case .setup: SetupView()
      case .notebook: Archive(showingExample: $showingExample)
      case .write: Writer(parent: replying)
      }
    }
    .onChange(of: book.selection) { _, id in
      showingExample = false
      expandedExample = book.entries.first(where: { $0.id == id && $0.deck != nil })?.id
      sampleIndex = 0
    }
    .onChange(of: book.current?.deck != nil) { _, available in
      if available {
        expandedExample = book.current?.id
        sampleIndex = 0
      }
    }
    .onAppear {
      #if DEBUG && targetEnvironment(simulator)
        let args = ProcessInfo.processInfo.arguments
        if args.contains("--example") { showingExample = true }
        if args.contains("--setup") { sheet = .setup }
        if args.contains("--archive") { sheet = .notebook }
        if args.contains("--watch-reply") {
          book.selection = book.entries.first(where: { $0.onWatch })?.id
        }
      #endif
    }
  }

  @ViewBuilder private func exampleHand(_ data: Example) -> some View {
    let gifts = data.results.map { Gift(gift: $0.gift, place: $0.place, sources: $0.sources) }
    let sources = data.captures.mapValues { note in
      let formatter = ISO8601DateFormatter()
      let stamp = formatter.date(from: note.time)
      return GiftDeck.Note(
        time: stamp?.formatted(date: .omitted, time: .shortened) ?? note.time, text: note.text)
    }
    DuoHand(
      entries: gifts, index: min(sampleIndex, gifts.count - 1),
      select: { card in
        if let i = gifts.firstIndex(where: { $0.id == card.id }) { sampleIndex = i }
      }
    ) { item in
      GiftFace(item: item, captures: sources)
    }.id(expandedExample)
      .padding(.top, 54)
  }

  private var header: some View {
    HStack(spacing: 13) {
      Button {
        showingExample = false
        expandedExample = nil
        book.selection = book.entries.first?.id
      } label: {
        ViewThatFits(in: .horizontal) {
          Text(book.displayName).fixedSize(horizontal: true, vertical: false)
          Text("Deck")
        }.fontWeight(.semibold).foregroundStyle(WadaPalette.carmine)
          .padding(.vertical, 6).overlay(alignment: .bottom) {
            Capsule().fill(WadaPalette.carmine).frame(height: 2)
          }
      }
      .accessibilityLabel(book.displayName + " home")
      Button("Notebook") { sheet = .notebook }
      Spacer(minLength: 0)
      if let deck, !deck.results.isEmpty, book.entries.isEmpty || showingExample {
        Label("Example", systemImage: "gift").font(.footnote.weight(.medium))
          .foregroundStyle(.secondary).accessibilityIdentifier("example.label")
      } else if expandedExample != nil {
        Button("Back to answer") { expandedExample = nil }
      } else if book.offline {
        Button {
          book.sync()
        } label: {
          Label("Offline", systemImage: "icloud.slash")
        }.font(.footnote)
      }
      Spacer(minLength: 0)
      if !book.entries.isEmpty {
        Button {
          showingExample.toggle()
          sampleIndex = 0
          expandedExample = nil
        } label: {
          Image(systemName: "gift")
        }
        .accessibilityLabel("Example gifts")
      }
      Button {
        sheet = .setup
      } label: {
        if book.key == nil {
          Label("Connect", systemImage: "link").fontWeight(.semibold).foregroundStyle(
            WadaPalette.carmine)
        } else {
          Image(systemName: "gearshape").font(.title3)
        }
      }.accessibilityLabel("OpenClaw connection").accessibilityIdentifier("connect")
    }
    .font(.subheadline).lineLimit(1).minimumScaleFactor(0.77)
    .padding(.horizontal, 22).padding(.top, 8)
    .frame(height: 55)
  }

  private var count: Int { deck?.results.count ?? book.entries.count }
  private var position: Int {
    if deck != nil { return min(sampleIndex, max(0, count - 1)) }
    return book.entries.firstIndex(where: { $0.id == book.selection }) ?? 0
  }

  private func step(_ shift: Int) {
    guard count > 1 else { return }
    let index = (position + shift + count) % count
    if deck != nil { sampleIndex = index } else { book.selection = book.entries[index].id }
  }

  private var controls: some View {
    HStack(spacing: 10) {
      if count > 1 {
        HStack(spacing: 0) {
          Button {
            step(-1)
          } label: {
            Image(systemName: "chevron.left").frame(width: 34, height: 46)
          }
          .accessibilityLabel("Previous card")
          Text("\(position+1) / \(count)").monospacedDigit().font(.footnote)
          Button {
            step(1)
          } label: {
            Image(systemName: "chevron.right").frame(width: 34, height: 46)
          }
          .accessibilityLabel("Next card")
        }.glassPill()
      }
      Spacer(minLength: 4)
      Button {
        replying = nil
        sheet = book.key == nil ? .setup : .write
      } label: {
        Image(systemName: "square.and.pencil").font(.title3).frame(width: 50, height: 50)
          .glassPill()
      }.accessibilityLabel("Write").accessibilityIdentifier("write")
      if book.connection?.info.speech != false {
        Button {
          if book.key == nil {
            sheet = .setup
          } else {
            showingExample = false
            Task { await book.toggleRecording() }
          }
        } label: {
          HStack(spacing: 7) {
            RecordStopGlyph(recording: false, size: 17)
            Text("Record").fontWeight(.semibold)
          }
          .foregroundStyle(.white)
          .padding(.horizontal, 19).frame(height: 53)
          .background(WadaPalette.carmine, in: Capsule())
          .shadow(color: WadaPalette.carmine.opacity(0.2), radius: 8, y: 4)
        }.accessibilityIdentifier("record")
      }
    }
    .buttonStyle(.plain)
    .padding(.horizontal, 18).padding(.bottom, 14)
  }
}

extension View {
  @ViewBuilder func glassPill() -> some View {
    if #available(iOS 26, *) {
      self.glassEffect(.regular, in: Capsule())
    } else {
      self.background(.regularMaterial, in: Capsule())
    }
  }
}

struct AnswerFace: View {
  let entry: Entry
  let reply: () -> Void
  let openDeck: () -> Void
  @Environment(Notebook.self) private var book
  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      HStack {
        Label(
          entry.onWatch ? "Watch" : (entry.example ? "Gift notes" : "iPhone"),
          systemImage: entry.onWatch ? "applewatch" : (entry.example ? "gift.fill" : "iphone")
        )
        .foregroundStyle(WadaPalette.carmine).fontWeight(.medium)
        Spacer()
        Text(entry.created, style: .time).monospacedDigit()
      }.font(.subheadline)
      if let parent = entry.parent, let earlier = book.entries.first(where: { $0.id == parent }) {
        Button {
          book.selection = earlier.id
        } label: {
          Label(earlier.summary, systemImage: "arrowshape.turn.up.left").lineLimit(1).font(
            .footnote)
        }
      }
      if let title = entry.title {
        Text(title).font(.system(.largeTitle, design: .serif, weight: .semibold))
      }
      Text(entry.words).font(.system(entry.ready ? .body : .title2, design: .serif))
        .textSelection(.enabled).foregroundStyle(entry.ready ? .secondary : .primary)
        .fixedSize(horizontal: false, vertical: true)
      if entry.recording {
        control(reply: false)
      }
      if let answer = entry.answer {
        Divider()
        Text(answer).font(.body).lineSpacing(4).fixedSize(horizontal: false, vertical: true)
          .textSelection(.enabled)
        if entry.deck != nil {
          Button("See the three cards", systemImage: "rectangle.stack.fill", action: openDeck)
        }
      }
      if let problem = entry.problem { Text(problem).font(.callout).foregroundStyle(.secondary) }
      if entry.phase == .failed || entry.phase == .rejected {
        Button("Try again", systemImage: "arrow.clockwise") { book.sync(retry: entry.id) }
      } else if entry.phase.pending {
        HStack(spacing: 10) {
          if !book.offline && entry.phase != .saved { ProgressView().controlSize(.small) }
          Text(book.offline ? "Saved here. Waiting for the bridge." : entry.phase.label)
        }.font(.subheadline).foregroundStyle(.secondary)
      }
      if entry.ready {
        HStack(spacing: 18) {
          if entry.voice { control(reply: true) }
          Button("Reply", systemImage: "arrowshape.turn.up.left.fill", action: reply)
        }.buttonStyle(.bordered)
      }
      if entry.voice, book.player.current == Shelf.sound(entry, reply: true) {
        ProgressView(value: book.player.position, total: max(0.1, book.player.length)).tint(
          WadaPalette.salvia)
      }
    }.padding(.bottom, 72)
  }

  func control(reply: Bool) -> some View {
    let playing = book.player.current == Shelf.sound(entry, reply: reply)
    return Button(
      playing ? "Stop" : (reply ? "Listen" : "Original"),
      systemImage: playing ? "stop.fill" : "play.fill"
    ) {
      book.play(entry, reply: reply)
    }
  }
}

struct RecordingSurface: View {
  @Environment(Notebook.self) private var book
  @Environment(\.accessibilityReduceMotion) var reduced
  var body: some View {
    GeometryReader { g in
      let radius = min(g.size.width, g.size.height) * 0.34
      let level = reduced ? 0.22 : book.mic.level
      ZStack {
        DeckStyle.paper.ignoresSafeArea()
        ForEach(0..<4, id: \.self) { i in
          Circle().stroke(WadaPalette.carmine.opacity(0.23 - 0.046 * Double(i)), lineWidth: 1.4)
            .scaleEffect(1 + CGFloat(i) * 0.065 + level * 0.12)
            .frame(width: radius * 2, height: radius * 2)
        }
        Circle().fill(
          RadialGradient(
            colors: [.white, WadaPalette.carmine.opacity(0.12 + level * 0.35)],
            center: .center, startRadius: radius * 0.51, endRadius: radius)
        )
        .overlay { Circle().strokeBorder(WadaPalette.carmine, lineWidth: 2 + level * 5) }
        .frame(width: radius * 2, height: radius * 2)
        VStack(spacing: 16) {
          Image(systemName: "waveform").font(.largeTitle)
          Text(book.mic.recording ? "Recording" : "Starting…").font(.system(.title, design: .serif))
          if let date = book.mic.draft?.began {
            Text(date, style: .timer).monospacedDigit().frame(width: 70)
          }
        }.foregroundStyle(WadaPalette.carmine)
        VStack {
          Spacer()
          HStack {
            Spacer()
            Button {
              Task { await book.toggleRecording() }
            } label: {
              HStack(spacing: 8) {
                RecordStopGlyph(recording: true, size: 17)
                Text("Finish").fontWeight(.semibold)
              }
              .foregroundStyle(.white).padding(.horizontal, 21).frame(height: 53)
              .background(WadaPalette.carmine, in: Capsule())
            }.disabled(!book.mic.recording).accessibilityIdentifier("finish")
          }
        }.padding(.horizontal, 18).padding(.bottom, 14)
      }.animation(reduced ? nil : .linear(duration: 0.1), value: level)
    }
  }
}
