// The settings window. Every change is saved straight away; the helper picks
// it up within 10 seconds.
import SwiftUI

struct SettingsView: View {
	@Bindable var model: AppModel

	var body: some View {
		Form {
			Section {
				Toggle("Stay responsive during set hours", isOn: $model.config.hoursEnabled)
				DatePicker("From", selection: model.timeBinding(\.availableFrom), displayedComponents: .hourAndMinute)
					.disabled(!model.config.hoursEnabled)
				DatePicker("Until", selection: model.timeBinding(\.availableUntil), displayedComponents: .hourAndMinute)
					.disabled(!model.config.hoursEnabled)
			} header: {
				Text("Responsive hours")
			} footer: {
				Text("While charging, your Mac stays awake between these times so your phone can reach your agents. It wakes itself a minute after the start time. Outside these hours, or while on battery, it only stays awake while something below is working.")
			}

			Section {
				ForEach($model.config.apps) { $app in
					HStack {
						TextField("Process name", text: $app.name)
						Picker("", selection: $app.mode) {
							Text("While busy").tag(WatchMode.busy)
							Text("While running").tag(WatchMode.running)
						}
						.labelsHidden()
						.frame(width: 140)
						Button {
							model.config.apps.removeAll { $0.id == app.id }
						} label: {
							Image(systemName: "minus.circle")
						}
						.buttonStyle(.borderless)
					}
				}
				Button("Add App") {
					model.config.apps.append(WatchedApp(name: "", mode: .busy))
				}
			} header: {
				Text("Keep awake while these work")
			} footer: {
				Text("Use the process name from Activity Monitor; it's case-sensitive, so \"claude\" is the Claude Code CLI, not the Claude app. \"While busy\" counts when it, or anything it started, is using CPU. \"While running\" counts whenever it's open.")
			}

			Section("Advanced") {
				Stepper("Check every \(model.config.intervalSeconds) seconds", value: $model.config.intervalSeconds, in: 10...600, step: 5)
				Stepper("Busy means at least \(model.config.busyCentiseconds)/100 s of CPU per check", value: $model.config.busyCentiseconds, in: 1...1000)
				Stepper("Sleep after \(model.config.graceChecks) idle checks (\(graceText))", value: $model.config.graceChecks, in: 1...120)
				Stepper("On battery, allow sleep below \(model.config.batteryFloor)%", value: $model.config.batteryFloor, in: 0...100, step: 5)
			}

			Section("General") {
				Toggle("Launch at login", isOn: Binding(
					get: { model.launchAtLogin },
					set: { model.setLaunchAtLogin($0) }
				))
				Toggle("Check for updates automatically", isOn: Binding(
					get: { model.autoUpdate },
					set: { model.setAutoUpdate($0) }
				))
			}

			if let error = model.saveError {
				Text(error).foregroundStyle(.red)
			}
		}
		.formStyle(.grouped)
		.frame(width: 520)
		.fixedSize(horizontal: false, vertical: true)
		.onChange(of: model.config) { model.save() }
	}

	private var graceText: String {
		let seconds = model.config.graceChecks * model.config.intervalSeconds
		return seconds < 120 ? "\(seconds) s" : "\(seconds / 60) min"
	}
}
