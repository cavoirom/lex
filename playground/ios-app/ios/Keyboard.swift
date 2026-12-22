import CoreGraphics
import Foundation

// The macOS tests use the same geometry, touch and text handling without UIKit.
#if os(iOS)
import CoreText
import UIKit
import UIKit.UIGestureRecognizerSubclass
#endif

// Lex iOS keyboard extension.
//
// Adapts the macOS app's idea (engine-driven synthetic-backspace + replacement
// reconciliation, with liblex as the single source of truth) to a custom
// keyboard. There is no CGEventTap here: the extension *is* the keyboard, so it
// reconciles against the host text field through UITextDocumentProxy
// (insertText / deleteBackward) instead of synthesising key events.

// MARK: - Engine wrapper

// Thin wrapper over the liblex C ABI. Pure C interop, no UIKit; mirrors the
// macOS app's LexEngine so the proven behaviour carries over verbatim.
private final class LexEngine {
    // The internal state of the engine. DO NOT READ.
    private let state: UnsafeMutableRawPointer
    // The memory to receive the replacement characters from engine.
    private var replacement_buffer: [UInt16] = [UInt16](
        repeating: 0,
        count: Int(lex_replacement_buffer_length)
    )
    // The memory to receive the number of replacement characters from engine.
    private var replacement_count: UInt8 = 0

    init() {
        let byte_count = Int(lex_state_size)
        let alignment = Int(lex_state_alignment)
        let state = UnsafeMutableRawPointer.allocate(
            byteCount: byte_count,
            alignment: alignment
        )
        lex_init(state)
        self.state = state
    }

    deinit {
        self.state.deallocate()
    }

    func reset() {
        lex_init(self.state)
    }

    // Continue an existing word. Returns false and keeps the state when the engine rejects it.
    func restore(_ word: String) -> Bool {
        return Array(word.utf16).withUnsafeBufferPointer { units in
            guard let base = units.baseAddress, let count = UInt8(exactly: units.count),
                lex_is_valid_word(base, count)
            else { return false }
            lex_init_utf16_string(self.state, base, count)
            return true
        }
    }

    func add(_ unicode_scalar: Unicode.Scalar) {
        guard unicode_scalar.isASCII else {
            return
        }
        lex_add(self.state, UInt8(unicode_scalar.value))
    }

    func backspace() {
        if !self.buffer_empty() {
            lex_backspace(self.state)
        }
    }

    func buffer_full() -> Bool {
        return lex_buffer_full(self.state)
    }

    func buffer_empty() -> Bool {
        return lex_buffer_empty(self.state)
    }

    func buffer_effective_full() -> Bool {
        return lex_buffer_effective_full(self.state)
    }

    func synthetic_backspaces() -> Int {
        return Int(lex_calculate_synthetic_backspaces(self.state))
    }

    // Compose the current replacement string. The closure is only invoked when
    // the engine produced at least one character.
    func compose_replacement(_ body: (UnsafeBufferPointer<UInt16>) -> Void) {
        self.replacement_count = 0
        lex_compose_utf16_string_replacement(
            self.state,
            &self.replacement_buffer,
            &self.replacement_count
        )
        let count = Int(self.replacement_count)
        guard count > 0 else {
            return
        }
        self.replacement_buffer.withUnsafeBufferPointer { buffer in
            guard let base = buffer.baseAddress else {
                return
            }
            body(UnsafeBufferPointer(start: base, count: count))
        }
    }
}

// MARK: - Keyboard view controller (principal class)

#if os(iOS)
final class KeyboardViewController: UIInputViewController {
    private let input = KeyboardInput()
    private let keyboard_view = KeyboardView()
    private var handling_key = false
    // A field that loses focus first reports Return .default with the previous keyboard
    // type. On a close, viewWillDisappear follows and the keyboard slides out. On a field
    // switch, another textDidChange brings the new field. Hold that one change, so a closing
    // keyboard keeps its Return label. The next textDidChange always applies the host state.
    private var return_reset_held = false
    // The field settings from the last textDidChange. Only textDidChange reads them: UIKit calls
    // it while its XPC thread waits, so the host state cannot change during the read. A read in
    // viewIsAppearing can race a host state change and crash in _controllerState.
    private var host: (type: UIKeyboardType, return_key: UIReturnKeyType, shows_globe: Bool)?

    override func viewDidLoad() {
        super.viewDidLoad()

        // Keep UIKit's keyboard height to avoid a resize during presentation.
        self.keyboard_view.emit = { [weak self] action in
            self?.handle_action(action)
        }
        self.keyboard_view.frame = self.view.bounds
        self.keyboard_view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        self.view.addSubview(self.keyboard_view)
    }

    isolated deinit {
        // UIKit can keep the root view alive after the controller is gone.
        self.keyboard_view.removeFromSuperview()
    }

    override func viewIsAppearing(_ animated: Bool) {
        super.viewIsAppearing(animated)
        self.keyboard_view.cancel_tracking()
        self.input.begin_input()
        // textDidChange brings the host settings before viewWillAppear. Apply them before the
        // keyboard reaches its final size, so the first visible frame already shows the field's
        // keys. Never read documentIdentifier: it crashes during host transitions.
        self.refresh_layout()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        self.keyboard_view.isUserInteractionEnabled = true
        // Apply a textDidChange that came during the slide-in.
        self.refresh_layout(hold_return_reset: !self.return_reset_held)
    }

    override func viewWillDisappear(_ animated: Bool) {
        self.keyboard_view.isUserInteractionEnabled = false
        self.return_reset_held = false
        self.end_input()
        super.viewWillDisappear(animated)
    }

    override func textWillChange(_ textInput: UITextInput?) {
        // A field switch can leave the keyboard visible and the text before the cursor unchanged.
        guard self.keyboard_view.isUserInteractionEnabled, !self.handling_key else { return }
        self.end_input()
    }

    override func textDidChange(_ textInput: UITextInput?) {
        guard !self.handling_key else { return }
        let proxy = self.textDocumentProxy
        self.host = (
            proxy.keyboardType ?? .default, proxy.returnKeyType ?? .default,
            self.needsInputModeSwitchKey
        )
        guard self.keyboard_view.isUserInteractionEnabled else { return }
        self.refresh_layout(hold_return_reset: !self.return_reset_held)
    }

    private func end_input() {
        self.keyboard_view.cancel_tracking()
        self.input.end_input()
    }

    private func refresh_layout(hold_return_reset: Bool = false) {
        guard let host = self.host else { return }
        let applied = self.keyboard_view.configure(
            type: host.type,
            return_key: host.return_key,
            shows_globe: host.shows_globe,
            hold_return_reset: hold_return_reset
        )
        self.return_reset_held = !applied
    }

    private func handle_action(_ action: KeyAction) {
        // Ignore change callbacks during Lex's own delete/insert sequence.
        self.handling_key = true
        defer { self.handling_key = false }
        let text: String
        switch action {
        case .character(let character): text = character
        case .space: text = " "
        case .enter: text = "\n"
        case .backspace:
            self.input.handle_backspace(in: self.textDocumentProxy)
            return
        case .next_keyboard:
            self.advanceToNextInputMode()
            return
        case .shift, .plane:
            return
        }
        self.input.handle_character(
            text, in: self.textDocumentProxy, at: ProcessInfo.processInfo.systemUptime
        )
    }
}
#endif

// MARK: - Reconciliation

// A word of this many UTF-16 units leaves the engine no room for the next key.
private let context_limit = Int(lex_replacement_buffer_length)

private func context_tail(_ before: String) -> String {
    return String(decoding: before.utf16.suffix(context_limit), as: UTF16.self)
}

// Find the whole word that ends at the cursor. The engine decides whether it can continue the
// word, so digits and combining marks stay in the candidate. Never retry a shorter suffix.
func restore_candidate(before: String?, after: @autoclosure () -> String?) -> String? {
    guard let before else { return nil }
    let scalars = context_tail(before).unicodeScalars
    let separator = scalars.lastIndex {
        $0.properties.isWhitespace || CharacterSet.punctuationCharacters.contains($0)
    }
    let start = separator.map { scalars.index(after: $0) } ?? scalars.startIndex
    let word = String(scalars[start...])
    guard !word.isEmpty, word.utf16.count < context_limit else { return nil }
    // The set includes combining marks. Missing text after the cursor counts as the word end.
    if let next = after()?.unicodeScalars.first, CharacterSet.alphanumerics.contains(next) {
        return nil
    }
    return word
}

#if os(iOS)
@MainActor
#endif
final class KeyboardInput {
    private let engine = LexEngine()

    // The text we believe sits immediately before the cursor (the engine's
    // currently composed word). Used as a guardrail to detect external changes
    // (cursor moves, host edits): if the document no longer ends with this, the
    // world changed under us and we start a fresh composition.
    private var owned_suffix: String = ""

    // Restoring a word trusts text that Lex only read. The values below prevent it while that
    // text can be stale. They never delay a key or change an active composition.
    private var restoration_blocked = false
    private var restore_after = -Double.infinity
    private var last_letter = -Double.infinity
    // The text before the last Backspace. The next key checks that the host removed something.
    private var tail_before_deletion: String?

    init() {
        // The owned suffix only ever holds the engine's current composition, so
        // reserve once up front and clear it in place (keeping capacity) on every
        // reset to avoid reallocating the backing storage during typing.
        self.owned_suffix.reserveCapacity(context_limit)
    }

    func begin_input() {
        self.end_input()
        self.restoration_blocked = false
        self.tail_before_deletion = nil
    }

    // The host changed the text or the cursor. If this ends a word, the context can still miss
    // the last letters for a moment. The 0.5 s limit is a heuristic, not an iOS guarantee.
    func end_input() {
        if !self.engine.buffer_empty() { self.restore_after = self.last_letter + 0.5 }
        self.reset_composition()
    }

    // Drop the current composition: clear the engine and the owned-suffix model.
    // The string is emptied in place so the capacity reserved in init survives
    // across resets.
    private func reset_composition() {
        self.engine.reset()
        self.owned_suffix.removeAll(keepingCapacity: true)
    }

    // A host can clear the field or move the cursor without notifying the keyboard.
    // Check the suffix at the next key, after any edits from the previous key have settled.
    // Returns false when this ends the composition.
    @discardableResult
    private func reconcile_external_change(_ before: String?) -> Bool {
        guard !self.owned_suffix.isEmpty, before?.hasSuffix(self.owned_suffix) != true else {
            return true
        }
        self.end_input()
        return false
    }

    // A host can keep deleted text in the context, and a second read cannot detect it. Check at
    // the next key, because some hosts update the context late.
    private func check_last_deletion(_ before: String?) {
        guard let tail = self.tail_before_deletion else { return }
        self.tail_before_deletion = nil
        if let before, context_tail(before) == tail { self.restoration_blocked = true }
    }

    func handle_character(_ text: String, in proxy: UITextDocumentProxy, at time: Double) {
        let before = proxy.documentContextBeforeInput
        self.check_last_deletion(before)

        // Only ASCII letters flow through the engine. Everything else (digits,
        // symbols) is inserted verbatim and ends the current composition.
        let scalars = text.unicodeScalars
        let is_single_ascii_alpha: Bool = {
            guard text.count == 1, scalars.count == 1, let v = scalars.first?.value else {
                return false
            }
            return (v >= 65 && v <= 90) || (v >= 97 && v <= 122)
        }()

        guard is_single_ascii_alpha, let scalar = scalars.first else {
            self.reset_composition()
            proxy.insertText(text)
            return
        }

        // Continue a committed word. This changes no text. The key then takes the normal path.
        if self.reconcile_external_change(before), self.engine.buffer_empty(),
            !self.restoration_blocked, time >= self.restore_after,
            proxy.selectedText?.isEmpty != false,
            let word = restore_candidate(before: before, after: proxy.documentContextAfterInput),
            self.engine.restore(word) {
            self.owned_suffix += word
        }
        self.last_letter = time
        if self.engine.buffer_full() {
            self.reset_composition()
        }

        if self.engine.buffer_effective_full() {
            // No room left to compose; append literally but keep the engine in
            // sync so backspace tracking stays correct.
            self.engine.add(scalar)
            proxy.insertText(text)
            self.owned_suffix += text
            return
        }

        // Normal path: feed the engine, then mirror its delete/insert against
        // both the host document and the owned-suffix model. liblex returns the
        // tail segment from its modification index (e.g. "nuowc" -> "ươc") plus
        // the count of previously committed characters to drop, so the visible
        // text becomes owned_suffix.dropLast(backspaces) + composed.
        self.engine.add(scalar)
        let backspaces = self.engine.synthetic_backspaces()

        // The suffix was checked before the synchronous engine call. A selection
        // would consume the first delete instead of the last composed character.
        if backspaces > 0, let selection = proxy.selectedText, !selection.isEmpty {
            self.reset_composition()
            proxy.insertText(text)
            return
        }

        var composed = ""
        self.engine.compose_replacement { buffer in
            composed = String(utf16CodeUnits: buffer.baseAddress!, count: buffer.count)
        }

        // Fail safe: never delete host text we cannot account for. If the engine
        // produced no replacement, or asks to drop more than we own, reset and
        // insert the key literally rather than corrupting the document.
        guard !composed.isEmpty, self.remove_owned_suffix_chars(backspaces) else {
            self.reset_composition()
            proxy.insertText(text)
            return
        }

        for _ in 0..<backspaces {
            proxy.deleteBackward()
        }
        proxy.insertText(composed)
        self.owned_suffix += composed
    }

    // Drop `count` characters from the owned-suffix model, mirroring the
    // synthetic backspaces sent to the document. Returns false (without
    // mutating) when we do not own that many characters — a desync signal.
    private func remove_owned_suffix_chars(_ count: Int) -> Bool {
        guard count >= 0, count <= self.owned_suffix.count else {
            return false
        }
        for _ in 0..<count {
            self.owned_suffix.removeLast()
        }
        return true
    }

    func handle_backspace(in proxy: UITextDocumentProxy) {
        let before = proxy.documentContextBeforeInput
        self.check_last_deletion(before)
        if proxy.selectedText?.isEmpty == false {
            // After this deletion, iOS can report stale text until the keyboard appears again.
            self.restoration_blocked = true
            self.reset_composition()
            proxy.deleteBackward()
            return
        }

        self.reconcile_external_change(before)
        self.engine.backspace()
        proxy.deleteBackward()
        if !self.owned_suffix.isEmpty {
            self.owned_suffix.removeLast()
        }
        // Blank lines can look the same before and after a deletion, so skip line breaks.
        if let before, let last = before.last, !last.isNewline {
            self.tail_before_deletion = context_tail(before)
        }
    }
}

#if os(iOS)
// MARK: - Keyboard view and touch handling

// A plain control, not a UIButton: with Show Borders on, iOS underlines every UIButton title,
// but the native keyboard draws no underline.
private final class KeyButton: UIControl {
    private static let key_color = UIColor { traits in
        UIColor(white: 1, alpha: traits.userInterfaceStyle == .dark ? 0.16 : 0.98)
    }
    private static let pressed_color = UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(white: 0.68, alpha: 0.95) : UIColor(white: 0.74, alpha: 0.90)
    }
    // Sizes and raises below come from iOS 27 screenshots. A raise moves the title or symbol
    // up from the centre of the key. Lowercase letters, "." and "," use 25 pt. Capitals and
    // other characters use 22 pt.
    // iOS draws character labels with case-sensitive forms: they raise "-", "(", ")" and "@"
    // to the centre of the digits, and make "#" upright. The iOS ":" is the plain form,
    // because the case form sits 3 pt higher.
    private static let letter_font = KeyButton.cased_font(25)
    private static let character_font = KeyButton.cased_font(22)
    private static let colon_font = UIFont.systemFont(ofSize: 22)
    private static let function_font = UIFont.systemFont(ofSize: 18)
    // At 13.5 pt, "#+=" matches the iOS label width and stroke weight.
    private static let symbols_plane_font = KeyButton.cased_font(13.5)
    private static let symbol_config = UIImage.SymbolConfiguration(pointSize: 20, weight: .regular)
    // Shift, Delete and Return are 5% smaller than the globe.
    private static let key_symbol_config = UIImage.SymbolConfiguration(
        pointSize: 19, weight: .regular)
    // Fitted to the "A" on the iOS Space key: SF Pro Compressed, gray 204 on a white key.
    // The dark color is an estimate.
    private static let indicator_font = UIFont.systemFont(
        ofSize: 13.5, weight: .regular, width: .compressed)
    private static let indicator_color = UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(white: 1, alpha: 0.3) : UIColor(white: 0, alpha: 0.2)
    }

    private static func cased_font(_ size: CGFloat) -> UIFont {
        let descriptor = UIFont.systemFont(ofSize: size).fontDescriptor.addingAttributes([
            .featureSettings: [[
                UIFontDescriptor.FeatureKey.type: kCaseSensitiveLayoutType,
                UIFontDescriptor.FeatureKey.selector: kCaseSensitiveLayoutOnSelector,
            ]]
        ])
        return UIFont(descriptor: descriptor, size: size)
    }

    private var raise: CGFloat = 0 {
        didSet {
            if self.raise != oldValue { self.setNeedsLayout() }
        }
    }

    override var isHighlighted: Bool {
        didSet {
            self.backgroundColor = self.isHighlighted ? Self.pressed_color : Self.key_color
        }
    }

    // A reused key can switch between text, a symbol and a blank Space.
    private var label: UILabel?
    private var image_view: UIImageView?
    // Only Space creates it, so most keys never allocate it.
    private var indicator: UILabel?

    override func layoutSubviews() {
        super.layoutSubviews()
        let scale = max(self.traitCollection.displayScale, 1)
        if let indicator = self.indicator {
            // Text right edge 4.77 pt and baseline 6 pt inside the key, as the iOS "A".
            let x = self.bounds.maxX - 4.77 - indicator.bounds.width
            let y = self.bounds.maxY - 6 - indicator.font.ascender
            indicator.frame.origin = CGPoint(
                x: (x * scale).rounded() / scale, y: (y * scale).rounded() / scale)
        }

        let view: UIView
        if let label = self.label, !label.isHidden {
            label.frame.size = CGSize(
                width: self.bounds.width, height: label.sizeThatFits(self.bounds.size).height)
            view = label
        } else if let image_view = self.image_view, !image_view.isHidden {
            image_view.sizeToFit()
            view = image_view
        } else {
            return
        }

        let x = self.bounds.midX - view.bounds.width / 2
        let y = self.bounds.midY - view.bounds.height / 2 - self.raise
        view.frame.origin = CGPoint(
            x: (x * scale).rounded() / scale, y: (y * scale).rounded() / scale)
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        self.layer.cornerCurve = .continuous
        self.layer.cornerRadius = 8
        self.backgroundColor = Self.key_color
        self.tintColor = .label
        self.isAccessibilityElement = true
        self.accessibilityTraits = .keyboardKey
    }

    // UIButton did this for assistive technologies. Raw touches go through KeyboardView.
    override func accessibilityActivate() -> Bool {
        self.sendActions(for: .touchUpInside)
        return true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func title(
        _ text: String, font: UIFont = KeyButton.function_font, raise: CGFloat = 0.8
    ) {
        let label = self.label ?? UILabel()
        if self.label == nil {
            label.textColor = .label
            label.textAlignment = .center
            label.adjustsFontSizeToFitWidth = true
            label.minimumScaleFactor = 0.5
            self.addSubview(label)
            self.label = label
        }
        self.raise = raise
        self.image_view?.isHidden = true
        label.isHidden = false
        label.text = text
        label.font = font
        self.setNeedsLayout()
        self.accessibilityLabel = text
    }

    private func symbol(
        _ name: String, _ label: String,
        config: UIImage.SymbolConfiguration = KeyButton.symbol_config, raise: CGFloat = 0
    ) {
        let image_view = self.image_view ?? UIImageView()
        if self.image_view == nil {
            self.addSubview(image_view)
            self.image_view = image_view
        }
        self.raise = raise
        self.label?.isHidden = true
        image_view.isHidden = false
        image_view.image = UIImage(systemName: name, withConfiguration: config)
        self.setNeedsLayout()
        self.accessibilityLabel = label
    }

    func render(_ key: KeyboardLayout.Key, shift: ShiftState, return_key: UIReturnKeyType) {
        self.indicator?.isHidden = key.action != .space
        switch key.action {
        case .character(let text) where text.first?.isLetter == true:
            if shift == .off {
                self.title(text, font: Self.letter_font, raise: 2.2)
            } else {
                self.title(text.uppercased(), font: Self.character_font, raise: 0)
            }
        case .character(let text) where text == "." || text == ",":
            // Above Space, these sit below the baseline of "?". In the bottom row, "." is raised.
            self.title(text, font: Self.letter_font, raise: key.row == 3 ? 3.7 : -0.8)
        case .character(let text):
            // iOS shows typographic quotes. The keys still insert straight quotes.
            let label = text == "\"" ? "\u{201D}" : text == "'" ? "\u{2019}" : text
            let font = text == ":" ? Self.colon_font : Self.character_font
            self.title(label, font: font, raise: 1.3)
        case .shift:
            let name = shift == .off ? "shift" : shift == .on ? "shift.fill" : "capslock.fill"
            let label = shift == .locked ? "caps lock" : "shift"
            self.symbol(name, label, config: Self.key_symbol_config, raise: -0.7)
        case .plane(let plane):
            switch plane {
            case .letters: self.title("ABC", raise: 1.1)
            case .numbers: self.title("123")
            case .symbols: self.title("#+=", font: Self.symbols_plane_font, raise: 0.9)
            }
        case .backspace:
            self.symbol("delete.left", "delete", config: Self.key_symbol_config, raise: -0.7)
        case .next_keyboard: self.symbol("globe", "next keyboard")
        case .space:
            self.raise = 0
            self.label?.isHidden = true
            self.image_view?.isHidden = true
            if self.indicator == nil {
                let indicator = UILabel()
                indicator.text = "LEX"
                indicator.font = Self.indicator_font
                indicator.textColor = Self.indicator_color
                indicator.sizeToFit()
                self.addSubview(indicator)
                self.indicator = indicator
                self.setNeedsLayout()
            }
            self.accessibilityLabel = "space"
        case .enter:
            // Measured on the "go" arrow; the other Return symbols are assumed to match.
            let config = Self.key_symbol_config
            switch return_key {
            case .go: self.symbol("arrow.forward", "go", config: config, raise: 1.7)
            case .google, .yahoo, .search:
                self.symbol("magnifyingglass", "search", config: config, raise: 1.7)
            case .send: self.title("Send")
            case .next: self.title("Next")
            case .done: self.title("Done")
            case .continue: self.title("Continue")
            case .join: self.title("Join")
            case .route: self.title("Route")
            case .emergencyCall: self.title("Emergency Call")
            default: self.symbol("return", "return", config: config, raise: 1.7)
            }
        }
    }
}

final class KeyboardView: UIView {
    var emit: ((KeyAction) -> Void)?

    private var buttons: [KeyButton] = []
    private var layout: KeyboardLayout?
    private var display_scale: CGFloat = 0
    private var plane: KeyPlane = .letters
    // Nil until the controller applies the host settings. Keys drawn before then would show
    // defaults and change in front of the user, such as Return turning into the Go arrow.
    private var field: KeyboardLayout.Field?
    private var shows_globe = false
    private var return_key: UIReturnKeyType = .default
    private var shift = ShiftKey() {
        didSet {
            if self.shift.state != oldValue.state { self.render_shift() }
        }
    }
    private var repeat_timer: Timer?
    private var repeat_touch: ObjectIdentifier?
    private var touches = KeyboardTouches()

    override init(frame: CGRect) {
        super.init(frame: frame)
        self.isUserInteractionEnabled = false
        self.isMultipleTouchEnabled = true
        self.clipsToBounds = true
        // Fully transparent gaps can lose touches before the keyboard receives them.
        self.isOpaque = false
        self.backgroundColor = UIColor(white: 0, alpha: 0.001)
        self.buttons.reserveCapacity(33)

        let recognizer = KeyTouchRecognizer(target: nil, action: nil)
        recognizer.delaysTouchesEnded = false
        self.addGestureRecognizer(recognizer)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        self.repeat_timer?.invalidate()
    }

    // Inherit the controller's style. After resume, keyboardAppearance can report light
    // while the system keyboard background stays dark.
    // With `hold_return_reset`, a change that only resets Return to .default is not drawn.
    // Returns false when it holds back that change.
    func configure(
        type: UIKeyboardType, return_key: UIReturnKeyType, shows_globe: Bool,
        hold_return_reset: Bool
    ) -> Bool {
        let field: KeyboardLayout.Field
        switch type {
        case .URL, .webSearch: field = .web
        case .emailAddress: field = .email
        default: field = .text
        }
        if self.shows_globe != shows_globe || self.field != field {
            self.shows_globe = shows_globe
            self.field = field
            self.return_key = return_key
            self.update_layout(force: true)
            return true
        }
        if hold_return_reset, return_key == .default, self.return_key != .default {
            return false
        }
        self.update_return_key(return_key)
        return true
    }

    private func update_return_key(_ return_key: UIReturnKeyType) {
        guard self.return_key != return_key else { return }
        self.return_key = return_key
        guard let keys = self.layout?.keys, let key = keys.last else { return }
        UIView.performWithoutAnimation {
            self.buttons[keys.count - 1].render(
                key, shift: self.shift.state, return_key: return_key)
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        self.update_layout(force: false)
    }

    private func update_layout(force: Bool) {
        guard let field = self.field else { return }
        let bounds = self.bounds.inset(by: self.safeAreaInsets)
        let scale = self.traitCollection.displayScale
        guard force || self.layout?.bounds != bounds || self.display_scale != scale else { return }
        self.cancel_tracking()
        let needs_content = force || self.layout == nil
        self.display_scale = scale
        self.layout = KeyboardLayout(
            bounds: bounds, plane: self.plane, field: field,
            shows_globe: self.shows_globe, scale: scale
        )
        // A host can briefly supply an unusable frame. Keep the last paint
        // clipped to the view, but do not route touches through stale geometry.
        guard let layout = self.layout else { return }
        UIView.performWithoutAnimation {
            for (index, key) in layout.keys.enumerated() {
                if index == self.buttons.count {
                    let button = KeyButton(frame: key.frame)
                    button.tag = index
                    button.addTarget(self, action: #selector(self.activate(_:)), for: .touchUpInside)
                    self.addSubview(button)
                    self.buttons.append(button)
                }
                let button = self.buttons[index]
                button.frame = key.frame
                button.isHidden = false
                if needs_content {
                    button.render(key, shift: self.shift.state, return_key: self.return_key)
                }
            }
            for button in self.buttons.dropFirst(layout.keys.count) {
                button.isHidden = true
            }
        }
    }

    // Route raw touches through the grid, including the transparent gaps.
    // Assistive technologies can still activate the individual buttons.
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        self.isUserInteractionEnabled && !self.isHidden && self.bounds.contains(point) ? self : nil
    }

    @objc private func activate(_ sender: KeyButton) {
        guard self.isUserInteractionEnabled, let layout = self.layout, !sender.isHidden else { return }
        self.perform_key(layout.keys[sender.tag].action)
    }

    // Observe touches before an edge gesture can delay delivery to the view. Stay in
    // .possible until the last finger lifts so Lex never claims the system gesture.
    private final class KeyTouchRecognizer: UIGestureRecognizer {
        // Layout changes can clear the keyboard's presses while fingers are still down.
        private var active_touches = 0

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
            guard let keyboard = self.view as? KeyboardView else { return }
            self.active_touches += touches.count
            if touches.count == 1, let touch = touches.first {
                keyboard.begin(touch)
            } else {
                for touch in touches.sorted(by: { $0.timestamp < $1.timestamp }) {
                    keyboard.begin(touch)
                }
            }
        }

        override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
            guard let keyboard = self.view as? KeyboardView else { return }
            for touch in touches { keyboard.move(touch) }
        }

        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
            self.finish(touches, cancelled: false)
        }

        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
            self.finish(touches, cancelled: true)
        }

        private func finish(_ touches: Set<UITouch>, cancelled: Bool) {
            guard let keyboard = self.view as? KeyboardView else { return }
            for touch in touches {
                keyboard.finish(touch, cancelled: cancelled)
            }
            self.active_touches -= touches.count
            if self.active_touches == 0 { self.state = .failed }
        }

        override func reset() {
            super.reset()
            self.active_touches = 0
            (self.view as? KeyboardView)?.cancel_tracking()
        }
    }

    private func begin(_ touch: UITouch) {
        let id = ObjectIdentifier(touch)
        guard let layout = self.layout,
            let press = self.touches.begin(id, at: touch.location(in: self), in: layout)
        else { return }
        // Another finger must not type into an ongoing repeat deletion.
        if self.repeat_touch != nil { self.stop_repeat() }
        self.buttons[press.index].isHighlighted = true
        guard let action = press.action else {
            // Return and Globe act on release. For a Shift hold, they count as another key now.
            self.shift.key(input: false)
            return
        }
        if action == .backspace { self.start_repeat(id) }
        if action == .shift {
            self.shift.press(at: touch.timestamp)
        } else {
            self.perform_key(action)
        }
    }

    private func move(_ touch: UITouch) {
        let id = ObjectIdentifier(touch)
        guard let layout = self.layout,
            let index = self.touches.move(id, to: touch.location(in: self), in: layout)
        else { return }
        self.buttons[index].isHighlighted = self.touches.is_pressed(index)
        if self.repeat_touch == id { self.stop_repeat() }
    }

    private func finish(_ touch: UITouch, cancelled: Bool) {
        let id = ObjectIdentifier(touch)
        guard let layout = self.layout,
            let press = self.touches.finish(
                id, at: cancelled ? nil : touch.location(in: self), in: layout
            )
        else { return }
        if self.repeat_touch == id { self.stop_repeat() }
        let pressed = self.touches.is_pressed(press.index)
        // The last finger on Shift ends the hold, also when its touch is cancelled.
        if !pressed && layout.keys[press.index].action == .shift {
            self.shift.release(at: touch.timestamp)
        }
        self.buttons[press.index].isHighlighted = pressed
        if let action = press.action { self.perform_key(action) }
    }

    func cancel_tracking() {
        self.stop_repeat()
        self.shift.release(at: ProcessInfo.processInfo.systemUptime)
        self.touches.cancel_all { index in self.buttons[index].isHighlighted = false }
    }

    private func perform_key(_ action: KeyAction) {
        switch action {
        case .shift:
            // Only assistive technologies get here. They activate Shift as a quick tap.
            let now = ProcessInfo.processInfo.systemUptime
            self.shift.press(at: now)
            self.shift.release(at: now)
        case .plane where self.shift.held:
            return
        case .plane:
            break
        case .character(let text) where text.first?.isLetter == true && self.shift.state != .off:
            self.shift.key(input: true)
            self.emit?(.character(text.uppercased()))
        default:
            self.shift.key(input: action != .next_keyboard)
            self.emit?(action)
        }

        let target = self.plane.after(action)
        if target != self.plane {
            // Shift is on the letters plane only.
            self.shift = ShiftKey()
            self.plane = target
            self.update_layout(force: true)
        }
    }

    private func render_shift() {
        guard let layout = self.layout else { return }
        let shift = self.shift.state
        UIView.performWithoutAnimation {
            for (index, key) in layout.keys.enumerated() {
                switch key.action {
                case .character(let text) where text.first?.isLetter == true:
                    self.buttons[index].render(key, shift: shift, return_key: self.return_key)
                case .shift:
                    self.buttons[index].render(key, shift: shift, return_key: self.return_key)
                default: break
                }
            }
        }
    }

    private func start_repeat(_ id: ObjectIdentifier) {
        self.repeat_touch = id
        let timer = Timer(fire: Date(timeIntervalSinceNow: 0.32), interval: 0.055, repeats: true) {
            [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.repeat_touch == id else { return }
                self.emit?(.backspace)
            }
        }
        self.repeat_timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func stop_repeat() {
        self.repeat_timer?.invalidate()
        self.repeat_timer = nil
        self.repeat_touch = nil
    }
}
#endif

// MARK: - Keyboard layout and hit testing

enum KeyPlane {
    case letters, numbers, symbols

    func after(_ action: KeyAction) -> KeyPlane {
        switch action {
        case .plane(let target): return target
        case .space, .enter, .character("'"): return .letters
        default: return self
        }
    }
}

enum KeyAction: Equatable {
    case character(String)
    case backspace, shift, space, enter, next_keyboard
    case plane(KeyPlane)

    var on_release: Bool {
        switch self {
        case .enter, .next_keyboard: return true
        default: return false
        }
    }
}

enum ShiftState {
    case off, on, locked
}

// Implements docs/shift-key-specification.md. Times are seconds since system startup.
struct ShiftKey {
    // The limit for a quick tap and for a double tap.
    static let tap_limit = 0.3

    private(set) var state = ShiftState.off
    // The caller releases Shift when the last finger on it comes up.
    private(set) var held = false
    // The state before the press that started the hold.
    private var before = ShiftState.off
    // Another key went down or acted after the last Shift press.
    private var other_key = false
    private var last_press = -Double.infinity

    mutating func press(at time: Double) {
        guard !self.held else { return }
        let double_tap =
            self.state != .locked && !self.other_key && time - self.last_press < Self.tap_limit
        self.held = true
        self.before = self.state
        self.other_key = false
        self.last_press = time
        self.state = double_tap ? .locked : .on
    }

    mutating func release(at time: Double) {
        guard self.held else { return }
        self.held = false
        // Only a double tap gives locked during a hold, and the release keeps it.
        guard self.state == .on else { return }
        let quick = time - self.last_press < Self.tap_limit
        switch self.before {
        case .off: self.state = self.other_key ? .off : .on
        case .on: self.state = .off
        case .locked: self.state = self.other_key || quick ? .off : .on
        }
    }

    // Another key goes down or acts. Without a hold, an input ends a one-shot Shift.
    mutating func key(input: Bool) {
        self.other_key = true
        if input && !self.held && self.state == .on { self.state = .off }
    }
}

// Each finger owns its original key. No touch waits for another finger to lift.
struct KeyboardTouches {
    private struct Press {
        let id: ObjectIdentifier
        let index: Int
        var inside = true

        func contains(_ point: CGPoint, in layout: KeyboardLayout) -> Bool {
            layout.index(at: point, retaining: self.inside ? self.index : nil) == self.index
        }
    }
    private var presses: [Press] = []

    init() {
        self.presses.reserveCapacity(4)
    }

    func is_pressed(_ index: Int) -> Bool {
        self.presses.contains { $0.index == index && $0.inside }
    }

    mutating func begin(_ id: ObjectIdentifier, at point: CGPoint, in layout: KeyboardLayout)
        -> (index: Int, action: KeyAction?)?
    {
        guard let index = layout.index(at: point) else { return nil }
        self.presses.append(Press(id: id, index: index))
        let action = layout.keys[index].action
        return (index, action.on_release ? nil : action)
    }

    // Only Delete repeat and release actions depend on the finger's current position.
    mutating func move(_ id: ObjectIdentifier, to point: CGPoint, in layout: KeyboardLayout) -> Int? {
        guard let i = self.presses.firstIndex(where: { $0.id == id }) else { return nil }
        let press = self.presses[i]
        let action = layout.keys[press.index].action
        guard action.on_release || action == .backspace else { return nil }
        let inside = press.contains(point, in: layout)
        guard inside != press.inside else { return nil }
        self.presses[i].inside = inside
        return press.index
    }

    // A cancelled touch has no release point. UIKit can end a touch without a final move.
    mutating func finish(_ id: ObjectIdentifier, at point: CGPoint?, in layout: KeyboardLayout)
        -> (index: Int, action: KeyAction?)?
    {
        guard let i = self.presses.firstIndex(where: { $0.id == id }) else { return nil }
        let press = self.presses.remove(at: i)
        let action = layout.keys[press.index].action
        guard action.on_release, let point, press.contains(point, in: layout) else {
            return (press.index, nil)
        }
        return (press.index, action)
    }

    mutating func cancel_all(_ clear_highlight: (Int) -> Void) {
        for press in self.presses { clear_highlight(press.index) }
        self.presses.removeAll(keepingCapacity: true)
    }
}

// A single set of rectangles drives both drawing and touch selection. Do not
// enlarge individual keys: overlapping hit rectangles favor the first match.
struct KeyboardLayout {
    struct Key {
        let action: KeyAction
        let frame: CGRect
        let row: Int

        func distance_squared(to point: CGPoint) -> CGFloat {
            let dx = max(self.frame.minX - point.x, 0, point.x - self.frame.maxX)
            let dy = max(self.frame.minY - point.y, 0, point.y - self.frame.maxY)
            return dx * dx + dy * dy
        }
    }

    enum Field {
        case text, web, email
    }

    let bounds: CGRect
    let keys: [Key]

    init?(bounds: CGRect, plane: KeyPlane, field: Field, shows_globe: Bool, scale: CGFloat) {
        // An unattached view can have an unspecified display scale (zero).
        guard scale > 0, !bounds.isEmpty else { return nil }
        // In the iOS 27 English layout, the first row spans ten equal pitches.
        // The second and third letter rows are inset by half and 1.5 pitches.
        let edge = min(7, bounds.width * 6.5 / 375)
        let gap = min(7, bounds.width * 6 / 375)
        let pitch = (bounds.width - 2 * edge + gap) / 10
        // Keep all four rows the same size. On a 375 pt iPhone the extension ends
        // 4 pt above the native keys, so the whole grid sits 4 pt higher.
        let row_pitch = min(54, bounds.height / 4)
        let key_height = row_pitch * 43 / 54
        let top = bounds.maxY - 3 * row_pitch - key_height
        guard pitch - gap >= 16, key_height >= 20 else { return nil }

        var keys: [Key] = []
        keys.reserveCapacity(33)
        func pixel(_ value: CGFloat) -> CGFloat {
            (value * scale).rounded() / scale
        }
        func add(_ action: KeyAction, row: Int, column: CGFloat, span: CGFloat = 1) {
            let left = bounds.minX + edge + column * pitch
            let right = bounds.minX + edge + (column + span) * pitch - gap
            let y = top + CGFloat(row) * row_pitch
            let frame = CGRect(
                x: pixel(left), y: pixel(y),
                width: pixel(right) - pixel(left),
                height: pixel(y + key_height) - pixel(y)
            )
            keys.append(Key(action: action, frame: frame, row: row))
        }
        func characters(_ text: String, row: Int) {
            let start = CGFloat(10 - text.count) / 2
            for (index, character) in text.enumerated() {
                add(.character(String(character)), row: row, column: start + CGFloat(index))
            }
        }

        switch plane {
        case .letters:
            characters("qwertyuiop", row: 0)
            characters("asdfghjkl", row: 1)
            add(.shift, row: 2, column: 0, span: 1.3)
            characters("zxcvbnm", row: 2)
            add(.backspace, row: 2, column: 8.7, span: 1.3)
        case .numbers, .symbols:
            characters(plane == .numbers ? "1234567890" : "[]{}#%^*+=", row: 0)
            characters(plane == .numbers ? "-/:;()$&@\"" : "_\\|~<>€£¥•", row: 1)
            // The plane switch and Delete match Shift and Delete on the letters plane, and the
            // five punctuation keys share the span of "zxcvbnm".
            add(.plane(plane == .numbers ? .symbols : .numbers), row: 2, column: 0, span: 1.3)
            for (index, character) in ".,?!'".enumerated() {
                let column = 1.5 + CGFloat(index) * 1.4
                add(.character(String(character)), row: 2, column: column, span: 1.4)
            }
            add(.backspace, row: 2, column: 8.7, span: 1.3)
        }

        let left: CGFloat = shows_globe ? 1.25 : 2.5
        add(.plane(plane == .letters ? .numbers : .letters), row: 3, column: 0, span: left)
        if shows_globe {
            add(.next_keyboard, row: 3, column: left, span: left)
        }
        // Web fields show a period on every plane. Mail fields also need direct
        // access to @. With a globe, the numbers plane supplies the dot. Extra
        // keys take one pitch each from Space, and Return narrows to 1.75 pitches.
        let email = field == .email
        let period = field == .web || (email && !shows_globe)
        let extras: CGFloat = (email ? 1 : 0) + (period ? 1 : 0)
        let enter_start: CGFloat = extras == 0 ? 7.5 : 8.25
        let space_end = enter_start - extras
        add(.space, row: 3, column: 2.5, span: space_end - 2.5)
        if email { add(.character("@"), row: 3, column: space_end) }
        if period { add(.character("."), row: 3, column: enter_start - 1) }
        add(.enter, row: 3, column: enter_start, span: 10 - enter_start)

        self.bounds = bounds
        self.keys = keys
    }

    // Compare distances to the visible edges, not centers. This also handles
    // staggered row corners and wide keys such as Space and Return.
    func index(at point: CGPoint, retaining previous: Int? = nil) -> Int? {
        guard self.bounds.contains(point) else { return nil }
        if let previous, self.keys[previous].frame.contains(point) { return previous }
        var nearest = 0
        var distance = CGFloat.greatestFiniteMagnitude
        for index in self.keys.indices {
            let candidate = self.keys[index].distance_squared(to: point)
            if candidate < distance {
                nearest = index
                distance = candidate
                if distance == 0 { break }
            }
        }
        // Keep slight finger movement near a boundary from cancelling a held key.
        if let previous, previous != nearest {
            let threshold = distance.squareRoot() + 3
            if self.keys[previous].distance_squared(to: point) <= threshold * threshold {
                return previous
            }
        }
        return nearest
    }
}
