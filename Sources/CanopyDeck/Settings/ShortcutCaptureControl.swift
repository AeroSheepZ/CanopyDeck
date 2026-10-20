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
        Button(action: begin) {
            if recording {
                Text("请按快捷键")
                    .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE, weight: .medium))
                    .foregroundStyle(FluidTheme.Ink.primary)
                    .padding(.horizontal, FluidTheme.Panel.ACTION_HORIZONTAL_PADDING)
                    .padding(.vertical, FluidTheme.Panel.ACTION_VERTICAL_PADDING)
                    .background(FluidTheme.Surface.selected)
                    .clipShape(Capsule())
            } else if symbols.isEmpty {
                Text(placeholder)
                    .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE))
                    .foregroundStyle(FluidTheme.Ink.caption)
            } else {
                SettingsKeycaps(symbols: symbols)
            }
        }
        .buttonStyle(PressButtonStyle())
        .onDisappear { end() }
    }

    private var symbols: [String] {
        guard !shortcut.isEmpty, let hotKey = GlobalHotKey(shortcut: shortcut) else { return [] }
        return hotKey.keycapSymbols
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
