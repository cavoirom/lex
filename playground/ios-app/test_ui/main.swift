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
precondition(letters.slide(from: 0, retaining: 0, to: right) == 0)
precondition(letters.slide(from: 1, retaining: 1, to: left) == 1)
precondition(letters.slide(from: 0, retaining: 0, to: CGPoint(x: w.midX, y: w.midY)) == 1)

// Between Q and W, the flat top of A can be closer than either upper corner.
let row_gap = (q.maxY + a.minY) / 2
precondition(letters.index(at: CGPoint(x: gap, y: row_gap - 0.2)) == 10)
precondition(letters.index(at: CGPoint(x: w.minX + 2, y: row_gap - 1)) == 1)
precondition(letters.index(at: CGPoint(x: w.minX + 2, y: row_gap + 1)) == 10)
for key in letters.keys {
    switch key.action {
    case .character, .space: continue
    default:
        let point = CGPoint(x: key.frame.midX, y: key.frame.midY)
        precondition(letters.slide(from: 1, retaining: 1, to: point) == nil)
    }
}

for bounds in [reference, CGRect(x: 47, y: 0, width: 718, height: 162)] {
    for plane in [KeyPlane.letters, .numbers, .symbols] {
        for field in [KeyboardLayout.Field.text, .web, .email] {
            for globe in [false, true] {
                let layout = KeyboardLayout(
                    bounds: bounds, plane: plane, field: field, shows_globe: globe, scale: 2
                )!
                let keys = layout.keys.map(\.action)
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
