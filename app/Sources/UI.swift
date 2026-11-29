import SwiftUI

// Exactly two type sizes. Everything else is weight and color.
private extension Font {
    static let display = Font.system(size: 26, weight: .semibold, design: .rounded)
    static let ui      = Font.system(size: 13)
}

// The icon's cobalt, used instead of the system accent so the app looks the same on every Mac.
extension Color {
    static let linguineBlue = Color(red: 0x2F/255, green: 0x55/255, blue: 0xFF/255)
}

// MARK: - controls

struct Pill<Content: View>: View {
    var active = false
    var enabled = true
    var compact = false          // icon-only, so it doesn't need word-sized padding
    let action: () -> Void
    @ViewBuilder let content: () -> Content

    var body: some View {
        Button(action: action) {
            content()
                .font(.ui.weight(.medium))
                .foregroundStyle(active ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                .padding(.horizontal, compact ? 9 : 14).padding(.vertical, 7)
                .background {
                    if active { Capsule().fill(Color.linguineBlue) }
                    else { Capsule().fill(.quaternary) }
                }
                .fixedSize()
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.35)
    }
}

/// A "?" that opens a plain explanation of what a thing is.
struct Explain: View {
    let text: String
    @State private var open = false

    var body: some View {
        Button { open.toggle() } label: {
            Image(systemName: "questionmark.circle")
                .font(.system(size: 12))
                .foregroundStyle(open ? AnyShapeStyle(Color.linguineBlue) : AnyShapeStyle(.secondary))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Learn more")
        .popover(isPresented: $open, arrowEdge: .bottom) {
            Text(text)
                .font(.system(size: 13))
                .fixedSize(horizontal: false, vertical: true)
                .frame(width: 260, alignment: .leading)
                .padding(14)
        }
    }
}

/// Anything automatic or costly says what it will do before it does it.
struct ConfirmPanel: View {
    let title: String
    let body_: String
    let confirmLabel: String
    let onConfirm: () -> Void
    let onCancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.ui.weight(.semibold))
            Text(body_).font(.ui).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Pill(active: true, action: onConfirm) { Text(confirmLabel) }
                Pill(action: onCancel) { Text("Cancel") }
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 12).fill(.quaternary))
    }
}

// MARK: - root

struct RootView: View {
    @ObservedObject var c = Controller.shared
    @ObservedObject var settings = Settings.shared
    @ObservedObject var power = PowerMonitor.shared
    @ObservedObject var history = History.shared
    @ObservedObject var schedule = ScheduleStore.shared
    @ObservedObject var updater = Updater.shared

    // One panel at a time.
    enum Panel {
        case power, stats, schedule, settings

        var title: String {
            switch self {
            case .power: return "Power usage"
            case .stats: return "Battery details"
            case .schedule: return "Schedule"
            case .settings: return "Settings"
            }
        }
    }
    @State private var panel: Panel? = nil

    @State private var sliderValue = Double(Settings.shared.chargeLimit)
    @State private var confirming: Confirm? = nil

    enum Confirm { case discharge, calibrate, quit }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            if updater.available != nil { UpdateBanner() }
            header
            limitControl
            actions
            if let cf = confirming { confirmPanel(cf) }
            if panel != nil {
                Divider()
                switch panel! {
                case .power:    powerSection
                case .stats:    statsSection
                case .schedule: scheduleSection
                case .settings: settingsSection
                }
            }
        }
        .padding(16)
        .frame(width: 370)
        .onAppear { sliderValue = Double(settings.chargeLimit); c.panelOpen = true }
        // Closing the window resets the panel back to its default state, so it
        // never reopens mid-way through something you left behind.
        .onDisappear {
            c.panelOpen = false
            panel = nil
            confirming = nil
        }
    }

    private func toggle(_ p: Panel) {
        panel = (panel == p) ? nil : p
        if panel == .power { power.refresh(systemWatts: c.flow.systemWatts) }
    }

    // MARK: header

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            Text("\(Int(sliderValue))%").font(.display).monospacedDigit()
                .fixedSize().layoutPriority(2)
            Text("limit").font(.ui).foregroundStyle(.secondary)
                .fixedSize().layoutPriority(2)
            Explain(text: c.usesAppleLimit ? """
                Charging stops at this percentage. Set it to 100% for a full charge.

                On macOS 27, Linguine uses the charge limit built into macOS, \
                which only offers 80, 85, 90, 95 and 100%. macOS keeps \
                enforcing it while your Mac sleeps and after Linguine quits.
                """ : """
                Charging stops at this percentage. Set it to 100% for a full charge.

                A lower limit reduces time spent near full when you keep \
                your Mac plugged in.
                """)
            Spacer()
            HStack(spacing: 8) {
                HStack(spacing: 0) {
                    segment(.power, "bolt.fill")
                    segment(.stats, "chart.bar.fill")
                    segment(.schedule, "calendar")
                    segment(.settings, "slider.horizontal.3")
                }
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.quaternary))

                // Quit sits apart from the tabs — it isn't one of them.
                Button { confirming = .quit } label: {
                    Image(systemName: "power").font(.system(size: 12))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help("Quit Linguine")
                .accessibilityLabel("Quit Linguine")
            }
            .fixedSize()
            .alignmentGuide(.firstTextBaseline) { d in d[.bottom] - 7 }
        }
    }

    private func segment(_ p: Panel, _ icon: String) -> some View {
        Button { toggle(p) } label: {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(panel == p ? AnyShapeStyle(.white) : AnyShapeStyle(.secondary))
                .frame(width: 27, height: 22)
                .background {
                    if panel == p {
                        RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.linguineBlue)
                    }
                }
                .padding(3)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(p.title)
        .accessibilityLabel(p.title)
        .accessibilityValue(panel == p ? "Selected" : "")
    }

    // MARK: limit

    private var limitControl: some View {
        VStack(alignment: .leading, spacing: 8) {
            Slider(value: $sliderValue, in: c.usesAppleLimit ? 80...100 : 20...100,
                   step: c.usesAppleLimit ? 5 : 1) { editing in
                if !editing { settings.chargeLimit = Int(sliderValue); c.tick() }
            }
            .tint(.linguineBlue)
            // Only says something when it isn't obvious from the menu bar.
            if let note = ruleLine {
                Text(note).font(.ui).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var ruleLine: String? {
        if let error = c.commandError { return error }
        if !c.daemonUp { return "Helper is offline. Linguine cannot control charging." }
        if !c.supported {
            return "This Mac’s charge controller is not supported."
        }
        if c.usesAppleLimit, !c.limitAvailable, c.mode == .charging || c.mode == .limiting {
            return "macOS’s charge limit isn’t available, so charging continues to 100%. Discharge and heat protection still work."
        }
        switch c.mode {
        case .limiting:
            if c.usesAppleLimit { return "Holding at the limit." }
            return settings.sailingEnabled
                ? "Charging paused until below \(settings.chargeLimit - settings.sailingDelta)%."
                : "Holding at the limit."
        case .paused:
            return c.usesAppleLimit ? "Charging is paused. Running on battery." : "Charging is paused."
        case .discharging: return "Discharging to the limit."
        case .toppingUp:   return "Charging to 100%."
        case .calibrating: return c.statusNote.isEmpty ? "Calibrating" : c.statusNote
        case .heatHold:
            if c.usesAppleLimit { return "Too warm to charge. Running on battery until it cools." }
            return "Charging paused above \(Int(Temp.f(settings.heatThresholdC)))°F."
        case .onBattery:
            // Only appears while a top up is still armed on battery, and it
            // clears itself within a few minutes.
            guard c.isToppingUp else { return nil }
            return c.isTopUpScheduled
                ? "Top Up starts when you plug in."
                : "Top Up cancels after 10 minutes unplugged."
        case .charging:
            return nil
        }
    }

    private var actions: some View {
        HStack(spacing: 8) {
            Pill(active: c.isDischarging,
                 enabled: c.supported && (c.isDischarging || c.battery.percent > settings.chargeLimit),
                 action: { c.isDischarging ? c.cancelJobs() : { confirming = .discharge }() }) {
                HStack(spacing: 5) {
                    if c.isDischarging { LiveDot() } else { Image(systemName: "minus.circle") }
                    Text("Discharge")
                }
            }
            Explain(text: """
                Runs the Mac on battery while it stays plugged in.

                Use it to bring the charge down to your limit. It stops there.
                """)

            Pill(active: c.isToppingUp,
                 enabled: c.supported && settings.chargeLimit < 100
                    && (!c.usesAppleLimit || c.limitAvailable),
                 action: { c.isToppingUp ? c.cancelJobs() : c.topUp() }) {
                HStack(spacing: 5) {
                    if c.isToppingUp { LiveDot() } else { Image(systemName: "plus.circle") }
                    Text("Top Up")
                }
            }
            Explain(text: """
                Charges to 100% once, then returns to your usual limit.

                Use it before travel or a long day away from power.
                """)

            // A scheduled pause can leave charging off with nothing on screen
            // to switch it back on.
            if c.isPaused {
                Pill(active: true, action: { c.pauseCharging(false) }) {
                    HStack(spacing: 5) {
                        Image(systemName: "play.circle")
                        Text("Resume")
                    }
                }
            }
            Spacer()
        }
    }

    @ViewBuilder
    private func confirmPanel(_ cf: Confirm) -> some View {
        switch cf {
        case .quit:
            ConfirmPanel(
                title: "Quit Linguine?",
                body_: c.usesAppleLimit
                    ? (settings.keepLimitAfterQuit
                        ? "macOS will keep your limit. Discharge will stop."
                        : "Your Mac can charge to 100% again. Discharge will stop.")
                    : settings.keepLimitAfterQuit
                    ? "Charging will stay paused if it is paused now. Reopen Linguine to resume it. Discharge will stop."
                    : "Charging returns to macOS. Your Mac can charge to 100% again.",
                confirmLabel: "Quit",
                onConfirm: { Controller.shared.stop(userQuit: true); NSApplication.shared.terminate(nil) },
                onCancel: { confirming = nil })
        case .discharge:
            ConfirmPanel(
                title: "Discharge to \(settings.chargeLimit)%?",
                body_: "Uses battery power while plugged in, then stops at your limit. Click Discharge again to cancel.",
                confirmLabel: "Discharge",
                onConfirm: { confirming = nil; c.toggleDischarge() },
                onCancel: { confirming = nil })
        case .calibrate:
            ConfirmPanel(
                title: "Calibrate the battery?",
                body_: "Drains to 5%, then charges to 100%. Allow a few hours. This may correct an inaccurate percentage but uses roughly one charge cycle and does not restore capacity.",
                confirmLabel: "Calibrate",
                onConfirm: { confirming = nil; c.startCalibration() },
                onCancel: { confirming = nil })
        }
    }

    // MARK: power

    private var powerSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            powerFlow
            appList
        }
    }

    private var powerFlow: some View {
        let f = c.flow
        return VStack(alignment: .leading, spacing: 8) {
            if f.pluggedIn {
                GeometryReader { geo in
                    let total = max(f.adapterWatts, 0.1)
                    let batteryFrac = min(1, max(0, f.batteryWatts / total))
                    HStack(spacing: 2) {
                        Capsule().fill(Color.linguineBlue)
                            .frame(width: geo.size.width * batteryFrac)
                        Capsule().fill(.quaternary)
                    }
                }
                .frame(height: 10)

                let total = max(f.adapterWatts, 0.1)
                wattRow(String(format: "%.1f W", f.adapterWatts), nil,
                        "From \(f.adapterRating) W charger", swatch: nil)
                wattRow(String(format: "%.1f W", max(0, f.batteryWatts)),
                        pct(max(0, f.batteryWatts) / total),
                        f.batteryWatts > 0.2 ? "To battery" : "Not charging",
                        swatch: Color.linguineBlue)
                wattRow(String(format: "%.1f W", f.systemWatts), pct(f.systemWatts / total),
                        "Used by Mac", swatch: nil)
            } else {
                wattRow(String(format: "%.1f W", f.systemWatts), nil,
                        "From battery", swatch: Color.linguineBlue)
                if c.battery.timeToEmptyMinutes > 0 {
                    wattRow(timeString(c.battery.timeToEmptyMinutes), nil,
                            "Estimated time left", swatch: nil)
                }
            }
        }
    }

    private func wattRow(_ value: String, _ share: String?, _ label: String,
                         swatch: Color?) -> some View {
        HStack(spacing: 8) {
            Circle().fill(swatch ?? Color.secondary.opacity(0.25)).frame(width: 7, height: 7)
            Text(value).font(.ui.weight(.semibold)).monospacedDigit().fixedSize()
                .frame(minWidth: 52, alignment: .leading)
            if let sh = share {
                Text(sh).font(.ui).foregroundStyle(.secondary).monospacedDigit().fixedSize()
                    .frame(minWidth: 42, alignment: .leading)
            }
            Text(label).font(.ui).foregroundStyle(.secondary)
            Spacer()
        }
    }

    private func pct(_ fraction: Double) -> String {
        "\(Int((fraction * 100).rounded()))%"
    }

    private func timeString(_ minutes: Int) -> String {
        minutes >= 60 ? "\(minutes / 60)h \(minutes % 60)m" : "\(minutes)m"
    }

    private var appList: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Text("App power use").font(.ui).foregroundStyle(.secondary)
                Explain(text: """
                    Linguine samples running apps for half a second, then \
                    estimates each app’s share of system power.

                    Higher wattage means more battery use. Browsers, video \
                    calls, and background apps can add up.
                    """)
                Spacer()
                if power.sampling {
                    Text("Measuring…").font(.ui).foregroundStyle(.secondary)
                } else {
                    Button("Refresh") { power.refresh(systemWatts: c.flow.systemWatts) }
                        .buttonStyle(.plain).font(.ui).foregroundStyle(.secondary)
                }
            }

            if power.apps.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text(power.sampling ? "Measuring…" : "No reading yet.").font(.ui)
                    Text("Select Refresh to measure app power use.")
                        .font(.ui).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 6)
            } else {
                VStack(spacing: 7) {
                    ForEach(power.apps.prefix(8)) { app in
                        HStack(spacing: 10) {
                            Text(app.name).font(.ui).lineLimit(1).truncationMode(.middle)
                            Spacer(minLength: 8)
                            Text(String(format: "%.1f W", app.watts))
                                .font(.ui.weight(.medium)).monospacedDigit()
                                .foregroundStyle(app.watts >= 1 ? .primary : .secondary)
                            Text(c.flow.systemWatts > 0
                                 ? pct(app.watts / c.flow.systemWatts) : "—")
                                .font(.ui).foregroundStyle(.secondary).monospacedDigit()
                                .frame(minWidth: 42, alignment: .trailing)
                        }
                    }
                }
            }
        }
    }

    // MARK: schedule

    private var scheduleSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 6) {
                Text("Scheduled tasks").font(.ui).foregroundStyle(.secondary)
                Explain(text: """
                    Runs the selected action at the time you set.

                    If the Mac is asleep, it runs after wake if the scheduled \
                    day has not ended.
                    """)
                Spacer()
                Button("Add") {
                    schedule.tasks.append(ScheduledTask(limitValue: settings.chargeLimit))
                }
                .buttonStyle(.plain).font(.ui).foregroundStyle(.secondary)
            }

            if schedule.tasks.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("No scheduled tasks.").font(.ui)
                    Text("Add a time for Top Up, a limit change, or another action.")
                        .font(.ui).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, 4)
            } else {
                VStack(spacing: 12) {
                    ForEach($schedule.tasks) { $task in taskRow($task) }
                }
            }

            if !schedule.history.isEmpty {
                Divider()
                Text("Recently run").font(.ui).foregroundStyle(.secondary)
                VStack(spacing: 5) {
                    ForEach(schedule.history.prefix(5)) { r in
                        HStack {
                            Text(r.summary).font(.ui).lineLimit(1)
                            Spacer()
                            Text(r.at, style: .relative).font(.ui).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }

    private func taskRow(_ task: Binding<ScheduledTask>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Picker("", selection: task.action) {
                    ForEach(TaskAction.allCases) { a in Text(a.label).tag(a) }
                }
                .labelsHidden().font(.ui).fixedSize()

                if task.wrappedValue.action == .setLimit {
                    Picker("", selection: task.limitValue) {
                        ForEach(Array(stride(from: 20, through: 100, by: 5)), id: \.self) { v in
                            Text("\(v)%").tag(v)
                        }
                    }
                    .labelsHidden().font(.ui).fixedSize()
                }

                Spacer()
                Toggle("", isOn: task.enabled).labelsHidden().tint(.linguineBlue)
                Button {
                    schedule.tasks.removeAll { $0.id == task.wrappedValue.id }
                } label: {
                    Image(systemName: "trash").font(.system(size: 11))
                }
                .buttonStyle(.plain).foregroundStyle(.secondary)
            }
            HStack(spacing: 8) {
                Picker("", selection: task.rule) {
                    ForEach(RepeatRule.allCases) { r in Text(r.label).tag(r) }
                }
                .labelsHidden().font(.ui).fixedSize()

                DatePicker("", selection: Binding(
                    get: {
                        var c = DateComponents()
                        c.hour = task.wrappedValue.hour; c.minute = task.wrappedValue.minute
                        return Calendar.current.date(from: c) ?? Date()
                    },
                    set: { d in
                        let c = Calendar.current.dateComponents([.hour, .minute], from: d)
                        task.hour.wrappedValue = c.hour ?? 7
                        task.minute.wrappedValue = c.minute ?? 0
                    }), displayedComponents: .hourAndMinute)
                    .labelsHidden().font(.ui).fixedSize()
                Spacer()
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10).fill(.quaternary))
    }

    // MARK: stats

    private var statsSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            statGroup("Battery health", explain: """
                Original capacity is the battery’s capacity when new. Real \
                capacity is its current measured maximum.

                Usable capacity is the estimate macOS uses. Settings may show \
                a different percentage because Apple smooths that value.

                One cycle equals using 100% of the battery over any number of charges.
                """) {
                statRow("Original capacity", "\(c.battery.designCapacity) mAh", "100%")
                statRow("Real capacity now", "\(c.battery.maxCapacity) mAh", "\(c.battery.rawHealthPercent)%")
                statRow("Usable capacity", "\(c.battery.nominalCapacity) mAh", "\(c.battery.healthPercent)%")
                statRow("Charge cycles", "\(c.battery.cycleCount)", nil)
            }

            statGroup("Right now", explain: """
                Blocked means Linguine has stopped charging at the limit.

                The helper communicates with the charge controller. Linguine \
                cannot manage charging while it is offline.
                """) {
                statRow("Charging", chargingStatus, nil)
                if c.isDischarging { statRow("Adapter", "bypassed", nil) }
                statRow("Helper", c.daemonUp ? "Running" : "Offline", nil)
                statRow("Chip support", !c.supported ? "Not recognised"
                        : c.usesAppleLimit ? (c.limitAvailable ? "macOS charge limit" : "Charger control only")
                        : SMC.generation.rawValue.capitalized + " keys", nil)
            }

            statGroup("Charger", explain: nil) {
                if c.flow.pluggedIn {
                    statRow("Rated", "\(c.battery.adapterWatts) W", nil)
                    statRow("Delivering", String(format: "%.1f W", c.flow.adapterWatts), nil)
                } else {
                    statRow("Not plugged in", "—", nil)
                }
            }

            statGroup(history.span.isEmpty ? "Charge level" : "Charge level — \(history.span)",
                      explain: nil) {
                Sparkline(values: history.samples.map(\.level), minSpan: 6)
                    .frame(height: 38)
                statRow(c.battery.isCharging ? "Time to full" : "Time left", timeEstimate, nil)
            }

            statGroup("Temperature", explain: """
                Heat speeds up battery aging.

                Heat protection pauses charging at the temperature you set.
                """) {
                Sparkline(values: history.samples.map(\.tempF), minSpan: 8)
                    .frame(height: 38)
                statRow("Right now", c.battery.temperatureKnown ? "\(Int(Temp.f(c.battery.temperatureC)))°F" : "—", nil)
            }
        }
    }

    private var timeEstimate: String {
        let m = c.battery.isCharging ? c.battery.timeToFullMinutes : c.battery.timeToEmptyMinutes
        guard m > 0 else { return "Estimating…" }
        return timeString(m)
    }

    private func statGroup<C: View>(_ title: String, explain: String?,
                                    @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(title).font(.ui).foregroundStyle(.secondary)
                if let e = explain { Explain(text: e) }
                Spacer()
            }
            content()
        }
    }

    private func statRow(_ label: String, _ value: String, _ trailing: String?) -> some View {
        HStack {
            Text(label).font(.ui)
            Spacer()
            Text(value).font(.ui.weight(.medium)).monospacedDigit()
            if let t = trailing {
                Text(t).font(.ui).foregroundStyle(.secondary).monospacedDigit()
                    .frame(minWidth: 46, alignment: .trailing)
            }
        }
    }

    /// On macOS 27 Linguine never holds the gate itself, so gateClosed would
    /// always read "Allowed" even while macOS is holding at the limit.
    private var chargingStatus: String {
        guard c.usesAppleLimit else { return c.gateClosed ? "Blocked by Linguine" : "Allowed" }
        if c.isChargerCut { return "Charger disconnected" }
        if c.mode == .limiting, c.limitAvailable { return "Held at \(settings.chargeLimit)% by macOS" }
        return "Allowed"
    }

    // MARK: settings

    private var settingsSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            if !c.usesAppleLimit {
            settingRow(
                title: "Recharge range",
                use: "For a Mac that stays plugged in most of the day, so the battery doesn’t recharge after every small drop.",
                live: settings.sailingEnabled
                    ? "Recharge below \(settings.chargeLimit - settings.sailingDelta)%. Stop at \(settings.chargeLimit)%."
                    : "Recharge whenever charge drops below your limit.",
                explain: """
                    Lets the battery drop a few percentage points before \
                    charging back to your limit. Also called sailing mode.

                    A wider range means fewer top-ups, but you may have less \
                    charge when you unplug.
                    """,
                isOn: Binding(get: { settings.sailingEnabled },
                              set: { settings.sailingEnabled = $0; c.tick() }))

            if settings.sailingEnabled {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Drop before recharging").font(.ui).foregroundStyle(.secondary)
                        Spacer()
                        Text("\(settings.sailingDelta)%").font(.ui.weight(.semibold)).monospacedDigit()
                    }
                    Slider(value: Binding(get: { Double(settings.sailingDelta) },
                                          set: { settings.sailingDelta = Int($0) }),
                           in: 1...20, step: 1)
                }
            }

            }

            settingRow(
                title: "Heat protection",
                use: "For a Mac that runs hot while charging, like during games, video exports or in a warm room.",
                live: settings.heatProtection
                    ? "Pause charging at \(Int(Temp.f(settings.heatThresholdC)))°F."
                    : "Charging will not pause for heat.",
                explain: c.usesAppleLimit ? """
                    Charging adds heat. Above your selected temperature, \
                    Linguine stops charging and resumes once the battery cools.

                    On macOS 27 the only way to stop charging is to disconnect \
                    the charger in software, so your Mac runs on battery until \
                    it cools. You get a notification when that starts and ends.
                    """ : """
                    Charging adds heat. This pauses charging above your selected \
                    temperature and resumes after the battery cools.
                    """,
                isOn: Binding(get: { settings.heatProtection },
                              set: { settings.heatProtection = $0; c.tick() }))

            if settings.heatProtection {
                Slider(value: Binding(get: { Temp.f(settings.heatThresholdC) },
                                      set: { settings.heatThresholdC = Temp.c($0) }),
                       in: 86...122, step: 1)
            }

            settingRow(
                title: "Use hardware percentage",
                use: "Leave off unless charging keeps stopping a point or two away from your limit.",
                live: settings.useHardwarePercent
                    ? "Limit follows the battery’s own reading."
                    : "Limit follows the macOS percentage.",
                explain: """
                    Choose which reading controls when charging stops.

                    macOS reports \(c.battery.percent)%. The battery reports \
                    \(String(format: "%.1f", c.battery.rawPercent))%.

                    Enable this to use the controller’s reading for the limit. \
                    It does not change the percentage shown by macOS.
                    """,
                isOn: Binding(get: { settings.useHardwarePercent },
                              set: { settings.useHardwarePercent = $0; c.tick() }))

            if !c.usesAppleLimit {
            settingRow(
                title: "Pause charging during sleep",
                use: "Turn on if your Mac sleeps plugged in overnight and wakes up above your limit.",
                live: settings.pauseChargingOnSleep
                    ? "Normal charging pauses before sleep."
                    : "Charging can continue while the Mac sleeps.",
                explain: """
                    Linguine cannot check the charge while the Mac sleeps.

                    Enable this to pause normal charging before sleep. Top Up \
                    and the charging phase of calibration can continue.

                    Discharge and calibration draining pause during sleep \
                    regardless of this setting, then resume after wake.
                    """,
                isOn: Binding(get: { settings.pauseChargingOnSleep },
                              set: { settings.pauseChargingOnSleep = $0; c.tick() }))

            }

            settingRow(
                title: "Discharge automatically",
                use: "Turn on if you often plug in above your limit and want it brought down without pressing Discharge.",
                live: settings.autoDischarge
                    ? "Drain to \(settings.chargeLimit)% when plugged in above your limit."
                    : "Extra charge stays until you use it.",
                explain: """
                    If the Mac is connected above the limit, Linguine uses \
                    battery power until it reaches the limit. It leaves Top Up \
                    and calibration alone.
                    """,
                isOn: Binding(get: { settings.autoDischarge },
                              set: { settings.autoDischarge = $0; c.tick() }))

            settingRow(
                title: "Blink the MagSafe light",
                use: "Turn on to see at a glance, from the charger, that Linguine is working on something.",
                live: settings.blinkMagSafe
                    ? "Blinks during Top Up, Discharge and calibration."
                    : "macOS controls the light as usual.",
                explain: """
                    While a Top Up, Discharge or calibration runs, the light on \
                    a MagSafe cable blinks: green at 80% or more, amber below \
                    80%. When the job ends, macOS takes the light back.

                    Only Macs that charge over MagSafe have this light.
                    """,
                isOn: Binding(get: { settings.blinkMagSafe },
                              set: { settings.blinkMagSafe = $0; c.tick() }))

            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text("Top Up time limit").font(.ui.weight(.medium))
                        Explain(text: """
                            Ends a Top Up that hasn’t finished after this long, \
                            then returns to your usual limit. A Top Up also ends \
                            if the charger stays unplugged: after 10 minutes for \
                            one you start yourself, after 12 hours for a \
                            scheduled one.
                            """)
                    }
                    Text("Keeps a Top Up from staying on if you never plug in or it can’t reach 100%.")
                        .font(.ui).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Picker("", selection: Binding(get: { settings.topUpTimeoutHours },
                                              set: { settings.topUpTimeoutHours = $0 })) {
                    ForEach([1, 2, 4, 8, 12], id: \.self) { Text("\($0) \($0 == 1 ? "hour" : "hours")").tag($0) }
                    Text("Never").tag(0)
                }
                .labelsHidden().font(.ui).fixedSize()
            }

            settingRow(
                title: "Stop Top Up at a set time",
                use: "Turn on if you start Top Up at night and want it off by the time you leave.",
                live: settings.topUpStopAtEnabled
                    ? "Ends at \(String(format: "%d:%02d", (settings.topUpStopHour + 11) % 12 + 1, settings.topUpStopMinute)) \(settings.topUpStopHour < 12 ? "AM" : "PM")."
                    : "A Top Up runs until it finishes or reaches its time limit.",
                explain: """
                    A Top Up still running at this time is canceled and your \
                    usual limit comes back. It applies to every Top Up, \
                    scheduled or not.
                    """,
                isOn: Binding(get: { settings.topUpStopAtEnabled },
                              set: { settings.topUpStopAtEnabled = $0 }))

            if settings.topUpStopAtEnabled {
                DatePicker("", selection: Binding(
                    get: {
                        var comps = DateComponents()
                        comps.hour = settings.topUpStopHour; comps.minute = settings.topUpStopMinute
                        return Calendar.current.date(from: comps) ?? Date()
                    },
                    set: { d in
                        let comps = Calendar.current.dateComponents([.hour, .minute], from: d)
                        settings.topUpStopHour = comps.hour ?? 7
                        settings.topUpStopMinute = comps.minute ?? 0
                    }), displayedComponents: .hourAndMinute)
                    .labelsHidden().font(.ui).fixedSize()
            }

            settingRow(
                title: c.usesAppleLimit ? "Keep the limit on quit" : "Keep charging paused on quit",
                use: c.usesAppleLimit ? "Leave on unless you want a full charge whenever Linguine is closed." : "Leave on so quitting Linguine doesn’t let the battery charge past your limit.",
                live: c.usesAppleLimit
                    ? (settings.keepLimitAfterQuit
                        ? "macOS keeps enforcing your limit after you quit."
                        : "Quitting lets macOS charge to 100%.")
                    : (settings.keepLimitAfterQuit
                        ? "Reopen Linguine to resume paused charging."
                        : "Quitting lets macOS charge normally."),
                explain: c.usesAppleLimit ? """
                    macOS enforces this limit itself, so it can stay in place \
                    after Linguine quits. Turn this off to put macOS back to \
                    100% when you quit.

                    Discharge stops whenever you quit.
                    """ : """
                    If charging is paused when you quit, it stays paused \
                    until you reopen Linguine. If charging is allowed, it \
                    remains allowed; Linguine cannot check the limit while closed.

                    Discharge stops whenever you quit.
                    """,
                isOn: Binding(get: { settings.keepLimitAfterQuit },
                              set: { settings.keepLimitAfterQuit = $0 }))

            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text("Calibrate battery").font(.ui.weight(.medium))
                        Explain(text: """
                            Runs the battery down to 5%, then charges to 100%. \
                            This can correct a percentage reading that is visibly \
                            inaccurate.

                            It does not restore capacity and adds one charge \
                            cycle. Use it only when the percentage is inaccurate.
                            """)
                    }
                    Text("For an inaccurate battery percentage.")
                        .font(.ui).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Pill(active: c.isCalibrating,
                     action: { c.isCalibrating ? c.cancelJobs() : { confirming = .calibrate }() }) {
                    Text(c.isCalibrating ? "Stop" : "Start")
                }
            }

            Text("Linguine v\(AppVersion.current)")
                .font(.ui).foregroundStyle(.secondary)
        }
        .toggleStyle(.switch)
        .tint(.linguineBlue)
    }

    /// The visible line says who needs the setting. What it's doing right now
    /// and how it works sit behind the "?".
    private func settingRow(title: String, use: String, live: String, explain: String,
                            isOn: Binding<Bool>) -> some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(title).font(.ui.weight(.medium))
                        .fixedSize(horizontal: false, vertical: true)
                    Explain(text: live + "\n\n" + explain)
                }
                Text(use).font(.ui).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Toggle(title, isOn: isOn).labelsHidden()
        }
    }
}

/// A plain line graph. No axes or legend — the row underneath names it.
struct Sparkline: View {
    let values: [Double]
    /// Smallest range the graph will zoom into, so a flat line stays flat
    /// instead of turning noise into a mountain.
    let minSpan: Double

    var body: some View {
        GeometryReader { geo in
            if values.count < 2 {
                Text("Collecting…").font(.system(size: 13)).foregroundStyle(.secondary)
            } else {
                let w = geo.size.width, h = geo.size.height
                let vmin = values.min()!, vmax = values.max()!
                let pad = max(minSpan - (vmax - vmin), 0) / 2
                let lo = vmin - pad, hi = vmax + pad
                let span = max(hi - lo, 0.001)
                let pts = values.enumerated().map { i, v -> CGPoint in
                    CGPoint(x: w * CGFloat(i) / CGFloat(values.count - 1),
                            y: h * (1 - CGFloat((min(hi, max(lo, v)) - lo) / span)))
                }
                ZStack {
                    Path { p in
                        p.move(to: CGPoint(x: 0, y: h))
                        p.addLine(to: pts[0])
                        for pt in pts.dropFirst() { p.addLine(to: pt) }
                        p.addLine(to: CGPoint(x: w, y: h))
                        p.closeSubpath()
                    }
                    .fill(Color.linguineBlue.opacity(0.15))
                    Path { p in
                        p.move(to: pts[0])
                        for pt in pts.dropFirst() { p.addLine(to: pt) }
                    }
                    .stroke(Color.linguineBlue, style: StrokeStyle(lineWidth: 2, lineJoin: .round))
                }
            }
        }
    }
}


/// A slow pulse. A spinner says "wait for me"; this says "I'm running."
struct LiveDot: View {
    @State private var bright = false
    var body: some View {
        Circle()
            .frame(width: 7, height: 7)
            .opacity(bright ? 1 : 0.25)
            .animation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true), value: bright)
            .onAppear { bright = true }
    }
}
