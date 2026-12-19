import Foundation

struct QuickAddResult: Equatable, Sendable {
    let title: String
    let projectName: String?
    let dueDate: Date?
}

enum QuickAddParser {
    /// Parses quick-add text such as `"Ship release #ZeroIn @3012"` or `"Draft spec #"Client Work" @tomorrow"`.
    /// Extracts `#Project` and `@ddmm` (or `@dd/mm`, `@dd-mm`, `@today`, `@tomorrow`) and returns the cleaned title.
    static func parse(
        _ rawInput: String,
        referenceDate: Date = .now,
        calendar: Calendar = .current
    ) -> QuickAddResult {
        let trimmed = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return QuickAddResult(title: "", projectName: nil, dueDate: nil)
        }

        var working = trimmed
        let projectName = extractProjectTag(from: &working)
        let dueDate = extractDueDateTag(from: &working, referenceDate: referenceDate, calendar: calendar)

        let normalizedTitle = working
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")

        return QuickAddResult(title: normalizedTitle, projectName: projectName, dueDate: dueDate)
    }

    private static func extractProjectTag(from text: inout String) -> String? {
        let pattern = #"(?:^|\s)#(?:"([^"]+)"|([^\s#]+))"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }

        let nsRange = NSRange(text.startIndex..<text.endIndex, in: text)
        let matches = regex.matches(in: text, range: nsRange)
        guard let lastMatch = matches.last else { return nil }

        var extracted: String?
        if let quotedRange = Range(lastMatch.range(at: 1), in: text) {
            extracted = String(text[quotedRange]).trimmingCharacters(in: .whitespacesAndNewlines)
        } else if let tokenRange = Range(lastMatch.range(at: 2), in: text) {
            extracted = String(text[tokenRange]).trimmingCharacters(in: .whitespacesAndNewlines)
        }

        guard let matchRange = Range(lastMatch.range, in: text),
              let projectName = extracted,
              !projectName.isEmpty else {
            return nil
        }

        text.replaceSubrange(matchRange, with: " ")
        return projectName
    }

    private static func extractDueDateTag(
        from text: inout String,
        referenceDate: Date,
        calendar: Calendar
    ) -> Date? {
        let pattern = #"(?:^|\s)@(today|tomorrow|(\d{2})[/-]?(\d{2}))(?=\s|$)"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return nil
        }

        let nsRange = NSRange(text.startIndex..<text.endIndex, in: text)
        let matches = regex.matches(in: text, range: nsRange)

        for match in matches.reversed() {
            guard let fullRange = Range(match.range, in: text),
                  let tokenRange = Range(match.range(at: 1), in: text) else {
                continue
            }

            let token = String(text[tokenRange]).lowercased()
            let startOfToday = calendar.startOfDay(for: referenceDate)

            if token == "today" {
                text.replaceSubrange(fullRange, with: " ")
                return startOfToday
            }

            if token == "tomorrow" {
                text.replaceSubrange(fullRange, with: " ")
                return calendar.date(byAdding: .day, value: 1, to: startOfToday)
            }

            if let dayRange = Range(match.range(at: 2), in: text),
               let monthRange = Range(match.range(at: 3), in: text),
               let day = Int(text[dayRange]),
               let month = Int(text[monthRange]),
               let resolvedDate = resolveDayMonth(day: day, month: month, referenceDate: referenceDate, calendar: calendar) {
                text.replaceSubrange(fullRange, with: " ")
                return resolvedDate
            }
        }

        return nil
    }

    private static func resolveDayMonth(
        day: Int,
        month: Int,
        referenceDate: Date,
        calendar: Calendar
    ) -> Date? {
        guard (1...12).contains(month), (1...31).contains(day) else { return nil }

        let startOfToday = calendar.startOfDay(for: referenceDate)
        let currentYear = calendar.component(.year, from: startOfToday)

        if let candidate = validDate(year: currentYear, month: month, day: day, calendar: calendar) {
            if candidate >= startOfToday {
                return candidate
            }
            // If the date has already passed this year, roll forward to next year.
            return validDate(year: currentYear + 1, month: month, day: day, calendar: calendar)
        }

        // Handle Feb 29 rolling to next leap year if needed.
        if month == 2 && day == 29 {
            for offset in 1...4 {
                if let leapCandidate = validDate(year: currentYear + offset, month: 2, day: 29, calendar: calendar) {
                    return leapCandidate
                }
            }
        }

        return nil
    }

    private static func validDate(year: Int, month: Int, day: Int, calendar: Calendar) -> Date? {
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        guard let date = calendar.date(from: components) else { return nil }
        let check = calendar.dateComponents([.year, .month, .day], from: date)
        guard check.year == year, check.month == month, check.day == day else { return nil }
        return calendar.startOfDay(for: date)
    }
}
