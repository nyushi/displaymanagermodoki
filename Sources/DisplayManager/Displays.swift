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

private struct ModeIdentity: Equatable {
    let id: Int32
    let width: Int
    let height: Int
    let pixelWidth: Int
    let pixelHeight: Int
    let refreshRate: Double

    init(_ mode: CGDisplayMode) {
        id = mode.ioDisplayModeID
        width = mode.width
        height = mode.height
        pixelWidth = mode.pixelWidth
        pixelHeight = mode.pixelHeight
        refreshRate = mode.refreshRate
    }
}

struct Monitor: Identifiable, Equatable {
    let id: ID
    let name: String
    let active: Bool
    let main: Bool
    let current: CGDisplayMode?
    let modes: [CGDisplayMode]
    let brightness: Float?
    private let currentIdentity: ModeIdentity?
    private let modeIdentities: [ModeIdentity]

    static func == (lhs: Monitor, rhs: Monitor) -> Bool {
        lhs.id == rhs.id && lhs.name == rhs.name && lhs.active == rhs.active &&
        lhs.main == rhs.main && lhs.brightness == rhs.brightness &&
        lhs.currentIdentity == rhs.currentIdentity && lhs.modeIdentities == rhs.modeIdentities
    }

    init(_ id: ID, screens: [ID: NSScreen], includeModes: Bool) {
        self.id = id
        let key = "name.\(CGDisplayVendorNumber(id)).\(CGDisplayModelNumber(id))"
        if let screen = screens[id] {
            name = screen.localizedName
            if UserDefaults.standard.string(forKey: key) != name {
                UserDefaults.standard.set(name, forKey: key)
            }
        } else {
            name = UserDefaults.standard.string(forKey: key) ?? (key == "name.9699.36928" ? "27M2V" : "Display")
        }
        active = CGDisplayIsActive(id) != 0
        main = CGDisplayIsMain(id) != 0
        current = active && includeModes ? CGDisplayCopyDisplayMode(id) : nil
        let options = [kCGDisplayShowDuplicateLowResolutionModes as String: true] as CFDictionary
        let all = active && includeModes ? CGDisplayCopyAllDisplayModes(id, options) as? [CGDisplayMode] ?? [] : []
        var seen = Set<String>()
        modes = all.filter { $0.isUsableForDesktopGUI() && seen.insert($0.label).inserted }
            .sorted { ($0.width, $0.height, $0.pixelWidth, $0.refreshRate) > ($1.width, $1.height, $1.pixelWidth, $1.refreshRate) }
        currentIdentity = current.map(ModeIdentity.init)
        modeIdentities = modes.map(ModeIdentity.init)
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
    private let refreshCoalescer = RefreshCoalescer()
    private var panelVisible = false

    init() {
        // Keep dimming windows aligned even while the popover is closed.
        observer = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            // NotificationCenter delivers this callback on OperationQueue.main.
            MainActor.assumeIsolated { self?.requestRefresh() }
        }
    }

    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }

    private func requestRefresh() {
        refreshCoalescer.schedule { [weak self] in self?.refresh() }
    }

    func setPanelVisible(_ visible: Bool) {
        panelVisible = visible
        if visible { refresh() }
    }

    @discardableResult
    func refresh(includeModes: Bool? = nil) -> [Monitor] {
        refreshCoalescer.cancel()
        var ids = [ID](repeating: 0, count: 64)
        var count: UInt32 = 0
        if list?(64, &ids, &count) != .success {
            supported = false
            guard CGGetOnlineDisplayList(64, &ids, &count) == .success else {
                error = "Could not detect displays."
                if !monitors.isEmpty { monitors = [] }
                return []
            }
        }
        let screens = NSScreen.screens.reduce(into: [ID: NSScreen]()) { result, screen in
            if let id = screen.displayID { result[id] = screen }
        }
        let loadModes = includeModes ?? panelVisible
        let next = ids.prefix(Int(count)).map { Monitor($0, screens: screens, includeModes: loadModes) }
        if monitors != next { monitors = next }
        let eligible = Set(next.filter { $0.active && $0.brightness == nil && screens[$0.id] != nil }.map(\.id))
        let retained = DimmingPolicy.retained(dim, eligible: eligible)
        if dim != retained { dim = retained }
        for id in Array(shades.keys) {
            if let screen = screens[id], retained[id] != nil, let shade = shades[id] {
                if shade.frame != screen.frame { shade.setFrame(screen.frame, display: true) }
            } else {
                closeShade(id)
            }
        }
        return next
    }

    func toggle(_ monitor: Monitor) {
        let fresh = refresh()
        guard supported, let enable, fresh.contains(where: { $0.id == monitor.id && $0.active == monitor.active }),
              !monitor.active || fresh.filter(\.active).count > 1 else {
            error = "Display configuration changed. The last active display cannot be turned off."
            return
        }
        configure { enable($0, monitor.id, !monitor.active) }
    }

    func selectMode(_ monitor: Monitor, _ mode: CGDisplayMode) {
        // A display may have changed since the panel rendered. Resolve the choice
        // against a new snapshot even if its published representation is identical.
        let fresh = refresh(includeModes: true)
        guard let current = fresh.first(where: { $0.id == monitor.id && $0.active }),
              let chosen = current.modes.first(where: { ModeIdentity($0) == ModeIdentity(mode) }) else {
            error = "Display configuration changed. Select the resolution again."
            return
        }
        configure { CGConfigureDisplayWithDisplayMode($0, current.id, chosen, nil) }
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

    private func closeShade(_ id: ID) {
        guard let window = shades.removeValue(forKey: id) else { return }
        window.orderOut(nil)
        window.close()
    }

    func adjust(_ monitor: Monitor, _ value: Float) {
        let id = monitor.id
        if monitor.brightness != nil {
            if writeLight?(id, value) != 0 {
                if error != "Could not adjust brightness." { error = "Could not adjust brightness." }
                requestRefresh()
            }
            return
        }
        guard let screen = NSScreen.screens.first(where: { $0.displayID == id }) else { return }
        let retained = DimmingPolicy.value(value)
        if dim[id] != retained { dim[id] = retained }
        guard retained != nil else {
            closeShade(id)
            return
        }
        if shades[id] == nil {
            let window = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.backgroundColor = .black
            window.ignoresMouseEvents = true
            window.level = .screenSaver
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            window.sharingType = .none
            window.alphaValue = 0
            window.orderFrontRegardless()
            shades[id] = window
        }
        if let shade = shades[id], shade.alphaValue != CGFloat(1 - value) {
            shade.alphaValue = CGFloat(1 - value)
        }
    }
}
