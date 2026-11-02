import CoreLocation

/// Однократное получение геопозиции для отметки прихода. Фоновое отслеживание не используется.
@MainActor
final class LocationProvider: NSObject, CLLocationManagerDelegate {
    enum Failure: LocalizedError {
        case denied
        case unavailable
        case simulated
        case inaccurate

        var errorDescription: String? {
            switch self {
            case .denied: "Нет доступа к геопозиции. Разрешите его в Настройках или отметьтесь кодом от работодателя."
            case .unavailable: "Не удалось определить геопозицию. Выйдите на открытое место или введите код."
            case .simulated: "Геопозиция подменена программно. Отключите подмену или отметьтесь кодом от работодателя."
            case .inaccurate: "Геопозиция определена слишком неточно. Выйдите на открытое место или введите код."
            }
        }
    }

    /// Точка с погрешностью больше этой (или старше `maxAge`) не годится для отметки у объекта.
    static let maxAccuracy: CLLocationAccuracy = 200
    static let maxAge: TimeInterval = 120

    private let manager = CLLocationManager()
    /// Все, кто ждёт ответа на системный запрос разрешения (повторный вызов не теряет первый).
    private var authorizationWaiters: [CheckedContinuation<Void, Never>] = []
    private var location: CheckedContinuation<CLLocation, Error>?

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
    }

    /// Текущая точка. `verified` — для отметки прихода: подменённые, неточные и устаревшие точки отклоняются.
    /// Для адреса смены (работодатель ставит точку сам) достаточно `false`.
    func currentCoordinate(verified: Bool = true) async throws -> CLLocationCoordinate2D {
        if manager.authorizationStatus == .notDetermined {
            await withCheckedContinuation { continuation in
                authorizationWaiters.append(continuation)
                if authorizationWaiters.count == 1 { manager.requestWhenInUseAuthorization() }
            }
        }
        switch manager.authorizationStatus {
        case .authorizedWhenInUse, .authorizedAlways:
            break
        default:
            throw Failure.denied
        }
        location?.resume(throwing: Failure.unavailable)
        location = nil
        let fix: CLLocation = try await withCheckedThrowingContinuation { continuation in
            location = continuation
            manager.requestLocation()
        }
        // Окончательная проверка — на сервере (расстояние до объекта); здесь отсекаем очевидную подмену.
        guard verified else { return fix.coordinate }
        if fix.sourceInformation?.isSimulatedBySoftware == true { throw Failure.simulated }
        guard fix.horizontalAccuracy >= 0, fix.horizontalAccuracy <= Self.maxAccuracy,
              -fix.timestamp.timeIntervalSinceNow <= Self.maxAge else { throw Failure.inaccurate }
        return fix.coordinate
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        MainActor.assumeIsolated {
            guard status != .notDetermined else { return }
            let waiters = authorizationWaiters
            authorizationWaiters.removeAll()
            waiters.forEach { $0.resume() }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let fix = locations.last else { return }
        MainActor.assumeIsolated {
            location?.resume(returning: fix)
            location = nil
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        MainActor.assumeIsolated {
            location?.resume(throwing: Failure.unavailable)
            location = nil
        }
    }
}
