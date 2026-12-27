import Foundation
import Observation

/// Lifecycle of one VT subscription. The Host's measured size in the frame
/// can be smaller than the request, so deduplicate by request, not by frame.
@MainActor
@Observable
final class MirrorTerminal {
  private(set) var displayedSequence: UInt64 = 0
  private(set) var screen: TerminalSnapshot?
  private(set) var available: MirrorGrid?
  private(set) var requested: MirrorGrid?
  private(set) var wantsControl = false
  private(set) var pending: MirrorTerminalSize?
  private(set) var problem: String?
  @ObservationIgnored private var lease: UUID?
  @ObservationIgnored private var timeout: Task<Void, Never>?
  @ObservationIgnored private var debounce: Task<Void, Never>?
  @ObservationIgnored private var decode: Task<Void, Never>?
  @ObservationIgnored private var queued: MirrorGrid?
  @ObservationIgnored private var resizingAllowed = false
  @ObservationIgnored private let clock: any Clock<Duration>
  @ObservationIgnored var send: ((MirrorMessage) -> Void)?
  @ObservationIgnored var timedOut: (() -> Void)?

  init(clock: any Clock<Duration>) { self.clock = clock }

  func start(_ subscription: UUID, canResize: Bool) {
    lease = subscription
    resizingAllowed = canResize
    problem = nil
  }

  func reset(keepDisplay: Bool = false) {
    timeout?.cancel()
    debounce?.cancel()
    decode?.cancel()
    lease = nil
    available = nil
    if !keepDisplay {
      displayedSequence = 0
      screen = nil
    }
    requested = nil
    wantsControl = false
    pending = nil
    queued = nil
    problem = nil
    resizingAllowed = false
  }

  func display(_ payload: MirrorMessage.FramePayload, viewport: String?, ready: @escaping @MainActor () -> Void) {
    // The Host will wait for this ACK before offering any further snapshot.
    decode?.cancel()
    decode = Task { [weak self] in
      let replacement = await Self.render(payload.frame, viewport: viewport)
      guard let self, !Task.isCancelled, lease == payload.subscriptionID else { return }
      displayedSequence = payload.sequence
      screen = replacement
      ready()
      send?(.acknowledge(.init(sequence: payload.sequence, subscriptionID: payload.subscriptionID)))
    }
  }

  @concurrent private static func render(_ frame: MirrorFrame, viewport: String?) async -> TerminalSnapshot {
    TerminalSnapshot(frame: frame, viewport: viewport)
  }

  func measure(_ size: MirrorGrid?) {
    guard size != available else { return }
    available = size
    debounce?.cancel()
    queued = nil
    // Never shrink to a transient unusable grid during a keyboard transition.
    guard let size, wantsControl else { return }
    debounce = Task { [weak self, clock] in
      guard !Task.isCancelled else { return }
      do { try await clock.sleep(for: .milliseconds(120)) } catch { return }
      guard let self, !Task.isCancelled, wantsControl, size == available else { return }
      queued = size
      flush()
    }
  }

  func control() {
    guard lease != nil, resizingAllowed, let available, pending == nil, !wantsControl else { return }
    wantsControl = true
    queued = available
    flush()
  }

  func observe() {
    guard wantsControl else { return }
    wantsControl = false
    queued = nil
    debounce?.cancel()
    request(nil)
  }

  func allowResize(_ allowed: Bool) {
    resizingAllowed = allowed
    flush()
  }

  private func flush() {
    guard resizingAllowed, wantsControl, pending == nil, let queued else { return }
    self.queued = nil
    if queued != requested { request(queued) }
  }

  private func request(_ grid: MirrorGrid?) {
    guard let lease else { return }
    let message = MirrorTerminalSize(subscriptionID: lease, requestID: UUID(), grid: grid)
    problem = nil
    pending = message
    timeout?.cancel()
    timeout = Task { [weak self, clock] in
      guard !Task.isCancelled else { return }
      do { try await clock.sleep(for: .seconds(5)) } catch { return }
      guard let self, pending == message else { return }
      timedOut?()
    }
    send?(.terminalSize(message))
  }

  func confirm(_ result: MirrorTerminalSizeResult, sequence: UInt64) -> Bool {
    guard let pending, result.subscriptionID == lease, result.requestID == pending.requestID else { return true }
    guard result.sequence > 0, result.sequence == sequence else { return false }
    timeout?.cancel()
    requested = pending.grid
    self.pending = nil
    flush()
    return true
  }

  func refused(_ failure: MirrorMessage.FailurePayload) {
    guard let pending, failure.subscriptionID == lease, failure.requestID == pending.requestID else { return }
    timeout?.cancel()
    self.pending = nil
    if pending.grid == nil {
      // A refused release leaves state uncertain. Closing the lease restores the Mac.
      timedOut?()
      return
    }
    wantsControl = requested != nil
    problem = String(localized: "The Mac couldn’t apply this terminal size.")
    flush()
  }
}
