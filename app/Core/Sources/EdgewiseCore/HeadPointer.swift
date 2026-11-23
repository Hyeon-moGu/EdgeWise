import Foundation

/// Where the user turns their face when pointing at the top-left and the bottom-right reply
/// tiles, recorded once (in Access, or at the start of a session). Every person turns their
/// head by a different amount, and which way a turn reads in the tracker's numbers depends
/// on the device, so both are learned from these two poses instead of being assumed.
public struct PointerCalibration: Codable, Equatable, Sendable {
  /// The pose half-way between the two corners: the face pointed at the middle of the tiles.
  public var centerPitch: Double
  public var centerYaw: Double
  /// From the middle to the top-left pose. Signed: the sign says which way is up and left.
  public var halfPitch: Double
  public var halfYaw: Double

  /// Each corner must be at least this far (radians) from the middle on both axes, or the
  /// two poses were not really pointed at different tiles.
  public static let minimumHalf = 2.0 * .pi / 180

  public init(centerPitch: Double, centerYaw: Double, halfPitch: Double, halfYaw: Double) {
    self.centerPitch = centerPitch
    self.centerYaw = centerYaw
    self.halfPitch = halfPitch
    self.halfYaw = halfYaw
  }

  /// Nil when the two poses are too close together to tell the tiles apart.
  public static func from(topLeft: (pitch: Double, yaw: Double),
                          bottomRight: (pitch: Double, yaw: Double)) -> PointerCalibration? {
    let halfPitch = (topLeft.pitch - bottomRight.pitch) / 2
    let halfYaw = (topLeft.yaw - bottomRight.yaw) / 2
    guard abs(halfPitch) >= minimumHalf, abs(halfYaw) >= minimumHalf else { return nil }
    return PointerCalibration(centerPitch: (topLeft.pitch + bottomRight.pitch) / 2,
                              centerYaw: (topLeft.yaw + bottomRight.yaw) / 2,
                              halfPitch: halfPitch, halfYaw: halfYaw)
  }

  /// The pose in tile units: x is +1 at the left column's pose and -1 at the right's; y is
  /// +1 at the top row's and -1 at the bottom's; 0, 0 is the middle.
  public func position(pitch: Double, yaw: Double) -> (x: Double, y: Double) {
    ((yaw - centerYaw) / halfYaw, (pitch - centerPitch) / halfPitch)
  }
}

/// Which of the four reply tiles the face is pointed at: 0 top-left, 1 top-right,
/// 2 bottom-left, 3 bottom-right, or nil when it points at the middle.
///
/// Head angles are steady (measured: well under half a degree of tracker noise), so four
/// large tiles can be told apart by where the face points, with no fine pointer to steer.
/// The face has to be turned well toward a tile, further than it moves while reading, and
/// held there for a moment, before the tile lights up.
public struct HeadPointer: Sendable {
  public var calibration: PointerCalibration?
  /// How far toward a tile's pose (as a fraction of the way from the middle) the face must
  /// turn for it to light up, and how far back it may come before it goes out again.
  public var enter = 0.5
  public var leave = 0.3
  /// How long a new tile, or the middle, must be pointed at before the change shows.
  public var hold: TimeInterval = 0.25

  /// The tile pointed at now.
  public private(set) var tile: Int?

  private var candidate: Int?
  private var candidateSince: TimeInterval = 0
  /// When `tile` changed, and to what, for the last few seconds; `earliest` is what it was
  /// before the oldest change kept.
  private var changes: [(time: TimeInterval, tile: Int?)] = []
  private var earliest: Int?
  private var recent: [(time: TimeInterval, pitch: Double, yaw: Double)] = []

  public init(calibration: PointerCalibration? = nil) {
    self.calibration = calibration
  }

  public mutating func reset() {
    tile = nil
    candidate = nil
    changes = []
    earliest = nil
    recent = []
  }

  /// Feeds one pose. Returns the tile pointed at now.
  @discardableResult
  public mutating func add(time: TimeInterval, pitch: Double, yaw: Double) -> Int? {
    recent.append((time, pitch, yaw))
    recent.removeAll { time - $0.time > 2 }
    while let first = changes.first, time - first.time > 3 {
      earliest = first.tile
      changes.removeFirst()
    }
    guard let calibration else { return nil }

    let (x, y) = calibration.position(pitch: pitch, yaw: yaw)
    let raw = stays(x: x, y: y) ? tile : Self.tile(x: x, y: y, beyond: enter)
    if raw != candidate {
      candidate = raw
      candidateSince = time
    }
    if candidate != tile, time - candidateSince >= hold {
      tile = candidate
      changes.append((time, tile))
    }
    return tile
  }

  /// The tile that was pointed at, at an earlier moment (to read where the face pointed
  /// just before a nod began: the nod itself moves the face down).
  public func tile(at time: TimeInterval) -> Int? {
    var result = earliest
    for change in changes where change.time <= time {
      result = change.tile
    }
    return result
  }

  /// The average pose over a short stretch ending at `time`: where the face was held.
  public func pose(before time: TimeInterval, over span: TimeInterval = 0.35)
    -> (pitch: Double, yaw: Double)? {
    let stretch = recent.filter { $0.time <= time && $0.time >= time - span }
    guard !stretch.isEmpty else { return nil }
    let count = Double(stretch.count)
    return (stretch.map(\.pitch).reduce(0, +) / count, stretch.map(\.yaw).reduce(0, +) / count)
  }

  /// True while the face is still turned far enough toward the tile already lit.
  private func stays(x: Double, y: Double) -> Bool {
    guard let tile else { return false }
    let wantLeft = tile % 2 == 0
    let wantTop = tile < 2
    return (wantLeft ? x : -x) >= leave && (wantTop ? y : -y) >= leave
  }

  private static func tile(x: Double, y: Double, beyond limit: Double) -> Int? {
    let column: Int? = x >= limit ? 0 : x <= -limit ? 1 : nil
    let row: Int? = y >= limit ? 0 : y <= -limit ? 1 : nil
    guard let column, let row else { return nil }
    return row * 2 + column
  }
}
