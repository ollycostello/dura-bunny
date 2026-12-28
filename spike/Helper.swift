// The test helper: logs who it's running as, so we can see it really runs as
// root, then stays alive. It changes nothing on the system.
import Foundation

let logPath = "/Library/Logs/duratest-helper.log"

func log(_ text: String) {
	let line = "\(ISO8601DateFormatter().string(from: Date())) \(text)\n"
	guard let data = line.data(using: .utf8) else { return }
	if let handle = FileHandle(forWritingAtPath: logPath) {
		handle.seekToEndOfFile()
		handle.write(data)
		try? handle.close()
	} else {
		FileManager.default.createFile(atPath: logPath, contents: data)
	}
}

// Reads the SleepDisabled line from pmset, the setting dura-bunny will change.
func sleepDisabledLine() -> String {
	let process = Process()
	process.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
	process.arguments = ["-g"]
	let pipe = Pipe()
	process.standardOutput = pipe
	do { try process.run() } catch { return "pmset failed: \(error)" }
	let output = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
	process.waitUntilExit()
	return output.split(separator: "\n").first { $0.contains("SleepDisabled") }.map(String.init) ?? "no SleepDisabled line"
}

signal(SIGTERM) { _ in
	log("stopping (SIGTERM)")
	exit(0)
}

log("started: uid=\(getuid()) euid=\(geteuid()) pid=\(getpid()) — euid=0 means it runs as root")
log("pmset: \(sleepDisabledLine())")
while true {
	sleep(60)
	log("alive")
}
