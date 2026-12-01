import AIAutocompleteCore
import UIKit

/// The empty box's hint (Brad 2026-11-18): the placeholder's lead word ("Find")
/// followed by the first three starting options, one at a time ("Find a table"
/// → "Find a date spot" → "Find trending restaurants"). The option's noun
/// carries its icon. The change is a word swap: words both lines share stay
/// where they are (sliding if they must move); only the words that change fade,
/// 280 ms out and 320 ms in. Mirrors the JS SDK's `render/startingHint.ts`
/// (which also blurs the changing words; UIKit views have no cheap blur, so
/// here they only fade). Change both together.
///
/// A display-only overlay laid over the text view's first line, never part of
/// its text storage, so typing, the caret and `controller.text` are untouched.
@MainActor
final class StartingHintView: UIView {
    struct Option: Equatable {
        let text: String
        /// SF Symbol name, as the dropdown rows draw it.
        let icon: String?
    }

    struct Token: Equatable {
        let key: String
        let text: String
        let icon: String?
    }

    /// How long each option holds before the next swaps in.
    static let holdSeconds: Double = 2.6
    /// Options the hint cycles through.
    static let maxOptions = 3
    static let iconAlpha: CGFloat = 0.7

    private static let outDuration = 0.28
    private static let inDuration = 0.32
    private static let slideDuration = 0.38
    private static let articles: Set<String> = ["a", "an", "the", "some", "my"]

    private struct Word {
        let token: Token
        let label: UILabel
    }

    private(set) var lead = ""
    private(set) var options: [Option] = []
    private(set) var index = 0
    private var words: [Word] = []
    private var font = UIFont.systemFont(ofSize: 16, weight: .light)
    private var color = UIColor.gray
    private var animated = true
    private var cycle: Task<Void, Never>?

    /// Whether the hint is showing (the text view hides its placeholder then).
    var isShowing: Bool { !options.isEmpty }

    /// The words the hint shows now, leaving words excluded.
    var shownText: String { words.map(\.token.text).joined(separator: " ") }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        accessibilityElementsHidden = true
        clipsToBounds = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    // MARK: - Pure helpers

    /// "Find a date spot" with lead "Find" → Find / a / date spot (with its icon).
    static func tokens(_ option: Option, lead: String) -> [Token] {
        var rest = option.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let leadWord = lead.trimmingCharacters(in: .whitespacesAndNewlines)
        var out: [Token] = []
        if !leadWord.isEmpty, rest.lowercased().hasPrefix(leadWord.lowercased() + " ") {
            rest = String(rest.dropFirst(leadWord.count + 1))
                .trimmingCharacters(in: .whitespaces)
        }
        // A lead-in that ends with an article ("Find a") gives way to the
        // option's own ("an apple", "some flowers"), never "Find a apple".
        var leadWords = leadWord.split(whereSeparator: \.isWhitespace).map(String.init)
        var leadArticle: String?
        if leadWords.count > 1, let last = leadWords.last, articles.contains(last.lowercased()) {
            leadArticle = leadWords.removeLast()
        }
        let leadHead = leadWords.joined(separator: " ")
        if !leadHead.isEmpty {
            out.append(Token(key: "w:\(leadHead.lowercased())", text: leadHead, icon: nil))
        }
        var optionArticle: String?
        let parts = rest.split(whereSeparator: \.isWhitespace).map(String.init)
        if parts.count > 1, let first = parts.first, articles.contains(first.lowercased()) {
            optionArticle = first
            rest = parts.dropFirst().joined(separator: " ")
        }
        if let article = optionArticle ?? leadArticle {
            out.append(Token(key: "w:\(article.lowercased())", text: article, icon: nil))
        }
        out.append(Token(key: "c:\(option.icon ?? ""):\(rest)", text: rest, icon: option.icon))
        return out
    }

    /// The hint's options: the first question's options (a traditional
    /// autocomplete answer is not a question), blanks dropped, at most three.
    static func options(from suggestions: [Suggestion]) -> [Option] {
        let question = suggestions.first {
            $0.parameter != "placeholder" && !$0.isTraditionalAutocomplete
        }
        return Array((question?.options ?? [])
            .filter { !$0.text.trimmingCharacters(in: .whitespaces).isEmpty }
            .map { Option(text: $0.text, icon: $0.icon) }
            .prefix(maxOptions))
    }

    // MARK: - Sync

    /// Bring the hint in line with `lead` and `options`. Shows only with at
    /// least two options; otherwise hides and returns false. Without motion it
    /// holds on the first option. Idempotent and safe to call on every render.
    @discardableResult
    func sync(lead: String, options: [Option], font: UIFont, color: UIColor, animated: Bool) -> Bool {
        let shown = Array(options.prefix(Self.maxOptions))
        guard shown.count >= 2 else {
            stop()
            return false
        }
        let styleChanged = font != self.font || color != self.color
        if lead == self.lead, shown == self.options, animated == self.animated, !styleChanged {
            return true
        }
        stop()
        self.lead = lead
        self.options = shown
        self.font = font
        self.color = color
        self.animated = animated
        isHidden = false
        show(Self.tokens(shown[0], lead: lead), animated: animated, first: true)
        startCycling()
        return true
    }

    /// Removes the hint and its timer.
    func stop() {
        cycle?.cancel()
        cycle = nil
        for word in words { word.label.removeFromSuperview() }
        for view in subviews { view.removeFromSuperview() }
        words = []
        options = []
        lead = ""
        index = 0
        isHidden = true
    }

    /// Moves to the next option now (the timer's step; tests call it directly).
    func advance() {
        guard options.count >= 2 else { return }
        index = (index + 1) % options.count
        show(Self.tokens(options[index], lead: lead), animated: animated, first: false)
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        // Off screen nothing cycles; back on screen it picks up where it left off.
        if window == nil {
            cycle?.cancel()
            cycle = nil
        } else {
            startCycling()
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        place(animated: false)
    }

    // MARK: - Private

    private func startCycling() {
        guard cycle == nil, animated, options.count >= 2, window != nil else { return }
        cycle = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(Self.holdSeconds))
                guard !Task.isCancelled, let self else { return }
                self.advance()
            }
        }
    }

    private func makeLabel(_ token: Token) -> UILabel {
        let label = UILabel()
        label.lineBreakMode = .byTruncatingTail
        let text = NSMutableAttributedString()
        if let name = token.icon,
           let symbol = UIImage(
               systemName: name, withConfiguration: UIImage.SymbolConfiguration(font: font)) {
            let tinted = symbol.withTintColor(
                color.withAlphaComponent(color.cgColor.alpha * Self.iconAlpha),
                renderingMode: .alwaysOriginal)
            let attachment = NSTextAttachment(image: tinted)
            let side = font.pointSize
            attachment.bounds = CGRect(
                x: 0, y: (font.capHeight - side) / 2,
                width: side * tinted.size.width / max(tinted.size.height, 1), height: side)
            text.append(NSAttributedString(attachment: attachment))
            text.append(NSAttributedString(string: "\u{2009}", attributes: [.font: font]))
        }
        text.append(NSAttributedString(
            string: token.text, attributes: [.font: font, .foregroundColor: color]))
        label.attributedText = text
        return label
    }

    /// Frames for `tokens` laid out left to right from the view's origin.
    private func frames(for labels: [UILabel]) -> [CGRect] {
        let space = (" " as NSString).size(withAttributes: [.font: font]).width
        let height = ceil(font.lineHeight)
        var x: CGFloat = 0
        return labels.map { label in
            let width = ceil(label.sizeThatFits(CGSize(width: .greatestFiniteMagnitude, height: height)).width)
            // The last word truncates rather than running past the box.
            let fitted = max(0, min(width, bounds.width - x))
            defer { x += width + space }
            return CGRect(x: x, y: 0, width: fitted, height: height)
        }
    }

    private func place(animated: Bool) {
        let target = frames(for: words.map(\.label))
        for (word, frame) in zip(words, target) where word.label.frame != frame {
            if animated {
                UIViewPropertyAnimator(duration: Self.slideDuration, curve: .easeInOut) {
                    word.label.frame = frame
                }.startAnimation()
            } else {
                word.label.frame = frame
            }
        }
    }

    private func show(_ tokens: [Token], animated: Bool, first: Bool) {
        let nextKeys = Set(tokens.map(\.key))
        // Words leaving: fade them where they stand.
        for word in words where !nextKeys.contains(word.token.key) {
            let label = word.label
            if animated {
                UIView.animate(
                    withDuration: Self.outDuration, delay: 0, options: [.curveEaseInOut],
                    animations: { label.alpha = 0 },
                    completion: { _ in label.removeFromSuperview() })
            } else {
                label.removeFromSuperview()
            }
        }
        let kept = Dictionary(words.map { ($0.token.key, $0) }, uniquingKeysWith: { first, _ in first })
        var arriving: [UILabel] = []
        words = tokens.map { token in
            if let word = kept[token.key] { return word }
            let label = makeLabel(token)
            addSubview(label)
            arriving.append(label)
            return Word(token: token, label: label)
        }
        // Kept words slide to their new place; arriving ones start in theirs.
        let target = frames(for: words.map(\.label))
        for (offset, label) in arriving.enumerated() {
            if let idx = words.firstIndex(where: { $0.label === label }) { label.frame = target[idx] }
            guard animated else { continue }
            label.alpha = 0
            let delay = first ? 0.08 * Double(offset) : 0.18 + 0.06 * Double(offset)
            UIView.animate(
                withDuration: Self.inDuration, delay: delay, options: [.curveEaseInOut],
                animations: { label.alpha = 1 })
        }
        place(animated: animated)
    }
}
