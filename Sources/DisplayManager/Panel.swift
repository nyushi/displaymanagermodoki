import SwiftUI
import ServiceManagement

@main
struct DisplayManagerApp: App {
    @StateObject private var manager = Manager()

    init() {
        if CommandLine.arguments.contains("--list") {
            let model = Manager()
            model.refresh(includeModes: true)
            print("Switching available: \(model.supported)")
            for m in model.monitors {
                print(m.id, m.name, m.active ? "ON" : "OFF", m.current?.label ?? "-", m.modes.count, "modes", m.brightness == nil ? "software" : "hardware")
            }
            if !model.error.isEmpty { print(model.error) }
            exit(model.monitors.isEmpty ? 1 : 0)
        }
    }

    var body: some Scene {
        MenuBarExtra {
            Panel(model: manager)
        } label: {
            DisplayStatusIcon()
        }.menuBarExtraStyle(.window)
    }
}

struct Panel: View {
    @ObservedObject var model: Manager
    @State private var login = SMAppService.mainApp.status
    @State private var cardsHeight: CGFloat = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text("Displays").font(.title3.weight(.semibold))
                Spacer()
                Text("\(model.monitors.count) connected")
                    .font(.caption).foregroundStyle(.secondary)
                Button { model.error = ""; model.refresh() } label: {
                    Image(systemName: "arrow.clockwise")
                        .frame(minWidth: 20, minHeight: 20)
                }
                .buttonStyle(.borderless)
                .help("Refresh displays")
                .accessibilityLabel("Refresh displays")
            }
            if !model.supported {
                Label("Display switching is unavailable.", systemImage: "info.circle")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !model.error.isEmpty {
                Label(model.error, systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if model.monitors.isEmpty {
                Label("No displays found", systemImage: "display")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 62)
            } else {
                ScrollView {
                    VStack(spacing: 8) {
                        ForEach(model.monitors) { monitor in
                            Card(model: model, monitor: monitor)
                        }
                    }
                    .background(GeometryReader { geometry in
                        Color.clear.preference(key: CardsHeightKey.self, value: geometry.size.height)
                    })
                }
                .onPreferenceChange(CardsHeightKey.self) { cardsHeight = $0 }
                .frame(height: min(420, cardsHeight > 0 ? cardsHeight : estimatedHeight))
            }
            Divider()
            HStack(spacing: 8) {
                if login == .requiresApproval {
                    Button("Approve Login Item") { SMAppService.openSystemSettingsLoginItems() }
                } else {
                    Toggle("Launch at Login", isOn: Binding(get: { login == .enabled }, set: { value in
                        do {
                            if value { try SMAppService.mainApp.register() }
                            else { try SMAppService.mainApp.unregister() }
                        } catch { model.error = error.localizedDescription }
                        login = SMAppService.mainApp.status
                    })).toggleStyle(.checkbox)
                }
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }.keyboardShortcut("q")
            }
            .controlSize(.small)
        }
        .padding(14)
        .frame(width: 366)
        .onAppear { model.setPanelVisible(true); login = SMAppService.mainApp.status }
        .onDisappear { model.setPanelVisible(false) }
    }

    private var estimatedHeight: CGFloat {
        CGFloat(model.monitors.reduce(0) { $0 + ($1.active ? 112 : 50) }
            + max(0, model.monitors.count - 1) * 8)
    }
}

private struct CardsHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

struct Card: View {
    @ObservedObject var model: Manager
    let monitor: Monitor
    @State private var light: Float = 1

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: CGDisplayIsBuiltin(monitor.id) != 0 ? "laptopcomputer" : "display")
                    .font(.title2)
                    .foregroundStyle(monitor.active ? Color.primary : .secondary)
                    .frame(width: 30)
                VStack(alignment: .leading, spacing: 2) {
                    Text(monitor.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                    Text(monitor.main && monitor.active ? "Main Display" : monitor.active ? "On" : "Off")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .help("Display ID: \(monitor.id)")
                Spacer(minLength: 8)
                Toggle("\(monitor.name) enabled", isOn: Binding(get: { monitor.active }, set: { _ in model.toggle(monitor) }))
                    .labelsHidden().toggleStyle(.switch).controlSize(.small)
                    .disabled(!model.supported || (monitor.active && !model.canDisable))
                    .help(monitor.active && !model.canDisable ? "The last active display cannot be turned off." : "Turn display on or off")
            }
            if monitor.active {
                Divider()
                HStack(spacing: 8) {
                    Label(monitor.brightness == nil ? "Dimming" : "Brightness", systemImage: "sun.max")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .help(monitor.brightness == nil ? "Software dimming; does not change the backlight." : "Hardware brightness")
                    Spacer(minLength: 0)
                    Slider(value: Binding(get: { light }, set: {
                        light = $0
                        model.adjust(monitor, $0)
                    }), in: 0.05...1)
                    .accessibilityLabel(monitor.brightness == nil ? "Software dimming" : "Brightness")
                    Text("\(Int((light * 100).rounded()))%")
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        .frame(width: 34, alignment: .trailing)
                }
                HStack(spacing: 8) {
                    Label("Resolution", systemImage: "rectangle.expand.vertical")
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    Menu {
                        ForEach(monitor.modes, id: \.label) { mode in
                            Button {
                                model.selectMode(monitor, mode)
                            } label: {
                                if mode.label == monitor.current?.label { Label(mode.label, systemImage: "checkmark") }
                                else { Text(mode.label) }
                            }
                        }
                    } label: { Text(monitor.current?.label ?? "Select") }
                    .controlSize(.small)
                    .disabled(monitor.modes.isEmpty)
                    .accessibilityLabel("Resolution")
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10).strokeBorder(.primary.opacity(0.08), lineWidth: 1)
        }
        .onAppear { light = monitor.brightness ?? model.dim[monitor.id] ?? 1 }
        .onChange(of: monitor.brightness) { light = $0 ?? model.dim[monitor.id] ?? 1 }
    }
}
