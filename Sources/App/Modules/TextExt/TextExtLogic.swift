import Carbon.HIToolbox
import CoreGraphics
import CoreText
import Foundation
import Vision

struct TextExtShortcut: Codable, Equatable {
    static let cmdMask: UInt32 = UInt32(cmdKey)
    static let shiftMask: UInt32 = UInt32(shiftKey)
    static let optionMask: UInt32 = UInt32(optionKey)
    static let controlMask: UInt32 = UInt32(controlKey)
    static let allModifiersMask: UInt32 = cmdMask | shiftMask | optionMask | controlMask

    // Default: Shift + Cmd + 2 (kVK_ANSI_2 = 19)
    static let defaultShortcut = TextExtShortcut(
        keyCode: UInt32(kVK_ANSI_2),
        carbonModifiers: cmdMask | shiftMask
    )

    let keyCode: UInt32
    let carbonModifiers: UInt32

    init(keyCode: UInt32, carbonModifiers: UInt32) {
        self.keyCode = keyCode
        self.carbonModifiers = carbonModifiers & Self.allModifiersMask
    }

    var hasCommand: Bool { (carbonModifiers & Self.cmdMask) != 0 }
    var hasShift: Bool { (carbonModifiers & Self.shiftMask) != 0 }
    var hasOption: Bool { (carbonModifiers & Self.optionMask) != 0 }
    var hasControl: Bool { (carbonModifiers & Self.controlMask) != 0 }

    var displayString: String {
        var out = ""
        if hasControl { out += "\u{2303}" } // Control
        if hasOption { out += "\u{2325}" }  // Option
        if hasShift { out += "\u{21E7}" }   // Shift
        if hasCommand { out += "\u{2318}" } // Command
        out += TextExtLogic.keyLabel(for: keyCode)
        return out
    }

    // Equivalent Cocoa NSEvent.ModifierFlags raw bitmask used by com.apple.symbolichotkeys.
    var cocoaSymbolicModifierMask: Int {
        var raw = 0
        if hasShift { raw |= (1 << 17) }
        if hasControl { raw |= (1 << 18) }
        if hasOption { raw |= (1 << 19) }
        if hasCommand { raw |= (1 << 20) }
        return raw
    }
}

enum TextExtLogic {
    static let keyCodeDefaultsKey = "textext.shortcut.keyCode"
    static let modifiersDefaultsKey = "textext.shortcut.modifiers"

    static func loadShortcut(defaults: UserDefaults = .standard) -> TextExtShortcut {
        guard defaults.object(forKey: keyCodeDefaultsKey) != nil,
              defaults.object(forKey: modifiersDefaultsKey) != nil else {
            return .defaultShortcut
        }
        let code = UInt32(max(0, defaults.integer(forKey: keyCodeDefaultsKey)))
        let mods = UInt32(max(0, defaults.integer(forKey: modifiersDefaultsKey)))
        let candidate = TextExtShortcut(keyCode: code, carbonModifiers: mods)
        if validationError(for: candidate) != nil {
            return .defaultShortcut
        }
        return candidate
    }

    static func saveShortcut(_ shortcut: TextExtShortcut, defaults: UserDefaults = .standard) {
        defaults.set(Int(shortcut.keyCode), forKey: keyCodeDefaultsKey)
        defaults.set(Int(shortcut.carbonModifiers), forKey: modifiersDefaultsKey)
    }

    static func clearShortcut(defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: keyCodeDefaultsKey)
        defaults.removeObject(forKey: modifiersDefaultsKey)
    }

    static func isFunctionKey(_ keyCode: UInt32) -> Bool {
        switch Int(keyCode) {
        case kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6,
             kVK_F7, kVK_F8, kVK_F9, kVK_F10, kVK_F11, kVK_F12,
             kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18,
             kVK_F19, kVK_F20:
            return true
        default:
            return false
        }
    }

    static func validationError(for shortcut: TextExtShortcut) -> String? {
        if Int(shortcut.keyCode) == kVK_Escape {
            return "Escape cancels shortcut recording."
        }
        if keyLabel(for: shortcut.keyCode).hasPrefix("Key ") {
            return "Unsupported key for global shortcut."
        }
        let hasPrimaryModifier = shortcut.hasCommand || shortcut.hasOption || shortcut.hasControl
        if !hasPrimaryModifier && !isFunctionKey(shortcut.keyCode) {
            return "Include Cmd, Option, or Control."
        }
        // Protect core single-Cmd system/app shortcuts.
        if shortcut.carbonModifiers == TextExtShortcut.cmdMask {
            switch Int(shortcut.keyCode) {
            case kVK_ANSI_Q, kVK_ANSI_W, kVK_ANSI_H, kVK_ANSI_M, kVK_Tab:
                return "Reserved system/app shortcut."
            default:
                break
            }
        }
        return nil
    }

    static func hasSystemSymbolicConflict(
        for shortcut: TextExtShortcut,
        suiteDefaults: UserDefaults? = UserDefaults(suiteName: "com.apple.symbolichotkeys")
    ) -> Bool {
        guard let hotkeys = suiteDefaults?.dictionary(forKey: "AppleSymbolicHotKeys") else {
            return false
        }
        return checkSymbolicHotKeys(hotkeys, matches: shortcut)
    }

    static func checkSymbolicHotKeys(_ hotkeys: [String: Any], matches shortcut: TextExtShortcut) -> Bool {
        let targetCode = Int(shortcut.keyCode)
        let targetMods = shortcut.cocoaSymbolicModifierMask
        let relevantModMask = (1 << 17) | (1 << 18) | (1 << 19) | (1 << 20)

        for (_, rawEntry) in hotkeys {
            guard let entry = rawEntry as? [String: Any],
                  (entry["enabled"] as? Bool) == true,
                  let val = entry["value"] as? [String: Any],
                  let params = val["parameters"] as? [Any],
                  params.count >= 3,
                  let codeNum = (params[1] as? NSNumber)?.intValue,
                  let modNum = (params[2] as? NSNumber)?.intValue else {
                continue
            }
            if codeNum == targetCode && (modNum & relevantModMask) == targetMods {
                return true
            }
        }
        return false
    }

    static func keyLabel(for keyCode: UInt32) -> String {
        switch Int(keyCode) {
        case kVK_ANSI_A: return "A"
        case kVK_ANSI_B: return "B"
        case kVK_ANSI_C: return "C"
        case kVK_ANSI_D: return "D"
        case kVK_ANSI_E: return "E"
        case kVK_ANSI_F: return "F"
        case kVK_ANSI_G: return "G"
        case kVK_ANSI_H: return "H"
        case kVK_ANSI_I: return "I"
        case kVK_ANSI_J: return "J"
        case kVK_ANSI_K: return "K"
        case kVK_ANSI_L: return "L"
        case kVK_ANSI_M: return "M"
        case kVK_ANSI_N: return "N"
        case kVK_ANSI_O: return "O"
        case kVK_ANSI_P: return "P"
        case kVK_ANSI_Q: return "Q"
        case kVK_ANSI_R: return "R"
        case kVK_ANSI_S: return "S"
        case kVK_ANSI_T: return "T"
        case kVK_ANSI_U: return "U"
        case kVK_ANSI_V: return "V"
        case kVK_ANSI_W: return "W"
        case kVK_ANSI_X: return "X"
        case kVK_ANSI_Y: return "Y"
        case kVK_ANSI_Z: return "Z"
        case kVK_ANSI_0: return "0"
        case kVK_ANSI_1: return "1"
        case kVK_ANSI_2: return "2"
        case kVK_ANSI_3: return "3"
        case kVK_ANSI_4: return "4"
        case kVK_ANSI_5: return "5"
        case kVK_ANSI_6: return "6"
        case kVK_ANSI_7: return "7"
        case kVK_ANSI_8: return "8"
        case kVK_ANSI_9: return "9"
        case kVK_ANSI_Minus: return "-"
        case kVK_ANSI_Equal: return "="
        case kVK_ANSI_LeftBracket: return "["
        case kVK_ANSI_RightBracket: return "]"
        case kVK_ANSI_Backslash: return "\\"
        case kVK_ANSI_Semicolon: return ";"
        case kVK_ANSI_Quote: return "'"
        case kVK_ANSI_Comma: return ","
        case kVK_ANSI_Period: return "."
        case kVK_ANSI_Slash: return "/"
        case kVK_ANSI_Grave: return "`"
        case kVK_Space: return "Space"
        case kVK_Return: return "Return"
        case kVK_Tab: return "Tab"
        case kVK_Delete: return "Delete"
        case kVK_ForwardDelete: return "FwdDel"
        case kVK_LeftArrow: return "Left"
        case kVK_RightArrow: return "Right"
        case kVK_DownArrow: return "Down"
        case kVK_UpArrow: return "Up"
        case kVK_Home: return "Home"
        case kVK_End: return "End"
        case kVK_PageUp: return "PgUp"
        case kVK_PageDown: return "PgDn"
        case kVK_F1: return "F1"
        case kVK_F2: return "F2"
        case kVK_F3: return "F3"
        case kVK_F4: return "F4"
        case kVK_F5: return "F5"
        case kVK_F6: return "F6"
        case kVK_F7: return "F7"
        case kVK_F8: return "F8"
        case kVK_F9: return "F9"
        case kVK_F10: return "F10"
        case kVK_F11: return "F11"
        case kVK_F12: return "F12"
        case kVK_F13: return "F13"
        case kVK_F14: return "F14"
        case kVK_F15: return "F15"
        case kVK_F16: return "F16"
        case kVK_F17: return "F17"
        case kVK_F18: return "F18"
        case kVK_F19: return "F19"
        case kVK_F20: return "F20"
        default: return "Key \(keyCode)"
        }
    }
}

enum TextExtOCR {
    private static let warmLock = NSLock()
    private static var hasWarmedUp = false

    static func warmUpIfNeeded() {
        warmLock.lock()
        if hasWarmedUp {
            warmLock.unlock()
            return
        }
        hasWarmedUp = true
        warmLock.unlock()

        let width = 200
        let height = 48
        let cs = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return
        }
        // Render real text so Vision warms both text detection and Stage 2 recognition/LM models.
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let font = CTFontCreateWithName("Helvetica" as CFString, 24, nil)
        let attr = NSAttributedString(
            string: "Hello 123",
            attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(red: 0, green: 0, blue: 0, alpha: 1)
            ]
        )
        let line = CTLineCreateWithAttributedString(attr)
        ctx.textPosition = CGPoint(x: 12, y: 14)
        CTLineDraw(line, ctx)
        guard let img = ctx.makeImage() else {
            return
        }
        _ = try? recognizeText(in: img)
    }

    static func recognizeText(in cgImage: CGImage) throws -> String {
        var recognizedLines: [String] = []
        var requestError: Error?

        let request = VNRecognizeTextRequest { req, err in
            if let err = err {
                requestError = err
                return
            }
            guard let observations = req.results as? [VNRecognizedTextObservation] else { return }
            for obs in observations {
                if let top = obs.topCandidates(1).first {
                    let trimmed = top.string.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty {
                        recognizedLines.append(trimmed)
                    }
                }
            }
        }
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true

        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        try handler.perform([request])
        if let err = requestError {
            throw err
        }
        return recognizedLines.joined(separator: "\n")
    }
}
