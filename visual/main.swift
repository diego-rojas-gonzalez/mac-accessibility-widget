import SwiftUI
import AppKit
import IOKit

struct MTTouch {
    var frame: Int32 = 0; var timestamp: Double = 0
    var id: Int32 = 0, state: Int32 = 0, finger: Int32 = 0, hand: Int32 = 0
    var x: Float = 0, y: Float = 0, vx: Float = 0, vy: Float = 0
    var size: Float = 0; var z1: Int32 = 0
    var angle: Float = 0, major: Float = 0, minor: Float = 0
    var ax: Float = 0, ay: Float = 0, avx: Float = 0, avy: Float = 0
    var z2: Int32 = 0, z3: Int32 = 0; var density: Float = 0
}
typealias MTCallback = @convention(c) (UnsafeMutableRawPointer?, UnsafeMutableRawPointer?, Int32, Double, Int32) -> Int32

struct Finger { var x: Double, y: Double, vx: Double, vy: Double }

let onContacts: MTCallback = { _, data, n, _, _ in
    var out: [Finger] = []
    if let data, n > 0 {
        let t = data.assumingMemoryBound(to: MTTouch.self)
        for i in 0..<Int(n) where t[i].state == 4 {
            out.append(Finger(x: Double(t[i].x), y: Double(t[i].y), vx: Double(t[i].vx), vy: Double(t[i].vy)))
        }
    }
    DispatchQueue.main.async { Model.shared.contacts(out) }
    return 0
}

enum Touches {
    private static var known = Set<UInt64>()
    private static var kept: [CFArray] = []
    static func scan() -> Int {
        guard let h = dlopen("/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport", RTLD_NOW),
              let l = dlsym(h, "MTDeviceCreateList"), let b = dlsym(h, "MTDeviceIsBuiltIn"),
              let g = dlsym(h, "MTDeviceGetFamilyID"), let v = dlsym(h, "MTDeviceGetService"),
              let r = dlsym(h, "MTRegisterContactFrameCallback"), let s = dlsym(h, "MTDeviceStart") else { return 0 }
        let list = unsafeBitCast(l, to: (@convention(c) () -> Unmanaged<CFArray>?).self)
        let builtIn = unsafeBitCast(b, to: (@convention(c) (UnsafeRawPointer) -> Bool).self)
        let family = unsafeBitCast(g, to: (@convention(c) (UnsafeRawPointer, UnsafeMutablePointer<Int32>) -> Int32).self)
        let service = unsafeBitCast(v, to: (@convention(c) (UnsafeRawPointer) -> io_service_t).self)
        let register = unsafeBitCast(r, to: (@convention(c) (UnsafeRawPointer, MTCallback) -> Void).self)
        let begin = unsafeBitCast(s, to: (@convention(c) (UnsafeRawPointer, Int32) -> Int32).self)
        guard let arr = list()?.takeRetainedValue() else { return 0 }
        var found = 0, isNew = false
        for i in 0..<CFArrayGetCount(arr) {
            guard let d = CFArrayGetValueAtIndex(arr, i), !builtIn(d) else { continue }
            var f: Int32 = 0; _ = family(d, &f)
            if f == 0x70 { continue }
            found += 1
            var id: UInt64 = 0; IORegistryEntryGetRegistryEntryID(service(d), &id)
            guard known.insert(id).inserted else { continue }
            isNew = true
            register(d, onContacts); _ = begin(d, 0)
        }
        if isNew { kept.append(arr) }
        return found
    }
}

enum Dir: Int, CaseIterable {
    case right, upRight, up, upLeft, left, downLeft, down, downRight
    var angle: Double { Double(rawValue) * .pi / 4 }
    var name: String { [tr("right"), tr("up and right"), tr("up"), tr("up and left"), tr("left"),
                        tr("down and left"), tr("down"), tr("down and right")][rawValue] }
    var icon: String { ["arrow.right", "arrow.up.right", "arrow.up", "arrow.up.left", "arrow.left",
                        "arrow.down.left", "arrow.down", "arrow.down.right"][rawValue] }
    static func from(_ x: Double, _ y: Double) -> Dir {
        let k = Int((atan2(y, x) / (.pi / 4)).rounded())
        return Dir(rawValue: (k + 8) % 8)!
    }
}

/// Chosen in the window and shared with the engine. English is in the code; the others live in <code>.lproj.
enum Language: String, CaseIterable, Identifiable {
    case en, es
    static var current = Language.en
    var id: String { rawValue }
    var name: String { Locale(identifier: rawValue).localizedString(forLanguageCode: rawValue)?.capitalized ?? rawValue }
    var strings: Bundle? { Bundle.main.path(forResource: rawValue, ofType: "lproj").flatMap(Bundle.init(path:)) }
}

func tr(_ key: String, _ args: CVarArg...) -> String {
    let s = Language.current.strings?.localizedString(forKey: key, value: key, table: nil) ?? key
    return args.isEmpty ? s : String(format: s, arguments: args)
}

final class Model: ObservableObject {
    static let shared = Model()
    static let engineID = "local.trackpadinverter"
    @Published var rotated = true
    @Published private(set) var language = Language.current
    private var turned = false
    /// The trackpad cannot turn its own surface, so the engine corrects the cursor and needs the permission.
    @Published var needsAccessibility = false
    @Published var live: Dir?
    @Published var tilt = 0.0
    @Published var hinting = false
    private var lastUse = CACurrentMediaTime(), lastHint = 0.0
    private var touches = 0, saved = 0, ticks = 0
    @Published var fingers: [Finger] = []
    @Published var pressed = false
    @Published var engineOn = false
    @Published var connected = false
    @Published var scoreX = 0.0
    @Published var scoreY = 0.0
    private var sx = 0.0, sy = 0.0, lastMove = 0.0
    private var mark: (t: Double, f: Finger, p: NSPoint)?

    var engines: [NSRunningApplication] { NSRunningApplication.runningApplications(withBundleIdentifier: Self.engineID) }

    func load() {
        CFPreferencesAppSynchronize(Self.engineID as CFString)
        readEngine()
        let code = CFPreferencesCopyAppValue("language" as CFString, Self.engineID as CFString) as? String
        Language.current = code.flatMap(Language.init(rawValue:)) ?? .en
        language = Language.current
    }

    private func readEngine() {
        func flag(_ key: String) -> Bool { CFPreferencesCopyAppValue(key as CFString, Self.engineID as CFString) as? Bool ?? false }
        turned = flag("turned")
        // The mode can also change from the terminal.
        let r = CFPreferencesCopyAppValue("inverted" as CFString, Self.engineID as CFString) as? Bool ?? true
        if r != rotated { withAnimation(.easeInOut(duration: 0.7)) { rotated = r }; resetScores() }
        let n = flag("needsAccessibility")
        if n != needsAccessibility { needsAccessibility = n }
    }

    func setLanguage(_ l: Language) {
        CFPreferencesSetAppValue("language" as CFString, l.rawValue as CFString, Self.engineID as CFString)
        CFPreferencesAppSynchronize(Self.engineID as CFString)
        Language.current = l
        language = l
    }

    func start() {
        load()
        connected = Touches.scan() > 0
        engineOn = !engines.isEmpty
        if !engineOn && installedEngine != nil { launchEngine(tries: 0) }
        Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in self?.tick() }
    }

    private func tick() {
        CFPreferencesAppSynchronize(Self.engineID as CFString)
        readEngine()
        let on = !engines.isEmpty
        if on != engineOn { engineOn = on; resetScores() }
        ticks += 1
        if ticks % 4 == 0 {
            let c = Touches.scan() > 0
            if c != connected {
                withAnimation { connected = c }
                fingers = []; live = nil; hinting = false; lastUse = CACurrentMediaTime(); resetScores()
            }
        }
        if touches != saved { saved = touches; UserDefaults.standard.set("readings \(touches), fingers \(fingers.count), direction \(live.map { "\($0)" } ?? "none")", forKey: "measurement") }
        let now = CACurrentMediaTime()
        if connected, now - lastUse > 8, now - lastHint > 20, windowVisible() { hint() }
        if live != nil, CACurrentMediaTime() - lastMove > 1.2 { live = nil }
    }

    private func hint() {
        lastHint = CACurrentMediaTime()
        withAnimation { hinting = true }
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            withAnimation(.easeInOut(duration: 0.7)) { tilt = 28 }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                withAnimation(.spring(response: 0.7, dampingFraction: 0.45)) { self.tilt = 0 }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { withAnimation { self.hinting = false } }
    }
    private func used() {
        lastUse = CACurrentMediaTime()
        if hinting { hinting = false }
    }

    /// The drawing turns with the trackpad, so it needs the touches as the surface sees them.
    static func onSurface(_ f: [Finger], turned: Bool) -> [Finger] {
        turned ? f.map { Finger(x: 1 - $0.x, y: 1 - $0.y, vx: -$0.vx, vy: -$0.vy) } : f
    }

    func contacts(_ raw: [Finger]) {
        let f = Self.onSurface(raw, turned: turned)
        if f.isEmpty && fingers.isEmpty { return }
        used()
        let down = NSEvent.pressedMouseButtons & 1 == 1
        if down != pressed { pressed = down }
        measure(f)
        fingers = f
        touches += 1
        guard !f.isEmpty else { sx = 0; sy = 0; live = nil; return }
        let s = rotated ? -1.0 : 1.0, n = Double(f.count)
        sx = sx * 0.7 + 0.3 * s * f.map(\.vx).reduce(0, +) / n
        sy = sy * 0.7 + 0.3 * s * f.map(\.vy).reduce(0, +) / n
        if hypot(sx, sy) > 0.15 { live = Dir.from(sx, sy); lastMove = CACurrentMediaTime() }
    }

    private func measure(_ f: [Finger]) {
        guard f.count == 1, engineOn, !pressed else { mark = nil; return }
        let now = CACurrentMediaTime(), p = NSEvent.mouseLocation
        guard let m = mark else { mark = (now, f[0], p); return }
        guard now - m.t >= 0.12 else { return }
        mark = (now, f[0], p)
        let s = rotated ? -1.0 : 1.0
        scoreX = Self.update(scoreX, finger: s * (f[0].x - m.f.x), cursor: p.x - m.p.x)
        scoreY = Self.update(scoreY, finger: s * (f[0].y - m.f.y), cursor: p.y - m.p.y)
    }
    static func update(_ score: Double, finger: Double, cursor: Double) -> Double {
        guard abs(finger) > 0.012, abs(cursor) > 4 else { return score }
        return score * 0.8 + (finger * cursor > 0 ? 0.2 : -0.2)
    }
    private func resetScores() { scoreX = 0; scoreY = 0; mark = nil }

    func toggle() {
        used(); tilt = 0
        rotated.toggle()
        CFPreferencesSetAppValue("inverted" as CFString, rotated as CFBoolean, Self.engineID as CFString)
        CFPreferencesAppSynchronize(Self.engineID as CFString)
        resetScores()
        if engines.isEmpty { launchEngine(tries: 0); return }
        DistributedNotificationCenter.default().postNotificationName(
            Notification.Name(Self.engineID + ".changed"), object: nil, userInfo: nil, deliverImmediately: true)
    }

    func restartEngine() {
        resetScores()
        engines.forEach { $0.terminate() }
        launchEngine(tries: 20)
    }

    /// install.sh puts the engine inside this app.
    var installedEngine: URL? {
        let u = Bundle.main.bundleURL.appendingPathComponent("Contents/Library/LoginItems/TrackpadInverter.app")
        return FileManager.default.fileExists(atPath: u.path) ? u : nil
    }

    func launchEngine(tries: Int) {
        if !engines.isEmpty && tries > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { self.launchEngine(tries: tries - 1) }
            return
        }
        let url = installedEngine ?? Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("TrackpadInverter.app")
        let c = NSWorkspace.OpenConfiguration(); c.activates = false
        NSWorkspace.shared.openApplication(at: url, configuration: c)
    }

    func openAccessibility() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }
}

struct Monitor: Identifiable, Equatable {
    let id: CGDirectDisplayID
    var name: String
    var frame: CGRect
    var inches: Double
    var main: Bool
    var size: Double { inches > 0 ? inches : hypot(frame.width, frame.height) / 100 }
}

enum Layout: CaseIterable, Identifiable {
    case below, left, right
    var id: Self { self }
    var title: String { switch self {
        case .below: tr("Small one below")
        case .left: tr("Small one left")
        case .right: tr("Small one right") } }

    func apply(to list: [Monitor]) -> [Monitor] {
        var out = list.sorted { ($0.size, $0.id) < ($1.size, $1.id) }
        if self != .left { out.reverse() }
        var at = 0.0
        let widest = out.map(\.frame.width).max() ?? 0
        for i in out.indices {
            let f = out[i].frame
            if self == .below {
                out[i].frame.origin = CGPoint(x: ((widest - f.width) / 2).rounded(), y: at); at += f.height
            } else {
                out[i].frame.origin = CGPoint(x: at, y: -f.height); at += f.width
            }
        }
        return anchored(out)
    }
}

func anchored(_ list: [Monitor]) -> [Monitor] {
    guard let o = list.first(where: \.main)?.frame.origin else { return list }
    return list.map { m in var m = m; m.frame = m.frame.offsetBy(dx: -o.x, dy: -o.y); return m }
}

func snapped(_ id: CGDirectDisplayID, to drop: CGPoint, in list: [Monitor]) -> CGRect? {
    guard let me = list.first(where: { $0.id == id })?.frame else { return nil }
    let others = list.filter { $0.id != id }.map(\.frame)
    func slide(_ v: Double, _ len: Double, _ lo: Double, _ hi: Double) -> Double {
        let marks = [lo, hi - len, ((lo + hi - len) / 2).rounded()]
        if let m = marks.min(by: { abs($0 - v) < abs($1 - v) }), abs(m - v) < 90 { return m }
        return min(max(v, lo - len + 100), hi - 100).rounded()
    }
    var best: (CGRect, CGFloat)?
    for o in others {
        let y = slide(drop.y, me.height, o.minY, o.maxY), x = slide(drop.x, me.width, o.minX, o.maxX)
        for q in [CGPoint(x: o.maxX, y: y), CGPoint(x: o.minX - me.width, y: y),
                  CGPoint(x: x, y: o.maxY), CGPoint(x: x, y: o.minY - me.height)] {
            let f = CGRect(origin: q, size: me.size)
            if others.contains(where: { let c = $0.intersection(f); return !c.isNull && c.width > 0 && c.height > 0 }) { continue }
            let dist = hypot(q.x - drop.x, q.y - drop.y)
            if dist < (best?.1 ?? .infinity) { best = (f, dist) }
        }
    }
    return best?.0
}

struct Preview: Equatable { var layout: Layout?; var list: [Monitor]; var title: String { layout?.title ?? "Default" } }

func windowVisible() -> Bool { NSApp.windows.contains { $0.occlusionState.contains(.visible) && $0.canBecomeKey } }

final class Monitors: ObservableObject {
    static let shared = Monitors()
    @Published var list: [Monitor] = []
    @Published var layout: Layout?
    @Published var error: String?
    @Published var peek: Preview?
    private var lastUse = CACurrentMediaTime(), queue: [Preview] = []
    private var custom: [Monitor]?

    func start() {
        refresh()
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil,
                                               queue: .main) { [weak self] _ in self?.refresh() }
        Timer.scheduledTimer(withTimeInterval: 1.6, repeats: true) { [weak self] _ in self?.demo() }
    }

    func upcoming() -> [Preview] {
        var out: [Preview] = [], l = layout
        for _ in 0...Layout.allCases.count {
            l = Self.next(after: l, hasCustom: custom != nil)
            if l == layout { break }
            if let to = l?.apply(to: list) ?? custom, !Self.same(to, list) { out.append(Preview(layout: l, list: to)) }
        }
        return out
    }

    private func demo() {
        if peek == nil {
            guard list.count > 1, CACurrentMediaTime() - lastUse > 8, windowVisible() else { return }
            queue = upcoming()
        }
        let p = queue.isEmpty ? nil : queue.removeFirst()
        withAnimation(.easeInOut(duration: 0.35)) { peek = p }
        if p == nil { lastUse = CACurrentMediaTime() + 12 }
    }
    private func used() {
        lastUse = CACurrentMediaTime(); queue = []
        if peek != nil { withAnimation(.easeInOut(duration: 0.2)) { peek = nil } }
    }

    func refresh() {
        let now: [Monitor] = NSScreen.screens.compactMap { s in
            guard let id = s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID else { return nil }
            let mm = CGDisplayScreenSize(id)
            return Monitor(id: id, name: CGDisplayIsBuiltin(id) != 0 ? "MacBook" : s.localizedName, frame: CGDisplayBounds(id),
                           inches: hypot(mm.width, mm.height) / 25.4, main: CGDisplayIsMain(id) != 0)
        }
        if Set(now.map(\.id)) != Set(list.map(\.id)) {
            custom = nil
            layout = Layout.allCases.first { Self.same($0.apply(to: now), now) }
        } else if let l = layout, !Self.same(l.apply(to: now), now) {
            layout = nil
        }
        if !Self.same(list, now) || list.count != now.count { used() }
        withAnimation { list = now }
        if layout == nil { custom = now }
    }

    static func same(_ a: [Monitor], _ b: [Monitor]) -> Bool {
        let at = Dictionary(uniqueKeysWithValues: a.map { ($0.id, $0.frame.origin) })
        return b.allSatisfy { m in at[m.id].map { hypot($0.x - m.frame.minX, $0.y - m.frame.minY) < 3 } ?? false }
    }

    static func next(after l: Layout?, hasCustom: Bool) -> Layout? {
        guard let l else { return Layout.allCases.first }
        let i = Layout.allCases.firstIndex(of: l)! + 1
        return i < Layout.allCases.count ? Layout.allCases[i] : hasCustom ? nil : Layout.allCases.first
    }
    func cycle() {
        let n = peek ?? upcoming().first
        used()
        if let n, move(n.list) { layout = n.layout }
    }

    func touch() { used(); layout = nil; custom = list }

    func drop(_ id: CGDirectDisplayID, at p: CGPoint) {
        used()
        guard let f = snapped(id, to: p, in: list) else { return }
        let to = anchored(list.map { m in var m = m; if m.id == id { m.frame = f }; return m })
        if move(to) { layout = nil; custom = to }
    }

    private func move(_ to: [Monitor]) -> Bool {
        var c: CGDisplayConfigRef?
        error = nil
        guard CGBeginDisplayConfiguration(&c) == .success else { error = tr("macOS cannot change the monitors right now."); return false }
        for m in to where CGConfigureDisplayOrigin(c, m.id, Int32(m.frame.minX), Int32(m.frame.minY)) != .success {
            CGCancelDisplayConfiguration(c); error = tr("Could not move %@.", m.name); return false
        }
        guard CGCompleteDisplayConfiguration(c, .permanently) == .success else { error = tr("macOS rejected the arrangement."); return false }
        withAnimation(.easeInOut(duration: 0.3)) { list = to }
        return true
    }
}

struct MapScale {
    let all: CGRect, k: CGFloat, size: CGSize
    init(_ list: [Monitor], _ size: CGSize, fill: CGFloat) {
        all = list.map(\.frame).reduce(CGRect.null) { $0.union($1) }
        self.size = size
        k = all.isNull ? 1 : fill * min(size.width / all.width, size.height / all.height)
    }
    func center(_ f: CGRect) -> CGPoint {
        CGPoint(x: (f.midX - all.midX) * k + size.width / 2, y: (f.midY - all.midY) * k + size.height / 2)
    }
    func box(_ f: CGRect) -> CGSize { CGSize(width: max(f.width * k - 2, 1), height: max(f.height * k - 2, 1)) }
}

struct MonitorMap: View {
    var list: [Monitor]
    var body: some View {
        GeometryReader { g in
            let s = MapScale(list, g.size, fill: 1)
            ForEach(list) { m in
                let b = s.box(m.frame)
                MonitorBox(m: m, names: false).frame(width: b.width, height: b.height).position(s.center(m.frame))
            }
        }
    }
}

struct MonitorEditor: View {
    @ObservedObject var d: Monitors
    @State private var held: CGDirectDisplayID?
    @State private var offset = CGSize.zero

    func target(_ m: Monitor, _ k: CGFloat) -> CGPoint {
        CGPoint(x: m.frame.minX + offset.width / k, y: m.frame.minY + offset.height / k)
    }

    var body: some View {
        GeometryReader { g in
            let s = MapScale(d.list, g.size, fill: 0.66)
            ZStack {
                RoundedRectangle(cornerRadius: 10).fill(Color.gray.opacity(0.08))
                if let m = d.list.first(where: { $0.id == held }), let f = snapped(m.id, to: target(m, s.k), in: d.list) {
                    let b = s.box(f)
                    RoundedRectangle(cornerRadius: 5).strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                        .frame(width: b.width, height: b.height).position(s.center(f))
                }
                ForEach(d.list) { m in box(m, s) }
            }
            .clipShape(RoundedRectangle(cornerRadius: 10))
        }
    }

    func box(_ m: Monitor, _ s: MapScale) -> some View {
        let b = s.box(m.frame), c = s.center(m.frame), on = held == m.id
        return MonitorBox(m: m, names: true)
            .frame(width: b.width, height: b.height)
            .contentShape(Rectangle())
            .shadow(color: .black.opacity(on ? 0.35 : 0), radius: 6)
            .opacity(on ? 0.85 : 1)
            .position(x: c.x + (on ? offset.width : 0), y: c.y + (on ? offset.height : 0))
            .zIndex(on ? 1 : 0)
            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .global)
                .onChanged { v in
                    guard hypot(v.translation.width, v.translation.height) > 3 || held != nil else { return }
                    held = m.id; offset = v.translation
                }
                .onEnded { _ in
                    let p = target(m, s.k), moved = held != nil
                    held = nil; offset = .zero
                    if moved { d.drop(m.id, at: p) } else { d.touch() }
                })
            .help(tr("Drag to change the arrangement"))
    }
}

/// A section of the window that folds when its title is clicked. It remembers how it was left.
struct Fold<Content: View>: View {
    var title: String
    @AppStorage var open: Bool
    @ViewBuilder var content: () -> Content

    init(_ title: String, key: String, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        _open = AppStorage(wrappedValue: true, key)
        self.content = content
    }

    var body: some View {
        VStack(spacing: 10) {
            Button { open.toggle() } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.secondary)
                        .rotationEffect(.degrees(open ? 90 : 0)).frame(width: 12)
                    Text(title).font(.headline)
                    Spacer()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(open ? tr("Click to collapse") : tr("Click to expand"))
            .accessibilityLabel(Text(title))
            .accessibilityValue(Text(open ? tr("Expanded") : tr("Collapsed")))
            if open { content() }
        }
    }
}

struct MonitorsView: View {
    @ObservedObject var d: Monitors
    var body: some View {
        VStack(spacing: 8) {
            if d.list.count < 2 {
                Label(tr("Connect another monitor to arrange them"), systemImage: "display.2")
                    .font(.callout).foregroundStyle(.secondary).frame(height: 60)
            } else {
                HStack(spacing: 12) {
                    MonitorEditor(d: d)
                    Button { d.cycle() } label: {
                        VStack(spacing: 8) {
                            MonitorMap(list: d.list).frame(width: 96, height: d.peek == nil ? 72 : 46)
                            Text(d.layout?.title ?? "Default").font(d.peek == nil ? .callout.bold() : .caption.bold())
                                .multilineTextAlignment(.center).lineLimit(2).frame(height: d.peek == nil ? 34 : 14).minimumScaleFactor(0.7)
                            if let p = d.peek {
                                HStack(spacing: 6) {
                                    Image(systemName: "hand.tap.fill").foregroundStyle(Color.accentColor)
                                    MonitorMap(list: p.list).frame(width: 78, height: 34).opacity(0.75)
                                }
                                .padding(.vertical, 5).frame(maxWidth: .infinity)
                                .background(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.accentColor.opacity(0.6), style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
                                .id(p.title).transition(.opacity)
                                Text(tr("Click: %@", p.title)).font(.caption2).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7)
                            }
                        }
                        .padding(8).frame(width: 140).frame(maxHeight: .infinity)
                        .background(RoundedRectangle(cornerRadius: 10).fill(Color.accentColor.opacity(0.12)))
                        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.accentColor, lineWidth: 1.5))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(tr("Click for the next layout"))
                    .accessibilityLabel(Text(tr("Layout: %@. Press to change.", d.layout?.title ?? "Default")))
                }
                .frame(height: 170)
            }
            if let e = d.error { Text(e).font(.callout).foregroundStyle(.red) }
        }
    }
}

struct MonitorBox: View {
    var m: Monitor
    var names: Bool
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: names ? 5 : 2)
        let color: Color = m.main ? .accentColor : .gray
        ZStack {
            shape.fill(color.opacity(0.28))
            shape.strokeBorder(color, lineWidth: names ? 1.5 : 1)
            if names {
                VStack(spacing: 0) {
                    Text(m.name).font(.caption.bold()).lineLimit(1).minimumScaleFactor(0.6)
                    if m.inches > 0 { Text("\(Int(m.inches.rounded()))″").font(.caption2).foregroundStyle(.secondary) }
                }
                .padding(2)
            }
        }
    }
}

struct PadView: View, Animatable {
    var angle: Double
    var dir: Dir?
    var fingers: [Finger]
    var animatableData: Double { get { angle } set { angle = newValue } }

    let w = 80.0, d = 57.5, thin = 5.0, thick = 20.0
    func top(_ y: Double) -> Double { thin + (thick - thin) * (y + d) / (2 * d) }

    var body: some View {
        Canvas { ctx, size in
            let k = min(size.width / 215, size.height / 185)
            let a = angle * .pi / 180
            func P(_ x: Double, _ y: Double, _ z: Double) -> CGPoint {
                let X = x * cos(a) - y * sin(a), Y = x * sin(a) + y * cos(a)
                let s = k * 330 / (330 + Y * 0.7)
                return CGPoint(x: size.width / 2 + X * s, y: size.height * 0.47 - (Y * 0.72 + z * 0.8) * s)
            }
            func path(_ p: [CGPoint]) -> Path { var q = Path(); q.addLines(p); q.closeSubpath(); return q }
            func visible(_ p: [CGPoint]) -> Bool {
                var s = 0.0
                for i in 0..<p.count { let q = p[(i + 1) % p.count]; s += p[i].x * q.y - q.x * p[i].y }
                return s < 0
            }
            var cable = Path(); cable.move(to: P(0, d, thick / 2)); cable.addLine(to: P(0, d + 30, 0))
            let usbFront = cos(a) < 0
            func drawCable(_ c: GraphicsContext) { c.stroke(cable, with: .color(.orange), style: StrokeStyle(lineWidth: 3.5 * k / 2, lineCap: .round)) }

            var shadow = ctx
            shadow.addFilter(.blur(radius: 9))
            shadow.fill(path([P(-w, -d, -6), P(w, -d, -6), P(w, d, -6), P(-w, d, -6)]), with: .color(.black.opacity(0.35)))
            if !usbFront { drawCable(ctx) }

            let sides: [([CGPoint], Double)] = [
                ([P(-w, -d, 0), P(w, -d, 0), P(w, -d, thin), P(-w, -d, thin)], 0.70),
                ([P(w, d, 0), P(-w, d, 0), P(-w, d, thick), P(w, d, thick)], 0.62),
                ([P(w, -d, 0), P(w, d, 0), P(w, d, thick), P(w, -d, thin)], 0.55),
                ([P(-w, d, 0), P(-w, -d, 0), P(-w, -d, thin), P(-w, d, thick)], 0.55)]
            for (p, g) in sides where visible(p) {
                ctx.fill(path(p), with: .color(Color(white: g)))
                ctx.stroke(path(p), with: .color(Color(white: g - 0.15)), lineWidth: 1)
            }
            if usbFront {
                ctx.fill(path([P(9, d, 7), P(-9, d, 7), P(-9, d, 13), P(9, d, 13)]), with: .color(.black.opacity(0.85)))
                drawCable(ctx)
            }
            let face = path([P(-w, -d, thin), P(w, -d, thin), P(w, d, thick), P(-w, d, thick)])
            ctx.fill(face, with: .linearGradient(Gradient(colors: [Color(white: 0.97), Color(white: 0.86)]),
                                                 startPoint: P(0, d, thick), endPoint: P(0, -d, thin)))
            ctx.stroke(face, with: .color(Color(white: 0.6)), lineWidth: 1)
            var edge = Path(); edge.move(to: P(-w + 5, d - 4, top(d - 4))); edge.addLine(to: P(w - 5, d - 4, top(d - 4)))
            ctx.stroke(edge, with: .color(.orange), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))

            if let dir {
            let t = dir.angle - a
            func S(_ f: Double, _ s: Double) -> CGPoint {
                let x = f * cos(t) - s * sin(t), y = f * sin(t) + s * cos(t)
                return P(x, y, top(y))
            }
            ctx.fill(path([S(-34, 5), S(10, 5), S(10, 15), S(38, 0), S(10, -15), S(10, -5), S(-34, -5)]),
                     with: .color(.green))
            }
            for f in fingers {
                let x = (f.x - 0.5) * 2 * w, y = (f.y - 0.5) * 2 * d, c = P(x, y, top(y)), r = 7 * k
                let e = Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r * 0.72, width: 2 * r, height: 1.44 * r))
                ctx.fill(e, with: .color(.pink.opacity(0.75)))
                ctx.stroke(e, with: .color(.white), lineWidth: 1.5)
            }
        }
    }
}

struct ContentView: View {
    @ObservedObject var m: Model
    @ObservedObject var d: Monitors

    var action: String {
        guard let d = m.live, !m.fingers.isEmpty else { return "—" }
        if m.pressed { return tr("Drag") }
        if m.fingers.count == 1 { return tr("Move cursor") }
        if m.fingers.count == 2 { return tr("Scroll") }
        if d.rawValue % 2 == 1 { return tr("No diagonal gesture") }
        return d == .up ? "Mission Control" : d == .down ? tr("App Exposé") : tr("Switch desktop")
    }

    var reversed: Bool { m.scoreX < -0.5 && m.scoreY < -0.5 }

    var status: (String, Color, String) {
        if !m.engineOn { return ("xmark.circle.fill", .red, tr("The utility that inverts the cursor is not running.")) }
        if reversed { return ("exclamationmark.triangle.fill", .red, !m.rotated
            ? tr("The cursor is reversed. If the USB port faces you, click the trackpad.")
            : m.needsAccessibility
            ? tr("The cursor is reversed. Renew the permission: remove TrackpadInverter with “−” and add it with “+”.")
            : tr("The cursor is reversed: the trackpad did not turn. No permission is needed.")) }
        if m.scoreX > 0.5 || m.scoreY > 0.5 { return ("checkmark.circle.fill", .green, tr("Working: the cursor follows your finger.")) }
        return ("hand.point.up.left", .secondary, tr("Move a finger on the Magic Trackpad to check it."))
    }

    func change() { withAnimation(.easeInOut(duration: 0.7)) { m.toggle() } }

    func datum(_ name: String, _ value: String) -> some View {
        VStack(spacing: 2) {
            Text(name).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.headline).lineLimit(1).minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    var body: some View {
        VStack(spacing: 10) {
            Fold(tr("Monitors"), key: "showMonitors") { MonitorsView(d: d) }
            if m.connected {
                Divider()
                Fold("Magic Trackpad", key: "showTrackpad") { trackpad }
            }
        }
        .frame(width: 500)
        .padding(20)
        .id(m.language)
    }

    var trackpad: some View {
        VStack(spacing: 10) {
            Text(m.live.map { tr("Moving %@", $0.name) } ?? (m.rotated ? tr("Inverted") : "Normal")).font(.title2.bold())
            Group {
                if m.hinting {
                    Label(tr("Click the trackpad to rotate it"), systemImage: "hand.tap.fill").foregroundStyle(Color.accentColor)
                } else {
                    Text(m.rotated ? tr("Inverted: USB towards you") : tr("Normal: USB away from you")).foregroundStyle(.secondary)
                }
            }
            .font(.callout).frame(height: 20)
            PadView(angle: (m.rotated ? 180 : 0) + m.tilt, dir: m.live, fingers: m.fingers)
                .frame(width: 460, height: 350)
                .contentShape(Rectangle())
                .onTapGesture { change() }
                .help(tr("Click to switch to %@", m.rotated ? "Normal" : tr("Inverted")))
                .accessibilityElement()
                .accessibilityLabel(Text(tr("Trackpad position: %@. Press to change.", m.rotated ? tr("inverted") : "normal")))
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { change() }
            HStack {
                datum(tr("Direction"), m.live.map { $0.name.prefix(1).uppercased() + $0.name.dropFirst() } ?? "—")
                datum(tr("Fingers"), m.fingers.isEmpty ? "—" : "\(m.fingers.count)")
                datum(tr("Action"), action)
            }
            let s = status
            HStack(spacing: 8) {
                Image(systemName: s.0).foregroundStyle(s.1)
                Text(s.2).font(.callout).fixedSize(horizontal: false, vertical: true)
                if !m.engineOn { Button(tr("Open")) { m.launchEngine(tries: 0) } }
                else if m.rotated && reversed {
                    if m.needsAccessibility { Button(tr("Open Accessibility")) { m.openAccessibility() } }
                    else { Button(tr("Try again")) { m.restartEngine() } }
                }
            }
            .frame(height: 40)
        }
    }
}

struct LanguagePicker: View {
    @ObservedObject var m: Model
    var changed: () -> Void
    var body: some View {
        Picker(tr("Language"), selection: Binding(get: { m.language }, set: { m.setLanguage($0); changed() })) {
            ForEach(Language.allCases) { Text($0.name).tag($0) }
        }
        .pickerStyle(.segmented).labelsHidden().controlSize(.small).fixedSize()
        .help(tr("Language"))
        .padding(.trailing, 10).frame(height: 28)
    }
}

final class Delegate: NSObject, NSApplicationDelegate {
    var window: NSWindow!
    func applicationDidFinishLaunching(_ n: Notification) {
        Model.shared.load()
        buildMenu()
        Monitors.shared.start()
        Model.shared.start()
        window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
        window.title = "Mac Accessibility Widget"
        window.contentViewController = NSHostingController(rootView: ContentView(m: Model.shared, d: Monitors.shared))
        window.acceptsMouseMovedEvents = true
        let bar = NSTitlebarAccessoryViewController()
        bar.layoutAttribute = .right
        bar.view = NSHostingView(rootView: LanguagePicker(m: Model.shared) { [weak self] in self?.buildMenu() })
        bar.view.setFrameSize(bar.view.fittingSize)
        window.addTitlebarAccessoryViewController(bar)
        window.center(); window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
    private func buildMenu() {
        let menu = NSMenu(), item = NSMenuItem(), sub = NSMenu()
        sub.addItem(withTitle: tr("Quit Mac Accessibility Widget"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.submenu = sub; menu.addItem(item); NSApp.mainMenu = menu
    }
    func applicationShouldHandleReopen(_ a: NSApplication, hasVisibleWindows: Bool) -> Bool {
        window.makeKeyAndOrderFront(nil); return true
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ a: NSApplication) -> Bool { true }
}

@MainActor func snapshot(_ dirPath: String) {
    let mac = Monitor(id: 1, name: "MacBook", frame: CGRect(x: 0, y: 0, width: 1512, height: 982), inches: 14.1, main: true)
    let big = Monitor(id: 2, name: "Mi 30 HFCW", frame: CGRect(x: -524, y: -1080, width: 2560, height: 1080), inches: 29.5, main: false)
    let cases: [(String, Bool, Dir?, [Finger])] = [
        ("normal", false, nil, []), ("hint", true, nil, []), ("disconnected", true, nil, []), ("collapsed", true, nil, []), ("reversed", true, nil, []), ("inverted", true, .upRight, [Finger(x: 0.2, y: 0.2, vx: 0, vy: 0)])]
    for (name, rot, live, f) in cases {
        // Overrides what the user left folded, without saving anything.
        UserDefaults.standard.setVolatileDomain(["showMonitors": name != "collapsed", "showTrackpad": name != "collapsed"],
                                                forName: UserDefaults.argumentDomain)
        let d = Monitors()
        d.list = name == "disconnected" ? [mac] : [mac, big]
        d.layout = name == "inverted" || name == "hint" ? .below : nil
        if name == "hint" { d.peek = d.upcoming().first }
        let m = Model(); m.rotated = rot; m.live = live; m.fingers = f; m.engineOn = true; m.connected = name != "disconnected"
        if name == "hint" { m.hinting = true; m.tilt = 28 }
        m.scoreX = f.isEmpty ? 0 : 1
        if name == "reversed" { m.scoreX = -1; m.scoreY = -1 }
        let r = ImageRenderer(content: ContentView(m: m, d: d).background(Color(nsColor: .windowBackgroundColor)))
        r.scale = 1
        if let c = r.cgImage, let d = NSBitmapImageRep(cgImage: c).representation(using: .png, properties: [:]) {
            try? d.write(to: URL(fileURLWithPath: dirPath + "/\(name).png"))
        }
    }
    precondition(MemoryLayout<MTTouch>.stride == 96)
    let chosen = Language.current
    Language.current = .en; precondition(tr("Moving %@", tr("up")) == "Moving up")
    Language.current = .es; precondition(tr("Moving %@", tr("up")) == "Te mueves hacia arriba")
    Language.current = chosen
    let back = Model.onSurface([Finger(x: 0.2, y: 0.3, vx: 1, vy: -2)], turned: true)[0]
    precondition(abs(back.x - 0.8) < 1e-9 && abs(back.y - 0.7) < 1e-9 && back.vx == -1 && back.vy == 2)
    precondition(Dir.from(1, 1) == .upRight && Dir.from(-1, 0) == .left && Dir.from(0, -1) == .down && Dir.from(-1, -0.01) == .left)
    var a = 0.0, b = 0.0
    for _ in 0..<5 { a = Model.update(a, finger: 0.05, cursor: 30); b = Model.update(b, finger: 0.05, cursor: -30) }
    func at(_ l: Layout, _ list: [Monitor]) -> [CGDirectDisplayID: CGRect] {
        Dictionary(uniqueKeysWithValues: l.apply(to: list).map { ($0.id, $0.frame) })
    }
    precondition(at(.below, [mac, big])[2]!.origin == CGPoint(x: -524, y: -1080))
    precondition(at(.left, [mac, big])[2]!.origin == CGPoint(x: 1512, y: -98))
    precondition(at(.right, [mac, big])[2]!.origin == CGPoint(x: -2560, y: -98))
    precondition(snapped(2, to: CGPoint(x: 1600, y: -120), in: [mac, big])!.origin == CGPoint(x: 1512, y: -98))
    precondition(snapped(2, to: CGPoint(x: 1600, y: -60), in: [mac, big])!.origin == CGPoint(x: 1512, y: -49))
    precondition(snapped(2, to: CGPoint(x: -480, y: -900), in: [mac, big])!.origin == CGPoint(x: -524, y: -1080))
    precondition(!snapped(2, to: CGPoint(x: 10, y: 10), in: [mac, big])!.insetBy(dx: 1, dy: 1).intersects(mac.frame))
    precondition(Monitors.next(after: nil, hasCustom: true) == .below && Monitors.next(after: .right, hasCustom: true) == nil)
    precondition(Monitors.next(after: .right, hasCustom: false) == .below)
    let demo = Monitors(); demo.list = Layout.below.apply(to: [mac, big]); demo.layout = .below
    precondition(demo.upcoming().map(\.layout) == [.left, .right])
    demo.touch()
    precondition(demo.upcoming().map(\.layout) == [.left, .right])
    demo.list = [mac, Monitor(id: 2, name: "B", frame: CGRect(x: -466, y: -1080, width: 2560, height: 1080), inches: 29.5, main: false)]
    demo.touch(); precondition(demo.upcoming().count == 3)
    let third = Monitor(id: 3, name: "C", frame: CGRect(x: 0, y: 0, width: 1920, height: 1080), inches: 24, main: false)
    for l in Layout.allCases {
        let f = Array(at(l, [mac, big, third]).values)
        precondition(at(l, [mac, big, third])[1]!.origin == .zero)
        for i in f.indices { for j in f.indices where i < j { precondition(f[i].intersection(f[j]).width * f[i].intersection(f[j]).height == 0) } }
    }
    precondition(a > 0.5 && b < -0.5 && Model.update(0.3, finger: 0.05, cursor: 0) == 0.3)
    print("snapshots and checks ok")
}

let app = NSApplication.shared
if CommandLine.arguments.count > 2, CommandLine.arguments[1] == "--snapshot" {
    if CommandLine.arguments.count > 3 { Language.current = Language(rawValue: CommandLine.arguments[3]) ?? .en }
    MainActor.assumeIsolated { snapshot(CommandLine.arguments[2]) }
} else if CommandLine.arguments.last == "--probe" {
    let m = Model(); m.load()
    print("external trackpads: \(Touches.scan()), inverted: \(m.rotated), engine running: \(!m.engines.isEmpty)")
} else {
    let delegate = Delegate()
    app.delegate = delegate
    app.setActivationPolicy(.regular)
    app.run()
}
