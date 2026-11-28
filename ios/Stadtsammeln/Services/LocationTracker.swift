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

  /// Ein einzelner aktueller Standort, z. B. für „Challenge anlegen“.
  func currentLocation() async -> CLLocation? {
    requestPermission()
    if let last = lastLocation, last.timestamp.timeIntervalSinceNow > -30 { return last }
    do {
      for try await update in CLLocationUpdate.liveUpdates() {
        if let loc = update.location {
          lastLocation = loc
          return loc
        }
      }
    } catch {}
    return nil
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
