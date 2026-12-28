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

/// Draws our rabbit for the menu bar, the same shape as the app icon: front
/// third gold, with an outline all round (black on a light menu bar, gold on
/// a dark one), faded when paused, with an orange dot when something needs
/// attention. Resources/make-icon.py draws the app icon from the same shape:
/// change both together.
enum MenuBarIcon {
	static let gold = NSColor(srgbRed: 0.85, green: 0.63, blue: 0.13, alpha: 1)

	/// Black on a light menu bar, gold on a dark one.
	private static let outline = NSColor(name: nil) { appearance in
		appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? gold : .black
	}

	// The shape, in the app icon's coordinates (y down).
	private static let bounds = NSRect(x: 232, y: 191, width: 589, height: 634)
	private static let start: (CGFloat, CGFloat) = (295, 650)
	/// Each curve: two control points, then where it ends.
	private static let curves: [[CGFloat]] = [
		[300, 560, 360, 480, 450, 465], // rump up to back
		[520, 456, 560, 450, 585, 420], // back to nape
		[560, 370, 470, 330, 415, 260], // ear, back edge
		[385, 215, 400, 185, 440, 192], // ear tip
		[520, 210, 610, 300, 652, 362], // ear, front edge
		[720, 355, 790, 400, 815, 470], // forehead and nose
		[835, 515, 800, 555, 735, 560], // chin
		[715, 600, 720, 660, 712, 740], // chest down
		[715, 765, 760, 765, 775, 785], // front paw
		[785, 810, 760, 815, 730, 815],
		[690, 815, 655, 815, 650, 790],
		[645, 750, 645, 720, 628, 690], // behind front leg
		[620, 740, 590, 780, 545, 790], // belly to back foot
		[600, 790, 625, 795, 625, 808],
		[622, 825, 590, 825, 540, 825],
		[440, 825, 370, 815, 325, 752], // under the haunch
		[290, 775, 232, 752, 232, 702], // tail
		[232, 660, 262, 645, 295, 650],
	]

	static func image(for state: IconState, pointSize: CGFloat = 15) -> NSImage {
		let height = pointSize * 1.2
		let scale = height / bounds.height
		let size = NSSize(width: bounds.width * scale, height: height)

		let image = NSImage(size: size, flipped: true) { rect in
			func point(_ x: CGFloat, _ y: CGFloat) -> NSPoint {
				NSPoint(x: (x - bounds.minX) * scale, y: (y - bounds.minY) * scale)
			}
			let rabbit = NSBezierPath()
			rabbit.move(to: point(start.0, start.1))
			for c in curves {
				rabbit.curve(to: point(c[4], c[5]), controlPoint1: point(c[0], c[1]), controlPoint2: point(c[2], c[3]))
			}
			rabbit.close()

			let alpha: CGFloat = state == .paused ? 0.35 : 1
			let (_, front) = rect.divided(atDistance: rect.width * 2 / 3, from: .minXEdge)

			// Front third: gold.
			NSGraphicsContext.saveGraphicsState()
			NSBezierPath(rect: front).addClip()
			gold.withAlphaComponent(alpha).setFill()
			rabbit.fill()
			NSGraphicsContext.restoreGraphicsState()

			// An outline round the whole rabbit, drawn inside the shape.
			NSGraphicsContext.saveGraphicsState()
			rabbit.addClip()
			outline.withAlphaComponent(alpha).setStroke()
			rabbit.lineWidth = height * 0.14
			rabbit.stroke()
			NSGraphicsContext.restoreGraphicsState()

			// The eye, cut out of the gold.
			NSGraphicsContext.saveGraphicsState()
			NSGraphicsContext.current?.compositingOperation = .destinationOut
			let eye = point(734, 448)
			let radius = 26 * scale
			NSColor.black.setFill()
			NSBezierPath(ovalIn: NSRect(x: eye.x - radius, y: eye.y - radius, width: radius * 2, height: radius * 2)).fill()
			NSGraphicsContext.restoreGraphicsState()

			if state == .attention {
				// A small orange dot in the top corner, like other menu bar apps.
				let dot = rect.height * 0.36
				NSColor.systemOrange.setFill()
				NSBezierPath(ovalIn: NSRect(x: rect.maxX - dot, y: rect.minY, width: dot, height: dot)).fill()
			}
			return true
		}
		image.isTemplate = false
		image.accessibilityDescription = state == .attention ? "Dura-bunny needs attention" : "Dura-bunny"
		return image
	}
}
