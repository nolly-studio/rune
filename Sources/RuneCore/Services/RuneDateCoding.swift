import Foundation
import os

/// Shared, thread-safe ISO-8601 and local date utilities avoiding repeated formatter allocations.
public enum RuneDateCoding {
    private static let lock = OSAllocatedUnfairLock()
    nonisolated(unsafe) private static let fractionalISOFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    nonisolated(unsafe) private static let standardISOFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()
    private static let localISODayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    /// Fast-path RFC3339/ISO-8601 parser (`YYYY-MM-DDTHH:MM:SS(.frac)?(Z|±HH:MM)`) with locked
    /// `ISO8601DateFormatter` fallback for any non-standard ISO-8601 format.
    public static func parseISO8601(_ raw: String) -> Date? {
        if let fast = fastParseRFC3339(raw) {
            return fast
        }
        return lock.withLock {
            if let d = fractionalISOFormatter.date(from: raw) {
                return d
            }
            return standardISOFormatter.date(from: raw)
        }
    }

    public static func formatISO8601(_ date: Date, fractionalSeconds: Bool = true) -> String {
        lock.withLock {
            fractionalSeconds ? fractionalISOFormatter.string(from: date) : standardISOFormatter.string(from: date)
        }
    }

    public static func formatLocalISODate(_ date: Date, timeZone: TimeZone = .current) -> String {
        lock.withLock {
            if localISODayFormatter.timeZone != timeZone {
                localISODayFormatter.timeZone = timeZone
            }
            return localISODayFormatter.string(from: date)
        }
    }

    /// Returns a `JSONDecoder` configured with fast, allocation-free ISO-8601 date decoding
    /// supporting both standard and fractional-second timestamps.
    public static func makeISO8601Decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let raw = try container.decode(String.self)
            if let date = parseISO8601(raw) {
                return date
            }
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Invalid ISO8601 date: \(raw)"
            )
        }
        return decoder
    }

    /// Zero-allocation ASCII parser for standard RFC3339 timestamps emitted by Foundation & Git.
    private static func fastParseRFC3339(_ raw: String) -> Date? {
        let bytes = Array(raw.utf8)
        let n = bytes.count
        // Minimum: "YYYY-MM-DDTHH:MM:SSZ" (20 bytes)
        guard n >= 20 else { return nil }
        guard bytes[4] == 45, bytes[7] == 45,
              (bytes[10] == 84 || bytes[10] == 116 || bytes[10] == 32),
              bytes[13] == 58, bytes[16] == 58 else {
            return nil
        }

        @inline(__always)
        func digit(_ i: Int) -> Int? {
            let b = bytes[i]
            guard b >= 48 && b <= 57 else { return nil }
            return Int(b - 48)
        }

        @inline(__always)
        func twoDigits(_ i: Int) -> Int? {
            guard let a = digit(i), let b = digit(i + 1) else { return nil }
            return a * 10 + b
        }

        guard let y0 = twoDigits(0), let y1 = twoDigits(2),
              let month = twoDigits(5), let day = twoDigits(8),
              let hour = twoDigits(11), let minute = twoDigits(14), let second = twoDigits(17) else {
            return nil
        }
        let year = y0 * 100 + y1
        guard (1...12).contains(month), (1...31).contains(day),
              (0...23).contains(hour), (0...59).contains(minute), (0...60).contains(second) else {
            return nil
        }
        // Validate day-in-month strictly (handles leap years)
        let maxDay: Int
        switch month {
        case 2:
            let isLeap = (year % 4 == 0 && year % 100 != 0) || (year % 400 == 0)
            maxDay = isLeap ? 29 : 28
        case 4, 6, 9, 11:
            maxDay = 30
        default:
            maxDay = 31
        }
        guard day <= maxDay else { return nil }

        var idx = 19
        var fractionalSeconds = 0.0
        if idx < n && bytes[idx] == 46 { // '.'
            idx += 1
            var scale = 0.1
            var sawDigit = false
            while idx < n, let d = digit(idx) {
                sawDigit = true
                fractionalSeconds += Double(d) * scale
                scale *= 0.1
                idx += 1
            }
            guard sawDigit else { return nil }
        }

        var tzOffsetSeconds = 0
        guard idx < n else { return nil }
        let tzByte = bytes[idx]
        if tzByte == 90 || tzByte == 122 { // 'Z' or 'z'
            guard idx + 1 == n else { return nil }
        } else if tzByte == 43 || tzByte == 45 { // '+' or '-'
            let sign = tzByte == 43 ? 1 : -1
            idx += 1
            if idx + 5 == n && bytes[idx + 2] == 58 { // ±HH:MM
                guard let tzH = twoDigits(idx), let tzM = twoDigits(idx + 3),
                      (0...23).contains(tzH), (0...59).contains(tzM) else { return nil }
                tzOffsetSeconds = sign * (tzH * 3600 + tzM * 60)
            } else if idx + 4 == n { // ±HHMM
                guard let tzH = twoDigits(idx), let tzM = twoDigits(idx + 2),
                      (0...23).contains(tzH), (0...59).contains(tzM) else { return nil }
                tzOffsetSeconds = sign * (tzH * 3600 + tzM * 60)
            } else {
                return nil
            }
        } else {
            return nil
        }

        // Howard Hinnant's civil-to-days algorithm (days since 1970-01-01)
        let yAdj = year - (month <= 2 ? 1 : 0)
        let era = (yAdj >= 0 ? yAdj : yAdj - 399) / 400
        let yoe = yAdj - era * 400
        let doy = (153 * (month + (month > 2 ? -3 : 9)) + 2) / 5 + day - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        let daysSinceEpoch = era * 146097 + doe - 719468

        let wholeSeconds = Int64(daysSinceEpoch) * 86400
            + Int64(hour * 3600 + minute * 60 + second)
            - Int64(tzOffsetSeconds)
        return Date(timeIntervalSince1970: Double(wholeSeconds) + fractionalSeconds)
    }
}
