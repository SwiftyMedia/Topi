//
//  DeArrowTitleCase.swift
//  Topi
//
//  Created by 686udjie on 09/12/2026.
//

import Foundation

/// Title Case as DeArrow's extension does it: small words lower, acronyms kept, shouting calmed, emoji gone
nonisolated enum DeArrowTitleCase {
    /// Formats a title; `isSubmitted` trusts a DeArrow user's capitals more than a YouTube title's
    static func format(_ title: String, isSubmitted: Bool) -> String {
        let words = trimPunctuation(removeEmoji(title))
            .split(separator: " ")
            .map(String.init)
        guard !words.isEmpty else { return removeMarks(title) }
        let context = Context(isSubmitted: isSubmitted, mostlyCaps: words.filter(isAllCaps).count * 2 > words.count)
        let formatted = words.indices.map { formatWord(at: $0, in: words, context) }
        return removeMarks(formatted.joined(separator: " "))
    }

    /// Drops the ">" DeArrow puts before words that keep their own case
    static func removeMarks(_ title: String) -> String {
        title
            .replacingOccurrences(of: #"(^|\s)>(?=\S)"#, with: "$1", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: Words

    private struct Context {
        let isSubmitted: Bool
        let mostlyCaps: Bool
    }

    private static func formatWord(at index: Int, in words: [String], _ context: Context) -> String {
        let word = words[index]
        if keepsFormatting(word) || isYear(word) {
            return word
        }
        if isCompound(word) {
            return formatCompound(at: index, in: words, context)
        }
        let allCaps = isAllCaps(word)
        if (context.isSubmitted || !allCaps) && hasDeliberateCapitals(word)
            || !allCaps && startsWithNumberThenLetter(word) {
            return word
        }
        if !startsSentence(at: index, in: words), !endsSentence(at: index, in: words),
           smallWords.contains(word.lowercased()) {
            return word.lowercased()
        }
        if startsWithCapital(word),
           trustsCaps(at: index, in: words, context) && isAcronym(word) || isDottedAcronym(word) {
            return word
        }
        return capitalized(word)
    }

    /// Hyphenated and slashed words, part by part, as if the parts were words
    private static func formatCompound(at index: Int, in words: [String], _ context: Context) -> String {
        let pieces = splitKeepingSeparators(words[index])
        let parts = pieces.filter { !isSeparator($0) }
        let expanded = Array(words[..<index]) + parts + Array(words[(index + 1)...])
        var result = ""
        var partIndex = index
        for piece in pieces {
            if isSeparator(piece) {
                result += piece
            } else {
                result += formatWord(at: partIndex, in: expanded, context)
                partIndex += 1
            }
        }
        return result
    }

    private static func splitKeepingSeparators(_ word: String) -> [String] {
        var pieces: [String] = []
        var current = ""
        for character in word {
            if character == "-" || character == "/" {
                pieces.append(current)
                pieces.append(String(character))
                current = ""
            } else {
                current.append(character)
            }
        }
        pieces.append(current)
        return pieces.filter { !$0.isEmpty }
    }

    private static func isSeparator(_ piece: String) -> Bool {
        piece == "-" || piece == "/"
    }

    /// First letter up, the rest down, leading symbols kept
    private static func capitalized(_ word: String) -> String {
        guard let first = word.firstIndex(where: \.isLetter) else { return word }
        let after = word.index(after: first)
        return String(word[..<first]) + word[first].uppercased() + word[after...].lowercased()
    }

    // MARK: Word tests

    private static func keepsFormatting(_ word: String) -> Bool {
        if word.hasPrefix(">") || word.hasPrefix("r/") { return true }
        if word.hasPrefix("#") && !isAllCaps(word) { return true }
        return keptWords.contains(word) || keptWords.contains(word.trimmingCharacters(in: edgePunctuation))
    }

    /// 1990s, '90s
    private static func isYear(_ word: String) -> Bool {
        word.range(of: #"^['"(\[]*[0-9]{2,4}'?s['")\]]*$"#, options: .regularExpression) != nil
    }

    /// A "-" or "/" with something either side
    private static func isCompound(_ word: String) -> Bool {
        word.dropFirst().dropLast().contains { $0 == "-" || $0 == "/" }
    }

    /// Has letters, all capitals; USB-C is a name rather than shouting
    private static func isAllCaps(_ word: String) -> Bool {
        word.contains(where: \.isLetter)
            && word.uppercased() == word
            && !isDottedAcronym(word)
            && word.range(of: #"^\p{L}{1,3}[-~—]"#, options: .regularExpression) == nil
    }

    /// iPhone, YouTube: capitals past the first letter
    private static func hasDeliberateCapitals(_ word: String) -> Bool {
        if isCompound(word) {
            return word.split(whereSeparator: { $0 == "-" || $0 == "/" }).contains { hasDeliberateCapitals(String($0)) }
        }
        let capitals = word.filter(\.isUppercase).count
        return capitals > 1 || capitals == 1 && !startsWithCapital(word)
    }

    /// 3rd, 4K, 1080p
    private static func startsWithNumberThenLetter(_ word: String) -> Bool {
        word.range(of: #"^['"(\[]*[0-9]+\p{L}"#, options: .regularExpression) != nil
    }

    private static func startsWithCapital(_ word: String) -> Bool {
        word.first(where: \.isLetter)?.isUppercase ?? false
    }

    /// Short capitals like NBA or US, but not shouted words like THE
    private static func isAcronym(_ word: String) -> Bool {
        let letters = word.filter(\.isLetter).count
        return (word.count <= 3 || letters <= 3) && word.count > 1 && isAllCaps(word)
            && !acronymLookalikes.contains(word.lowercased())
            || isDottedAcronym(word)
    }

    /// Dotted initials (U.S.A.)
    private static func isDottedAcronym(_ word: String) -> Bool {
        word.range(of: #"^[^\p{L}]*(\S\.)+(\S)?$"#, options: .regularExpression) != nil
    }

    /// A short capitalised word is only trusted when its neighbours aren't shouting too
    private static func trustsCaps(at index: Int, in words: [String], _ context: Context) -> Bool {
        guard !context.mostlyCaps else { return false }
        let shouting = { (neighbour: Int) in
            words.indices.contains(neighbour) && isAllCaps(words[neighbour]) && !keepsFormatting(words[neighbour])
        }
        return !shouting(index - 1) && !shouting(index + 1)
    }

    private static func startsSentence(at index: Int, in words: [String]) -> Bool {
        index == 0 || isDelimiter(words[index - 1])
    }

    private static func endsSentence(at index: Int, in words: [String]) -> Bool {
        index == words.count - 1
            || isDelimiter(words[index])
            || words.indices.contains(index + 1) && isStandaloneDelimiter(words[index + 1])
    }

    private static func isStandaloneDelimiter(_ word: String) -> Bool {
        ["-", ":", ";", "~", "—", "–", "|"].contains(word)
    }

    /// Ends a clause: "Wait:", "Why?", a lone "|"
    private static func isDelimiter(_ word: String) -> Bool {
        guard isStandaloneDelimiter(word) || word.last.map(":?.!]".contains) == true else { return false }
        return !keptWords.contains(word) && !(isDottedAcronym(word) && word.hasSuffix("."))
    }

    // MARK: Cleanup

    /// Emoji between letters become a space, the rest go
    private static func removeEmoji(_ title: String) -> String {
        var result = ""
        for character in title {
            result.append(isEmoji(character) ? " " : character)
        }
        let collapsed = result
            .replacingOccurrences(of: #"\s{2,}"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        return collapsed.isEmpty ? title : collapsed
    }

    private static func isEmoji(_ character: Character) -> Bool {
        guard let first = character.unicodeScalars.first else { return false }
        // Digits and # are emoji only as keycaps, with more scalars
        return first.properties.isEmojiPresentation
            || first.properties.isEmoji && character.unicodeScalars.count > 1
    }

    /// "Wow!!!" → "Wow", "Really?!?" → "Really?"
    private static func trimPunctuation(_ title: String) -> String {
        let words = title.split(separator: " ")
        if let last = words.last.map(String.init),
           keepsFormatting(last) || isDottedAcronym(last) && last.hasSuffix(".") {
            return title
        }
        var end = title.endIndex
        var hadQuestion = false
        while end > title.startIndex {
            let previous = title.index(before: end)
            let character = title[previous]
            guard "!. ?".contains(character) else { break }
            if character == "?" { hadQuestion = true }
            end = previous
        }
        guard end > title.startIndex else { return title }
        return String(title[..<end]) + (hadQuestion ? "?" : "")
    }

    // MARK: Word lists

    private static let edgePunctuation = CharacterSet(charactersIn: ":?.!,+[]()\"'")

    /// Lowercase inside a title
    private static let smallWords: Set<String> = [
        "a", "an", "the", "and", "but", "or", "nor", "for", "yet", "so", "as", "in", "of", "on", "to",
        "from", "into", "with", "w/", "upon", "at", "by", "via", "vs", "vs.", "v.s.", "ft", "ft.",
        "feat", "feat.", "etc", "etc."
    ]

    /// Short words that look like acronyms when shouted
    private static let acronymLookalikes: Set<String> = [
        "am", "an", "as", "at", "be", "by", "do", "go", "he", "hi", "if", "in", "is", "it", "me", "my",
        "no", "of", "oh", "ok", "on", "or", "so", "to", "up", "us", "we",
        "all", "and", "any", "are", "bad", "big", "boy", "but", "can", "day", "did", "end", "eat", "few",
        "for", "fun", "get", "god", "got", "guy", "had", "has", "her", "hey", "him", "his", "hot", "how",
        "its", "let", "lol", "man", "men", "new", "not", "now", "off", "old", "omg", "one", "our", "out",
        "own", "put", "run", "sad", "say", "see", "set", "she", "the", "too", "top", "try", "two", "use",
        "war", "was", "way", "who", "why", "win", "won", "wow", "yes", "yet", "you"
    ]

    /// Names and acronyms longer than three letters that keep their capitals
    private static let keptWords: Set<String> = [
        "NASA", "NATO", "FIFA", "UEFA", "NCAA", "NASCAR", "WWII", "LGBT", "LGBTQ", "LGBTQ+", "ADHD",
        "ASMR", "ASAP", "HTML", "HTTP", "HTTPS", "JSON", "YAML", "HDMI", "OLED", "QLED", "BIOS", "UEFI",
        "VRAM", "IMAX", "JPEG", "MIDI", "CUDA", "DLSS", "NVMe", "PCIe", "SATA", "USB-C", "FNAF", "MKBHD",
        "MMORPG", "osu!"
    ]
}
