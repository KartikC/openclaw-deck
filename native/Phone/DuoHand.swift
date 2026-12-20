import SwiftUI

/// The selected card and its neighbors share one continuous deck position.
/// The focus card owns vertical scrolling. The hand follows horizontal travel.
struct DuoHand<Entry: Identifiable, Preview: View>: View {
  let entries: [Entry]
  let index: Int
  let select: (Entry) -> Void
  @ViewBuilder let preview: (Entry) -> Preview

  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.dynamicTypeSize) private var typeSize
  @GestureState private var tracking = false
  @State private var drag: CGFloat = 0
  @State private var spread = false

  @State private var anchor: Int?

  private func align(to target: Int) {
    let current = anchor ?? index
    let count = entries.count
    var delta = target - ((current % count + count) % count)
    if delta > count / 2 { delta -= count }
    if delta < -count / 2 { delta += count }
    // Section jumps do not travel through unrelated notebook entries.
    if abs(delta) > 1 {
      anchor = target
    } else {
      withAnimation(settle) { anchor = current + delta }
    }
  }

  private func neighbor(_ delta: Int) -> Int {
    (index + entries.count + delta) % entries.count
  }

  private func turn(_ delta: Int) {
    guard entries.count > 1 else { return }
    anchor = (anchor ?? index) + delta
    select(entries[neighbor(delta)])
  }

  private var settle: Animation? {
    reduceMotion ? nil : .smooth(duration: 0.34)
  }

  private func swipe(reach: CGFloat) -> some Gesture {
    DragGesture(minimumDistance: 10)
      .updating($tracking) { _, active, _ in active = true }
      .onChanged { value in
        let d = value.translation
        guard !reduceMotion, entries.count > 1,
          drag != 0 || abs(d.width) > abs(d.height) * 1.3
        else { return }
        if drag == 0 { UISelectionFeedbackGenerator().prepare() }
        let next = CardTurn.travel(x: d.width, reach: reach, count: entries.count)
        if abs(next) >= 1.5 && Int(next.rounded()) != Int(drag.rounded()) {
          UISelectionFeedbackGenerator().selectionChanged()
        }
        drag = next
      }
      .onEnded { value in
        let d = value.translation
        let step = CardTurn.turns(
          x: d.width, y: d.height, projectedX: value.predictedEndTranslation.width,
          reach: reach, count: entries.count)
        withAnimation(settle) {
          drag = 0
          if step != 0 && (entries.count != 2 || entries.indices.contains(index + step)) {
            turn(step)
          }
        }
      }
  }

  var body: some View {
    GeometryReader { proxy in
      let size = proxy.size
      let single = entries.count == 1 || typeSize > .xxLarge || size.width < 750
      let readingWidth = min(580, max(312, size.width * 0.435))
      let width = single ? max(1, min(580, size.width - 44)) : readingWidth * 1.15
      // Leave real paper behind both glass thumb controls. The last
      // action can still scroll all the way above the home indicator.
      let height = max(1, size.height + 148)
      // Leave the outside shoulders visible as the paper widens.
      let reach = max(1, min(size.width * 0.29, (size.width - width) / 2 - 8))
      DuoFan(
        entries: entries, index: index, width: width, height: height, reach: reach,
        single: single, spread: spread, reduceMotion: reduceMotion,
        cursor: CGFloat(anchor ?? index) - (single ? 0 : drag),
        dragging: drag != 0,
        turn: { delta in
          withAnimation(settle) { turn(delta) }
        }, preview: preview
      )
      .frame(width: size.width, height: size.height)
      .contentShape(Rectangle())
      .simultaneousGesture(swipe(reach: reach))
      .onChange(of: tracking) { _, active in
        if !active && drag != 0 { withAnimation(settle) { drag = 0 } }
      }
      .onChange(of: index) { _, target in align(to: target) }
      .onChange(of: entries.count) { anchor = index }
      .onAppear {
        anchor = index
        withAnimation(reduceMotion ? nil : .spring(duration: 0.54, bounce: 0.105)) { spread = true }
      }
    }
  }
}

/// Interpolate the deck coordinate itself. Taps, drags, reversals and the
/// settling animation all use exactly the same geometry and stacking order.
private struct DuoFan<Entry: Identifiable, Preview: View>: View, Animatable {
  let entries: [Entry]
  let index: Int
  let width, height, reach: CGFloat
  let single, spread, reduceMotion: Bool
  var cursor: CGFloat
  let dragging: Bool
  let turn: (Int) -> Void
  let preview: (Entry) -> Preview

  var animatableData: CGFloat {
    get { cursor }
    set { cursor = newValue }
  }

  private var sheets: [Entry] {
    if single { return [entries[index]] }
    let count = entries.count
    let start = Int(cursor.rounded()) - min(3, count / 2)
    return (0..<min(7, count)).map { entries[((start + $0) % count + count) % count] }
  }

  private func distance(_ offset: Int) -> CGFloat {
    if entries.count == 2 {
      return CGFloat((offset % 2 + 2) % 2) - min(1, max(0, cursor))
    }
    let count = CGFloat(entries.count)
    let d = CGFloat(offset) - cursor
    return d - count * (d / count).rounded(.toNearestOrEven)
  }

  var body: some View {
    ZStack {
      if !single {
        ForEach([-1, 1], id: \.self) { sign in
          foldedEdges(sign)
        }
      }
      ForEach(Array(sheets.enumerated()), id: \.element.id) { offset, item in
        let front = item.id == entries[index].id
        let start = Int(cursor.rounded()) - min(3, entries.count / 2)
        let slot = single ? 0 : distance(start + offset)
        let left = slot < 0
        let depth = min(1, abs(slot))
        let rear = abs(slot) > 1
        let position = travel(slot)
        // The top anchor makes the lower corners swing inward.
        // Ease both sheets through upright and tip their feet apart
        // before exchanging depth, including during a reversed drag.
        let crossing = sin(.pi * depth)
        let tilt = reduceMotion ? 0 : position * (9 - 10 * crossing * crossing)
        // Keep the same scroll view, typesetting and media on
        // this sheet throughout the turn, including underlaps.
        ScrollView {
          preview(item)
            .padding(22)
            .padding(.bottom, 110)
            .frame(width: width, alignment: .leading)
        }
        .frame(width: width, height: height)
        .accessibilityIdentifier(front ? "duoPreview" : "duoPaper")
        .accessibilityHidden(!front)
        .allowsHitTesting(front)
        .overlay(alignment: left ? .leading : .trailing) {
          if !front && !rear {
            Button {
              turn(left ? -1 : 1)
            } label: {
              Color.clear.frame(width: min(reach * 0.85, width))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(left ? "Previous card" : "Next card")
            .accessibilityIdentifier(left ? "duoLeft" : "duoRight")
          }
        }
        .disabled(dragging)
        .clipShape(DeckStyle.readingCardShape)
        .background {
          DeckStyle.readingCardShape.fill(DeckStyle.paper)
            .overlay {
              DeckStyle.readingCardShape.fill(WadaPalette.salvia.opacity(0.015 + 0.085 * depth))
            }
            .overlay { DeckStyle.readingCardShape.strokeBorder(.white, lineWidth: 1) }
            .shadow(
              color: DeckStyle.ink.opacity(0.15 - 0.06 * depth), radius: 20 - 8 * depth, y: 9
            )
            .allowsHitTesting(false)
        }
        .rotationEffect(.degrees(spread ? tilt : 0), anchor: .top)
        .offset(
          x: spread ? reach * position : 0,
          y: spread ? 86 + 76 * depth * depth - 4 * min(1, max(0, abs(slot) - 1)) : 122
        )
        .scaleEffect(spread ? 1 : 0.92)
        .zIndex(-Double(abs(slot)))
        .transition(.identity)
      }
    }
  }

  // Separate the two leading sheets by a little over one paper width
  // before their order changes. Rear sheets fold under the exposed sides.
  private func travel(_ slot: CGFloat) -> CGFloat {
    let s = abs(slot)
    let sign: CGFloat = slot < 0 ? -1 : 1
    if s <= 1 {
      let clearance = max(0, (width + 16) / reach - 1) / 2
      return slot + sign * clearance * 4 * s * (1 - s)
    }
    // The outer sheet swings past the edge before slipping under
    // its successor. The same curve in reverse draws it out again.
    // Small hands have less room before the sheet wraps behind.
    let end = min(3, CGFloat(entries.count) / 2)
    let fold = min(2, end - 0.5)
    let tucked = min(1, max(0, (end - s) / (end - fold)))
    let phase = min(1, (s - 1) / min(1, end - 1))
    let swing = 0.34 * sin(.pi * phase)
    return sign * (tucked * (1 + min(1, s - 1) * 5 / reach) + swing)
  }

  private func foldedEdges(_ sign: Int) -> some View {
    let count = min(6, max(0, entries.count - 3 + (sign < 0 ? 1 : 0)) / 2)
    return ForEach(0..<count, id: \.self) { i in
      // Stable, independent registration offsets for each pile.
      // Re-rendering during a drag must never reshuffle these edges.
      let step = CGFloat(i + 2)
      let seed = Double(i + (sign < 0 ? 1 : 13))
      let dx = 2.4 * sin(seed * 3.71)
      let dy = 2.8 * cos(seed * 5.23)
      let angle = Double(sign) * (9 + 0.32 * Double(step)) + 1.15 * sin(seed * 2.13)
      DeckStyle.readingCardShape.fill(DeckStyle.paper)
        .overlay {
          DeckStyle.readingCardShape.strokeBorder(DeckStyle.ink.opacity(0.16), lineWidth: 0.7)
        }
        .frame(width: width, height: height)
        .rotationEffect(.degrees(spread && !reduceMotion ? angle : 0), anchor: .top)
        .offset(
          x: spread ? CGFloat(sign) * (reach + 5.5 * step) + dx : 0,
          y: spread ? 162 - 4.2 * step + dy : 122
        )
        .zIndex(-10 - Double(i))
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
  }
}
