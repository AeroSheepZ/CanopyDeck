import AppKit
import CanopyDeckKit
import SwiftUI

/// 录制时按 Esc 放弃。与系统 `kVK_Escape` 相同。
private let SHORTCUT_CANCEL_KEY_CODE: UInt16 = 53

/// 设置窗口里的快捷键按钮。点一下后记下下一次带修饰键的按键。
struct ShortcutCaptureControl: View {
    let shortcut: String
    var placeholder: String = String(localized: "未设置", bundle: .module)
    @Binding var isRecording: Bool
    let onCommit: (String) -> Void

    @State private var monitor: Any?

    var body: some View {
        Button {
            isRecording.toggle()
        } label: {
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
                    .opacity(isRecording ? 1 : 0)
                    .accessibilityHidden(!isRecording)
                Group {
                    if symbols.isEmpty {
                        Text(placeholder)
                            .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE))
                            .foregroundStyle(FluidTheme.Ink.caption)
                    } else {
                        SettingsKeycaps(symbols: symbols)
                    }
                }
                .opacity(isRecording ? 0 : 1)
                .accessibilityHidden(isRecording)
            }
        }
        .buttonStyle(PressButtonStyle())
        .accessibilityLabel(isRecording
            ? String(localized: "请按快捷键", bundle: .module)
            : (symbols.isEmpty ? placeholder : symbols.joined(separator: " ")))
        .onAppear {
            syncMonitor(active: isRecording)
        }
        .onChange(of: isRecording) { _, active in
            syncMonitor(active: active)
        }
        .onDisappear {
            removeMonitor()
            if isRecording {
                isRecording = false
            }
        }
    }

    private var symbols: [String] {
        guard !shortcut.isEmpty, let hotKey = GlobalHotKey(shortcut: shortcut) else { return [] }
        return hotKey.keycapSymbols
    }

    private func syncMonitor(active: Bool) {
        if active {
            guard monitor == nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                if event.keyCode == SHORTCUT_CANCEL_KEY_CODE {
                    MainActor.assumeIsolated {
                        removeMonitor()
                        isRecording = false
                    }
                    return nil
                }
                if let hotKey = GlobalHotKey(event: event) {
                    let raw = hotKey.rawRepresentation
                    MainActor.assumeIsolated {
                        removeMonitor()
                        isRecording = false
                        onCommit(raw)
                    }
                    return nil
                }
                return nil
            }
        } else {
            removeMonitor()
        }
    }

    private func removeMonitor() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
    }
}
