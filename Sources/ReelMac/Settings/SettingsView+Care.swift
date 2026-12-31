import AppKit
import GuoDuoKit
import SwiftUI

// MARK: - 设置页：关怀与定时

extension SettingsView {
    // MARK: - 关怀与定时

    var carePage: some View {
        VStack(alignment: .leading, spacing: 16) {
            card("观看关怀") {
                row("久看提醒", subtitle: "每 60 分钟提醒休息") {
                    toggle(switchBinding({ state.prefs.careRemindOn }, { v in state.updatePrefs { $0.careRemindOn = v } }))
                }
                divider()
                row("整点报时") {
                    Picker("", selection: Binding(
                        get: { state.prefs.clockMode },
                        set: { v in state.updatePrefs { $0.clockMode = v } }
                    )) {
                        ForEach(Array(WatchCare.clockModeLabels.enumerated()), id: \.offset) { i, label in
                            Text(L10n.t(label)).tag(i)
                        }
                    }
                    .labelsHidden().pickerStyle(.menu).frame(width: 150)
                }
                divider()
                row("定时停止", subtitle: state.prefs.sleepTimerMinutes == 0
                    ? "关闭" : "播放满 \(state.prefs.sleepTimerMinutes) 分钟后自动暂停") {
                    Picker("", selection: Binding(
                        get: { state.prefs.sleepTimerMinutes },
                        set: { v in state.updatePrefs { $0.sleepTimerMinutes = v } }
                    )) {
                        ForEach([0, 15, 30, 45, 60, 90, 120], id: \.self) { m in
                            Text(m == 0 ? "关闭" : "\(m) 分钟").tag(m)
                        }
                    }
                    .labelsHidden().pickerStyle(.menu).frame(width: 130)
                }
            }
            card("休息时段") {
                row("强制休息", subtitle: "到点后暂停播放，休息结束自动恢复") {
                    toggle(switchBinding({ state.prefs.restOn }, { v in state.updatePrefs { $0.restOn = v } }))
                }
                divider()
                row("休息时段", subtitle: WatchCare.rangeLabel(start: state.prefs.restStart, end: state.prefs.restEnd)) {
                    HStack(spacing: 4) {
                        Picker("", selection: Binding(
                            get: { restStartMinute },
                            set: { v in restStartMinute = v; state.updatePrefs { $0.restStart = v } }
                        )) {
                            ForEach(Array(stride(from: 0, to: 1440, by: 30)), id: \.self) { m in
                                Text(WatchCare.label(minute: m)).tag(m)
                            }
                        }
                        .labelsHidden().pickerStyle(.menu).frame(width: 82)
                        Text("—").font(.system(size: 11)).foregroundStyle(Color.rmMuted)
                        Picker("", selection: Binding(
                            get: { restEndMinute },
                            set: { v in restEndMinute = v; state.updatePrefs { $0.restEnd = v } }
                        )) {
                            ForEach(Array(stride(from: 0, to: 1440, by: 30)), id: \.self) { m in
                                Text(WatchCare.label(minute: m)).tag(m)
                            }
                        }
                        .labelsHidden().pickerStyle(.menu).frame(width: 82)
                    }
                    .disabled(!state.prefs.restOn)
                    .opacity(state.prefs.restOn ? 1 : 0.5)
                }
                divider()
                row("结束前提醒", subtitle: "休息开始前提示") {
                    let opts = [0, 30, 60, 120, 300]
                    Picker("", selection: Binding(
                        get: { state.prefs.restWarnSeconds },
                        set: { v in state.updatePrefs { $0.restWarnSeconds = v } }
                    )) {
                        ForEach(opts, id: \.self) { s in
                            Text(s == 0 ? "关闭" : (s < 60 ? "\(s) 秒" : "\(s / 60) 分钟")).tag(s)
                        }
                    }
                    .labelsHidden().pickerStyle(.menu).frame(width: 130)
                }
            }
        }
    }
}
