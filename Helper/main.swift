// dura-bunny-helper: the root helper. launchd runs it (registered by the app
// through SMAppService) and it decides whether the Mac may sleep, the same
// way the old bash daemon did:
//
// - Awake while a watched app is working (busy: using CPU, including anything
//   it started; running: exists at all), then asleep again after a grace
//   period with nothing working.
// - On mains power inside the available hours, awake whether working or not.
// - On battery below the floor, sleep is allowed whatever is working.
// - When it lets go with the lid shut (no external display), it sends the
//   Mac to sleep at once.
//
// Quit means quit: while the menu bar app is closed, the Mac sleeps as usual.
// It turns sleep back on whenever it stops.
import Foundation
import IOKit
import IOKit.ps

let version = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "unknown"
let executablePath = Bundle.main.bundlePath + "/Contents/MacOS/" + Paths.helperExecutable

// MARK: - Logging

let logDateFormat: DateFormatter = {
	let f = DateFormatter()
	f.dateFormat = "yyyy-MM-dd HH:mm:ss"
	return f
}()

func log(_ text: String) {
	let line = "\(logDateFormat.string(from: Date())) \(text)\n"
	guard let data = line.data(using: .utf8) else { return }
	if let handle = FileHandle(forWritingAtPath: Paths.log) {
		handle.seekToEndOfFile()
		handle.write(data)
		try? handle.close()
	} else {
		FileManager.default.createFile(atPath: Paths.log, contents: data)
	}
}

// MARK: - Power settings

func setSleepDisabled(_ disabled: Bool) {
	runCommand("/usr/bin/pmset", ["-a", "disablesleep", disabled ? "1" : "0"])
}

/// True when the lid is shut and that would normally sleep the Mac, which is
/// the case unless an external display is connected.
func lidShutWouldSleep() -> Bool {
	let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
	guard service != 0 else { return false }
	defer { IOObjectRelease(service) }
	func flag(_ key: String) -> Bool {
		guard let value = IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() else {
			return false
		}
		return (value as? Bool) ?? false
	}
	return flag("AppleClamshellState") && flag("AppleClamshellCausesSleep")
}

/// Whether the Mac is running on battery, and the battery percentage.
func powerState() -> (onBattery: Bool, percent: Int?) {
	guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue() else { return (false, nil) }
	var source = ""
	if let type = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() {
		source = type as String
	}
	var percent: Int?
	if let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [AnyObject] {
		for item in list {
			guard let desc = IOPSGetPowerSourceDescription(info, item as CFTypeRef)?.takeUnretainedValue() as? [String: Any],
				let current = desc["Current Capacity"] as? Int,
				let max = desc["Max Capacity"] as? Int, max > 0
			else { continue }
			percent = current * 100 / max
		}
	}
	return (source == "Battery Power", percent)
}

// MARK: - Watching processes

struct Proc {
	let pid: Int
	let ppid: Int
	let centiseconds: Int
	let name: String
}

/// ps prints CPU time as [[dd-]hh:]mm:ss.ss.
func centiseconds(_ time: Substring) -> Int {
	var days = 0
	var rest = time
	if let dash = rest.firstIndex(of: "-") {
		days = Int(rest[..<dash]) ?? 0
		rest = rest[rest.index(after: dash)...]
	}
	var seconds = 0.0
	for part in rest.split(separator: ":") {
		seconds = seconds * 60 + (Double(part) ?? 0)
	}
	return Int((seconds + Double(days) * 86_400) * 100)
}

/// Every process, with its CPU time including everything it started.
func sampleProcesses() -> [Int: Proc] {
	let output = runCommand("/bin/ps", ["-axo", "pid=,ppid=,time=,comm="]).output
	var procs: [Int: Proc] = [:]
	for line in output.split(separator: "\n") {
		let fields = line.split(separator: " ", maxSplits: 3, omittingEmptySubsequences: true)
		guard fields.count == 4, let pid = Int(fields[0]), let ppid = Int(fields[1]) else { continue }
		let name = (String(fields[3]).trimmingCharacters(in: .whitespaces) as NSString).lastPathComponent
		procs[pid] = Proc(pid: pid, ppid: ppid, centiseconds: centiseconds(fields[2]), name: name)
	}
	// Add each process's CPU to all its ancestors.
	var totals: [Int: Int] = [:]
	for proc in procs.values {
		var pid = proc.pid
		var hops = 0
		while let p = procs[pid], hops < 64 {
			totals[pid, default: 0] += proc.centiseconds
			if p.ppid <= 1 || p.ppid == pid { break }
			pid = p.ppid
			hops += 1
		}
	}
	var result: [Int: Proc] = [:]
	for (pid, proc) in procs {
		result[pid] = Proc(pid: pid, ppid: proc.ppid, centiseconds: totals[pid] ?? proc.centiseconds, name: proc.name)
	}
	return result
}

/// One line per watched app that's working, comparing two samples.
func workingApps(before: [Int: Proc], now: [Int: Proc], config: Config) -> [String] {
	var lines: [String] = []
	for app in config.apps {
		for proc in now.values where proc.name == app.name {
			switch app.mode {
			case .running:
				lines.append(app.workingLine)
			case .busy:
				guard let earlier = before[proc.pid], earlier.name == proc.name else { continue }
				let used = proc.centiseconds - earlier.centiseconds
				if used >= config.busyCentiseconds { lines.append(app.workingLine) }
			}
		}
	}
	return Array(Set(lines)).sorted()
}

/// Whether the menu bar app is open.
func appIsOpen() -> Bool {
	runCommand("/usr/bin/pgrep", ["-x", "dura-bunny"]).status == 0
}

// MARK: - Settings and the daily wake

/// Makes the settings folder and config file, importing the old bash
/// version's settings the first time.
func prepareConfig() {
	let fm = FileManager.default
	try? fm.createDirectory(atPath: Paths.dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o755])
	if !fm.fileExists(atPath: Paths.config) {
		let config = importLegacy() ?? Config()
		fm.createFile(atPath: Paths.config, contents: try? config.encoded())
		log("created \(Paths.config)")
	}
	addNewDefaultApps()
	// Admins can edit it, so the app can save settings without a password.
	try? fm.setAttributes([.posixPermissions: 0o664, .groupOwnerAccountName: "admin"], ofItemAtPath: Paths.config)
}

/// Adds default apps that appeared after this config file was written.
func addNewDefaultApps() {
	guard var config = Config.load(), config.appsVersion < 2 else { return }
	config.apps += Config.antigravity.filter { new in !config.apps.contains { $0.name == new.name } }
	config.appsVersion = 2
	// Written in place, so the file keeps its owner and permissions.
	try? config.encoded().write(to: URL(fileURLWithPath: Paths.config))
	log("added Antigravity to the watched apps")
}

/// Reads the old bash version's settings and apps files, if they're there.
func importLegacy() -> Config? {
	guard let settings = try? String(contentsOfFile: Paths.legacyDir + "/settings", encoding: .utf8) else { return nil }
	var config = Config()
	var from: Int?
	var until: Int?
	for raw in settings.split(separator: "\n") {
		let line = raw.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).first ?? ""
		let parts = line.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
		guard parts.count == 2, let value = Int(parts[1]) else { continue }
		switch parts[0] {
		case "INTERVAL": config.intervalSeconds = value
		case "BUSY_CS": config.busyCentiseconds = value
		case "GRACE_CHECKS": config.graceChecks = value
		case "BATTERY_FLOOR": config.batteryFloor = value
		case "AVAILABLE_FROM": from = value / 100 * 60 + value % 100
		case "AVAILABLE_UNTIL": until = value / 100 * 60 + value % 100
		default: break
		}
	}
	if let from, let until {
		config.hoursEnabled = true
		config.availableFrom = from
		config.availableUntil = until
	}
	if let apps = try? String(contentsOfFile: Paths.legacyDir + "/apps", encoding: .utf8) {
		var list: [WatchedApp] = []
		for raw in apps.split(separator: "\n") {
			let line = raw.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).first ?? ""
			let words = line.split(separator: " ", omittingEmptySubsequences: true)
			guard let name = words.first else { continue }
			let mode: WatchMode = words.count > 1 && words[1] == "running" ? .running : .busy
			list.append(WatchedApp(name: String(name), mode: mode))
		}
		if !list.isEmpty { config.apps = list + Config.antigravity }
	}
	log("imported settings from the old bash version")
	return config.sanitized()
}

var appliedWake: Int? = nil
var wakeAppliedAt = Date.distantPast

/// Keeps the daily wake (a minute after the hours start) in step with the
/// settings. Re-applied hourly in case something else changed it.
func reconcileWake(_ config: Config) {
	let fm = FileManager.default
	if config.hoursEnabled {
		let wake = (config.availableFrom + 1) % 1440
		guard wake != appliedWake || Date().timeIntervalSince(wakeAppliedAt) > 3600 else { return }
		let time = String(format: "%02d:%02d:00", wake / 60, wake % 60)
		let result = runCommand("/usr/bin/pmset", ["repeat", "wakeorpoweron", "MTWRFSU", time])
		if wake != appliedWake { log("daily wake set for \(time) (pmset exit \(result.status))") }
		appliedWake = wake
		wakeAppliedAt = Date()
		fm.createFile(atPath: Paths.wakeMarker, contents: Data(time.utf8))
	} else if fm.fileExists(atPath: Paths.wakeMarker) {
		runCommand("/usr/bin/pmset", ["repeat", "cancel"])
		try? fm.removeItem(atPath: Paths.wakeMarker)
		appliedWake = nil
		log("daily wake cancelled")
	}
}

// MARK: - Main loop

func writeStatus(_ status: Status) {
	guard let data = try? status.encoded() else { return }
	// Atomic, so the app never reads half a file. Root's umask makes it 644.
	try? data.write(to: URL(fileURLWithPath: Paths.status), options: .atomic)
}

func minuteOfDay(_ date: Date = Date()) -> Int {
	let c = Calendar.current.dateComponents([.hour, .minute], from: date)
	return (c.hour ?? 0) * 60 + (c.minute ?? 0)
}

func modificationDate(_ path: String) -> Date? {
	(try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date
}

// Turn sleep back on and leave when launchd stops us.
let stopSource = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .global())
signal(SIGTERM, SIG_IGN)
stopSource.setEventHandler {
	setSleepDisabled(false)
	log("stopped, sleep back on")
	exit(0)
}
stopSource.resume()

log("started \(version) as uid \(getuid())")
prepareConfig()
setSleepDisabled(false)

let startedBinaryDate = modificationDate(executablePath)
var config = Config.load() ?? Config()
var lastConfigDate = modificationDate(Paths.config)
var previous = sampleProcesses()
var holding = false
var idleChecks = config.graceChecks
// distantPast: report within a couple of seconds of starting, not after a full interval.
var lastCheck = Date.distantPast
var lastTick = Date()
var appOpen = appIsOpen()

while true {
	// Ticking every 2 s keeps setting changes quick; the real checks still
	// happen every interval.
	Thread.sleep(forTimeInterval: 2)
	let now = Date()
	// The wall clock jumps after the Mac wakes, so check straight away then.
	let woke = now.timeIntervalSince(lastTick) > 25
	lastTick = now

	// An app update replaced this binary: exit so launchd starts the new one.
	if let started = startedBinaryDate, modificationDate(executablePath) != started {
		log("helper binary changed, restarting")
		setSleepDisabled(false)
		exit(0)
	}

	let configDate = modificationDate(Paths.config)
	let configChanged = configDate != lastConfigDate
	if configChanged {
		lastConfigDate = configDate
		config = Config.load() ?? config
	}
	let open = appIsOpen()
	let openChanged = open != appOpen
	appOpen = open
	guard woke || configChanged || openChanged || now.timeIntervalSince(lastCheck) >= Double(config.intervalSeconds) else { continue }
	lastCheck = now

	let current = sampleProcesses()
	let working = workingApps(before: previous, now: current, config: config)
	previous = current
	idleChecks = working.isEmpty ? idleChecks + 1 : 0

	let power = powerState()
	let inHours = config.isInHours(minute: minuteOfDay(now))
	var want = idleChecks < config.graceChecks
	var reason = working.first ?? (want ? "finishing up (grace period)" : "nothing working")
	if !power.onBattery && inHours {
		want = true
		if working.isEmpty { reason = "available hours \(config.hoursText)" }
	}
	if want, power.onBattery, let percent = power.percent, percent < config.batteryFloor {
		want = false
		reason = "battery at \(percent)%, below the \(config.batteryFloor)% floor"
	}
	if config.paused {
		want = false
		reason = "paused"
	}
	if !appOpen {
		want = false
		reason = "Dura-bunny is closed"
	}

	if want != holding {
		setSleepDisabled(want)
		holding = want
		if want {
			log("holding sleep off: \(reason)")
		} else {
			log("sleep allowed again: \(reason)")
			// The lid was shut while sleep was off, so there's no new lid event
			// to sleep on. Send the Mac to sleep now.
			if lidShutWouldSleep() {
				log("lid is shut, sleeping now")
				runCommand("/usr/bin/pmset", ["sleepnow"])
			}
		}
	}

	// No morning wake while the app is closed.
	var wakeConfig = config
	wakeConfig.hoursEnabled = config.hoursEnabled && appOpen
	reconcileWake(wakeConfig)
	writeStatus(Status(
		helperVersion: version,
		checkedAt: now,
		holdingAwake: holding,
		reason: reason,
		working: working,
		onBattery: power.onBattery,
		batteryPercent: power.percent,
		inAvailableHours: inHours,
		paused: config.paused,
		appliedConfig: config
	))
}
