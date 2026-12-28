// The settings window. Every change is saved straight away.
import AppKit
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
						if let name = WatchedApp.friendlyName(app.name) ?? app.label {
							Text(name)
							Spacer()
						} else {
							TextField("Name in Activity Monitor", text: $app.name)
						}
						Picker("", selection: $app.mode) {
							Text("While working").tag(WatchMode.busy)
							Text("While open").tag(WatchMode.running)
						}
						.labelsHidden()
						.frame(width: 140)
						Button {
							model.config.apps.removeAll { $0.id == app.id }
						} label: {
							Image(systemName: "minus.circle")
						}
						.buttonStyle(.borderless)
						.help("Remove")
					}
				}
				Menu("Add App") {
					ForEach(openApps, id: \.name) { app in
						Button(app.label ?? app.name) { model.config.apps.append(app) }
					}
					Divider()
					Button("Other…") { model.config.apps.append(WatchedApp(name: "", mode: .busy)) }
				}
				.fixedSize()
			} header: {
				Text("Keep awake for")
			} footer: {
				Text("\"While working\" keeps your Mac awake only when the app is busy. \"While open\" keeps it awake the whole time the app is open.")
			}

			Section("Sleep") {
				Picker("Sleep after work finishes", selection: graceMinutes) {
					ForEach(graceChoices, id: \.self) { Text("\($0) min").tag($0) }
				}
				Picker("Notice when an app is working", selection: $model.config.busyCentiseconds) {
					Text("Only heavy work").tag(150)
					Text("Normal").tag(30)
					Text("Even light work").tag(10)
					if ![10, 30, 150].contains(model.config.busyCentiseconds) {
						Text("Custom").tag(model.config.busyCentiseconds)
					}
				}
				Stepper("On battery, always sleep below \(model.config.batteryFloor)%", value: $model.config.batteryFloor, in: 0...100, step: 5)
			}

			Section("General") {
				Toggle("Open at login", isOn: Binding(
					get: { model.launchAtLogin },
					set: { model.setLaunchAtLogin($0) }
				))
				Toggle("Check for updates automatically", isOn: Binding(
					get: { model.autoUpdate },
					set: { model.setAutoUpdate($0) }
				))
				Button("Uninstall Dura-bunny…", role: .destructive) { model.uninstall() }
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

	/// The grace period in minutes, stored as a number of checks.
	private var graceMinutes: Binding<Int> {
		Binding(
			get: { max(1, model.config.graceChecks * model.config.intervalSeconds / 60) },
			set: { model.config.graceChecks = max(1, $0 * 60 / model.config.intervalSeconds) }
		)
	}

	private var graceChoices: [Int] {
		Array(Set([1, 3, 5, 10, 30, graceMinutes.wrappedValue])).sorted()
	}

	/// Apps open right now that aren't already on the list.
	private var openApps: [WatchedApp] {
		let listed = Set(model.config.apps.map(\.name))
		var seen = Set<String>()
		return NSWorkspace.shared.runningApplications
			.filter { $0.activationPolicy == .regular }
			.compactMap { app -> WatchedApp? in
				guard let process = app.executableURL?.lastPathComponent, !listed.contains(process),
					seen.insert(process).inserted
				else { return nil }
				return WatchedApp(name: process, mode: .busy, label: app.localizedName)
			}
			.sorted { ($0.label ?? $0.name) < ($1.label ?? $1.name) }
	}
}
