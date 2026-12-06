import Foundation

/// Reads the numbers in a sentence, whether written as digits ("1.5", "2,000", "3:30", "21st")
/// or spoken ("one point five", "two thousand", "three thirty", "twenty first").
/// The cleanup guard uses it to make sure a model only rewrites how a number is written,
/// never which number it is: "one point five hours" must not become "45 minutes".
enum SpokenNumbers {
    /// The numbers of one sentence, in order. Numbers that follow each other with nothing in
    /// between ("three thirty", "nine eight seven") form one run.
    struct Reading {
        var runs: [[Decimal]] = []

        var values: Set<String> { Set(runs.flatMap { $0 }.map(SpokenNumbers.key)) }

        /// Every value, plus each run's digits written together ("nineteen ninety" -> 1990,
        /// "three thirty" -> 330), which is how a time, year or phone number may be rewritten.
        var acceptable: Set<String> {
            var set = values
            for run in runs where run.count > 1 {
                for start in run.indices {
                    for end in (start + 1)..<run.count {
                        let joined = run[start...end].map(SpokenNumbers.key).joined()
                        if !joined.contains(".") { set.insert(joined) }
                    }
                }
            }
            return set
        }
    }

    private static let units: [String: Int] = [
        "zero": 0, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8,
        "nine": 9, "ten": 10, "eleven": 11, "twelve": 12, "thirteen": 13, "fourteen": 14, "fifteen": 15,
        "sixteen": 16, "seventeen": 17, "eighteen": 18, "nineteen": 19,
    ]
    private static let tens: [String: Int] = [
        "twenty": 20, "thirty": 30, "forty": 40, "fifty": 50, "sixty": 60, "seventy": 70, "eighty": 80, "ninety": 90,
    ]
    private static let ordinalUnits: [String: Int] = [
        "first": 1, "third": 3, "fourth": 4, "fifth": 5, "sixth": 6, "seventh": 7, "eighth": 8, "ninth": 9,
        "tenth": 10, "eleventh": 11, "twelfth": 12, "thirteenth": 13, "fourteenth": 14, "fifteenth": 15,
        "sixteenth": 16, "seventeenth": 17, "eighteenth": 18, "nineteenth": 19,
    ]
    private static let ordinalTens: [String: Int] = [
        "twentieth": 20, "thirtieth": 30, "fortieth": 40, "fiftieth": 50, "sixtieth": 60, "seventieth": 70,
        "eightieth": 80, "ninetieth": 90,
    ]
    private static let scales: [String: Int] = ["hundred": 100, "thousand": 1_000, "million": 1_000_000, "lakh": 100_000, "crore": 10_000_000]

    /// Words that make a number on their own or extend one.
    static func isNumberWord(_ word: String) -> Bool {
        units[word] != nil || tens[word] != nil || scales[word] != nil
            || ordinalUnits[word] != nil || ordinalTens[word] != nil
    }

    private static let tokenPattern = try! NSRegularExpression(pattern: #"\d+(?:,\d{3})*(?:\.\d+)?|[\p{L}']+|[^\s\p{L}\d]"#)

    static func read(_ text: String) -> Reading {
        let lowered = text.lowercased()
        let tokens = tokenPattern.matches(in: lowered, range: NSRange(lowered.startIndex..., in: lowered)).compactMap {
            Range($0.range, in: lowered).map { String(lowered[$0]) }
        }

        var reading = Reading()
        var run: [Decimal] = []
        // A spoken number being assembled: total so far, the group below the last scale word,
        // and whether the last word was a unit (so "three thirty" splits but "twenty three" joins).
        var total = 0, group = 0, building = false, lastWasUnit = false, lastWasTens = false

        func closeNumber() {
            if building { run.append(Decimal(total + group)) }
            total = 0; group = 0; building = false; lastWasUnit = false; lastWasTens = false
        }
        func closeRun() {
            closeNumber()
            if !run.isEmpty { reading.runs.append(run) }
            run = []
        }

        var index = 0
        while index < tokens.count {
            let token = tokens[index]
            let next = index + 1 < tokens.count ? tokens[index + 1] : nil
            index += 1

            if let first = token.first, first.isNumber {
                closeNumber()
                // "21st", "3rd": the suffix arrives as the next token.
                if let next, ["st", "nd", "rd", "th"].contains(next) { index += 1 }
                if let value = Decimal(string: token.replacingOccurrences(of: ",", with: "")) { run.append(value) }
                continue
            }
            if let value = units[token] ?? ordinalUnits[token] {
                if lastWasUnit || (building && !lastWasTens && group % 100 != 0) { closeNumber() }
                group += value
                building = true; lastWasUnit = true; lastWasTens = false
                if ordinalUnits[token] != nil { closeNumber() }
                continue
            }
            if let value = tens[token] ?? ordinalTens[token] {
                if building && (lastWasUnit || lastWasTens || group % 100 != 0) { closeNumber() }
                group += value
                building = true; lastWasUnit = false; lastWasTens = true
                if ordinalTens[token] != nil { closeNumber() }
                continue
            }
            if let scale = scales[token] {
                // "a hundred", "hundred" alone.
                if !building { group = 1; building = true }
                if scale == 100 {
                    group = max(group, 1) * 100
                } else {
                    total += max(group, 1) * scale
                    group = 0
                }
                lastWasUnit = false; lastWasTens = false
                continue
            }
            // "a" right before a scale word ("a hundred", "a thousand").
            if token == "a", let next, scales[next] != nil { continue }
            // "three hundred and twenty": "and" stays inside the number.
            if token == "and", building, let next, units[next] != nil || tens[next] != nil, group % 100 == 0, group + total > 0 {
                continue
            }
            // "one and a half".
            if token == "and", building, next == "a", index + 1 < tokens.count, tokens[index + 1] == "half" {
                let whole = Decimal(total + group)
                total = 0; group = 0; building = false
                run.append(whole + Decimal(string: "0.5")!)
                index += 2
                continue
            }
            // "eighty nine point four", "one point five".
            if token == "point", building, let next, let digit = units[next], digit < 10 {
                let whole = total + group
                total = 0; group = 0; building = false
                var fraction = ""
                while index < tokens.count, let digit = units[tokens[index]], digit < 10 {
                    fraction += String(digit)
                    index += 1
                }
                run.append(Decimal(string: "\(whole).\(fraction)") ?? Decimal(whole))
                lastWasUnit = false; lastWasTens = false
                continue
            }
            // "thirty-five" is one number.
            if token == "-", building, lastWasTens, let next, let digit = units[next] ?? ordinalUnits[next], digit < 10 {
                continue
            }
            // A time or a range stays one run: "3:30", "5-6".
            if token == ":" || token == "-" { closeNumber(); continue }
            closeRun()
        }
        closeRun()
        return reading
    }

    static func key(_ value: Decimal) -> String {
        var value = value
        var rounded = Decimal()
        NSDecimalRound(&rounded, &value, 6, .plain)
        return NSDecimalNumber(decimal: rounded).stringValue
    }

    /// True when `cleaned` says the same numbers as `raw`, however they are written.
    /// `allowDropping` lets numbers disappear, for when the speaker corrected one ("five, no six").
    static func agree(raw: String, cleaned: String, allowDropping: Bool) -> Bool {
        let before = read(raw), after = read(cleaned)
        let rawAcceptable = before.acceptable
        // Nothing new: every number in the output was said.
        guard after.values.isSubset(of: rawAcceptable) else { return false }
        guard !allowDropping else { return true }
        // Nothing lost: every spoken run is still there, as separate numbers or written together.
        let cleanedAcceptable = after.acceptable
        for run in before.runs {
            let keys = run.map(key)
            if keys.allSatisfy(cleanedAcceptable.contains) { continue }
            if cleanedAcceptable.contains(keys.joined()) { continue }
            return false
        }
        return true
    }
}
