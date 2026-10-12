import AppKit
import CanopyDeckKit
import SwiftUI

/// 录制时按 Esc 放弃。与系统 `kVK_Escape` 相同。
private let SHORTCUT_CANCEL_KEY_CODE: UInt16 = 53

/// 设置窗口里的快捷键按钮。点一下后记下下一次带修饰键的按键。
struct ShortcutCaptureControl: View {
    let shortcut: String
    var placeholder: String = "未设置"
    let onCommit: (String) -> Void

    @State private var recording = false
    @State private var monitor: Any?

    var body: some View {
        Button(recording ? "请按快捷键" : displayed) {
            begin()
        }
        .onDisappear { end() }
    }

    private var displayed: String {
        if shortcut.isEmpty { return placeholder }
        if let hotKey = GlobalHotKey(shortcut: shortcut) {
            return hotKey.keycapSymbols.joined()
        }
        return shortcut
    }

    private func begin() {
        end()
        recording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == SHORTCUT_CANCEL_KEY_CODE {
                MainActor.assumeIsolated { end() }
                return nil
            }
            if let hotKey = GlobalHotKey(event: event) {
                let raw = hotKey.rawRepresentation
                MainActor.assumeIsolated {
                    onCommit(raw)
                    end()
                }
                return nil
            }
            return nil
        }
    }

    private func end() {
        recording = false
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
    }
}
