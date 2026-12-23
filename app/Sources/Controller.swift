import Foundation
import Combine
import AppKit
import IOKit.ps

enum Mode: String {
    case limiting        // holding at the ceiling
    case charging        // below ceiling, letting it charge
    case discharging     // forcing drain with the charger attached
    case toppingUp       // one-shot run to 100%
    case calibrating     // drain to floor, then a full charge
    case heatHold        // paused because the battery is hot
    case paused          // held by hand or by a scheduled task
    case onBattery       // unplugged, nothing to do
}

/// Owns the two hardware switches and decides when to flip them.
final class Controller: ObservableObject {
    static let shared = Controller()

    @Published private(set) var battery = BatterySnapshot()
    @Published private(set) var mode: Mode = .onBattery
    @Published private(set) var daemonUp = false
    @Published private(set) var supported = true
    /// macOS 27 only: whether macOS's own charge limit can be reached. Without
    /// it nothing stops charging at the limit, but the charger switch still
    /// works, so discharge and heat protection carry on.
    @Published private(set) var limitAvailable = true
    @Published var statusNote = ""
    @Published private(set) var gateClosed = false
    @Published private(set) var flow = PowerFlow()
    /// Minutes until charging stops at the current target, or nil when not
    /// charging or too early to say.
    @Published private(set) var minutesToTarget: Int?
    /// Charging current, smoothed so one spike doesn't swing the estimate.
    private var smoothedChargeMA: Double?
    @Published private var chargeError: String?
    @Published private var dischargeError: String?
    var commandError: String? { dischargeError ?? chargeError }
    private var dischargeStopPending = false

    private var timer: Timer?
    private var interval: TimeInterval = 0
    /// While the panel is open it shows live numbers, so it gets fresh ones.
    var panelOpen = false { didSet { if panelOpen != oldValue { tick() } } }
    private var signalSources: [DispatchSourceSignal] = []
    private let s = Settings.shared

    // One-shot jobs. These persist, so a crash, a logout or an update doesn't
    // silently abandon something you started — an overnight top up especially.
    private var topUpActive = false        {
        didSet {
            if topUpActive, !oldValue { topUpStartedAt = Date() }
            if !topUpActive { topUpScheduled = false }
            saveJobs()
            guard !restoringJobs, oldValue != topUpActive else { return }
            if topUpActive {
                Notifier.post("Charge to Full Now started", "Charging to 100%. Back to the \(s.chargeLimit)% limit after.")
            } else if let why = topUpCancelReason {
                Notifier.post("Charge to Full Now canceled", why)
            } else {
                Notifier.post("Charge to Full Now finished", "Back to the \(s.chargeLimit)% limit.")
            }
            topUpCancelReason = nil
        }
    }
    private var topUpStartedAt: Date?
    /// A scheduled top up was set up ahead of time for that night, so it waits
    /// for the charger. One started by hand assumes you're plugged in now.
    private var topUpScheduled = false   { didSet { saveJobs() } }
    private var topUpCancelReason: String?
    private var calibrationPhase: Int = 0  { didSet { saveJobs() } }   // 0 off, 1 draining, 2 recharging
    private var dischargeActive = false    {
        didSet {
            saveJobs()
            guard !restoringJobs, oldValue != dischargeActive else { return }
            Notifier.post(dischargeActive ? "Discharge started" : "Discharge finished",
                          dischargeActive ? "Draining to the \(s.chargeLimit)% limit."
                                          : "Holding at \(s.chargeLimit)%.")
        }
    }
    private var manualPause = false        { didSet { saveJobs() } }
    private var keepTopUp = false          { didSet { saveJobs() } }   // don't undo a top up you asked for
    private var restoringJobs = false
    private var unpluggedSince: Date?

    /// How long off the charger before an unfinished top up is treated as
    /// stale. Long enough to move rooms, short enough that walking off with
    /// the machine ends it.
    private let topUpGrace: TimeInterval = 10 * 60
    private var heatHolding = false          // drives the resume hysteresis

    /// macOS 27 only: why the charger is out of the circuit, if it is. With the
    /// charge-pause keys locked, cutting the charger is the only way left to
    /// stop charging on demand.
    private var chargerCut: CutReason?
    private var appliedAppleLimit: Int?
    /// Whether the Charge to Full Now that macOS has on is one Linguine started
    /// or took on. Cleared only once the limit is back, so a failed revert is
    /// retried rather than mistaken for a fresh click in the battery menu.
    private var ownsAppleFullCharge = false

    /// A cut charger runs the Mac on battery. Whatever the reason for the cut,
    /// it ends here: heat or a pause is never worth a dead battery. A wrong
    /// temperature reading once held a cut all the way to 1%.
    private let cutFloor = 20.0
    private var lastAppleLimitCheck = Date.distantPast
    private enum CutReason { case heat, pause }
    var usesAppleLimit: Bool { SMC.generation == .chargerOnly }

    /// Heat protection resumes a few degrees below where it stopped, so it
    /// can't flap on and off around a single threshold.
    private let heatResumeMarginC = 3.0

    private init() {}

    private struct Jobs: Codable {
        var topUp = false, discharge = false, pause = false, keepTopUp = false
        var calibration = 0
        var topUpScheduled: Bool? = nil   // optional so older saved jobs still decode
        var topUpStartedAt: Date? = nil
        var savedAt = Date()
    }

    private func saveJobs() {
        guard !restoringJobs else { return }
        let j = Jobs(topUp: topUpActive, discharge: dischargeActive, pause: manualPause,
                     keepTopUp: keepTopUp, calibration: calibrationPhase,
                     topUpScheduled: topUpScheduled, topUpStartedAt: topUpStartedAt)
        if let raw = try? JSONEncoder().encode(j) { UserDefaults.standard.set(raw, forKey: "jobs") }
    }

    private func restoreJobs() {
        guard let raw = UserDefaults.standard.data(forKey: "jobs"),
              let j = try? JSONDecoder().decode(Jobs.self, from: raw) else { return }
        // A job left over from days ago isn't something you're still waiting on.
        guard Date().timeIntervalSince(j.savedAt) < 24 * 3600 else { return }
        restoringJobs = true
        topUpActive = j.topUp
        topUpScheduled = j.topUpScheduled ?? false
        if topUpActive, let started = j.topUpStartedAt { topUpStartedAt = started }
        dischargeActive = j.discharge
        manualPause = j.pause
        keepTopUp = j.keepTopUp
        calibrationPhase = j.calibration
        restoringJobs = false
    }

    func start() {
        // Scriptable control, so Shortcuts / the terminal can drive it too.
        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.linguine.command"),
            object: nil, queue: .main) { [weak self] note in
                guard let self, let cmd = note.object as? String else { return }
                switch cmd {
                case "discharge": if !self.isDischarging { self.toggleDischarge() }
                case "topup":     self.topUp()
                case "cancel":    self.cancelJobs()
                default:          break
                }
        }
        // Nothing can watch the battery while the mac is asleep, so decide
        // before it goes under and re-decide the moment it comes back.
        let ws = NSWorkspace.shared.notificationCenter
        ws.addObserver(forName: NSWorkspace.willSleepNotification,
                       object: nil, queue: .main) { [weak self] _ in self?.prepareForSleep() }
        ws.addObserver(forName: NSWorkspace.didWakeNotification,
                       object: nil, queue: .main) { [weak self] _ in
                           guard let self else { return }
                           self.log("woke   — battery \(self.battery.percent)%, gate \(self.gateClosed ? "closed" : "open")")
                           self.tick()
                       }

        SMC.detect()
        restoreJobs()

        // Clear the hardware, then let the first tick re-apply whatever job is
        // genuinely still running. Anything else was stale.
        SMC.forceDischarge(false)
        if !s.keepLimitAfterQuit { SMC.holdCharging(false) }

        // applicationWillTerminate never runs when the process is signalled,
        // which is how logout, launchctl and updates stop us. Catch it.
        for sig in [SIGTERM, SIGINT, SIGHUP] {
            signal(sig, SIG_IGN)
            let src = DispatchSource.makeSignalSource(signal: sig, queue: .main)
            src.setEventHandler { [weak self] in
                self?.stop()
                exit(0)
            }
            src.resume()
            signalSources.append(src)
        }

        // Plugging in or unplugging ticks at once, so polling can slow down on battery.
        let me = Unmanaged.passUnretained(self).toOpaque()
        if let src = IOPSNotificationCreateRunLoopSource({ ctx in
            Unmanaged<Controller>.fromOpaque(ctx!).takeUnretainedValue().tick()
        }, me)?.takeRetainedValue() {
            CFRunLoopAddSource(CFRunLoopGetMain(), src, .defaultMode)
        }
        tick()
    }

    /// Every 5 seconds while there is charging to control or a panel to fill,
    /// every 30 on battery. Tolerance lets macOS batch the wakeups.
    private func retime() {
        let want: TimeInterval = battery.isPluggedIn || panelOpen ? 5 : 30
        guard want != interval else { return }
        interval = want
        timer?.invalidate()
        let t = Timer(timeInterval: want, repeats: true) { [weak self] _ in self?.tick() }
        t.tolerance = want * 0.2
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func stop(userQuit: Bool = false) {
        timer?.invalidate()
        // Force-discharge is never left on — it would look like a dead charger.
        SMC.forceDischarge(false)
        if !s.keepLimitAfterQuit {
            // macOS keeps enforcing its limit with Linguine closed, so only a
            // deliberate quit gives it back. An update relaunch or a logout
            // would otherwise leave nothing holding the limit.
            if usesAppleLimit { if userQuit { AppleLimit.disable() } } else { SMC.holdCharging(false) }
        }
    }

    /// A job you started by hand is a request to charge, so sleep doesn't
    /// cancel it. Otherwise the gate shuts so an unattended mac can't run past
    /// the limit while nothing is watching.
    private func prepareForSleep() {
        battery = Battery.read()   // the cached snapshot can be five seconds old
        guard daemonUp else { log("sleeping — helper offline, did nothing"); return }
        if usesAppleLimit {
            // macOS enforces its own limit while asleep. The only thing to undo
            // is a cut charger, which would otherwise drain the battery all night.
            if chargerCut != nil || dischargeActive || calibrationPhase == 1 || dischargeStopPending {
                let stopped = setDischarge(false)
                chargerCut = nil
                log("sleeping — charger \(stopped ? "reconnected" : "could not be reconnected"), Apple's limit holds")
            } else {
                log("sleeping — battery \(battery.percent)%, Apple's limit holds while asleep")
            }
            return
        }
        if dischargeActive || calibrationPhase == 1 || dischargeStopPending {
            let stopped = setDischarge(false)
            if battery.isPluggedIn { hold(true) }
            log("sleeping — discharge \(stopped ? "paused" : "could not be paused")")
            return
        }
        guard s.pauseChargingOnSleep else {
            log("sleeping — battery \(battery.percent)%, pause-on-sleep is off, left charging alone")
            return
        }
        guard !topUpActive, calibrationPhase != 2 else {
            log("sleeping — battery \(battery.percent)%, charging job left running")
            return
        }
        guard battery.isPluggedIn else {
            log("sleeping — battery \(battery.percent)%, on battery power, nothing to do")
            return
        }
        let was = gateClosed
        let closed = hold(true)
        log("sleeping — battery \(battery.percent)%, gate was \(was ? "closed" : "open"), now \(closed ? "closed" : "unchanged")")
    }

    /// Written to ~/Library/Logs/Linguine-sleep.log, since nothing can watch
    /// this happen live.
    private func log(_ line: String) {
        let f = DateFormatter(); f.dateFormat = "MMM d HH:mm:ss"
        let entry = "\(f.string(from: Date()))  \(line)\n"
        let url = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/Linguine-sleep.log")
        if let h = try? FileHandle(forWritingTo: url) {
            h.seekToEndOfFile(); h.write(Data(entry.utf8)); try? h.close()
        } else {
            try? Data(entry.utf8).write(to: url)
        }
    }

    /// The percentage decisions are made against.
    private var level: Double {
        s.useHardwarePercent ? battery.rawPercent : Double(battery.percent)
    }

    func tick() {
        // The helper serves one request at a time, and a per-app power sample
        // holds it for about a second. Reading through that would block the
        // main thread, so this tick sits it out.
        if PowerMonitor.shared.sampling { return }
        defer { retime() }

        let snapshot = Battery.read()
        if battery != snapshot { battery = snapshot }
        updateTimeToTarget()
        if let held = SMC.chargingHeld() {
            if !daemonUp { daemonUp = true }
            if !supported { supported = true }
            let canLimit = SMC.generation != .chargerOnly || AppleLimit.isSupported
            if limitAvailable != canLimit { limitAvailable = canLimit }
            if gateClosed != held { gateClosed = held }
        } else if Daemon.isReachable {
            // The helper answered, so the read failed for the other reason:
            // we don't know this chip's keys. Re-probe in case it just started.
            daemonUp = true
            let found = SMC.detect()
            supported = found != .unsupported
            limitAvailable = found != .chargerOnly || AppleLimit.isSupported
            if supported, let held = SMC.chargingHeld() { gateClosed = held }
        } else {
            daemonUp = false
        }
        // Wattage is only shown in the panel and only used by heat protection.
        if daemonUp, panelOpen || (s.heatProtection && battery.isPluggedIn) {
            let measured = PowerFlow.read(adapterRating: battery.adapterWatts,
                                          pluggedIn: battery.isPluggedIn)
            if flow != measured { flow = measured }
        }
        if daemonUp {
            History.shared.record(level: battery.rawPercent,
                                  tempF: Temp.f(battery.temperatureC))
        }
        guard daemonUp, supported else { mode = .onBattery; return }

        // Retry an unconfirmed stop before allowing another charging job.
        if dischargeStopPending, !setDischarge(false) { return }

        runDueTasks()
        if usesAppleLimit && limitAvailable { applyAppleLimit() }

        // Plugged in above the limit with nothing else going on: get back down.
        if s.autoDischarge, battery.isPluggedIn, !dischargeActive, !topUpActive, chargerCut == nil,
           !usesAppleLimit || limitAvailable,
           !isCalibrating, !manualPause, !keepTopUp, level > Double(s.chargeLimit) + 0.5 {
            if setDischarge(true) {
                dischargeActive = true
                statusNote = "Draining to \(s.chargeLimit)%"
            }
        }

        // Manual discharge overrides everything.
        if dischargeActive {
            if !SMC.isDischargeEngaged, !setDischarge(true) {
                dischargeActive = false
                statusNote = ""
            }
            // Discharge exists to get you back down to your limit. No separate target.
            if dischargeActive, level <= Double(s.chargeLimit) {
                setDischarge(false); dischargeActive = false
                statusNote = ""
            } else if dischargeActive {
                mode = .discharging; return
            }
        }

        // Heat outranks every charging job, including a top up or a calibration
        // you started. Those are the longest unattended charges there are, so
        // they're exactly when this has to apply.
        if usesAppleLimit {
            if tickChargerCut() { return }
        } else if battery.isPluggedIn && s.heatProtection {
            let hot = battery.temperatureKnown && battery.temperatureC >= s.heatThresholdC
            let cooled = battery.temperatureC <= s.heatThresholdC - heatResumeMarginC
            if hot || (heatHolding && !cooled) {
                heatHolding = true
                mode = hold(true) ? .heatHold : .charging
                return
            }
        }
        heatHolding = false

        if calibrationPhase != 0 { runCalibration(); return }

        // Physically unplugged: nothing to control. Unplugging is also what
        // ends a top up's protection — you've taken the charge and gone.
        guard battery.isPluggedIn else {
            mode = .onBattery
            keepTopUp = false
            if unpluggedSince == nil { unpluggedSince = Date() }

            // A top up belongs to the charging session you asked for it in.
            // Once you've been off the charger long enough to be genuinely
            // using the machine, that intent is stale — left armed it would
            // fire silently the next time you plug in.
            // Count from whichever is later: unplugging or the top up starting.
            // Counting from the unplug alone canceled a top up scheduled while
            // already on battery within seconds of it starting.
            expireTopUpIfDue()
            hold(false)
            return
        }
        unpluggedSince = nil
        expireTopUpIfDue()

        if topUpActive {
            if level >= 99.5 {
                topUpActive = false
                // You asked to be full. Nothing drains you back down until you
                // unplug and actually use it.
                keepTopUp = true
                statusNote = ""
            } else {
                mode = hold(false) ? .toppingUp : .limiting
                return
            }
        }

        if manualPause {
            mode = hold(true) ? .paused : .charging
            return
        }

        if usesAppleLimit {
            // macOS holds the limit itself; this only describes what it's doing.
            mode = battery.isCharging ? .charging : .limiting
            return
        }

        let ceiling = Double(s.chargeLimit)
        let floor = s.sailingEnabled ? ceiling - Double(s.sailingDelta) : ceiling

        if level >= ceiling {
            mode = hold(true) ? .limiting : .charging
        } else if level < floor {
            mode = hold(false) ? .charging : .limiting
        } else {
            // Inside the sailing band: keep doing whatever we were doing,
            // so it drifts down instead of trickling at the ceiling.
            mode = gateClosed ? .limiting : .charging
        }
    }

    /// Keeps Apple's limit in step with Linguine's. A top up and the charging
    /// half of calibration ask for 100 through Apple's Charge to Full Now;
    /// everything else asks for your limit, snapped to a step Apple accepts.
    private func applyAppleLimit() {
        let snapped = AppleLimit.snap(s.chargeLimit)
        if s.chargeLimit != snapped { s.chargeLimit = snapped }
        let wantsFull = topUpActive || calibrationPhase == 2
        let target = wantsFull ? 100 : snapped

        // Reading the limit is a synchronous round trip to powerd on the main
        // thread, so it runs once a minute rather than every tick. Anything
        // changed in System Settings or the battery menu is picked up within
        // that minute.
        // By the clock, not by ticks: ticks slow to every 30 seconds while the
        // charger is cut, which stretched "once a minute" to six.
        if appliedAppleLimit == target, Date().timeIntervalSince(lastAppleLimitCheck) < 60 {
            chargeError = nil; return
        }
        lastAppleLimitCheck = Date()

        let fullNow = AppleLimit.chargingToFull
        if wantsFull, snapped < 100 {
            // The same Charge to Full Now as the battery menu. Raising the limit
            // to 100 is the fallback if Apple refuses it.
            if fullNow || AppleLimit.chargeToFullNow() || AppleLimit.set(100) {
                appliedAppleLimit = 100
                ownsAppleFullCharge = true
                chargeError = nil
            } else {
                appliedAppleLimit = nil
                chargeError = "Could not start charging to 100%. Retrying…"
            }
            return
        }
        // Charge to Full Now that Linguine didn't start came from the battery
        // menu. Undoing it would ignore what you just clicked, so it becomes a
        // top up, with its time limit and its return to your limit at 100%.
        if fullNow, !ownsAppleFullCharge, calibrationPhase == 0, snapped < 100 {
            adoptAppleFullCharge()
            appliedAppleLimit = 100
            ownsAppleFullCharge = true
            chargeError = nil
            return
        }
        // Setting the limit also ends a Charge to Full Now that has done its job.
        guard AppleLimit.current != target || fullNow else {
            appliedAppleLimit = target
            ownsAppleFullCharge = false
            chargeError = nil
            return
        }
        if AppleLimit.set(target) {
            appliedAppleLimit = target
            ownsAppleFullCharge = false
            chargeError = nil
        } else {
            appliedAppleLimit = nil
            chargeError = "Could not set the charge limit. Retrying…"
        }
    }

    /// Heat protection and Pause on macOS 27. Returns true when it has taken
    /// over this tick. The Mac runs on battery while the charger is cut, so the
    /// cut lasts only as long as the reason for it.
    private func tickChargerCut() -> Bool {
        let hot = battery.temperatureKnown && battery.temperatureC >= s.heatThresholdC
        let cooled = battery.temperatureC <= s.heatThresholdC - heatResumeMarginC

        if chargerCut != nil, level <= cutFloor {
            guard setDischarge(false) else { return true }
            if chargerCut == .pause { manualPause = false }
            chargerCut = nil
            Notifier.post("Charging resumed", "The battery reached \(Int(cutFloor))%.")
        }

        switch chargerCut {
        case .heat:
            if s.heatProtection, !cooled, !manualPause {
                if !SMC.isDischargeEngaged { setDischarge(true) }
                mode = .heatHold
                return true
            }
            guard setDischarge(false) else { return true }
            chargerCut = nil
            if !manualPause {
                Notifier.post("Charging resumed",
                              cooled ? "The battery has cooled down."
                                     : "Heat protection is off.")
            }
        case .pause:
            if manualPause {
                if !SMC.isDischargeEngaged { setDischarge(true) }
                mode = .paused
                return true
            }
            guard setDischarge(false) else { return true }
            chargerCut = nil
        case nil:
            break
        }

        guard level > cutFloor else { return false }
        if manualPause, battery.isPluggedIn, setDischarge(true) {
            chargerCut = .pause
            mode = .paused
            return true
        }
        // Only while it is actually charging: a battery holding at the limit
        // isn't taking in charge, so cutting the charger would just drain it.
        // macOS reports charging even while it holds at the limit on a trickle,
        // measured at 19 mA here. Cutting then would drain the battery for
        // nothing, so this goes by what is actually flowing in.
        if s.heatProtection, hot, battery.isPluggedIn, flow.batteryWatts > 1,
           setDischarge(true) {
            chargerCut = .heat
            mode = .heatHold
            let resume = Int(Temp.f(s.heatThresholdC - heatResumeMarginC))
            Notifier.post("Charging paused for heat", "Running on battery until the battery cools to \(resume)°F.")
            return true
        }
        return false
    }

    /// Compares against the state read at the top of this tick instead of
    /// asking the helper again.
    @discardableResult
    private func hold(_ on: Bool) -> Bool {
        guard gateClosed != on else { chargeError = nil; return true }
        guard SMC.holdCharging(on) else {
            chargeError = on ? "Could not pause charging. Retrying…" : "Could not resume charging. Retrying…"
            return false
        }
        chargeError = nil
        gateClosed = on
        return true
    }

    @discardableResult
    private func setDischarge(_ on: Bool) -> Bool {
        if on, dischargeStopPending, !setDischarge(false) { return false }
        let changed = SMC.forceDischarge(on)
        if !changed {
            if !on { dischargeStopPending = true }
            dischargeError = on ? "Could not start discharge. Try again." : "Could not stop discharge. Retrying…"
            return false
        }
        dischargeError = nil
        dischargeStopPending = false
        if !on { hold(false) }
        return changed
    }

    // MARK: - user actions

    func toggleDischarge() {
        if dischargeActive {
            dischargeActive = false
            setDischarge(false)
        } else {
            topUpActive = false
            calibrationPhase = 0
            manualPause = false
            keepTopUp = false
            dischargeActive = setDischarge(true)
        }
        statusNote = dischargeActive ? "Draining to \(s.chargeLimit)%" : ""
        tick()
    }

    /// The percentage charging is heading for right now. Without macOS's limit
    /// on macOS 27, nothing stops it short of full.
    var chargeTarget: Int {
        if usesAppleLimit, !limitAvailable { return 100 }
        return topUpActive || calibrationPhase == 2 ? 100 : s.chargeLimit
    }
    var reachedTarget: Bool { level >= Double(chargeTarget) }

    /// Below 80% charging runs near full speed, so the mAh left at the
    /// current rate is accurate there. Above 80% it slows a lot (at 82% and
    /// 2.5 A, Apple said 59 minutes to full where the plain math said 25), so
    /// that stretch is a share of Apple's own estimate, which models the
    /// slowdown. Without Apple's estimate it falls back to the plain math,
    /// which runs short.
    private func updateTimeToTarget() {
        let b = battery
        guard b.isPluggedIn, b.isCharging, b.amperageMA > 50, b.maxCapacity > 1 else {
            smoothedChargeMA = nil
            if minutesToTarget != nil { minutesToTarget = nil }
            return
        }
        let ma = Double(b.amperageMA)
        let rate = smoothedChargeMA.map { $0 * 0.7 + ma * 0.3 } ?? ma
        smoothedChargeMA = rate
        let minutes = Self.minutesToCharge(
            // From the percentage the limit follows, which can sit a point or
            // two away from the raw mAh.
            fromMAh: Double(b.maxCapacity) * level / 100, capacity: Double(b.maxCapacity),
            toPercent: Double(chargeTarget), rateMA: rate,
            appleMinutesToFull: b.timeToFullMinutes > 0 ? Double(b.timeToFullMinutes) : nil)
        if minutesToTarget != minutes { minutesToTarget = minutes }
    }

    /// Pure, so it can be checked without a battery. nil once there.
    static func minutesToCharge(fromMAh now: Double, capacity: Double, toPercent target: Double,
                                rateMA: Double, appleMinutesToFull apple: Double?) -> Int? {
        let fast = 0.8 * capacity                  // where charging starts slowing
        let goal = capacity * target / 100
        guard goal > now, rateMA > 0 else { return nil }
        let plain = { (mAh: Double) in mAh / rateMA * 60 }

        // The near-full-speed part, up to 80% or the goal, whichever is lower.
        var minutes = plain(max(0, min(goal, fast) - now))
        if goal > fast {
            let start = max(now, fast)
            if let apple {
                // Apple's estimate minus the fast part is the slow stretch from
                // `start` to 100%; take the share of it that reaches the goal.
                let slowToFull = max(apple - minutes, plain(capacity - start))
                minutes += slowToFull * (goal - start) / (capacity - start)
            } else {
                minutes += plain(goal - start)
            }
        }
        return max(1, Int(minutes.rounded()))
    }

    /// Charge to Full Now clicked in the battery menu, taken on as a top up.
    /// Runs inside tick, so it sets state rather than calling topUp().
    private func adoptAppleFullCharge() {
        if dischargeActive { dischargeActive = false; setDischarge(false) }
        manualPause = false
        keepTopUp = false
        topUpScheduled = false
        topUpActive = true
        statusNote = "Charging to 100%"
        log("battery menu Charge to Full Now — taken on as a top up")
    }

    func topUp() {
        dischargeActive = false
        calibrationPhase = 0
        manualPause = false
        keepTopUp = false
        setDischarge(false)
        topUpScheduled = false
        topUpActive = true
        statusNote = "Charging to 100%"
        tick()
    }

    /// Ends a top up that has outlived its timeout, stop time or charger wait.
    private func expireTopUpIfDue() {
        guard topUpActive else { return }
        let stop = s.topUpStopAtEnabled ? (hour: s.topUpStopHour, minute: s.topUpStopMinute) : nil
        guard let why = TopUpRules.expiryReason(
            now: Date(), startedAt: topUpStartedAt ?? Date(), unpluggedSince: unpluggedSince,
            scheduled: topUpScheduled, timeoutHours: s.topUpTimeoutHours, stopAt: stop) else { return }
        topUpCancelReason = why
        topUpActive = false
        statusNote = ""
    }

    func cancelJobs() {
        if topUpActive { topUpCancelReason = "You canceled it." }
        topUpActive = false
        dischargeActive = false
        calibrationPhase = 0
        manualPause = false
        setDischarge(false)
        statusNote = ""
        tick()
    }

    func pauseCharging(_ on: Bool) {
        if on {
            if topUpActive { topUpCancelReason = "Charging was paused." }
            topUpActive = false
            dischargeActive = false
            calibrationPhase = 0
            keepTopUp = false
            setDischarge(false)
        }
        manualPause = on
        if !on { statusNote = "" }
        tick()
    }

    // MARK: - scheduled tasks

    private func runDueTasks() {
        let store = ScheduleStore.shared
        let now = Date()
        for task in store.tasks where task.isDue(now) {
            switch task.action {
            case .setLimit:
                s.chargeLimit = task.limitValue
                let applied = usesAppleLimit ? AppleLimit.snap(task.limitValue) : task.limitValue
                store.record("Set limit to \(applied)%")
            case .topUp:
                dischargeActive = false
                calibrationPhase = 0
                manualPause = false
                keepTopUp = false
                setDischarge(false)
                topUpScheduled = true
                topUpActive = true
                statusNote = "Charging to 100%"
                store.record("Started Charge to Full Now")
            case .calibrate:
                topUpActive = false
                dischargeActive = false
                manualPause = false
                keepTopUp = false
                setDischarge(false)
                calibrationPhase = 1
                statusNote = "Calibrating — draining to 5%"
                store.record("Started calibration")
            case .discharge:
                if !dischargeActive {
                    topUpActive = false
                    calibrationPhase = 0
                    manualPause = false
                    keepTopUp = false
                    dischargeActive = setDischarge(true)
                    if dischargeActive { statusNote = "Draining to \(s.chargeLimit)%" }
                }
                guard dischargeActive else { continue }
                store.record("Started discharge")
            case .pause:
                topUpActive = false
                dischargeActive = false
                calibrationPhase = 0
                keepTopUp = false
                setDischarge(false)
                manualPause = true
                store.record("Paused charging")
            }
            store.markRan(task.id)
        }
    }

    func startCalibration() {
        topUpActive = false
        dischargeActive = false
        manualPause = false
        keepTopUp = false
        setDischarge(false)
        calibrationPhase = 1
        statusNote = "Calibrating — draining to 5%"
        tick()
    }

    private func runCalibration() {
        if calibrationPhase == 1 {
            mode = .calibrating
            if level <= 5 {
                calibrationPhase = 2
                setDischarge(false)
                statusNote = "Calibrating — charging to 100%"
            } else if battery.isPluggedIn {
                setDischarge(true)
            }
        } else if calibrationPhase == 2 {
            mode = hold(false) ? .calibrating : .limiting
            if level >= 99.5 {
                calibrationPhase = 0
                statusNote = "Calibration complete"
            }
        }
    }

    var isDischarging: Bool { dischargeActive }
    var isToppingUp: Bool { topUpActive }
    var isTopUpScheduled: Bool { topUpScheduled }
    var isCalibrating: Bool { calibrationPhase != 0 }
    var isPaused: Bool { manualPause }
    var isChargerCut: Bool { chargerCut != nil }
}
