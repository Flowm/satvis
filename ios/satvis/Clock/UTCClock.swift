import Foundation

/// UTC on a 24-hour clock whatever the locale's: asked of the locale with its
/// AM and PM left out, a 12-hour one reads 19:00 as 07:00.
enum UTCClock {
    private static let calendar = Calendar(identifier: .gregorian)

    static func time(_ date: Date) -> String {
        date.formatted(
            Date.VerbatimFormatStyle(
                format: "\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits):\(second: .twoDigits)", timeZone: .gmt,
                calendar: calendar))
    }

    static func hourMinute(_ date: Date) -> String {
        date.formatted(
            Date.VerbatimFormatStyle(
                format: "\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits)", timeZone: .gmt, calendar: calendar))
    }
}
