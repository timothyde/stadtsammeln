import CoreLocation
import Foundation
import Observation
import UIKit

/// Ablauf einer Runde: Start, Spur senden, Ende, Sackfoto, Wohin, Ergebnis.
/// Gezählt und gewertet wird nur auf dem Server, Ring, Wertung und Ende kommen aus send_track.
/// Zwischen zwei Antworten zählt nur die Anzeige weiter, solange der Server zuletzt Zeit gutgeschrieben hat.
@MainActor
@Observable
final class RoundController {
  enum Phase: Equatable {
    case idle, starting, running, ending, photo, destination, finishing, result
  }

  var phase: Phase = .idle
  var round: RoundInfo?
  var tile: TileInfo?
  var inside = true
  var lastSync: Date?
  /// Hat der Server beim letzten Stapel Sammelzeit gutgeschrieben? Nur dann zählt die Anzeige weiter.
  var counting = false
  var syncProblem: String?
  var toast: ScoreItem?
  var scored: [ScoreItem] = []
  var summary: RoundSummary?
  var bags: Double?
  /// Das zuletzt hochgeladene Sackfoto, nur im Speicher, damit „Zurück zum Foto“ es wieder zeigt.
  var photo: UIImage?
  var error: String?
  var busy = false

  private var buffer: [TrackPoint] = []
  private var loop: Task<Void, Never>?
  private var sending = false
  private var interval = 15
  private let backend: Backend
  private let location: LocationTracker
  /// Wird nach jeder Wertung und am Ende aufgerufen, damit Karte und Kopfzeile nachziehen.
  var onChange: (() async -> Void)?

  init(backend: Backend, location: LocationTracker) {
    self.backend = backend
    self.location = location
  }

  var isActive: Bool { phase != .idle }

  // MARK: Start

  func start(challenge: UUID) async {
    guard phase == .idle else { return }
    phase = .starting
    error = nil
    scored = []
    summary = nil
    bags = nil
    do {
      let r = try await backend.startRound(challenge)
      begin(r)
    } catch {
      self.error = AppError.wrap(error).message
      phase = .idle
    }
  }

  /// Nach einem Neustart der App: laufende Runde weiterführen oder Foto nachreichen.
  func resume(_ myRound: MyRound) async {
    guard phase == .idle else { return }
    do {
      if myRound.status == "running" {
        let r = try await backend.startRound(myRound.challengeId)
        begin(r)
      } else if myRound.status == "awaiting_photo" {
        let s = try await backend.roundResult(myRound.id)
        summary = s
        round = s.round
        scored = s.scores ?? []
        phase = .photo
      }
    } catch {
      self.error = AppError.wrap(error).message
    }
  }

  private func begin(_ r: RoundInfo) {
    round = r
    tile = nil
    inside = true
    counting = false
    buffer = []
    phase = .running
    UIApplication.shared.isIdleTimerDisabled = true
    location.start { [weak self] loc in self?.append(loc) }
    interval = max(5, r.sendIntervalSeconds ?? 15)
    loop?.cancel()
    loop = Task { [weak self] in
      // Erster Stand nach wenigen Sekunden, damit der Ring schnell erscheint.
      try? await Task.sleep(for: .seconds(4))
      while !Task.isCancelled {
        await self?.flush()
        let wait = self?.nextDelay() ?? 15
        try? await Task.sleep(for: .seconds(wait))
      }
    }
  }

  private func append(_ loc: CLLocation) {
    guard phase == .running, loc.horizontalAccuracy >= 0 else { return }
    buffer.append(TrackPoint(t: Decoders.iso(loc.timestamp), lat: loc.coordinate.latitude,
                             lon: loc.coordinate.longitude, acc: loc.horizontalAccuracy, sim: loc.isSimulated))
    // Nicht endlos puffern, wenn das Netz fehlt: ältere Punkte nimmt der Server ohnehin nicht.
    let keep = round?.trackBufferSeconds ?? 900
    if buffer.count > keep { buffer.removeFirst(buffer.count - keep) }
  }

  // MARK: Senden

  func flush() async {
    guard let r = round, !sending, phase == .running || phase == .ending else { return }
    guard !buffer.isEmpty else { return }
    sending = true
    defer { sending = false }
    let points = buffer
    buffer.removeAll()
    let before = r.collectSeconds ?? 0
    do {
      let resp = try await backend.sendTrack(round: r.id, points: points)
      round = resp.round
      tile = resp.tile
      inside = resp.inside ?? false
      counting = inside && resp.tile?.playable == true && (resp.round.collectSeconds ?? 0) > before
      lastSync = Date()
      syncProblem = nil
      if let new = resp.scored, !new.isEmpty {
        scored.append(contentsOf: new)
        toast = new.last
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        Task { [weak self] in
          try? await Task.sleep(for: .seconds(5))
          self?.toast = nil
        }
        await onChange?()
      }
      if resp.ended == true, phase == .running {
        await serverEnded()
      }
    } catch {
      buffer = points + buffer
      syncProblem = AppError.wrap(error).message
    }
  }

  // MARK: Anzeige zwischen zwei Antworten

  /// Sekunden seit der letzten Antwort, um die die Anzeige weiterzählt. Höchstens bis kurz nach
  /// der nächsten erwarteten Antwort, danach wartet sie auf den Server.
  func extraSeconds(at now: Date) -> Int {
    guard phase == .running, counting, let lastSync else { return 0 }
    return Int(min(max(0, now.timeIntervalSince(lastSync)), Double(interval + 5)))
  }

  /// Sekunden in der aktuellen Kachel für den Ring. Vor der Wertung bleibt die Anzeige eine
  /// Sekunde unter der Mindestzeit stehen, bis der Server die Wertung meldet.
  func tileSecondsShown(at now: Date) -> Int {
    let server = tile?.secondsToday ?? 0
    var shown = server + extraSeconds(at: now)
    if tile?.pointsToday == nil, let minSecs = tile?.minSeconds ?? round?.minTileSeconds {
      shown = min(shown, max(server, minSecs - 1))
    }
    return shown
  }

  func collectSecondsShown(at now: Date) -> Int {
    (round?.collectSeconds ?? 0) + extraSeconds(at: now)
  }

  /// Wartezeit bis zum nächsten Senden. Fehlen der Kachel nur noch wenige Sekunden bis zur
  /// Mindestzeit, geht der nächste Stapel kurz danach raus statt erst im normalen Takt.
  private func nextDelay() -> Int {
    guard counting, let t = tile, t.pointsToday == nil,
          let minSecs = t.minSeconds ?? round?.minTileSeconds else { return interval }
    let missing = minSecs - (t.secondsToday ?? 0)
    return missing > 0 && missing + 2 < interval ? max(2, missing + 2) : interval
  }

  /// Der Server hat die Runde beendet (Stillstand, Höchstdauer oder Challenge vorbei).
  private func serverEnded() async {
    stopTracking()
    guard let r = round else { return }
    do {
      let s = try await backend.roundResult(r.id)
      apply(summary: s)
    } catch {
      self.error = AppError.wrap(error).message
      phase = .result
    }
  }

  // MARK: Ende

  func end() async {
    guard phase == .running, let r = round else { return }
    phase = .ending
    location.stop()
    loop?.cancel()
    await flush()
    do {
      let s = try await backend.endRound(r.id)
      stopTracking()
      apply(summary: s)
      await onChange?()
    } catch {
      self.error = AppError.wrap(error).message
      phase = .running
      begin(r)
    }
  }

  private func apply(summary s: RoundSummary) {
    summary = s
    round = s.round
    scored = s.scores ?? scored
    phase = s.round.status == "awaiting_photo" ? .photo : .result
  }

  private func stopTracking() {
    loop?.cancel()
    loop = nil
    location.stop()
    UIApplication.shared.isIdleTimerDisabled = false
  }

  // MARK: Foto und Wohin

  func submitPhoto(_ image: UIImage, bags: Double) async {
    guard let r = round else { return }
    busy = true
    defer { busy = false }
    error = nil
    guard let jpeg = PhotoProcessor.jpeg(from: image) else {
      error = "Das Foto ließ sich nicht verarbeiten."
      return
    }
    do {
      try await backend.uploadBagPhoto(challenge: r.challengeId, round: r.id, jpeg: jpeg)
      self.bags = bags
      photo = image
      phase = .destination
    } catch {
      self.error = AppError.wrap(error).message
    }
  }

  /// Vom Wohin zurück zum Foto. Das Foto liegt schon im Speicher, ein neues ersetzt es (upsert).
  func backToPhoto() {
    guard phase == .destination else { return }
    error = nil
    phase = .photo
  }

  func finish(destination: String) async {
    guard let r = round, let bags else { return }
    busy = true
    defer { busy = false }
    error = nil
    phase = .finishing
    do {
      let s = try await backend.finishRound(r.id, bags: bags, destination: destination)
      summary = s
      round = s.round
      scored = s.scores ?? scored
      phase = .result
      await onChange?()
    } catch {
      self.error = AppError.wrap(error).message
      phase = .destination
    }
  }

  func close() {
    stopTracking()
    phase = .idle
    round = nil
    tile = nil
    summary = nil
    toast = nil
    error = nil
    photo = nil
    bags = nil
  }
}
