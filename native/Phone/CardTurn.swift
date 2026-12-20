/// A short sideways flick advances one card. A
/// reversal, incidental drift during reading, or a tap keeps the hand still.
public enum CardTurn {
  public static func step(x: Double, y: Double, projectedX: Double) -> Int {
    guard abs(x) > 24, abs(x) > 1.3 * abs(y),
      projectedX.sign == x.sign, abs(x) > 68 || abs(projectedX) > 125
    else { return 0 }
    return x < 0 ? 1 : -1
  }

  // Keep the familiar first turn, then shorten the travel per sheet.
  public static func travel(x: Double, reach: Double, count: Int) -> Double {
    let distance = abs(x) / max(1, reach)
    let extra = max(0, distance - 1)
    let position = min(distance, 1) + extra + extra * extra * 0.8
    return (x < 0 ? -1 : 1) * min(position, Double(max(0, count - 1)), 8)
  }

  public static func turns(x: Double, y: Double, projectedX: Double, reach: Double, count: Int)
    -> Int
  {
    let direction = step(x: x, y: y, projectedX: projectedX)
    guard count > 1, direction != 0 else { return 0 }
    let distance = abs(travel(x: x, reach: reach, count: count))
    // A firm throw can carry one more sheet. Never coast through a list.
    let coast = abs(x) > reach * 1.5 && abs(projectedX) > abs(x) + reach ? 1 : 0
    return direction * min(count - 1, 8, max(1, Int(distance.rounded())) + coast)
  }

  public struct Detent {
    private var last: Double?
    public init() {}

    public mutating func accept(at time: Double) -> Bool {
      guard last.map({ time - $0 >= 0.15 }) ?? true else { return false }
      last = time
      return true
    }
  }
}
