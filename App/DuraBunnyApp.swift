// Dura-bunny: a menu bar app that keeps the Mac awake while your agents work,
// and responsive during the hours you choose.
import AppKit
import SwiftUI

@main
struct DuraBunnyApp: App {
	@State private var model = AppModel()

	var body: some Scene {
		MenuBarExtra {
			PanelView(model: model)
		} label: {
			Image(nsImage: MenuBarIcon.image(for: model.iconState))
		}
		.menuBarExtraStyle(.window)

		Window("Dura-bunny Settings", id: "settings") {
			SettingsView(model: model)
		}
		.windowResizability(.contentSize)
	}
}

/// The panel that opens from the menu bar icon.
struct PanelView: View {
	@Bindable var model: AppModel
	@Environment(\.openWindow) private var openWindow

	var body: some View {
		VStack(alignment: .leading, spacing: 10) {
			header
			helperAction
			Divider()
			hoursControls
			row("Pause") {
				Toggle("Pause", isOn: $model.config.paused)
			}
			Divider()
			footer
		}
		.padding(14)
		.frame(width: 320)
		.onChange(of: model.config) { model.save() }
	}

	private var header: some View {
		HStack(alignment: .top, spacing: 10) {
			Group {
				if model.isBusy {
					ProgressView().controlSize(.small)
				} else {
					Image(nsImage: MenuBarIcon.image(for: model.iconState, pointSize: 17))
				}
			}
			.frame(width: 22, height: 22)
			VStack(alignment: .leading, spacing: 2) {
				Text(model.headline).font(.headline)
				if let line = model.subline {
					Text(line).font(.subheadline).foregroundStyle(.secondary)
						.fixedSize(horizontal: false, vertical: true)
				}
			}
		}
	}

	@ViewBuilder private var helperAction: some View {
		switch model.helperState {
		case .needsApproval:
			Button("Open Login Items") { model.openLoginItems() }
				.frame(maxWidth: .infinity)
		case .notInstalled, .failed:
			Button("Finish Setup") { model.registerHelper() }
				.frame(maxWidth: .infinity)
		case .running where model.stuck:
			Button("Try Again") { model.restartHelper() }
				.frame(maxWidth: .infinity)
		case .translocated, .running:
			EmptyView()
		}
	}

	private var hoursControls: some View {
		VStack(alignment: .leading, spacing: 6) {
			row("Stay responsive during set hours") {
				Toggle("Stay responsive during set hours", isOn: $model.config.hoursEnabled)
			}
			HStack(spacing: 6) {
				Text("From")
				DatePicker("From", selection: model.timeBinding(\.availableFrom), displayedComponents: .hourAndMinute)
					.labelsHidden()
				Text("until")
				DatePicker("Until", selection: model.timeBinding(\.availableUntil), displayedComponents: .hourAndMinute)
					.labelsHidden()
				Spacer(minLength: 0)
				Text("While charging").foregroundStyle(.secondary)
			}
			.font(.callout)
			.disabled(!model.config.hoursEnabled)
			.opacity(model.config.hoursEnabled ? 1 : 0.5)
		}
	}

	private var footer: some View {
		VStack(alignment: .leading, spacing: 6) {
			Button("Settings…") {
				openWindow(id: "settings")
				NSApp.activate()
			}
			.buttonStyle(.plain)

			HStack(spacing: 6) {
				if let update = model.availableUpdate {
					Button("Update to v\(update.version)") { model.installUpdate() }
						.buttonStyle(.plain)
						.foregroundStyle(Color.accentColor)
				} else {
					Button("Check for updates") { model.checkForUpdates(userInitiated: true) }
						.buttonStyle(.plain)
						.disabled(model.checkingForUpdates)
				}
				if model.checkingForUpdates { ProgressView().controlSize(.mini) }
				Spacer()
				Text("v\(model.appVersion)").foregroundStyle(.secondary)
			}
			if let message = model.updateMessage {
				Text(message).font(.caption).foregroundStyle(.secondary)
			}

			Button("Quit Dura-bunny") { NSApp.terminate(nil) }
				.buttonStyle(.plain)
		}
	}

	/// A label on the left and a small switch on the right.
	private func row<T: View>(_ title: String, @ViewBuilder toggle: () -> T) -> some View {
		HStack {
			Text(title)
			Spacer()
			toggle()
				.labelsHidden()
				.toggleStyle(.switch)
				.controlSize(.small)
		}
	}
}

/// Draws the hare for the menu bar: always the same gold head and dark body
/// (the dark part turns light on a dark menu bar), faded when paused, with
/// an orange dot when something needs attention. Drawn on demand so the dark
/// part follows the menu bar's appearance.
enum MenuBarIcon {
	/// Which way SF Symbols' hare faces. Flip this if the gold lands on the tail.
	static let headOnRight = true
	static let gold = NSColor(srgbRed: 0.85, green: 0.63, blue: 0.13, alpha: 1)

	static func image(for state: IconState, pointSize: CGFloat = 15) -> NSImage {
		let config = NSImage.SymbolConfiguration(pointSize: pointSize, weight: .regular)
		guard let symbol = NSImage(systemSymbolName: "hare.fill", accessibilityDescription: "Dura-bunny")?
			.withSymbolConfiguration(config)
		else { return NSImage() }

		let image = NSImage(size: symbol.size, flipped: false) { rect in
			let alpha: CGFloat = state == .paused ? 0.35 : 1
			let third = rect.width / 3
			let (head, body) = MenuBarIcon.headOnRight
				? rect.divided(atDistance: third, from: .maxXEdge)
				: rect.divided(atDistance: third, from: .minXEdge)
			// Body and head drawn separately, so a faded icon doesn't muddy the head.
			for (part, color) in [(body, NSColor.labelColor), (head, MenuBarIcon.gold)] {
				NSGraphicsContext.saveGraphicsState()
				NSBezierPath(rect: part).addClip()
				MenuBarIcon.tinted(symbol, color).draw(in: rect, from: .zero, operation: .sourceOver, fraction: alpha)
				NSGraphicsContext.restoreGraphicsState()
			}
			if state == .attention {
				// A small orange dot in the top corner, like other menu bar apps.
				let size = rect.height * 0.38
				let dot = NSRect(x: rect.maxX - size, y: rect.maxY - size, width: size, height: size)
				NSColor.systemOrange.setFill()
				NSBezierPath(ovalIn: dot).fill()
			}
			return true
		}
		image.isTemplate = false
		image.accessibilityDescription = state == .attention ? "Dura-bunny needs attention" : "Dura-bunny"
		return image
	}

	/// The symbol filled with one colour.
	private static func tinted(_ symbol: NSImage, _ color: NSColor) -> NSImage {
		NSImage(size: symbol.size, flipped: false) { rect in
			symbol.draw(in: rect)
			color.set()
			rect.fill(using: .sourceAtop)
			return true
		}
	}
}
