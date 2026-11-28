import CoreLocation
import Foundation
import Observation

/// Standort über CLLocationUpdate.liveUpdates (iOS 17). Während einer Runde hält
/// eine CLBackgroundActivitySession die Updates bei gesperrtem Bildschirm am Laufen,
/// dafür reicht die Freigabe „Beim Verwenden“.
@MainActor
@Observable
final class LocationTracker: NSObject, CLLocationManagerDelegate {
  private let manager = CLLocationManager()
  private var updatesTask: Task<Void, Never>?
  private var background: CLBackgroundActivitySession?

  var authorization: CLAuthorizationStatus = .notDetermined
  var lastLocation: CLLocation?

  override init() {
    super.init()
    manager.delegate = self
    authorization = manager.authorizationStatus
  }

  var isAllowed: Bool { authorization == .authorizedWhenInUse || authorization == .authorizedAlways }
  var isDenied: Bool { authorization == .denied || authorization == .restricted }

  func requestPermission() {
    if authorization == .notDetermined { manager.requestWhenInUseAuthorization() }
  }

  /// Fragt nach der Freigabe und wartet auf die Antwort im Dialog von iOS.
  func requestPermissionAndWait() async -> Bool {
    if authorization == .notDetermined {
      manager.requestWhenInUseAuthorization()
      for _ in 0..<1200 where authorization == .notDetermined {
        try? await Task.sleep(for: .milliseconds(100))
      }
    }
    return isAllowed
  }

  /// Ein einzelner aktueller Standort, z. B. für „Challenge anlegen“, die Suche beim Erststart oder
  /// die Startkarte. Ein Standort, der höchstens `maxAge` Sekunden alt ist, wird wiederverwendet.
  /// Gibt nach `timeout` Sekunden ohne Standort nil zurück.
  func currentLocation(timeout: Double = 15, maxAge: Double = 30) async -> CLLocation? {
    requestPermission()
    if let last = lastLocation, last.timestamp.timeIntervalSinceNow > -maxAge { return last }
    let found: CLLocation? = await withTaskGroup(of: CLLocation?.self) { group in
      group.addTask {
        do {
          for try await update in CLLocationUpdate.liveUpdates() {
            if Task.isCancelled { return nil }
            if let loc = update.location { return loc }
          }
        } catch {}
        return nil
      }
      group.addTask {
        try? await Task.sleep(for: .seconds(timeout))
        return nil
      }
      let first = await group.next() ?? nil
      group.cancelAll()
      return first
    }
    if let found { lastLocation = found }
    return found
  }

  /// Startet laufende Updates. `onLocation` bekommt jeden Punkt.
  func start(onLocation: @escaping @MainActor (CLLocation) -> Void) {
    stop()
    requestPermission()
    background = CLBackgroundActivitySession()
    updatesTask = Task { [weak self] in
      do {
        for try await update in CLLocationUpdate.liveUpdates(.fitness) {
          if Task.isCancelled { break }
          guard let loc = update.location else { continue }
          self?.lastLocation = loc
          onLocation(loc)
        }
      } catch {}
    }
  }

  func stop() {
    updatesTask?.cancel()
    updatesTask = nil
    background?.invalidate()
    background = nil
  }

  nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
    let status = manager.authorizationStatus
    Task { @MainActor in self.authorization = status }
  }
}

extension CLLocation {
  /// Vom Simulator oder einer Spoofing-App erzeugt. Ob das zählt, entscheidet der Server.
  var isSimulated: Bool {
    sourceInformation?.isSimulatedBySoftware ?? false
  }
}
