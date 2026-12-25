import SwiftUI
import AppKit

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
    static var devices: CFArray?
    static func start() -> Int {
        guard let h = dlopen("/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport", RTLD_NOW),
              let l = dlsym(h, "MTDeviceCreateList"), let b = dlsym(h, "MTDeviceIsBuiltIn"),
              let r = dlsym(h, "MTRegisterContactFrameCallback"), let s = dlsym(h, "MTDeviceStart") else { return 0 }
        let list = unsafeBitCast(l, to: (@convention(c) () -> Unmanaged<CFArray>?).self)
        let builtIn = unsafeBitCast(b, to: (@convention(c) (UnsafeRawPointer) -> Bool).self)
        let register = unsafeBitCast(r, to: (@convention(c) (UnsafeRawPointer, MTCallback) -> Void).self)
        let begin = unsafeBitCast(s, to: (@convention(c) (UnsafeRawPointer, Int32) -> Int32).self)
        typealias Family = @convention(c) (UnsafeRawPointer, UnsafeMutablePointer<Int32>) -> Int32
        let family = dlsym(h, "MTDeviceGetFamilyID").map { unsafeBitCast($0, to: Family.self) }
        guard let arr = list()?.takeRetainedValue() else { return 0 }
        devices = arr
        var found = 0
        for i in 0..<CFArrayGetCount(arr) {
            guard let d = CFArrayGetValueAtIndex(arr, i), !builtIn(d) else { continue }
            var id: Int32 = 0
            if let family { _ = family(d, &id) }
            if id == 0x70 { continue }
            register(d, onContacts); _ = begin(d, 0); found += 1
        }
        return found
    }
}

enum Dir: Int, CaseIterable {
    case right, upRight, up, upLeft, left, downLeft, down, downRight
    var angle: Double { Double(rawValue) * .pi / 4 }
    var name: String { ["la derecha", "arriba a la derecha", "arriba", "arriba a la izquierda", "la izquierda",
                        "abajo a la izquierda", "abajo", "abajo a la derecha"][rawValue] }
    var icon: String { ["arrow.right", "arrow.up.right", "arrow.up", "arrow.up.left", "arrow.left",
                        "arrow.down.left", "arrow.down", "arrow.down.right"][rawValue] }
    static func from(_ x: Double, _ y: Double) -> Dir {
        let k = Int((atan2(y, x) / (.pi / 4)).rounded())
        return Dir(rawValue: (k + 8) % 8)!
    }
}

final class Model: ObservableObject {
    static let shared = Model()
    static let engineID = "local.trackpadinvertido"

    @Published var rotated = false
    @Published var naturalScroll = true
    @Published var wanted: Dir = .right
    @Published var live: Dir?
    @Published var fingers: [Finger] = []
    @Published var engineOn = false
    @Published var connected = false
    @Published var scoreX = 0.0
    @Published var scoreY = 0.0
    private var flipX = false, flipY = false
    private var sx = 0.0, sy = 0.0, lastMove = 0.0
    private var mark: (t: Double, f: Finger, p: NSPoint)?
    private let own = UserDefaults.standard

    var shown: Dir { live ?? wanted }
    var systemNatural: Bool {
        CFPreferencesCopyAppValue("com.apple.swipescrolldirection" as CFString, kCFPreferencesAnyApplication) as? Bool ?? true
    }
    private func pref(_ k: String) -> Bool {
        CFPreferencesCopyAppValue(k as CFString, Self.engineID as CFString) as? Bool ?? !k.hasPrefix("scroll")
    }
    var engines: [NSRunningApplication] { NSRunningApplication.runningApplications(withBundleIdentifier: Self.engineID) }

    func load() {
        CFPreferencesAppSynchronize(Self.engineID as CFString)
        rotated = own.object(forKey: "invertido") as? Bool ?? (pref("cursorX") && pref("cursorY"))
        flipX = pref("cursorX") != rotated; flipY = pref("cursorY") != rotated
        naturalScroll = systemNatural != (rotated != pref("scrollV"))
    }

    func start() {
        load()
        connected = Touches.start() > 0
        engineOn = !engines.isEmpty
        Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in self?.tick() }
    }

    private func tick() {
        let on = !engines.isEmpty
        if on != engineOn { engineOn = on; resetScores() }
        if !connected { connected = Touches.start() > 0 }
        if live != nil, CACurrentMediaTime() - lastMove > 1.2 { live = nil }
    }

    func contacts(_ f: [Finger]) {
        if f.isEmpty && fingers.isEmpty { return }
        measure(f)
        fingers = f
        guard !f.isEmpty else { sx = 0; sy = 0; return }
        let s = rotated ? -1.0 : 1.0, n = Double(f.count)
        sx = sx * 0.7 + 0.3 * s * f.map(\.vx).reduce(0, +) / n
        sy = sy * 0.7 + 0.3 * s * f.map(\.vy).reduce(0, +) / n
        if hypot(sx, sy) > 0.15 { live = Dir.from(sx, sy); lastMove = CACurrentMediaTime() }
    }

    private func measure(_ f: [Finger]) {
        guard f.count == 1, engineOn else { mark = nil; return }
        let now = CACurrentMediaTime(), p = NSEvent.mouseLocation
        guard let m = mark else { mark = (now, f[0], p); return }
        guard now - m.t >= 0.12 else { return }
        mark = (now, f[0], p)
        let s = rotated ? -1.0 : 1.0
        scoreX = Self.update(scoreX, finger: s * (f[0].x - m.f.x), cursor: p.x - m.p.x)
        scoreY = Self.update(scoreY, finger: s * (f[0].y - m.f.y), cursor: p.y - m.p.y)
        own.set(String(format: "horizontal %.2f, vertical %.2f", scoreX, scoreY), forKey: "medicion")
    }
    static func update(_ score: Double, finger: Double, cursor: Double) -> Double {
        guard abs(finger) > 0.012, abs(cursor) > 4 else { return score }
        return score * 0.8 + (finger * cursor > 0 ? 0.2 : -0.2)
    }
    private func resetScores() { scoreX = 0; scoreY = 0; mark = nil }

    var wrongAxes: [String] { (scoreX < -0.5 ? ["horizontal"] : []) + (scoreY < -0.5 ? ["vertical"] : []) }
    func fix() {
        if scoreX < -0.5 { flipX.toggle() }
        if scoreY < -0.5 { flipY.toggle() }
        apply()
    }

    func choose(rotated r: Bool) { rotated = r; flipX = false; flipY = false; apply() }
    func setNatural(_ v: Bool) { naturalScroll = v; apply() }

    private func apply() {
        let invert = naturalScroll != (systemNatural != rotated)
        for (k, v) in ["cursorX": rotated != flipX, "cursorY": rotated != flipY, "gestos": rotated, "scrollV": invert, "scrollH": invert] {
            CFPreferencesSetAppValue(k as CFString, v as CFBoolean, Self.engineID as CFString)
        }
        CFPreferencesAppSynchronize(Self.engineID as CFString)
        own.set(rotated, forKey: "invertido")
        resetScores()
        engines.forEach { $0.terminate() }
        launchEngine(tries: 20)
    }

    func launchEngine(tries: Int) {
        if !engines.isEmpty && tries > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { self.launchEngine(tries: tries - 1) }
            return
        }
        let url = Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("TrackpadInvertido.app")
        let c = NSWorkspace.OpenConfiguration(); c.activates = false
        NSWorkspace.shared.openApplication(at: url, configuration: c)
    }

    func openAccessibility() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }
}

struct PadView: View, Animatable {
    var angle: Double
    var dir: Dir
    var fingers: [Finger]
    var moving: Bool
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

            let t = dir.angle - a
            func S(_ f: Double, _ s: Double) -> CGPoint {
                let x = f * cos(t) - s * sin(t), y = f * sin(t) + s * cos(t)
                return P(x, y, top(y))
            }
            ctx.fill(path([S(-34, 5), S(10, 5), S(10, 15), S(38, 0), S(10, -15), S(10, -5), S(-34, -5)]),
                     with: .color(moving ? .green : .accentColor))
            for f in fingers {
                let x = (f.x - 0.5) * 2 * w, y = (f.y - 0.5) * 2 * d, c = P(x, y, top(y)), r = 7 * k
                let e = Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r * 0.72, width: 2 * r, height: 1.44 * r))
                ctx.fill(e, with: .color(.pink.opacity(0.75)))
                ctx.stroke(e, with: .color(.white), lineWidth: 1.5)
            }
        }
    }
}

struct Row: Identifiable { let id: Int; let fingers: String; let icon: String; let text: String }

struct ContentView: View {
    @ObservedObject var m: Model

    var rows: [Row] {
        let d = m.shown
        let diagonal = d.rawValue % 2 == 1, vertical = d == .up || d == .down
        let scroll = m.naturalScroll ? "El contenido se mueve hacia \(d.name)" : "La vista avanza hacia \(d.name)"
        let swipe = diagonal ? "Sin gesto en diagonal: desliza en línea recta"
            : d == .up ? "Mission Control" : d == .down ? "Exposé de la app" : "Cambiar de escritorio"
        return [Row(id: 1, fingers: "1 dedo", icon: "cursorarrow", text: "El cursor va hacia \(d.name)"),
                Row(id: 2, fingers: "2 dedos", icon: "arrow.up.and.down.and.arrow.left.and.right", text: scroll),
                Row(id: 3, fingers: "3 o 4 dedos", icon: vertical ? "rectangle.3.group" : "rectangle.on.rectangle", text: swipe)]
    }

    var status: (String, Color, String) {
        if !m.engineOn { return ("xmark.circle.fill", .red, "La utilidad que invierte el cursor está cerrada.") }
        if m.wrongAxes.count == 2 { return ("exclamationmark.triangle.fill", .red,
            "El cursor va al revés: falta el permiso. En Accesibilidad, quita TrackpadInvertido con “−” y agrégala con “+”.") }
        if !m.wrongAxes.isEmpty { return ("exclamationmark.triangle.fill", .red,
            "El cursor va al revés en \(m.wrongAxes[0]).") }
        if m.scoreX > 0.5 && m.scoreY > 0.5 { return ("checkmark.circle.fill", .green, "Funciona: el cursor sigue a tu dedo en los dos ejes.") }
        if m.scoreX > 0.5 { return ("hand.point.up.left", .secondary, "Horizontal bien. Ahora mueve un dedo arriba y abajo.") }
        if m.scoreY > 0.5 { return ("hand.point.up.left", .secondary, "Vertical bien. Ahora mueve un dedo a los lados.") }
        if !m.connected { return ("questionmark.circle", .secondary, "No encuentro el Magic Trackpad. Enciéndelo o vuelve a conectarlo.") }
        return ("hand.point.up.left", .secondary, "Mueve un dedo en el Magic Trackpad para comprobar la dirección.")
    }

    func orientation(_ title: String, _ sub: String, _ r: Bool) -> some View {
        Button { withAnimation(.easeInOut(duration: 0.7)) { m.choose(rotated: r) } } label: {
            HStack(spacing: 10) {
                PadView(angle: r ? 180 : 0, dir: .up, fingers: [], moving: false).frame(width: 74, height: 58)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline)
                    Text(sub).font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(8).frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: 10).fill(m.rotated == r ? Color.accentColor.opacity(0.15) : Color.gray.opacity(0.08)))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(m.rotated == r ? Color.accentColor : .clear, lineWidth: 2))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(m.rotated == r ? .isSelected : [])
    }

    func arrow(_ d: Dir) -> some View {
        Button { m.wanted = d; m.live = nil } label: {
            Image(systemName: d.icon).font(.system(size: 17, weight: .semibold)).frame(width: 42, height: 36)
                .foregroundStyle(m.shown == d ? .white : .primary)
                .background(RoundedRectangle(cornerRadius: 8)
                    .fill(m.shown == d ? (m.live != nil ? Color.green : .accentColor) : Color.gray.opacity(0.12)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityLabel(Text(d.name))
    }

    var body: some View {
        HStack(alignment: .top, spacing: 20) {
            VStack(spacing: 8) {
                Text(m.live != nil ? "Te mueves hacia \(m.shown.name)" : "Para ir hacia \(m.shown.name)")
                    .font(.title2.bold())
                PadView(angle: m.rotated ? 180 : 0, dir: m.shown, fingers: m.fingers, moving: m.live != nil)
                    .frame(width: 440, height: 350)
                Text(m.rotated ? "Lado del USB, hacia ti" : "Lado delgado, hacia ti").font(.callout).foregroundStyle(.secondary)
                let s = status
                HStack(spacing: 8) {
                    Image(systemName: s.0).foregroundStyle(s.1)
                    Text(s.2).font(.callout).fixedSize(horizontal: false, vertical: true)
                    if !m.engineOn { Button("Abrir") { m.launchEngine(tries: 0) } }
                    else if !m.wrongAxes.isEmpty {
                        if m.wrongAxes.count == 2 { Button("Abrir Accesibilidad") { m.openAccessibility() } }
                        else { Button("Corregir") { m.fix() } }
                    }
                }
                .frame(width: 440, height: 48)
            }
            VStack(alignment: .leading, spacing: 10) {
                Text("Cómo tienes el trackpad").font(.headline)
                orientation("Normal", "USB hacia el fondo", false)
                orientation("Invertido", "USB hacia ti", true)
                Toggle("Scroll natural", isOn: Binding(get: { m.naturalScroll }, set: { m.setNatural($0) }))
                Divider()
                Text("Hacia dónde quieres ir").font(.headline)
                VStack(spacing: 5) {
                    HStack(spacing: 5) { arrow(.upLeft); arrow(.up); arrow(.upRight) }
                    HStack(spacing: 5) { arrow(.left); Color.clear.frame(width: 42, height: 36); arrow(.right) }
                    HStack(spacing: 5) { arrow(.downLeft); arrow(.down); arrow(.downRight) }
                }
                .frame(maxWidth: .infinity)
                ForEach(rows) { r in
                    let on = m.live != nil && min(m.fingers.count, 3) == r.id
                    HStack(spacing: 8) {
                        Image(systemName: r.icon).frame(width: 22)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(r.fingers).font(.caption).foregroundStyle(.secondary)
                            Text(r.text).font(.callout).fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(6)
                    .background(RoundedRectangle(cornerRadius: 8).fill(on ? Color.green.opacity(0.25) : .clear))
                }
            }
            .frame(width: 290)
        }
        .padding(20)
    }
}

final class Delegate: NSObject, NSApplicationDelegate {
    var window: NSWindow!
    func applicationDidFinishLaunching(_ n: Notification) {
        let menu = NSMenu(), item = NSMenuItem(), sub = NSMenu()
        sub.addItem(withTitle: "Salir de Trackpad Visual", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.submenu = sub; menu.addItem(item); NSApp.mainMenu = menu
        window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
        window.title = "Trackpad Visual"
        window.contentViewController = NSHostingController(rootView: ContentView(m: Model.shared))
        window.acceptsMouseMovedEvents = true
        window.center(); window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        Model.shared.start()
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ a: NSApplication) -> Bool { true }
}

@MainActor func snapshot(_ dirPath: String) {
    let cases: [(String, Bool, Dir, Dir?, [Finger])] = [
        ("normal", false, .right, nil, []),
        ("invertido", true, .right, .upRight, [Finger(x: 0.2, y: 0.2, vx: 0, vy: 0)])]
    for (name, rot, want, live, f) in cases {
        let m = Model(); m.rotated = rot; m.wanted = want; m.live = live; m.fingers = f; m.engineOn = true; m.connected = true; m.scoreX = rot ? -0.8 : 0.9; m.scoreY = rot ? -0.8 : 0.9
        let r = ImageRenderer(content: ContentView(m: m).background(Color(nsColor: .windowBackgroundColor)))
        r.scale = 1.5
        if let c = r.cgImage, let d = NSBitmapImageRep(cgImage: c).representation(using: .png, properties: [:]) {
            try? d.write(to: URL(fileURLWithPath: dirPath + "/\(name).png"))
        }
    }
    precondition(MemoryLayout<MTTouch>.stride == 96)
    precondition(Dir.from(1, 1) == .upRight && Dir.from(-1, 0) == .left && Dir.from(0, -1) == .down && Dir.from(-1, -0.01) == .left)
    var a = 0.0, b = 0.0
    for _ in 0..<5 { a = Model.update(a, finger: 0.05, cursor: 30); b = Model.update(b, finger: 0.05, cursor: -30) }
    precondition(a > 0.5 && b < -0.5 && Model.update(0.3, finger: 0.05, cursor: 0) == 0.3)
    print("dibujos y comprobaciones ok")
}

let app = NSApplication.shared
if CommandLine.arguments.count > 2, CommandLine.arguments[1] == "--snapshot" {
    MainActor.assumeIsolated { snapshot(CommandLine.arguments[2]) }
} else if CommandLine.arguments.last == "--probe" {
    let m = Model(); m.load()
    print("trackpads externos: \(Touches.start()), invertido: \(m.rotated), scroll natural: \(m.naturalScroll), motor abierto: \(!m.engines.isEmpty)")
} else {
    let delegate = Delegate()
    app.delegate = delegate
    app.setActivationPolicy(.regular)
    app.run()
}
