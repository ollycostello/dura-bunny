// The app's state: settings, the helper's status, the helper's
// registration, launch at login, updates, and what the panel says.
import AppKit
import Observation
import ServiceManagement
import SwiftUI

enum HelperState: Equatable {
	case running
	case needsApproval
	case notInstalled
	/// macOS is running a hidden copy of the app because it hasn't been moved
	/// to Applications. SMAppService won't register from there.
	case translocated
	case failed(String)
}

/// Which look the menu bar icon has. Awake and resting look the same; the
/// panel says which.
enum IconState {
	case awake, resting, paused, attention
}

struct UpdateInfo: Equatable {
	let version: String
	let downloadURL: URL
}

@MainActor
@Observable
final class AppModel {
	var config = Config()
	var status: Status?
	var helperState = HelperState.notInstalled
	var saveError: String?
	var availableUpdate: UpdateInfo?
	var updateMessage: String?
	var checkingForUpdates = false
	var restartingHelper = false
	/// The helper is meant to be running but hasn't answered for a minute.
	var stuck = false
	@ObservationIgnored private var staleSince: Date?
	@ObservationIgnored private var lastSeen = Date()
	@ObservationIgnored private var uninstalling = false
	var launchAtLogin = SMAppService.mainApp.status == .enabled
	/// Check GitHub for a new release every 6 hours.
	var autoUpdate = UserDefaults.standard.object(forKey: "autoUpdate") as? Bool ?? true

	static let repo = "ollycostello/dura-bunny"
	let appVersion = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "0.0.0"

	@ObservationIgnored private var timer: Timer?
	@ObservationIgnored private var ticks = 0
	@ObservationIgnored private var lastUpdateCheck = Date.distantPast
	@ObservationIgnored private var lastRestart = Date.distantPast
	@ObservationIgnored private(set) var savedConfig = Config()

	private var helper: SMAppService { SMAppService.daemon(plistName: Paths.helperPlist) }

	init() {
		if let loaded = Config.load() {
			config = loaded
			savedConfig = loaded
		}
		refreshHelperState()
		refresh()
		if helperState == .notInstalled { registerHelper(openSettings: false) }
		DispatchQueue.main.async { [weak self] in self?.welcome() }
		timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
			Task { @MainActor in self?.tick() }
		}
	}

	func setAutoUpdate(_ on: Bool) {
		autoUpdate = on
		UserDefaults.standard.set(on, forKey: "autoUpdate")
	}

	// MARK: Refreshing

	private func tick() {
		ticks += 1
		if ticks % 5 == 0 { refreshHelperState() }
		refresh()
	}

	private func refreshHelperState() {
		if Bundle.main.bundlePath.contains("/AppTranslocation/") {
			helperState = .translocated
			return
		}
		switch helper.status {
		case .enabled: helperState = .running
		case .requiresApproval: helperState = .needsApproval
		case .notRegistered, .notFound:
			if case .failed = helperState {} else { helperState = .notInstalled }
		@unknown default: helperState = .failed("Something went wrong. Try reopening Dura-bunny.")
		}
	}

	func refresh() {
		status = Status.load()
		// Pick up changes made elsewhere (the helper's first run, an import).
		if config == savedConfig, let loaded = Config.load(), loaded != savedConfig {
			config = loaded
			savedConfig = loaded
		}
		healHelperIfStuck()
		openAtLoginByDefault()
		if autoUpdate, Date().timeIntervalSince(lastUpdateCheck) > 6 * 3600 {
			checkForUpdates(userInitiated: false)
		}
	}

	/// The helper's status, unless it's out of date (the helper isn't running).
	var freshStatus: Status? {
		guard let status else { return nil }
		let limit = Double(max(status.appliedConfig?.intervalSeconds ?? 30, config.intervalSeconds) * 2 + 15)
		return Date().timeIntervalSince(status.checkedAt) < limit ? status : nil
	}

	/// After the app is replaced (a rebuild or an update), macOS can leave the
	/// helper registered but not running. If it's been quiet for 20 seconds,
	/// register it again, at most once every 2 minutes.
	private func healHelperIfStuck() {
		let now = Date()
		// A gap between ticks means the Mac slept: give the helper time to report.
		if now.timeIntervalSince(lastSeen) > 5 { staleSince = nil }
		lastSeen = now
		guard helperState == .running, freshStatus == nil, !uninstalling else {
			staleSince = nil
			stuck = false
			return
		}
		let since = staleSince ?? now
		staleSince = since
		stuck = now.timeIntervalSince(since) > 60
		if now.timeIntervalSince(since) > 20, now.timeIntervalSince(lastRestart) > 120 {
			restartHelper()
		}
	}

	func restartHelper() {
		lastRestart = Date()
		staleSince = nil
		stuck = false
		restartingHelper = true
		Task {
			try? await helper.unregister()
			try? await Task.sleep(nanoseconds: 1_000_000_000)
			registerHelper(openSettings: false)
			try? await Task.sleep(nanoseconds: 10_000_000_000)
			restartingHelper = false
		}
	}

	// MARK: First run and uninstall

	/// A menu bar app shows no window, so say where it is when something is
	/// needed from the user.
	private func welcome() {
		let alert = NSAlert()
		switch helperState {
		case .translocated:
			alert.messageText = "Move Dura-bunny to Applications"
			alert.informativeText = "Drag it into Applications in Finder, then open it from there."
			alert.addButton(withTitle: "Quit")
		case .needsApproval:
			alert.messageText = "One step to finish"
			alert.informativeText = "In the window that opens next, turn on Dura-bunny under Allow in the Background. Then look for the rabbit in your menu bar."
			alert.addButton(withTitle: "Continue")
		default:
			return
		}
		NSApp.activate()
		alert.runModal()
		if helperState == .translocated { NSApp.terminate(nil) } else { openLoginItems() }
	}

	/// Turns on Open at Login once, after setup, so it's still there after a
	/// restart. Turning it off in Settings sticks.
	private func openAtLoginByDefault() {
		let key = "didSetOpenAtLogin"
		guard helperState == .running, !uninstalling,
			Bundle.main.bundlePath.hasPrefix("/Applications/"),
			!UserDefaults.standard.bool(forKey: key)
		else { return }
		UserDefaults.standard.set(true, forKey: key)
		setLaunchAtLogin(true)
	}

	func uninstall() {
		let alert = NSAlert()
		alert.messageText = "Uninstall Dura-bunny?"
		alert.informativeText = "Your Mac will sleep as usual again, and Dura-bunny will move to the Trash."
		alert.addButton(withTitle: "Uninstall")
		alert.addButton(withTitle: "Cancel")
		guard alert.runModal() == .alertFirstButtonReturn else { return }
		uninstalling = true
		let hours = config.hoursEnabled
		// Give the helper a moment to cancel the morning wake before removing it.
		config.hoursEnabled = false
		save()
		Task {
			try? await Task.sleep(nanoseconds: 5_000_000_000)
			try? await SMAppService.mainApp.unregister()
			try? await helper.unregister()
			config.hoursEnabled = hours
			save()
			UserDefaults.standard.removeObject(forKey: "didSetOpenAtLogin")
			if Bundle.main.bundlePath.hasPrefix("/Applications/") {
				try? FileManager.default.trashItem(at: Bundle.main.bundleURL, resultingItemURL: nil)
			}
			NSApp.terminate(nil)
		}
	}

	// MARK: What the panel says

	/// Set while a saved change hasn't reached the helper yet.
	var pendingText: String? {
		guard helperState == .running, let applied = freshStatus?.appliedConfig, applied != savedConfig else { return nil }
		if applied.paused != savedConfig.paused { return savedConfig.paused ? "Pausing…" : "Resuming…" }
		return "Saving…"
	}

	var isBusy: Bool { pendingText != nil || restartingHelper || (helperState == .running && freshStatus == nil && !stuck) }

	var headline: String {
		switch helperState {
		case .translocated: return "Move Dura-bunny to Applications"
		case .needsApproval: return "Dura-bunny needs your approval"
		case .notInstalled: return "Setup needed"
		case .failed: return "Dura-bunny couldn't start"
		case .running: break
		}
		if restartingHelper { return "Reconnecting…" }
		if stuck { return "Dura-bunny couldn't start" }
		guard let s = freshStatus else { return "Starting…" }
		if let pending = pendingText { return pending }
		if s.paused { return "Paused" }
		if let first = s.working.first { return first }
		if s.holdingAwake && s.inAvailableHours && !s.onBattery { return "Responsive until \(Config.format(minute: config.availableUntil))" }
		if s.holdingAwake { return "Finishing up" }
		if config.hoursEnabled {
			if s.inAvailableHours && s.onBattery { return "Resting: on battery" }
			return "Resting until \(Config.format(minute: config.availableFrom))"
		}
		return "Resting"
	}

	var subline: String? {
		switch helperState {
		case .translocated: return "Drag it into Applications in Finder, then open it from there."
		case .needsApproval: return "Turn on Dura-bunny under Allow in the Background."
		case .notInstalled: return "Finish setup so Dura-bunny can keep your Mac awake."
		case .failed(let message): return message
		case .running: break
		}
		if restartingHelper { return "Getting things running again" }
		if stuck { return "Restart your Mac, then open Dura-bunny again." }
		guard let s = freshStatus else { return "Getting ready" }
		if pendingText != nil { return "Confirming change" }
		if s.paused { return "Sleeps as usual until you resume" }
		let inResponsiveHours = s.inAvailableHours && !s.onBattery
		if !s.working.isEmpty {
			return inResponsiveHours
				? "Responsive until \(Config.format(minute: config.availableUntil))"
				: "Sleeps \(graceText) after it finishes"
		}
		if s.holdingAwake && inResponsiveHours { return "Your phone can reach your agents" }
		if s.holdingAwake { return "Sleeps in a few minutes" }
		if config.hoursEnabled {
			if s.inAvailableHours && s.onBattery { return "Connect your charger to stay responsive until \(Config.format(minute: config.availableUntil))" }
			return "Sleeps when idle, so your phone can't reach it"
		}
		return "Stays awake only while your agents work"
	}

	var graceText: String { "\(max(1, config.graceChecks * config.intervalSeconds / 60)) min" }

	var iconState: IconState {
		guard helperState == .running else { return .attention }
		guard let s = freshStatus else { return stuck ? .attention : .resting }
		if s.paused { return .paused }
		return s.holdingAwake ? .awake : .resting
	}

	// MARK: Helper

	func registerHelper(openSettings: Bool = true) {
		refreshHelperState()
		guard helperState != .translocated else { return }
		do {
			try helper.register()
		} catch let error as NSError {
			// SMAppService answers "Operation not permitted" (code 1) when the
			// helper is registered but waiting for approval in Login Items.
			if error.domain == "SMAppServiceErrorDomain" && error.code == 1 {
				if openSettings && helper.status == .requiresApproval { openLoginItems() }
			} else {
				NSLog("Dura-bunny setup failed: \(error)")
				helperState = .failed("Restart your Mac, then try again.")
				return
			}
		}
		helperState = .notInstalled
		refreshHelperState()
	}

	func openLoginItems() {
		SMAppService.openSystemSettingsLoginItems()
	}

	// MARK: Settings

	/// Writes the settings for the helper, which picks them up within 2 seconds.
	func save() {
		let clean = config.sanitized()
		guard clean != savedConfig else { return }
		do {
			// In place, not atomically: the folder belongs to root, the file
			// to the admin group.
			try clean.encoded().write(to: URL(fileURLWithPath: Paths.config))
			savedConfig = clean
			saveError = nil
		} catch {
			saveError = helperState == .running
				? "Couldn't save your settings. Your Mac account needs to be an administrator."
				: "Settings will save once setup is finished."
		}
	}

	/// Binds a minutes-since-midnight setting to a time picker.
	func timeBinding(_ keyPath: WritableKeyPath<Config, Int>) -> Binding<Date> {
		Binding(
			get: {
				let minutes = self.config[keyPath: keyPath]
				return Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: Date()) ?? Date()
			},
			set: { date in
				let c = Calendar.current.dateComponents([.hour, .minute], from: date)
				self.config[keyPath: keyPath] = (c.hour ?? 0) * 60 + (c.minute ?? 0)
			}
		)
	}

	func setLaunchAtLogin(_ on: Bool) {
		do {
			if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
		} catch {
			saveError = "Couldn't change Open at Login. You can change it in System Settings > Login Items."
		}
		launchAtLogin = SMAppService.mainApp.status == .enabled
	}

	// MARK: Updates

	func checkForUpdates(userInitiated: Bool) {
		lastUpdateCheck = Date()
		guard !checkingForUpdates else { return }
		checkingForUpdates = true
		if userInitiated { updateMessage = nil }
		Task {
			defer { checkingForUpdates = false }
			do {
				var request = URLRequest(url: URL(string: "https://api.github.com/repos/\(AppModel.repo)/releases/latest")!)
				request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
				let (data, response) = try await URLSession.shared.data(for: request)
				let code = (response as? HTTPURLResponse)?.statusCode ?? 0
				switch code {
				case 200: break
				case 404:
					// No releases yet, or the repo is private (GitHub hides those).
					availableUpdate = nil
					updateMessage = userInitiated ? "Up to date" : nil
					return
				case 403, 429:
					if userInitiated { updateMessage = "Couldn't check for updates. Try again later." }
					return
				default:
					if userInitiated { updateMessage = "Couldn't check for updates. Try again later." }
					return
				}
				guard let release = try? JSONDecoder().decode(GitHubRelease.self, from: data) else {
					if userInitiated { updateMessage = "Couldn't check for updates. Try again later." }
					return
				}
				let latest = release.tag_name.hasPrefix("v") ? String(release.tag_name.dropFirst()) : release.tag_name
				if AppModel.isNewer(latest, than: appVersion),
					let asset = release.assets.first(where: { $0.name == "Dura-bunny.zip" }) {
					availableUpdate = UpdateInfo(version: latest, downloadURL: asset.browser_download_url)
					updateMessage = nil
				} else {
					availableUpdate = nil
					updateMessage = userInitiated ? "Up to date" : nil
				}
			} catch {
				if userInitiated { updateMessage = "Couldn't check for updates. Check your internet connection." }
			}
		}
	}

	/// Downloads the update, checks it's signed by the same developer as this
	/// copy, then swaps it in once this copy has quit and opens it. The helper
	/// restarts on the new version (or the new copy registers it again).
	func installUpdate() {
		guard let update = availableUpdate else { return }
		let current = Bundle.main.bundlePath
		guard current.hasSuffix(".app"), !current.contains("/AppTranslocation/") else {
			updateMessage = "Move Dura-bunny to Applications first."
			return
		}
		updateMessage = "Downloading \(update.version)…"
		Task {
			do {
				let (downloaded, _) = try await URLSession.shared.download(from: update.downloadURL)
				let work = FileManager.default.temporaryDirectory.appendingPathComponent("dura-bunny-update-\(UUID().uuidString)")
				try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
				let zip = work.appendingPathComponent("Dura-bunny.zip")
				try FileManager.default.moveItem(at: downloaded, to: zip)
				guard runCommand("/usr/bin/ditto", ["-x", "-k", zip.path, work.path]).status == 0 else {
					throw UpdateError("couldn't unzip the download")
				}
				let newApp = work.appendingPathComponent("Dura-bunny.app")
				guard runCommand("/usr/bin/codesign", ["--verify", "--strict", newApp.path]).status == 0 else {
					throw UpdateError("the download's signature didn't check out")
				}
				guard let mine = AppModel.teamID(of: current), AppModel.teamID(of: newApp.path) == mine else {
					throw UpdateError("the download is signed by a different developer")
				}
				let script = "while kill -0 \(getpid()) 2>/dev/null; do sleep 0.2; done; mv \"$1\" \"$3\" && { mv \"$2\" \"$1\" || mv \"$3\" \"$1\"; }; open \"$1\""
				let swap = Process()
				swap.executableURL = URL(fileURLWithPath: "/bin/sh")
				swap.arguments = ["-c", script, "sh", current, newApp.path, work.appendingPathComponent("old.app").path]
				try swap.run()
				NSApp.terminate(nil)
			} catch {
				NSLog("Dura-bunny update failed: \(error)")
				updateMessage = "Update didn't work. Try again later."
			}
		}
	}

	nonisolated static func teamID(of path: String) -> String? {
		let output = runCommand("/usr/bin/codesign", ["-dv", "--verbose=2", path]).output
		for line in output.split(separator: "\n") where line.hasPrefix("TeamIdentifier=") {
			let id = String(line.dropFirst("TeamIdentifier=".count))
			return id == "not set" ? nil : id
		}
		return nil
	}

	nonisolated static func isNewer(_ a: String, than b: String) -> Bool {
		let x = a.split(separator: ".").map { Int($0) ?? 0 }
		let y = b.split(separator: ".").map { Int($0) ?? 0 }
		for i in 0..<max(x.count, y.count) {
			let l = i < x.count ? x[i] : 0
			let r = i < y.count ? y[i] : 0
			if l != r { return l > r }
		}
		return false
	}
}

struct GitHubRelease: Decodable {
	let tag_name: String
	let assets: [Asset]

	struct Asset: Decodable {
		let name: String
		let browser_download_url: URL
	}
}

struct UpdateError: LocalizedError {
	let message: String
	init(_ message: String) { self.message = message }
	var errorDescription: String? { message }
}
