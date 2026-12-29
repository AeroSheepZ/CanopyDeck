import AppKit
import CanopyDeckKit
import SwiftUI

/// 录制时按 Esc 放弃。与系统 `kVK_Escape` 相同。
private let SHORTCUT_CANCEL_KEY_CODE: UInt16 = 53

/// 设置窗口里的快捷键按钮。点一下后记下下一次带修饰键的按键。
struct ShortcutCaptureControl: View {
    let shortcut: String
    var placeholder: String = String(localized: "未设置", bundle: .module)
    let onCommit: (String) -> Void

    @State private var recording = false
    @State private var monitor: Any?

    var body: some View {
        Button(action: begin) {
            // 录制文案和键帽叠在一起量宽。点按切换时，行尾控件的外沿不动。
            ZStack {
                Text("请按快捷键", bundle: .module)
                    .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE, weight: .medium))
                    .foregroundStyle(FluidTheme.Ink.primary)
                    .padding(.horizontal, FluidTheme.Panel.ACTION_HORIZONTAL_PADDING)
                    .padding(.vertical, FluidTheme.Panel.ACTION_VERTICAL_PADDING)
                    .background(FluidTheme.Canvas.page)
                    .clipShape(RoundedRectangle(cornerRadius: FluidTheme.Panel.CONTROL_CORNER_RADIUS, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: FluidTheme.Panel.CONTROL_CORNER_RADIUS, style: .continuous)
                            .strokeBorder(FluidTheme.ColorPalette.RUNNING_STRONG, lineWidth: 1.5)
                    )
                    .opacity(recording ? 1 : 0)
                    .accessibilityHidden(!recording)
                Group {
                    if symbols.isEmpty {
                        Text(placeholder)
                            .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE))
                            .foregroundStyle(FluidTheme.Ink.caption)
                    } else {
                        SettingsKeycaps(symbols: symbols)
                    }
                }
                .opacity(recording ? 0 : 1)
                .accessibilityHidden(recording)
            }
        }
        .buttonStyle(PressButtonStyle())
        .accessibilityLabel(recording
            ? String(localized: "请按快捷键", bundle: .module)
            : (symbols.isEmpty ? placeholder : symbols.joined(separator: " ")))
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
