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
    @Published var rotated = true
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
        rotated = CFPreferencesCopyAppValue("invertido" as CFString, Self.engineID as CFString) as? Bool ?? true
    }

    func start() {
        load()
        connected = Touches.scan() > 0
        engineOn = !engines.isEmpty
        Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in self?.tick() }
    }

    private func tick() {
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
        if touches != saved { saved = touches; UserDefaults.standard.set("lecturas \(touches), dedos \(fingers.count), hacia \(live?.name ?? "ninguna")", forKey: "medicion") }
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

    func contacts(_ f: [Finger]) {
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
        CFPreferencesSetAppValue("invertido" as CFString, rotated as CFBoolean, Self.engineID as CFString)
        CFPreferencesAppSynchronize(Self.engineID as CFString)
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

func windowVisible() -> Bool { NSApp.windows.contains { $0.occlusionState.contains(.visible) && $0.canBecomeKey } }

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

    var action: String {
        guard let d = m.live, !m.fingers.isEmpty else { return "—" }
        if m.pressed { return "Arrastrar" }
        if m.fingers.count == 1 { return "Mover el cursor" }
        if m.fingers.count == 2 { return "Scroll" }
        if d.rawValue % 2 == 1 { return "Sin gesto en diagonal" }
        return d == .up ? "Mission Control" : d == .down ? "Exposé de la app" : "Cambiar de escritorio"
    }

    var status: (String, Color, String) {
        if !m.connected { return ("circle.dotted", .secondary, "Buscando el Magic Trackpad…") }
        if !m.engineOn { return ("xmark.circle.fill", .red, "La utilidad que invierte el cursor está cerrada.") }
        if m.scoreX < -0.5 && m.scoreY < -0.5 { return ("exclamationmark.triangle.fill", .red, m.rotated
            ? "El cursor va al revés. Renueva el permiso: quita TrackpadInvertido con “−” y agrégala con “+”."
            : "El cursor va al revés. Si tienes el USB hacia ti, haz clic en el trackpad.") }
        if m.scoreX > 0.5 || m.scoreY > 0.5 { return ("checkmark.circle.fill", .green, "Funciona: el cursor sigue a tu dedo.") }
        return ("hand.point.up.left", .secondary, "Mueve un dedo en el Magic Trackpad para comprobarlo.")
    }

    func change() { guard m.connected else { return }; withAnimation(.easeInOut(duration: 0.7)) { m.toggle() } }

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
            Text(m.live.map { "Te mueves hacia \($0.name)" } ?? (!m.connected ? "Sin Magic Trackpad" : m.rotated ? "Invertido" : "Normal")).font(.title2.bold())
            Group {
                if m.hinting {
                    Label("Haz clic en el trackpad para girarlo", systemImage: "hand.tap.fill").foregroundStyle(Color.accentColor)
                } else if m.connected {
                    Text(m.rotated ? "Invertido: USB hacia ti" : "Normal: USB hacia el fondo").foregroundStyle(.secondary)
                }
            }
            .font(.callout).frame(height: 20)
            PadView(angle: (m.rotated ? 180 : 0) + m.tilt, dir: m.live, fingers: m.fingers)
                .frame(width: 460, height: 350)
                .saturation(m.connected ? 1 : 0).opacity(m.connected ? 1 : 0.12)
                .overlay {
                    if !m.connected {
                        VStack(spacing: 8) {
                            Image(systemName: "antenna.radiowaves.left.and.right.slash").font(.system(size: 34))
                            Text("Conecta tu Magic Trackpad").font(.headline)
                            Text("Enciéndelo o conéctalo por USB").font(.callout).foregroundStyle(.secondary)
                        }
                        .offset(y: -28)
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture { change() }
                .help("Haz clic para cambiar a \(m.rotated ? "Normal" : "Invertido")")
                .accessibilityElement()
                .accessibilityLabel(Text("Trackpad en posición \(m.rotated ? "invertida" : "normal"). Pulsa para cambiar."))
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { change() }
                .disabled(!m.connected)
            HStack {
                datum("Dirección", m.live.map { $0.name.prefix(1).uppercased() + $0.name.dropFirst() } ?? "—")
                datum("Dedos", m.fingers.isEmpty ? "—" : "\(m.fingers.count)")
                datum("Acción", action)
            }
            .opacity(m.connected ? 1 : 0.3)
            let s = status
            HStack(spacing: 8) {
                Image(systemName: s.0).foregroundStyle(s.1)
                Text(s.2).font(.callout).fixedSize(horizontal: false, vertical: true)
                if !m.connected { EmptyView() }
                else if !m.engineOn { Button("Abrir") { m.launchEngine(tries: 0) } }
                else if m.rotated && m.scoreX < -0.5 && m.scoreY < -0.5 { Button("Abrir Accesibilidad") { m.openAccessibility() } }
            }
            .frame(height: 40)
        }
        .frame(width: 500)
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
    func applicationShouldHandleReopen(_ a: NSApplication, hasVisibleWindows: Bool) -> Bool {
        window.makeKeyAndOrderFront(nil); return true
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ a: NSApplication) -> Bool { true }
}

@MainActor func snapshot(_ dirPath: String) {
    let cases: [(String, Bool, Dir?, [Finger])] = [
        ("normal", false, nil, []), ("ayuda", true, nil, []), ("sin", true, nil, []), ("invertido", true, .upRight, [Finger(x: 0.2, y: 0.2, vx: 0, vy: 0)])]
    for (name, rot, live, f) in cases {
        let m = Model(); m.rotated = rot; m.live = live; m.fingers = f; m.engineOn = true; m.connected = name != "sin"
        if name == "ayuda" { m.hinting = true; m.tilt = 28 }
        m.scoreX = f.isEmpty ? 0 : 1
        let r = ImageRenderer(content: ContentView(m: m).background(Color(nsColor: .windowBackgroundColor)))
        r.scale = 1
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
    print("trackpads externos: \(Touches.scan()), invertido: \(m.rotated), motor abierto: \(!m.engines.isEmpty)")
} else {
    let delegate = Delegate()
    app.delegate = delegate
    app.setActivationPolicy(.regular)
    app.run()
}
