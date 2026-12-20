import SwiftUI

struct RecordStopGlyph: View {
  let recording: Bool
  let size: CGFloat

  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    RoundedRectangle(cornerRadius: recording ? size * 0.1 : size / 2, style: .circular)
      .fill(.foreground)
      .frame(width: size, height: size)
      .scaleEffect(recording ? 0.8 : 1)
      .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: recording)
      .accessibilityHidden(true)
  }
}
