import Foundation

/// Columns and rows in the live terminal, independent of either display's pixels.
nonisolated struct MirrorGrid: Codable, Equatable, Sendable {
  let columns: UInt32
  let rows: UInt32

  var isValidRequest: Bool { (20...240).contains(columns) && (4...120).contains(rows) }

  static func fitting(_ area: CGSize, cell: CGSize) -> Self? {
    guard area.width.isFinite, area.height.isFinite, cell.width > 0, cell.height > 0,
      area.width >= 20 * cell.width, area.height >= 4 * cell.height
    else { return nil }
    return Self(
      columns: UInt32(min(240, area.width / cell.width)),
      rows: UInt32(min(120, area.height / cell.height)))
  }
}

nonisolated struct MirrorTerminalSize: Codable, Sendable, Equatable {
  static let capability = "terminal-size-v1"
  let subscriptionID: UUID
  let requestID: UUID
  /// Nil releases Control. The Host computes the current local size.
  let grid: MirrorGrid?
}

nonisolated struct MirrorTerminalSizeResult: Codable, Sendable {
  let subscriptionID: UUID
  let requestID: UUID
  /// The corresponding binary frame carries the actual grid.
  let sequence: UInt64
}
