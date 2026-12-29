import Foundation

/// A one-shot location. There is deliberately no Codable representation.
/// Only the text explicitly selected by the user goes into a message draft.
struct Position: Equatable {
    let latitude: Double
    let longitude: Double
    let accuracy: Double
    let sampled: Date

    init?(latitude: Double, longitude: Double, accuracy: Double, sampled: Date, now: Date = Date()) {
        guard (-90...90).contains(latitude), (-180...180).contains(longitude),
            accuracy.isFinite, accuracy >= 0, abs(sampled.timeIntervalSince(now)) <= 60
        else { return nil }
        self.latitude = latitude
        self.longitude = longitude
        self.accuracy = accuracy
        self.sampled = sampled
    }

    func text(rounded: Bool) -> String {
        let format = rounded ? "%.2f, %.2f" : "%.5f, %.5f"
        return String(format: format, locale: Locale(identifier: "en_US_POSIX"), latitude, longitude)
    }
}
