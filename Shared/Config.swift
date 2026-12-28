// Shared between the app and the helper: where things live, the settings
// the app writes, and the status the helper reports back.
import Foundation

enum Paths {
	/// Created by the helper. Readable by everyone; config.json is writable
	/// by the admin group, so the app can save settings without root.
	static let dir = "/Library/Application Support/com.ollycostello.dura-bunny"
	static let config = dir + "/config.json"
	static let status = dir + "/status.json"
	/// Remembers that the helper set the daily wake, so it only cancels its own.
	static let wakeMarker = dir + "/wake-scheduled"
	static let log = "/Library/Logs/dura-bunny.log"
	/// Where the old bash version kept its settings, imported once.
	static let legacyDir = "/Library/Application Support/dura-bunny"

	static let helperLabel = "com.ollycostello.dura-bunny.helper"
	static let helperPlist = helperLabel + ".plist"
	static let helperExecutable = "dura-bunny-helper"
}

enum WatchMode: String, Codable, CaseIterable {
	/// Counts while the process, or anything it started, is using CPU.
	case busy
	/// Counts whenever the process exists.
	case running
}

struct WatchedApp: Codable, Hashable, Identifiable {
	var name: String
	var mode: WatchMode
	/// The app's own name, for apps picked from the list of open ones.
	var label: String? = nil
	/// Only for SwiftUI lists; not saved.
	var id = UUID()

	enum CodingKeys: String, CodingKey { case name, mode, label }

	init(name: String, mode: WatchMode, label: String? = nil) {
		self.name = name
		self.mode = mode
		self.label = label
	}

	static func == (a: WatchedApp, b: WatchedApp) -> Bool { a.name == b.name && a.mode == b.mode }
	func hash(into hasher: inout Hasher) {
		hasher.combine(name)
		hasher.combine(mode)
	}
}

extension WatchedApp {
	/// A friendly name for processes people won't recognise, for the UI.
	static func friendlyName(_ process: String) -> String? {
		switch process {
		case "claude": return "Claude Code"
		case "language_server": return "Antigravity"
		case "agy": return "Antigravity (command line)"
		case "caffeinate": return "Keep-awake requests"
		default: return nil
		}
	}

	/// What the panel says while this app is keeping the Mac awake.
	var workingLine: String {
		if name == "caffeinate" { return "An app asked to stay awake" }
		let label = WatchedApp.friendlyName(name) ?? self.label ?? name
		return mode == .busy ? "\(label) is working" : "\(label) is open"
	}
}

struct Config: Codable, Equatable {
	var paused = false
	var apps = [WatchedApp(name: "claude", mode: .busy), WatchedApp(name: "caffeinate", mode: .running)] + Config.antigravity
	/// Antigravity's agent engine (the desktop app) and its command line tool.
	static let antigravity = [WatchedApp(name: "language_server", mode: .busy), WatchedApp(name: "agy", mode: .busy)]
	/// Which set of default apps this file has had, so new ones are added once
	/// and stay removed if you remove them.
	var appsVersion = 2
	/// Seconds between checks.
	var intervalSeconds = 30
	/// CPU, in hundredths of a second per check, that makes a busy app count.
	var busyCentiseconds = 30
	/// Checks with nothing working before sleep is allowed again.
	var graceChecks = 6
	/// On battery below this percentage, sleep is allowed whatever is working.
	var batteryFloor = 15
	/// Available hours: stay awake on mains power between these times.
	var hoursEnabled = false
	/// Minutes since midnight.
	var availableFrom = 8 * 60
	var availableUntil = 22 * 60

	init() {}

	// Every key is optional, so an older or hand-edited file still loads.
	init(from decoder: Decoder) throws {
		let c = try decoder.container(keyedBy: CodingKeys.self)
		let d = Config()
		paused = try c.decodeIfPresent(Bool.self, forKey: .paused) ?? d.paused
		apps = try c.decodeIfPresent([WatchedApp].self, forKey: .apps) ?? d.apps
		appsVersion = try c.decodeIfPresent(Int.self, forKey: .appsVersion) ?? 1
		intervalSeconds = try c.decodeIfPresent(Int.self, forKey: .intervalSeconds) ?? d.intervalSeconds
		busyCentiseconds = try c.decodeIfPresent(Int.self, forKey: .busyCentiseconds) ?? d.busyCentiseconds
		graceChecks = try c.decodeIfPresent(Int.self, forKey: .graceChecks) ?? d.graceChecks
		batteryFloor = try c.decodeIfPresent(Int.self, forKey: .batteryFloor) ?? d.batteryFloor
		hoursEnabled = try c.decodeIfPresent(Bool.self, forKey: .hoursEnabled) ?? d.hoursEnabled
		availableFrom = try c.decodeIfPresent(Int.self, forKey: .availableFrom) ?? d.availableFrom
		availableUntil = try c.decodeIfPresent(Int.self, forKey: .availableUntil) ?? d.availableUntil
	}

	/// Keeps every value in a safe range. The config file is writable by any
	/// admin user, so the helper never trusts it as it stands.
	func sanitized() -> Config {
		var c = self
		c.intervalSeconds = min(max(c.intervalSeconds, 10), 600)
		c.busyCentiseconds = min(max(c.busyCentiseconds, 1), 10_000)
		c.graceChecks = min(max(c.graceChecks, 1), 120)
		c.batteryFloor = min(max(c.batteryFloor, 0), 100)
		c.availableFrom = min(max(c.availableFrom, 0), 1439)
		c.availableUntil = min(max(c.availableUntil, 0), 1439)
		// Process names only: no paths, nothing odd, at most 50 entries.
		c.apps = c.apps
			.map { WatchedApp(name: $0.name.trimmingCharacters(in: .whitespaces), mode: $0.mode, label: $0.label.map { String($0.prefix(64)) }) }
			.filter { !$0.name.isEmpty && $0.name.count <= 64 && !$0.name.contains("/") }
		c.apps = Array(c.apps.prefix(50))
		return c
	}

	static func load(from path: String = Paths.config) -> Config? {
		guard let data = FileManager.default.contents(atPath: path) else { return nil }
		return (try? JSONDecoder().decode(Config.self, from: data))?.sanitized()
	}

	func encoded() throws -> Data {
		let encoder = JSONEncoder()
		encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
		return try encoder.encode(self)
	}

	/// Whether a time (minutes since midnight) falls in the available hours.
	/// Hours that pass midnight, like 22:00-02:00, work too.
	func isInHours(minute now: Int) -> Bool {
		guard hoursEnabled, availableFrom != availableUntil else { return false }
		if availableFrom < availableUntil {
			return now >= availableFrom && now < availableUntil
		}
		return now >= availableFrom || now < availableUntil
	}

	static func format(minute: Int) -> String { String(format: "%02d:%02d", minute / 60, minute % 60) }

	var hoursText: String { "\(Config.format(minute: availableFrom))–\(Config.format(minute: availableUntil))" }
}

struct Status: Codable {
	var helperVersion: String
	var checkedAt: Date
	/// Sleep is being held off right now.
	var holdingAwake: Bool
	/// One line saying why, for the menu.
	var reason: String
	/// One line per watched app that's working.
	var working: [String]
	var onBattery: Bool
	var batteryPercent: Int?
	var inAvailableHours: Bool
	var paused: Bool
	/// The settings this status was worked out from, so the app can tell
	/// when a change it saved hasn't been picked up yet.
	var appliedConfig: Config?

	static func load() -> Status? {
		guard let data = FileManager.default.contents(atPath: Paths.status) else { return nil }
		let decoder = JSONDecoder()
		decoder.dateDecodingStrategy = .iso8601
		return try? decoder.decode(Status.self, from: data)
	}

	func encoded() throws -> Data {
		let encoder = JSONEncoder()
		encoder.dateEncodingStrategy = .iso8601
		encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
		return try encoder.encode(self)
	}
}

/// Runs a program and returns its exit status and combined output.
@discardableResult
func runCommand(_ path: String, _ args: [String]) -> (status: Int32, output: String) {
	let process = Process()
	process.executableURL = URL(fileURLWithPath: path)
	process.arguments = args
	let pipe = Pipe()
	process.standardOutput = pipe
	process.standardError = pipe
	do { try process.run() } catch { return (-1, "could not run \(path): \(error)") }
	let data = pipe.fileHandleForReading.readDataToEndOfFile()
	process.waitUntilExit()
	return (process.terminationStatus, String(data: data, encoding: .utf8) ?? "")
}
