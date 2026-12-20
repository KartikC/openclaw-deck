import SwiftUI

struct RecorderPulse: View {
  let trigger: UUID
  let opening: Bool
  var body: some View {
    Circle().strokeBorder(WadaPalette.salvia, lineWidth: 1.6)
      .keyframeAnimator(initialValue: 0.0, trigger: trigger) { ring, progress in
        ring.scaleEffect(opening ? 1 + 0.63 * progress : 1.52 - 0.52 * progress)
          .opacity(min(1, progress * 12) * (1 - progress))
      } keyframes: { _ in
        MoveKeyframe(0)
        CubicKeyframe(1, duration: 0.5)
      }
  }
}

// Keep the background black. Only the active recording ring carries light.
struct RecorderLight: View, Animatable {
  static let diameterRatio = 0.575
  var active: Double
  var level: Double
  var animatableData: AnimatablePair<Double, Double> {
    get { .init(active, level) }
    set {
      active = newValue.first
      level = newValue.second
    }
  }

  var body: some View {
    Canvas { context, size in
      let w = size.width
      let h = size.height
      let center = CGPoint(x: w / 2, y: h / 2)
      let blue = WadaPalette.salvia
      let power = 0.32 * active + 0.68 * level
      let r = min(w, h) * Self.diameterRatio / 2
      let radius = r * (1.09 + power * 0.37)
      if active > 0 {
        var rim = Path()
        for i in 0...120 {
          let a = Double(i) * .pi / 60
          let distance = radius + r * level * (0.095 * sin(3 * a + level) + 0.04 * cos(5 * a))
          let point = CGPoint(x: center.x + distance * cos(a), y: center.y + distance * sin(a))
          if i == 0 { rim.move(to: point) } else { rim.addLine(to: point) }
        }
        rim.closeSubpath()
        context.opacity = active
        context.fill(
          rim,
          with: .radialGradient(
            Gradient(colors: [
              .clear, blue.opacity(0.065 + power * 0.24),
            ]), center: center, startRadius: r, endRadius: radius))
        context.stroke(
          rim,
          with: .linearGradient(
            Gradient(colors: [
              blue, blue.opacity(0.64), blue, blue.opacity(0.72),
            ]), startPoint: .init(x: w * 0.2, y: h * 0.15),
            endPoint: .init(x: w * 0.8, y: h * 0.85)), lineWidth: 0.8 + 0.5 * level)
      }
    }
  }
}

struct RecorderPress: ButtonStyle {
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .scaleEffect(configuration.isPressed && !reduceMotion ? 0.975 : 1)
      .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: configuration.isPressed)
  }
}

struct RecordGlass: ViewModifier {
  let opaque: Bool
  @ViewBuilder func body(content: Content) -> some View {
    if #available(watchOS 26, *), !opaque {
      content
        .glassEffect(.clear.tint(WadaPalette.carmine.opacity(0.88)), in: Circle())
        .overlay {
          Circle().fill(
            RadialGradient(
              colors: [.clear, .black.opacity(0.16), .clear],
              center: .center, startRadius: 38, endRadius: 63))
          Circle().fill(
            RadialGradient(
              colors: [.white.opacity(0.29), .clear],
              center: UnitPoint(x: 0.32, y: 0.04), startRadius: 0, endRadius: 46))
          Circle().strokeBorder(
            LinearGradient(
              stops: [
                .init(color: .white.opacity(0.8), location: 0),
                .init(color: .white.opacity(0.05), location: 0.35),
                .init(color: .clear, location: 0.72),
                .init(color: .white.opacity(0.48), location: 1),
              ], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1.2)
        }
        .shadow(color: .black.opacity(0.5), radius: 5, y: 3)
    } else {
      content.background(WadaPalette.carmine, in: Circle())
    }
  }
}
