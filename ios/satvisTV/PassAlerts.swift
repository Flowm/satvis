import Foundation

/// The iPhone's pass notifications, which an Apple TV cannot show: its notifications
/// only badge the icon. This stands in for them, so `Session` is the same on both.
final class PassAlerts {
    /// Plans nothing.
    func reschedule() async {}

    /// Asks for no background refresh, having nothing to plan.
    func requestRefresh() {}

    /// Has no station's alerts to drop.
    func forgetStations(except kept: Set<UUID>) {}
}
