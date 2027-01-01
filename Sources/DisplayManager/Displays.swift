import AppKit

typealias ID = CGDirectDisplayID
typealias ListScreens = @convention(c) (UInt32, UnsafeMutablePointer<ID>?, UnsafeMutablePointer<UInt32>?) -> CGError
typealias Enable = @convention(c) (CGDisplayConfigRef, ID, Bool) -> CGError
typealias ReadLight = @convention(c) (ID, UnsafeMutablePointer<Float>) -> Int32
typealias WriteLight = @convention(c) (ID, Float) -> Int32

private let graphics = dlopen("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics", RTLD_NOW)
private let services = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_NOW)
private func symbol<T>(_ handle: UnsafeMutableRawPointer?, _ name: String) -> T? {
    guard let handle, let pointer = dlsym(handle, name) else { return nil }
    return unsafeBitCast(pointer, to: T.self)
}
private let list: ListScreens? = symbol(graphics, "CGSGetDisplayList")
private let enable: Enable? = symbol(graphics, "CGSConfigureDisplayEnabled")
private let readLight: ReadLight? = symbol(services, "DisplayServicesGetBrightness")
private let writeLight: WriteLight? = symbol(services, "DisplayServicesSetBrightness")

extension NSScreen {
    var displayID: ID? { deviceDescription[.init("NSScreenNumber")] as? ID }
}

extension CGDisplayMode {
    var label: String {
        var text = "\(width) × \(height)"
        if pixelWidth > width { text += "  HiDPI" }
        if refreshRate > 0 { text += "  \(refreshRate.formatted(.number.precision(.fractionLength(0...2)))) Hz" }
        return text
    }
}

struct Monitor: Identifiable {
    let id: ID
    let name: String
    let active: Bool
    let main: Bool
    let current: CGDisplayMode?
    let modes: [CGDisplayMode]
    let brightness: Float?

    init(_ id: ID) {
        self.id = id
        let key = "name.\(CGDisplayVendorNumber(id)).\(CGDisplayModelNumber(id))"
        if let screen = NSScreen.screens.first(where: { $0.displayID == id }) {
            name = screen.localizedName
            UserDefaults.standard.set(name, forKey: key)
        } else {
            name = UserDefaults.standard.string(forKey: key) ?? (key == "name.9699.36928" ? "27M2V" : "Display")
        }
        active = CGDisplayIsActive(id) != 0
        main = CGDisplayIsMain(id) != 0
        current = active ? CGDisplayCopyDisplayMode(id) : nil
        let options = [kCGDisplayShowDuplicateLowResolutionModes as String: true] as CFDictionary
        let all = active ? CGDisplayCopyAllDisplayModes(id, options) as? [CGDisplayMode] ?? [] : []
        var seen = Set<String>()
        modes = all.filter { $0.isUsableForDesktopGUI() && seen.insert($0.label).inserted }
            .sorted { ($0.width, $0.height, $0.pixelWidth, $0.refreshRate) > ($1.width, $1.height, $1.pixelWidth, $1.refreshRate) }
        var value: Float = 0
        brightness = active && writeLight != nil && readLight?(id, &value) == 0 && (0...1).contains(value) ? value : nil
    }
}

@MainActor
final class Manager: ObservableObject {
    @Published var monitors = [Monitor]()
    @Published var error = ""
    @Published var dim = [ID: Float]()
    private var shades = [ID: NSWindow]()
    var supported = list != nil && enable != nil
    var canDisable: Bool { monitors.filter(\.active).count > 1 }

    private var observer: NSObjectProtocol?

    init() {
        // Keep dimming windows aligned even while the popover is closed.
        observer = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }

    func refresh() {
        var ids = [ID](repeating: 0, count: 64)
        var count: UInt32 = 0
        if list?(64, &ids, &count) != .success {
            supported = false
            guard CGGetOnlineDisplayList(64, &ids, &count) == .success else {
                error = "Could not detect displays."
                monitors = []
                return
            }
        }
        monitors = ids.prefix(Int(count)).map(Monitor.init)
        for id in Array(shades.keys) {
            if let screen = NSScreen.screens.first(where: { $0.displayID == id }),
               monitors.contains(where: { $0.id == id && $0.active && $0.brightness == nil }) {
                shades[id]?.setFrame(screen.frame, display: true)
            } else {
                shades.removeValue(forKey: id)?.orderOut(nil)
                dim[id] = nil
            }
        }
    }

    func toggle(_ monitor: Monitor) {
        refresh()
        guard supported, let enable, monitors.contains(where: { $0.id == monitor.id && $0.active == monitor.active }),
              !monitor.active || canDisable else {
            error = "Display configuration changed. The last active display cannot be turned off."
            return
        }
        configure { enable($0, monitor.id, !monitor.active) }
    }

    func configure(_ change: (CGDisplayConfigRef) -> CGError) {
        error = ""
        var config: CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&config) == .success, let config else {
            error = "Could not start display configuration."
            return
        }
        let result = change(config)
        if result != .success {
            CGCancelDisplayConfiguration(config)
            error = "Could not change display settings (\(result.rawValue))."
        } else if CGCompleteDisplayConfiguration(config, .forSession) != .success {
            error = "Could not apply display settings."
        }
        refresh()
    }

    func adjust(_ monitor: Monitor, _ value: Float) {
        let id = monitor.id
        if monitor.brightness != nil {
            if writeLight?(id, value) != 0 {
                error = "Could not adjust brightness."
                refresh()
            }
            return
        }
        guard let screen = NSScreen.screens.first(where: { $0.displayID == id }) else { return }
        dim[id] = value
        if value >= 1 {
            shades.removeValue(forKey: id)?.orderOut(nil)
            return
        }
        if shades[id] == nil {
            let window = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
            window.backgroundColor = .black
            window.ignoresMouseEvents = true
            window.level = .screenSaver
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            window.sharingType = .none
            window.alphaValue = 0
            window.orderFrontRegardless()
            shades[id] = window
        }
        shades[id]?.alphaValue = CGFloat(1 - value)
    }
}
