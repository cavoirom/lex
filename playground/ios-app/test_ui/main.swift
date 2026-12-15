import CoreGraphics

// Run the extension's geometry and touch selection without an iOS host.
let reference = CGRect(x: 0, y: 0, width: 446, height: 245)
let letters = KeyboardLayout(
    bounds: reference, plane: .letters, field: .text, shows_globe: false, scale: 3
)!
let actions = letters.keys.map(\.action)
precondition(actions.suffix(3) == [.plane(.numbers), .space, .enter])
precondition(!actions.contains(.character(".")))
precondition(letters.index(at: CGPoint(x: -1, y: 30)) == nil)
precondition(letters.index(at: CGPoint(x: 0, y: 0)) == 0)

let q = letters.keys[0].frame
let w = letters.keys[1].frame
let a = letters.keys[10].frame
let gap = (q.maxX + w.minX) / 2
let left = CGPoint(x: gap - 1, y: q.midY)
let right = CGPoint(x: gap + 1, y: q.midY)
precondition(letters.index(at: left) == 0)
precondition(letters.index(at: right) == 1)
precondition(letters.index(at: right, retaining: 0) == 0)
precondition(letters.index(at: left, retaining: 1) == 1)

// Between Q and W, the flat top of A can be closer than either upper corner.
let row_gap = (q.maxY + a.minY) / 2
precondition(letters.index(at: CGPoint(x: gap, y: row_gap - 0.2)) == 10)
precondition(letters.index(at: CGPoint(x: w.minX + 2, y: row_gap - 1)) == 1)
precondition(letters.index(at: CGPoint(x: w.minX + 2, y: row_gap + 1)) == 10)

let keyboard = KeyboardLayout(
    bounds: reference, plane: .letters, field: .text, shows_globe: true, scale: 3
)!
func center(_ action: KeyAction) -> CGPoint {
    let frame = keyboard.keys.first { $0.action == action }!.frame
    return CGPoint(x: frame.midX, y: frame.midY)
}

// Two distinct identities stand in for UIKit touches.
let first = ObjectIdentifier(Int.self)
let second = ObjectIdentifier(String.self)
var touches = KeyboardTouches()

// Crossing a key boundary neither retargets the press nor inserts a second character.
let original = touches.begin(first, at: left, in: letters)!
let destination = CGPoint(x: w.midX, y: w.midY)
precondition(original.action == .character("q"))
precondition(touches.move(first, to: destination, in: letters) == nil)
precondition(touches.is_pressed(original.index))
precondition(touches.finish(first, at: destination, in: letters)!.action == nil)

// Holding N must not delay G, U, Y or Space.
let n = center(.character("n"))
let held = touches.begin(first, at: n, in: keyboard)!
precondition(held.action == .character("n"))
for key in [KeyAction.character("g"), .character("u"), .character("y"), .space] {
    let point = center(key)
    precondition(touches.begin(second, at: point, in: keyboard)!.action == key)
    precondition(touches.finish(second, at: point, in: keyboard)!.action == nil)
}

// Two fingers on N share the highlight. Sliding one to Delete cannot change its input.
precondition(touches.begin(second, at: n, in: keyboard)!.action == .character("n"))
let delete = center(.backspace)
precondition(touches.move(first, to: delete, in: keyboard) == nil)
precondition(touches.finish(first, at: delete, in: keyboard)!.action == nil)
precondition(touches.is_pressed(held.index))
precondition(touches.finish(second, at: nil, in: keyboard)!.action == nil)
precondition(!touches.is_pressed(held.index))

// Return and Globe wait for their own release, even if a letter lands in between.
for key in [KeyAction.enter, .next_keyboard] {
    let point = center(key)
    precondition(touches.begin(first, at: point, in: keyboard)!.action == nil)
    precondition(touches.begin(second, at: n, in: keyboard)!.action == .character("n"))
    precondition(touches.finish(second, at: n, in: keyboard)!.action == nil)
    precondition(touches.finish(first, at: point, in: keyboard)!.action == key)

    let press = touches.begin(first, at: point, in: keyboard)!
    precondition(touches.move(first, to: n, in: keyboard) == press.index)
    precondition(!touches.is_pressed(press.index))
    precondition(touches.move(first, to: point, in: keyboard) == press.index)
    precondition(touches.is_pressed(press.index))
    precondition(touches.finish(first, at: point, in: keyboard)!.action == key)

    // A release outside the key cancels it even without an intermediate move event.
    precondition(touches.begin(first, at: point, in: keyboard)!.action == nil)
    precondition(touches.finish(first, at: n, in: keyboard)!.action == nil)
    precondition(touches.begin(first, at: point, in: keyboard)!.action == nil)
    precondition(touches.finish(first, at: nil, in: keyboard)!.action == nil)
}

let deleting = touches.begin(first, at: delete, in: keyboard)!
precondition(deleting.action == .backspace)
precondition(touches.move(first, to: n, in: keyboard) == deleting.index)
precondition(!touches.is_pressed(deleting.index))
precondition(touches.finish(first, at: n, in: keyboard)!.action == nil)

// A new touch here selects Space, but slight drift must not cancel a held Return.
let enter = center(.enter)
let space_frame = keyboard.keys.first { $0.action == .space }!.frame
let boundary = (space_frame.maxX + keyboard.keys.last!.frame.minX) / 2
let drift = CGPoint(x: boundary - 1, y: enter.y)
precondition(keyboard.keys[keyboard.index(at: drift)!].action == .space)
precondition(touches.begin(first, at: enter, in: keyboard)!.action == nil)
precondition(touches.finish(first, at: drift, in: keyboard)!.action == .enter)

// Changing layouts invalidates any remaining touches, including pending Return.
let numbers_key = center(.plane(.numbers))
precondition(touches.begin(first, at: enter, in: keyboard)!.action == nil)
precondition(touches.begin(second, at: numbers_key, in: keyboard)!.action == .plane(.numbers))
touches.cancel_all { _ in }
precondition(touches.finish(first, at: enter, in: keyboard) == nil)
precondition(touches.finish(second, at: numbers_key, in: keyboard) == nil)

// Return switches to ABC on release. A digit can still commit while Return is held.
let digits = KeyboardLayout(
    bounds: reference, plane: .numbers, field: .text, shows_globe: true, scale: 3
)!
let one = CGPoint(x: digits.keys[0].frame.midX, y: digits.keys[0].frame.midY)
precondition(touches.begin(first, at: enter, in: digits)!.action == nil)
precondition(touches.finish(first, at: nil, in: digits)!.action == nil)
precondition(touches.begin(first, at: enter, in: digits)!.action == nil)
precondition(touches.begin(second, at: one, in: digits)!.action == .character("1"))
precondition(touches.finish(second, at: one, in: digits)!.action == nil)
let released = touches.finish(first, at: enter, in: digits)!.action!
precondition(released == .enter && KeyPlane.numbers.after(released) == .letters)

let automatic: [KeyAction] = [.space, .enter, .character("'")]
precondition(!KeyAction.space.on_release && !KeyAction.character("'").on_release)
for bounds in [reference, CGRect(x: 47, y: 0, width: 718, height: 162)] {
    for plane in [KeyPlane.letters, .numbers, .symbols] {
        for field in [KeyboardLayout.Field.text, .web, .email] {
            for globe in [false, true] {
                let layout = KeyboardLayout(
                    bounds: bounds, plane: plane, field: field, shows_globe: globe, scale: 2
                )!
                let keys = layout.keys.map(\.action)
                if plane != .letters {
                    for action in automatic { precondition(keys.contains(action)) }
                }
                for action in keys {
                    if case .plane(let target) = action {
                        precondition(plane.after(action) == target)
                    } else {
                        let expected = automatic.contains(action) ? KeyPlane.letters : plane
                        precondition(plane.after(action) == expected)
                    }
                }
                precondition(keys.contains(.next_keyboard) == globe)
                precondition(keys.last == .enter)
                let bottom = layout.keys.filter { $0.row == 3 }.map(\.action)
                precondition(bottom.contains(.character("@")) == (field == .email))
                let period = field == .web || (field == .email && !globe)
                precondition(bottom.contains(.character(".")) == period)
                for (index, key) in layout.keys.enumerated() {
                    let frame = key.frame
                    let center = CGPoint(x: frame.midX, y: frame.midY)
                    precondition(bounds.contains(frame) && !frame.isEmpty)
                    precondition(layout.index(at: center) == index)
                    for other in layout.keys.prefix(index) {
                        precondition(!frame.intersects(other.frame))
                    }
                }
            }
        }
    }
}

// iOS 27 on a 375 pt wide iPhone: keys 43 pt tall, rows 54 pt apart, the last row on the bottom
// edge. On the numbers plane, the plane switch and Delete match Shift and Delete, and the five
// punctuation keys span "zxcvbnm". A web field puts "." between Space and a 1.75 pitch Return.
let phone = CGRect(x: 0, y: 0, width: 375, height: 226)
let numbers = KeyboardLayout(
    bounds: phone, plane: .numbers, field: .web, shows_globe: false, scale: 3
)!
let phone_letters = KeyboardLayout(
    bounds: phone, plane: .letters, field: .web, shows_globe: false, scale: 3
)!
for key in numbers.keys + phone_letters.keys {
    precondition(key.frame.height == 43)
    precondition(key.frame.minY == 21 + CGFloat(key.row) * 54)
}
let symbol_row = numbers.keys.filter { $0.row == 2 }.map(\.frame)
let letter_row = phone_letters.keys.filter { $0.row == 2 }.map(\.frame)
precondition(symbol_row.count == 7 && letter_row.count == 9)
precondition(symbol_row[0] == letter_row[0] && symbol_row[6] == letter_row[8])
precondition(abs(symbol_row[1].minX - letter_row[1].minX) < 0.5)
precondition(abs(symbol_row[5].maxX - letter_row[7].maxX) < 0.5)
let bottom_row = numbers.keys.filter { $0.row == 3 }
precondition(bottom_row.map(\.action) == [.plane(.letters), .space, .character("."), .enter])
// Native Safari key edges in pixels at 3×. Return and Delete share the right edge.
precondition(bottom_row.map { ($0.frame.minX * 3).rounded() } == [20, 296, 820, 930])
precondition(bottom_row.map { ($0.frame.maxX * 3).rounded() } == [278, 802, 912, 1106])
precondition(bottom_row[3].frame.maxX == letter_row[8].maxX)

for bounds in [CGRect.zero, CGRect(x: 0, y: 0, width: 375, height: 50)] {
    precondition(KeyboardLayout(
        bounds: bounds, plane: .letters, field: .text, shows_globe: false, scale: 3
    ) == nil)
}
precondition(KeyboardLayout(
    bounds: reference, plane: .letters, field: .text, shows_globe: false, scale: 0
) == nil)

// Shift follows docs/shift-key-specification.md. Each case presses Shift at time 0, so a release
// at 0.3 tests the `<` boundary without rounding. Setup taps use negative times.
func shift_key(_ state: ShiftState) -> ShiftKey {
    var shift = ShiftKey()
    if state != .off {
        shift.press(at: -10)
        shift.release(at: -9.9)
    }
    if state == .locked {
        shift.press(at: -9.8)
        shift.release(at: -9.75)
    }
    precondition(shift.state == state && !shift.held)
    return shift
}
let shift_rules: [(before: ShiftState, quick: ShiftState, hold: ShiftState)] = [
    (.off, .on, .on), (.on, .off, .off), (.locked, .off, .on),
]
for rule in shift_rules {
    for (release, other_key) in [(0.29, false), (0.3, false), (2, false), (0.1, true), (2, true)] {
        var shift = shift_key(rule.before)
        shift.press(at: 0)
        precondition(shift.state == .on && shift.held)
        if other_key {
            // Hold Shift and type "PV": Shift stays on for both letters. A release in less than
            // 0.3 s is rollover, so the last column applies, not the quick tap column.
            shift.key(input: true)
            shift.key(input: true)
            precondition(shift.state == .on)
        }
        shift.release(at: release)
        let expected: ShiftState = other_key ? .off : release < 0.3 ? rule.quick : rule.hold
        precondition(shift.state == expected && !shift.held)
    }
}

// Without a hold, an input ends a one-shot Shift but not Caps Lock. Globe changes nothing.
var shift = shift_key(.on)
shift.key(input: false)
precondition(shift.state == .on)
shift.key(input: true)
precondition(shift.state == .off)
shift.key(input: true)
precondition(shift.state == .off)
shift = shift_key(.locked)
shift.key(input: true)
shift.key(input: true)
shift.release(at: 0)
precondition(shift.state == .locked)
// Return or Globe goes down during a hold, so the release turns Shift off.
shift = shift_key(.off)
shift.press(at: 0)
shift.key(input: false)
shift.release(at: 2)
precondition(shift.state == .off)

// A double tap measures from press to press, from every state, and keeps Caps Lock on release.
for before in [ShiftState.off, .on, .locked] {
    shift = shift_key(before)
    shift.press(at: 0)
    shift.release(at: 0.1)
    shift.press(at: 0.29)
    shift.key(input: true)
    precondition(shift.state == .locked)
    shift.release(at: 2)
    precondition(shift.state == .locked)
}
shift = ShiftKey()
shift.press(at: 0)
shift.release(at: 0.1)
shift.press(at: 0.3)
shift.release(at: 0.35)
precondition(shift.state == .off)
// A long hold puts the next press outside the window, even soon after the release.
shift = ShiftKey()
shift.press(at: 0)
shift.release(at: 1)
shift.press(at: 1.1)
shift.release(at: 1.15)
precondition(shift.state == .off)
// Another key between the taps resets the timer.
shift = ShiftKey()
shift.press(at: 0)
shift.release(at: 0.1)
shift.key(input: false)
shift.press(at: 0.2)
precondition(shift.state == .on)
// Three quick taps lock and then unlock: a press from locked is never a double tap.
shift = ShiftKey()
for time in [0, 0.1, 0.2] {
    shift.press(at: time)
    shift.release(at: time + 0.05)
}
precondition(shift.state == .off)
// While Shift is held, a second finger on Shift is no double tap and does not restart the hold.
shift = ShiftKey()
shift.press(at: 0)
shift.press(at: 0.1)
precondition(shift.state == .on && shift.held)
shift.release(at: 2)
precondition(shift.state == .on && !shift.held)
