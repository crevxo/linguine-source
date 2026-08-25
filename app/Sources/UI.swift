import SwiftUI

// Exactly two type sizes. Everything else is weight and color.
private extension Font {
    static let display = Font.system(size: 26, weight: .semibold, design: .rounded)
    static let ui      = Font.system(size: 13)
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
                    if active { Capsule().fill(Color.accentColor) }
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
                .foregroundStyle(open ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.secondary))
        }
        .buttonStyle(.plain)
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
                Pill(action: onCancel) { Text("Never mind") }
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
    enum Panel { case power, stats, schedule, settings }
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
        .onAppear { sliderValue = Double(settings.chargeLimit) }
        // Closing the window resets the panel back to its default state, so it
        // never reopens mid-way through something you left behind.
        .onDisappear {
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
            Explain(text: """
                Lithium batteries wear out fastest when they sit at 100%. \
                Holding the ceiling around 80% cuts that wear down a lot — \
                most of the damage happens in the last stretch of the charge.

                Your mac charges normally until it reaches this number, then \
                stops and runs off the charger. Slide it to 100% to turn the \
                limit off.
                """)
            Spacer()
            HStack(spacing: 8) {
                HStack(spacing: 2) {
                    segment(.power, "bolt.fill")
                    segment(.stats, "chart.bar.fill")
                    segment(.schedule, "calendar")
                    segment(.settings, "slider.horizontal.3")
                }
                .padding(3)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.quaternary))

                // Quit sits apart from the tabs — it isn't one of them.
                Button { confirming = .quit } label: {
                    Image(systemName: "power").font(.system(size: 12))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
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
                .frame(width: 30, height: 22)
                .background {
                    if panel == p {
                        RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.accentColor)
                    }
                }
        }
        .buttonStyle(.plain)
    }

    // MARK: limit

    private var limitControl: some View {
        VStack(alignment: .leading, spacing: 8) {
            Slider(value: $sliderValue, in: 20...100, step: 1) { editing in
                if !editing { settings.chargeLimit = Int(sliderValue); c.tick() }
            }
            // Only says something when it isn't obvious from the menu bar.
            if let note = ruleLine {
                Text(note).font(.ui).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var ruleLine: String? {
        if !c.daemonUp { return "The background helper isn't running, so nothing is being controlled" }
        if !c.supported {
            return "This mac's chip doesn't expose any charge control Linguine recognises, so nothing is being limited"
        }
        switch c.mode {
        case .limiting:
            return settings.sailingEnabled
                ? "Holding — will charge again below \(settings.chargeLimit - settings.sailingDelta)%"
                : "Holding at the limit"
        case .paused:      return "Charging paused — nothing will charge until you resume"
        case .discharging: return "Draining on purpose — stops at the limit"
        case .toppingUp:   return "Running to 100% once, then back to the limit"
        case .calibrating: return c.statusNote.isEmpty ? "Calibrating" : c.statusNote
        case .heatHold:
            return "Paused — the battery is over \(Int(Temp.f(settings.heatThresholdC)))°F, and will resume once it cools"
        case .charging, .onBattery:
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
                Your mac ignores the charger and runs off the battery, even \
                though the cable is still plugged in.

                Use it when you've come back from a trip at 100% and want to \
                get down to your limit without unplugging. It stops on its own \
                once it reaches the limit.
                """)

            Pill(active: c.isToppingUp,
                 enabled: c.supported && settings.chargeLimit < 100,
                 action: { c.isToppingUp ? c.cancelJobs() : c.topUp() }) {
                HStack(spacing: 5) {
                    if c.isToppingUp { LiveDot() } else { Image(systemName: "plus.circle") }
                    Text("Top Up")
                }
            }
            Explain(text: """
                Charges all the way to 100% one time, ignoring your limit, then \
                goes straight back to it.

                For the night before a flight or a long day away from a plug.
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
                body_: "Your \(settings.chargeLimit)% limit stops being enforced and your mac goes back to charging to 100% on its own. Both hardware switches get reset on the way out, so nothing stays stuck.",
                confirmLabel: "Quit",
                onConfirm: { Controller.shared.stop(); NSApplication.shared.terminate(nil) },
                onCancel: { confirming = nil })
        case .discharge:
            ConfirmPanel(
                title: "Drain the battery on purpose?",
                body_: "Your mac will act as if the charger is unplugged and run down to your \(settings.chargeLimit)% limit, while staying plugged in. It stops on its own, or hit the button again.",
                confirmLabel: "Start draining",
                onConfirm: { confirming = nil; c.toggleDischarge() },
                onCancel: { confirming = nil })
        case .calibrate:
            ConfirmPanel(
                title: "Calibrate takes a few hours and costs a charge cycle.",
                body_: "It drains to 5%, then charges to 100% without stopping. That fixes the percentage your mac reports — it does not restore capacity. You're at 824 cycles; this adds one more.",
                confirmLabel: "Calibrate anyway",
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
                        Capsule().fill(Color.accentColor)
                            .frame(width: geo.size.width * batteryFrac)
                        Capsule().fill(.quaternary)
                    }
                }
                .frame(height: 10)

                let total = max(f.adapterWatts, 0.1)
                wattRow(String(format: "%.1f W", f.adapterWatts), nil,
                        "Coming from your \(f.adapterRating)W charger", swatch: nil)
                wattRow(String(format: "%.1f W", max(0, f.batteryWatts)),
                        pct(max(0, f.batteryWatts) / total),
                        f.batteryWatts > 0.2 ? "Filling the battery" : "Not charging",
                        swatch: Color.accentColor)
                wattRow(String(format: "%.1f W", f.systemWatts), pct(f.systemWatts / total),
                        "Running your mac", swatch: nil)
            } else {
                wattRow(String(format: "%.1f W", f.systemWatts), nil,
                        "Coming out of the battery", swatch: Color.accentColor)
                if c.battery.timeToEmptyMinutes > 0 {
                    wattRow(timeString(c.battery.timeToEmptyMinutes), nil,
                            "Left at this rate", swatch: nil)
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
                Text("What's using it").font(.ui).foregroundStyle(.secondary)
                Explain(text: """
                    Every running program is watched for half a second, then \
                    your mac's power draw is split between them by how hard \
                    each one worked.

                    A number over 1 W is worth looking at. Browsers with many \
                    tabs and video calls are the usual offenders.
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
                    Text(power.sampling ? "Measuring…" : "Nothing measured yet.").font(.ui)
                    Text("Hit Refresh to take a reading.")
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
                    Tasks run automatically at the time you set.

                    If the mac is asleep when a task is due, it runs as soon as \
                    you wake it, as long as that's still the same day.
                    """)
                Spacer()
                Button("Add") {
                    schedule.tasks.append(ScheduledTask(limitValue: settings.chargeLimit))
                }
                .buttonStyle(.plain).font(.ui).foregroundStyle(.secondary)
            }

            if schedule.tasks.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Nothing scheduled.").font(.ui)
                    Text("A daily top up before you leave, or a monthly calibration, run without you remembering.")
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
                Toggle("", isOn: task.enabled).labelsHidden()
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
                Original capacity is what the battery held when it was new. \
                Real capacity is what it holds today — the gap is permanent wear.

                Usable capacity is the slightly kinder figure your mac works \
                from. macOS Settings shows a higher number again, smoothed by \
                Apple in a way nobody outside Apple can reproduce. None of the \
                three is wrong.

                A cycle is one full battery's worth of use, not one plug-in.
                """) {
                statRow("Original capacity", "\(c.battery.designCapacity) mAh", "100%")
                statRow("Real capacity now", "\(c.battery.maxCapacity) mAh", "\(c.battery.rawHealthPercent)%")
                statRow("Usable capacity", "\(c.battery.nominalCapacity) mAh", "\(c.battery.healthPercent)%")
                statRow("Charge cycles", "\(c.battery.cycleCount)", nil)
            }

            statGroup("Right now", explain: """
                Charging shows whether Linguine is currently blocking the \
                charge. Blocked means you're at your limit and the app is \
                holding the gate shut.

                The helper is the small background program that talks to the \
                power chip. If it's offline, nothing is being controlled.
                """) {
                statRow("Charging", c.gateClosed ? "Blocked by Linguine" : "Allowed", nil)
                if c.isDischarging { statRow("Adapter", "bypassed", nil) }
                statRow("Helper", c.daemonUp ? "Running" : "Offline", nil)
                statRow("Chip support", c.supported ? SMC.generation.rawValue.capitalized + " keys" : "Not recognised", nil)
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
                Heat is the fastest way to wear out a lithium battery — faster \
                than charge cycles.

                Anything under 95°F is fine. Sustained time above 105°F is \
                what does real damage, which is what heat protection guards \
                against.
                """) {
                Sparkline(values: history.samples.map(\.tempF), minSpan: 8)
                    .frame(height: 38)
                statRow("Right now", "\(Int(Temp.f(c.battery.temperatureC)))°F", nil)
            }
        }
    }

    private var timeEstimate: String {
        let m = c.battery.isCharging ? c.battery.timeToFullMinutes : c.battery.timeToEmptyMinutes
        guard m > 0 else { return "Still working it out" }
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

    // MARK: settings

    private var settingsSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            settingRow(
                title: "Sailing mode",
                live: "Charges again at \(settings.chargeLimit - settings.sailingDelta)%.",
                explain: """
                    Without this, your mac sits at exactly your limit and tops \
                    up a trickle every time it slips a single percent. Hundreds \
                    of tiny charges a day, each one a little wear.

                    Sailing mode lets it coast down a few percent first, then \
                    charges back in one go.

                    How far it should coast depends on how you use the machine. \
                    A wider drift keeps the average charge lower, which is what \
                    actually slows aging — but it means less in the tank the \
                    moment you unplug. If you're mostly at a desk, go wider.
                    """,
                isOn: Binding(get: { settings.sailingEnabled },
                              set: { settings.sailingEnabled = $0; c.tick() }))

            if settings.sailingEnabled {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Coast down first").font(.ui).foregroundStyle(.secondary)
                        Spacer()
                        Text("\(settings.sailingDelta)%").font(.ui.weight(.semibold)).monospacedDigit()
                    }
                    Slider(value: Binding(get: { Double(settings.sailingDelta) },
                                          set: { settings.sailingDelta = Int($0) }),
                           in: 1...20, step: 1)
                    Text(driftAdvice).font(.ui).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            settingRow(
                title: "Heat protection",
                live: "Battery is \(Int(Temp.f(c.battery.temperatureC)))°F. Stops charging above \(Int(Temp.f(settings.heatThresholdC)))°F.",
                explain: """
                    Charging a hot battery ages it faster than anything else \
                    you can do to it.

                    This pauses the charge when the battery gets hot — gaming, \
                    video exports, or a warm room — and picks it back up once \
                    it cools off.
                    """,
                isOn: Binding(get: { settings.heatProtection },
                              set: { settings.heatProtection = $0; c.tick() }))

            if settings.heatProtection {
                Slider(value: Binding(get: { Temp.f(settings.heatThresholdC) },
                                      set: { settings.heatThresholdC = Temp.c($0) }),
                       in: 86...122, step: 1)
            }

            settingRow(
                title: "Measure the limit off the chip",
                live: settings.useHardwarePercent
                    ? String(format: "Your limit follows the chip, so %d%% means %d%%.",
                             settings.chargeLimit, settings.chargeLimit)
                    : String(format: "Chip says %.1f%%, macOS says %d%%. Your %d%% limit is really stopping near %d%%.",
                             c.battery.rawPercent, c.battery.percent,
                             settings.chargeLimit,
                             settings.chargeLimit - max(0, c.battery.percent - Int(c.battery.rawPercent.rounded()))),
                explain: """
                    Your mac guesses its percentage from battery voltage, and \
                    that guess drifts as the battery ages — it's why an old \
                    laptop dies at "15%".

                    The battery chip knows the true figure. Right now the two \
                    disagree, so a limit set against the guess stops a few \
                    points away from where you set it.

                    Turn this on and the limit is measured off the chip \
                    instead, so the number you pick is the charge you get. \
                    Nothing on screen changes.
                    """,
                isOn: Binding(get: { settings.useHardwarePercent },
                              set: { settings.useHardwarePercent = $0; c.tick() }))

            settingRow(
                title: "Pause charging while asleep",
                live: settings.pauseChargingOnSleep
                    ? "The gate shuts before sleep. Top Up and calibration still finish overnight."
                    : "Your mac can charge past the limit while asleep.",
                explain: """
                    Nothing can watch the battery while the mac is asleep, so \
                    it can sail straight past your limit and sit at 100% until \
                    morning.

                    With this on, charging stops just before it sleeps. The \
                    exception is a job you started yourself — a Top Up or a \
                    calibration finishes overnight, because you asked for it.
                    """,
                isOn: Binding(get: { settings.pauseChargingOnSleep },
                              set: { settings.pauseChargingOnSleep = $0; c.tick() }))

            settingRow(
                title: "Discharge automatically",
                live: "When you plug in above \(settings.chargeLimit)%, start draining without being asked.",
                explain: """
                    Come home at 100% and your mac will sit there until you \
                    press something.

                    With this on, plugging in above your limit starts the drain \
                    on its own and stops at the limit. It won't interrupt a Top \
                    Up or a calibration.
                    """,
                isOn: Binding(get: { settings.autoDischarge },
                              set: { settings.autoDischarge = $0; c.tick() }))

            settingRow(
                title: "Keep the limit after quitting",
                live: settings.keepLimitAfterQuit
                    ? "The limit stays enforced with Linguine closed."
                    : "Quitting hands charging back to macOS.",
                explain: """
                    The limit is a switch on the power chip, and it stays where \
                    it's left. Normally Linguine clears it on the way out so \
                    you can never end up unable to charge.

                    Turn this on and the limit survives quitting. The catch: if \
                    you quit while it's holding, your mac won't charge past that \
                    point until you open Linguine again. Force-discharge is \
                    always cleared either way.
                    """,
                isOn: Binding(get: { settings.keepLimitAfterQuit },
                              set: { settings.keepLimitAfterQuit = $0 }))

            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text("Calibrate battery").font(.ui.weight(.medium))
                        Explain(text: """
                            Drains to 5%, then charges to 100% without stopping. \
                            Empty and full are the two points your mac can \
                            measure exactly, so this gives it fresh reference \
                            marks and the percentage stops lying.

                            It fixes the reading, not the battery — you get no \
                            capacity back. It also costs a full charge cycle and \
                            parks the battery at both of the levels that wear it \
                            most. Only worth doing if your percentage is visibly \
                            wrong, like dying at 20%.
                            """)
                    }
                    Text("Fixes a wrong percentage. Costs a cycle.")
                        .font(.ui).foregroundStyle(.secondary)
                }
                Spacer()
                Pill(active: c.isCalibrating,
                     action: { c.isCalibrating ? c.cancelJobs() : { confirming = .calibrate }() }) {
                    Text(c.isCalibrating ? "Stop" : "Start")
                }
            }
        }
        .toggleStyle(.switch)
    }

    /// A wider drift is gentler on the battery; the floor keeps enough in
    /// reserve to be useful if you walk off with the machine.
    private var recommendedDrift: Int {
        max(5, min(10, settings.chargeLimit - 60))
    }

    private var driftAdvice: String {
        let d = settings.sailingDelta
        let floor = settings.chargeLimit - d
        if d == recommendedDrift {
            return "Floats between \(floor)% and \(settings.chargeLimit)%. This is the sweet spot for how you use this mac — mostly plugged in."
        }
        if d < recommendedDrift {
            return "Floats between \(floor)% and \(settings.chargeLimit)%. That's a narrow band, so it tops up more often than it needs to. \(recommendedDrift)% is gentler."
        }
        return "Floats between \(floor)% and \(settings.chargeLimit)%. Kinder to the battery, but you'll sometimes unplug at \(floor)%. \(recommendedDrift)% is the safer trade."
    }

    private func settingRow(title: String, live: String, explain: String,
                            isOn: Binding<Bool>) -> some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(title).font(.ui.weight(.medium))
                    Explain(text: explain)
                }
                Text(live).font(.ui).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Toggle("", isOn: isOn).labelsHidden()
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
                    .fill(Color.accentColor.opacity(0.15))
                    Path { p in
                        p.move(to: pts[0])
                        for pt in pts.dropFirst() { p.addLine(to: pt) }
                    }
                    .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 2, lineJoin: .round))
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
