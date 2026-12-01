import Foundation

// The traditional autocomplete suggestion (`type.kind == "traditional_autocomplete"`):
// options that complete the word being typed, shown under the Smart Suggestion
// header. It is never a pill, never a question to skip or reorder, and a
// response that carries one is answered by it alone. Mirrors React's
// `utils/traditionalAutocompleteSuggestion.ts` and the branches that consult it
// in `fetchController.ts`, `selection/SelectionFlow.ts` and `derive/state.ts`.

extension AIAutocompleteController {

    /// The suggestions a response puts on screen. A traditional autocomplete
    /// suggestion wins: the rest of the response is ignored, so completions
    /// never mix with pills. `nil` when the response has none.
    static func traditionalAutocompleteAnswer(in suggestions: [Suggestion]) -> [Suggestion]? {
        suggestions.first(where: \.isTraditionalAutocomplete).map { [$0] }
    }

    /// The text an option from the traditional autocomplete suggestion is
    /// appended to. The typed word keeps growing after the response landed, so
    /// the whole text is what the option answers: the typed words that read as
    /// a phrase inside the option are replaced, and with no such phrase only
    /// the fragment being typed is. Earlier answers are never reached into.
    func completionPrefix(for option: SuggestionOption) -> String {
        let answeredEnd = min(
            Segments.completedParamsEnd(text: text, completedParams: completedParams),
            text.utf16.count
        )
        let tail = Self.substringUTF16(from: text, start: answeredEnd, length: text.utf16.count - answeredEnd) ?? ""
        let starts = Self.wordStartsUTF16(in: tail)
        let replacedWords = Self.typedPhraseWordCount(optionText: option.text, typedText: tail) ?? 1
        let cut: Int
        if starts.count >= replacedWords {
            cut = answeredEnd + starts[starts.count - replacedWords]
        } else {
            let lastSpace = text.utf16.lastIndex(of: UInt16(UInt8(ascii: " ")))
                .map { text.utf16.distance(from: text.utf16.startIndex, to: $0) + 1 } ?? 0
            cut = max(lastSpace, answeredEnd)
        }
        return Self.substringUTF16(from: text, start: 0, length: cut) ?? ""
    }

    /// `prefix` less its last typed word, for an option whose suggestion says
    /// `completes_word: true`: the option completes that word, so it replaces
    /// it. Only text after the last completed param can be cut. With no typed
    /// word there, `prefix` is cut after its last space instead. Mirrors the
    /// `completes_word === true` branch of React's `computeSelectionPatch`.
    func lastTypedWordCut(of prefix: String) -> String {
        let length = prefix.utf16.count
        let answeredEnd = min(
            Segments.completedParamsEnd(text: text, completedParams: completedParams),
            length
        )
        let tail = Self.substringUTF16(from: prefix, start: answeredEnd, length: length - answeredEnd) ?? ""
        let cut: Int
        if let lastStart = Self.wordStartsUTF16(in: tail).last {
            cut = answeredEnd + lastStart
        } else {
            let lastSpace = prefix.utf16.lastIndex(of: UInt16(UInt8(ascii: " ")))
                .map { prefix.utf16.distance(from: prefix.utf16.startIndex, to: $0) + 1 } ?? 0
            cut = max(lastSpace, answeredEnd)
        }
        return Self.substringUTF16(from: prefix, start: 0, length: cut) ?? ""
    }

    /// How many of the typed words, counted from the end, read as a phrase
    /// inside `optionText`: every typed word but the last equals a whole option
    /// word and the last starts one. Case- and accent-insensitive. `nil` when
    /// the typed text ends in whitespace or not even its last word starts an
    /// option word. Mirrors React's `matchTypedPhrase(...).typedWords`.
    static func typedPhraseWordCount(optionText: String, typedText: String) -> Int? {
        if typedText.last?.isWhitespace == true { return nil }
        let typed = typedText.split(whereSeparator: \.isWhitespace).map { foldWord(String($0)) }
        let words = optionText.split(whereSeparator: \.isWhitespace).map { foldWord(String($0)) }
        for count in stride(from: typed.count, through: 1, by: -1) where count <= words.count {
            let phrase = Array(typed.suffix(count))
            for first in 0...(words.count - count) {
                let wholeWordsMatch = phrase.dropLast().enumerated().allSatisfy { index, word in
                    words[first + index] == word
                }
                if wholeWordsMatch, words[first + count - 1].hasPrefix(phrase[count - 1]) {
                    return count
                }
            }
        }
        return nil
    }

    /// A word reduced to lowercase base letters, so "É" and "e" compare equal.
    private static func foldWord(_ word: String) -> String {
        word.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).lowercased()
    }

    /// UTF-16 offsets where each whitespace-separated word of `text` begins.
    private static func wordStartsUTF16(in text: String) -> [Int] {
        var starts: [Int] = []
        var offset = 0
        var previousIsSpace = true
        for character in text {
            if !character.isWhitespace, previousIsSpace { starts.append(offset) }
            previousIsSpace = character.isWhitespace
            offset += character.utf16.count
        }
        return starts
    }
}
