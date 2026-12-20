import SwiftUI

struct SetupView: View {
  @Environment(Notebook.self) private var book
  @Environment(\.dismiss) private var dismiss
  @State private var host = ""
  @State private var note: String?
  @State private var error: String?
  @State private var showingConfirmation = false
  var body: some View {
    NavigationStack {
      Form {
        Section {
          TextField("https://host.example.ts.net:15443", text: $host)
            .textInputAutocapitalization(.never).autocorrectionDisabled()
            .keyboardType(.URL).textContentType(.URL).accessibilityLabel("Bridge address")
            .accessibilityIdentifier("host")
          Button {
            if let active = book.connection?.address, active.absoluteString != host {
              showingConfirmation = true
            } else {
              connect()
            }
          } label: {
            HStack {
              Label(book.connection == nil ? "Connect" : "Check connection", systemImage: "link")
              Spacer()
              if book.loading { ProgressView() }
            }
          }.disabled(book.loading || host.isEmpty).accessibilityIdentifier("verify")
          if let error { Text(error).foregroundStyle(WadaPalette.carmine) }
          if let note {
            Label(note, systemImage: "checkmark.circle.fill").foregroundStyle(.secondary)
          }
        } header: {
          Text("Your OpenClaw")
        } footer: {
          Text(
            "Use the HTTPS address from your bridge. Connect Tailscale on the iPhone with the account the host allows. New notes go to that host."
          )
        }
        if let current = book.connection {
          Section("Recordings") {
            LabeledContent("Voice input", value: current.info.speech ? "Whisper" : "Off")
            if current.info.voice {
              Toggle(
                "Prepare audio replies",
                isOn: Binding(get: { book.canSpeak }, set: { book.setVoice($0) })
              )
              .tint(WadaPalette.carmine)
              Text(
                "The host makes audio after each answer. Tap Listen to play it. Say “text only” to skip it for one reply."
              ).font(.footnote).foregroundStyle(.secondary)
            }
            Button("Sync with Watch", systemImage: "applewatch") {
              book.link.refresh()
              book.sync()
            }
          }
          Section {
            Button("Try Santa’s notes", systemImage: "gift.fill") {
              do {
                try book.capture(example: true)
                dismiss()
              } catch { self.error = error.localizedDescription }
            }.accessibilityIdentifier("liveExample")
          } footer: {
            Text(
              current.info.speech
                ? "Your host transcribes the four included voice clips, then runs four turns with your model. Provider charges may apply."
                : "Your host uses the four included transcripts for a fresh OpenClaw run. Provider charges may apply."
            )
          }
        }
        Section {
          Link("Host setup and source", destination: DeckAbout.source)
        } footer: {
          Text(
            "Recordings stay on the device and the host. The host sends text to the model configured in OpenClaw. Use this sample on a trusted, single-user machine."
          )
        }
        Section("About Deck") {
          Link(destination: DeckAbout.creator) {
            HStack {
              Text("Made by Kartik Sathappan")
                .foregroundStyle(.primary)
              Spacer()
              Text("@sathaxe").foregroundStyle(WadaPalette.carmine)
              Image(systemName: "arrow.up.right").font(.caption)
            }
          }.accessibilityLabel("Kartik Sathappan, @sathaxe on X")
        }
      }
      .navigationTitle(book.displayName)
      .navigationBarTitleDisplayMode(.inline)
      .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
      .onAppear { host = book.connection?.address?.absoluteString ?? "" }
      .confirmationDialog(
        "Switch notebooks?", isPresented: $showingConfirmation, titleVisibility: .visible
      ) {
        Button("Connect to this host") { connect() }
        Button("Cancel", role: .cancel) {}
      } message: {
        Text(
          "Old notes stay with their original notebook. New captures will go to the address above.")
      }
    }
  }
  private func connect() {
    error = nil
    note = nil
    Task {
      do {
        try await book.connect(host)
        note = "Connected to your bridge"
      } catch { self.error = error.localizedDescription }
    }
  }
}

struct Writer: View {
  let parent: Entry?
  @Environment(Notebook.self) private var book
  @Environment(\.dismiss) private var dismiss
  @FocusState private var focused: Bool
  @State private var text = ""
  @State private var error: String?
  private var valid: Bool {
    !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      && text.unicodeScalars.count <= 5000 && !text.utf8.contains(0)
  }
  var body: some View {
    NavigationStack {
      VStack(alignment: .leading, spacing: 16) {
        if let parent {
          Label(parent.summary, systemImage: "arrowshape.turn.up.left").lineLimit(2)
            .foregroundStyle(.secondary)
        }
        TextEditor(text: $text)
          .font(.system(.title3, design: .serif)).focused($focused)
          .accessibilityLabel("Note or question").accessibilityIdentifier("note.body")
        if let error { Text(error).foregroundStyle(WadaPalette.carmine) }
        if text.unicodeScalars.count > 4500 {
          Text("\(text.unicodeScalars.count) / 5000").font(.footnote).monospacedDigit()
        }
      }.padding(20)
        .navigationTitle(parent == nil ? "Write" : "Reply")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
          ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
          ToolbarItem(placement: .confirmationAction) {
            Button("Send") {
              do {
                guard parent == nil || parent?.bridge == book.key else {
                  throw LocalIssue.wrongHost
                }
                try book.capture(text: text, parent: parent?.id)
                dismiss()
              } catch { self.error = error.localizedDescription }
            }.disabled(!valid).accessibilityIdentifier("note.send")
          }
        }.onAppear { focused = true }
    }
  }
}

struct Archive: View {
  @Binding var showingExample: Bool
  @Environment(Notebook.self) private var book
  @Environment(\.dismiss) private var dismiss
  @State private var term = ""
  private var items: [Entry] {
    book.entries.filter {
      term.isEmpty
        || [$0.words, $0.title ?? "", $0.answer ?? ""].joined(separator: " ")
          .localizedCaseInsensitiveContains(term)
    }
  }
  var body: some View {
    NavigationStack {
      ScrollView {
        if term.isEmpty {
          Button {
            showingExample = true
            dismiss()
          } label: {
            HStack {
              Image("toy-train").resizable().scaledToFit().frame(width: 78, height: 55)
              VStack(alignment: .leading) {
                Text("Where’s the train?").font(.headline)
                Text("Open the example cards").font(.subheadline).foregroundStyle(.secondary)
              }
              Spacer()
              Image(systemName: "chevron.right")
            }.padding(.horizontal, 16).padding(.vertical, 8).background(
              .white, in: DeckStyle.readingCardShape)
          }.buttonStyle(.plain)
        }
        LazyVGrid(
          columns: [GridItem(.adaptive(minimum: 156, maximum: 310), spacing: 14)], spacing: 14
        ) {
          ForEach(items) { entry in
            Button {
              showingExample = false
              book.selection = entry.id
              dismiss()
            } label: {
              VStack(alignment: .leading, spacing: 10) {
                HStack {
                  Image(systemName: entry.onWatch ? "applewatch" : "iphone")
                  Text(entry.created, style: .time).font(.caption)
                  Spacer()
                  if entry.voice { Image(systemName: "waveform") }
                }.foregroundStyle(WadaPalette.carmine)
                Text(entry.summary).font(.system(.headline, design: .serif)).lineLimit(3)
                Text(entry.answer ?? entry.phase.label).font(.footnote).lineLimit(4)
                  .foregroundStyle(.secondary)
                Spacer(minLength: 0)
              }.padding(16).frame(maxWidth: .infinity, minHeight: 188, alignment: .topLeading)
                .background(DeckStyle.paper, in: RoundedRectangle(cornerRadius: 17))
            }.buttonStyle(.plain)
          }
        }
        if items.isEmpty && !term.isEmpty { ContentUnavailableView.search(text: term) }
      }.padding(.horizontal, 14).background(WadaPalette.mist)
        .navigationTitle("Notebook").searchable(text: $term, prompt: "Search notes and replies")
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
    }
  }
}
