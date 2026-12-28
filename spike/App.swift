// DuraTest: the smallest app that registers a root helper with SMAppService,
// so we can see whether a free Apple Development signature is enough.
import ServiceManagement
import SwiftUI

let helperPlist = "com.ollycostello.duratest.helper.plist"
let helperLabel = "com.ollycostello.duratest.helper"
let helperLog = "/Library/Logs/duratest-helper.log"
// The test writes its results here so they can be read without the window.
let resultPath = FileManager.default.homeDirectoryForCurrentUser
	.appendingPathComponent("Code/dura-bunny/spike/result.txt").path

@main
struct DuraTestApp: App {
	var body: some Scene {
		WindowGroup("dura-bunny SMAppService test") { ContentView() }
	}
}

// Runs a command and returns its output, for the results file.
func run(_ path: String, _ args: [String]) -> String {
	let process = Process()
	process.executableURL = URL(fileURLWithPath: path)
	process.arguments = args
	let pipe = Pipe()
	process.standardOutput = pipe
	process.standardError = pipe
	do { try process.run() } catch { return "could not run \(path): \(error)" }
	let output = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
	process.waitUntilExit()
	return output
}

func statusText(_ status: SMAppService.Status) -> String {
	switch status {
	case .notRegistered: return "not registered"
	case .enabled: return "enabled"
	case .requiresApproval: return "requires approval (allow it in Login Items)"
	case .notFound: return "not found"
	@unknown default: return "unknown (\(status.rawValue))"
	}
}

// Registers the helper once at launch, then rewrites the results file every
// 5 seconds for 10 minutes, so approving it in Login Items shows up there.
final class AutoTest {
	static let shared = AutoTest()
	private var registerResult = "not attempted"
	private var started = Date()
	private var didStart = false

	func start() {
		guard !didStart else { return }
		didStart = true
		started = Date()
		// With spike/unregister-first present, drop the existing registration
		// first, so a fresh copy (e.g. a downloaded one) registers from scratch.
		let marker = FileManager.default.homeDirectoryForCurrentUser
			.appendingPathComponent("Code/dura-bunny/spike/unregister-first").path
		if FileManager.default.fileExists(atPath: marker) {
			try? FileManager.default.removeItem(atPath: marker)
			Task { @MainActor in
				do {
					try await SMAppService.daemon(plistName: helperPlist).unregister()
					self.unregisterResult = "unregister() succeeded"
				} catch {
					self.unregisterResult = "unregister() failed: \(error)"
				}
				self.registerAndWatch()
			}
			return
		}
		registerAndWatch()
	}

	private var unregisterResult = "not requested"

	private func registerAndWatch() {
		let service = SMAppService.daemon(plistName: helperPlist)
		if service.status != .enabled {
			do {
				try service.register()
				registerResult = "register() succeeded"
			} catch {
				registerResult = "register() failed: \(error)"
			}
		} else {
			registerResult = "already enabled, register() not needed"
		}
		write()
		Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { timer in
			self.write()
			if Date().timeIntervalSince(self.started) > 600 { timer.invalidate() }
		}
	}

	func write() {
		let service = SMAppService.daemon(plistName: helperPlist)
		let launchd = run("/bin/launchctl", ["print", "system/\(helperLabel)"])
			.split(separator: "\n")
			.filter { $0.contains("state =") || $0.contains("pid =") || $0.contains("last exit") || $0.contains("Could not find") }
			.joined(separator: "\n")
		let log = (try? String(contentsOfFile: helperLog, encoding: .utf8)) ?? "(no log yet)"
		let text = """
		checked: \(Date())
		app: \(Bundle.main.bundlePath)
		quarantine on app: \(run("/usr/bin/xattr", ["-p", "com.apple.quarantine", Bundle.main.bundlePath]).trimmingCharacters(in: .whitespacesAndNewlines))
		unregister first: \(unregisterResult)
		register: \(registerResult)
		status: \(statusText(service.status))
		launchd:
		\(launchd.isEmpty ? "(nothing)" : launchd)
		helper log:
		\(log)
		"""
		try? text.write(toFile: resultPath, atomically: true, encoding: .utf8)
	}
}

struct ContentView: View {
	@State private var status = ""
	@State private var message = ""
	@State private var log = ""

	private var service: SMAppService { SMAppService.daemon(plistName: helperPlist) }

	var body: some View {
		VStack(alignment: .leading, spacing: 12) {
			Text("Helper status: \(status)").font(.headline)
			HStack {
				Button("Register") {
					do {
						try service.register()
						message = "register() succeeded"
					} catch {
						message = "register() failed: \(error)"
					}
					refresh()
				}
				Button("Unregister") {
					Task {
						do {
							try await service.unregister()
							message = "unregister() succeeded"
						} catch {
							message = "unregister() failed: \(error)"
						}
						refresh()
					}
				}
				Button("Open Login Items") { SMAppService.openSystemSettingsLoginItems() }
				Button("Refresh") { refresh() }
			}
			Text(message).textSelection(.enabled)
			Text("Helper log (\(helperLog)):").font(.subheadline)
			ScrollView {
				Text(log)
					.font(.system(.caption, design: .monospaced))
					.textSelection(.enabled)
					.frame(maxWidth: .infinity, alignment: .leading)
			}
		}
		.padding()
		.frame(width: 600, height: 400)
		.onAppear {
			AutoTest.shared.start()
			refresh()
		}
	}

	private func refresh() {
		status = statusText(service.status)
		log = (try? String(contentsOfFile: helperLog, encoding: .utf8)) ?? "(no log yet)"
	}
}
