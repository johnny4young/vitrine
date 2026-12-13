import AppKit

extension NSEvent {
    /// Escape with no modifier a person chose; Fn and the keypad flag come with the key.
    var isPlainEscape: Bool {
        let modifiers = modifierFlags.intersection(.deviceIndependentFlagsMask)
        return keyCode == 53 && modifiers.subtracting([.function, .numericPad]).isEmpty
    }
}
