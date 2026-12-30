import AppKit
import MotionModel
import MotionEditing
import MotionEvaluation
import MotionRendering
import ImageIO

#if SELFTEST
// Test driver for the separate test copy of the app. Installed into the app
// by Tools/SelfTest/install-hook.sh and taken out again by remove-hook.sh;
// never committed inside Twine/. Runs a script of clicks,
// keys and seeks in one window, and pauses at each "shot" until the
// screenshot it asked for exists.
nonisolated func log(_ s: String) { FileHandle.standardError.write(Data((s + "\n").utf8)) }

/// Keys held and clicks counted for the step being run.
final class Held {
    var flags: NSEvent.ModifierFlags = []
    var clicks = 1
}

/// What `turns` keeps between turns of the run loop.
final class Turns {
    var k = 0
    var times: [Double] = []
    var mark = 0.0
    var observer: CFRunLoopObserver?
}

enum SelfTest {
    /// The kit's own clipboard for copied layers, never the person's.
    static let board = NSPasteboard(name: NSPasteboard.Name("com.nidhin.twine.selftest.layers"))

    /// The script runs once, from the first project to open. Its steps act
    /// on whichever project's tab is showing (on Home, the first project's).
    nonisolated(unsafe) static var started = false

    static func run(window: NSWindow, controller first: EditorController, menus firstMenus: MenuHost) {
        guard !started, let script = ProcessInfo.processInfo.environment["TWINE_SELFTEST"],
              let shots = ProcessInfo.processInfo.environment["TWINE_SHOTS"] else { return }
        started = true
        var controller: EditorController { OpenProjects.shared.activeEditor?.controller ?? first }
        var menus: MenuHost { OpenProjects.shared.activeEditor?.menus ?? firstMenus }
        /// The tabs in order, the showing one starred, Home first.
        func tabs() -> String {
            let open = OpenProjects.shared
            return ([open.showsHome ? "*Home" : "Home"] + open.tabs.map { (open.active === $0 ? "*" : "") + $0.name } + (open.hasNewTab ? [open.showsNewTab ? "*New project" : "New project"] : []))
                .joined(separator: " | ")
        }
        let steps = script.split(separator: ";").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        let held = Held()
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { step(0) }

        func state() -> String {
            let e = controller.editor
            _ = e
            let fr = window.firstResponder.map { String(describing: type(of: $0)) } ?? "-"
            let p0 = controller.selectedLayers.first.map { String(format: "pos=%.1f,%.1f size=%.1f,%.1f", $0.transform.position.x, $0.transform.position.y, $0.size.width, $0.size.height) } ?? "pos=-"
            let shown = (OpenProjects.shared.showsNewTab ? "NewTab" : OpenProjects.shared.active == nil ? "Home" : "Editor") + " tabs=[\(tabs())]"
            let wins = NSApp.windows.filter { $0.isVisible && !($0 is NSPanel) }.count
            let docs = NSDocumentController.shared.documents.map { $0.displayName ?? "?" }
            return "window=\(shown) wins=\(wins) docs=\(docs) " + "hov=\(controller.editor.hoveredLayer.flatMap { controller.project.layer(withID: $0)?.name } ?? "-") " + p0 + " vstart=\(String(format: "%.3f", e.viewport.start)) pps=\(Int(e.viewport.pointsPerSecond)) layers=\(controller.project.allLayers.count) actions=\(controller.project.actions.map(\.name)) sel=\(controller.selectedLayers.map { "\($0.name)@\(Int($0.transform.position.x)),\(Int($0.transform.position.y))" }) mode=\(e.mode) tool=\(e.tool) time=\(String(format: "%.3f", e.time)) playing=\(e.isPlaying) export=\(e.exports.progress.map { String(format: "%.2f", $0) } ?? "-")/\(e.exports.finished?.lastPathComponent ?? "-") sheet=\(window.attachedSheet != nil) menu=\(menus.isOpen) onb=\(OnboardingState.shared.isShowing ? "\(OnboardingState.shared.page)" : "-") fr=\(fr.prefix(40))"
        }
        func mouse(_ type: NSEvent.EventType, _ x: Double, _ y: Double) {
            let p = NSPoint(x: x, y: window.contentView!.bounds.height - y)
            let e = NSEvent.mouseEvent(with: type, location: p, modifierFlags: held.flags, timestamp: ProcessInfo.processInfo.systemUptime,
                                       windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: held.clicks, pressure: 1)!
            window.sendEvent(e)
        }
        func key(_ chars: String, _ code: UInt16) {
            for type in [NSEvent.EventType.keyDown, .keyUp] {
                let e = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: held.flags, timestamp: ProcessInfo.processInfo.systemUptime,
                                         windowNumber: window.windowNumber, context: nil, characters: chars,
                                         charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code)!
                window.sendEvent(e)
            }
        }
        func tick() {
            if let e = NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0,
                                          windowNumber: 0, context: nil, subtype: 0, data1: 0, data2: 0) {
                NSApp.postEvent(e, atStart: false)
            }
        }

        /// Runs `action` count times, one for each full turn of the run loop
        /// (after Core Animation's commit and SwiftUI's update, which a block
        /// on the main queue can get ahead of), and hands back how long each
        /// turn took, in milliseconds. The `p...` timing steps are built on it.
        func turns(_ count: Int, _ action: @escaping @MainActor (Int) -> Void, done: @escaping @MainActor ([Double]) -> Void) {
            let t = Turns()
            t.observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, true, CFIndex.max) { _, _ in
                MainActor.assumeIsolated {
                    let now = CACurrentMediaTime()
                    if t.k > 0 { t.times.append((now - t.mark) * 1000) }
                    if t.k >= count {
                        CFRunLoopRemoveObserver(CFRunLoopGetMain(), t.observer, .commonModes)
                        t.observer = nil
                        done(t.times); return
                    }
                    t.mark = CACurrentMediaTime()
                    action(t.k); t.k += 1
                    CFRunLoopWakeUp(CFRunLoopGetMain())
                }
            }
            CFRunLoopAddObserver(CFRunLoopGetMain(), t.observer, .commonModes)
            CFRunLoopWakeUp(CFRunLoopGetMain())
        }
        func stats(_ t: [Double]) -> String {
            guard !t.isEmpty else { return "none" }
            let s = t.sorted()
            return String(format: "mean %.1f median %.1f p95 %.1f worst %.1f ms (n=%d)", t.reduce(0, +) / Double(t.count),
                          s[s.count / 2], s[min(Int(Double(s.count) * 0.95), s.count - 1)], s[s.count - 1], t.count)
        }
        func halves(_ t: [Double]) -> (String, String) {
            (stats(t.enumerated().filter { $0.offset % 2 == 0 }.map(\.element)), stats(t.enumerated().filter { $0.offset % 2 == 1 }.map(\.element)))
        }
        func footprint() -> Int {
            var info = task_vm_info_data_t()
            var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
            let ok = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) } }
            return ok == KERN_SUCCESS ? Int(info.phys_footprint / 1_048_576) : 0
        }
        func shot(_ name: String, then next: @escaping () -> Void) {
            let path = shots + "/" + name + ".png"
            log("SHOT \(name)")
            func poll(_ n: Int) {
                if FileManager.default.fileExists(atPath: path) || n > 100 { next(); return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { poll(n + 1) }
            }
            poll(0)
        }
        func step(_ i: Int) {
            guard i < steps.count else { log("done " + state()); return }
            var parts = steps[i].split(separator: " ").map(String.init)
            // A prefix of held keys: "opt+drag ...", "shift+click ...", "cmd+key ...", "dbl+click ...".
            held.flags = []
            held.clicks = 1
            if let plus = parts[0].firstIndex(of: "+") {
                for m in parts[0][..<plus].split(separator: ",") {
                    switch m {
                    case "opt": held.flags.insert(.option)
                    case "shift": held.flags.insert(.shift)
                    case "cmd": held.flags.insert(.command)
                    case "ctrl": held.flags.insert(.control)
                    case "dbl": held.clicks = 2
                    default: break
                    }
                }
                parts[0] = String(parts[0][parts[0].index(after: plus)...])
            }
            let n = parts.dropFirst().compactMap(Double.init)
            var wait = 0.5
            func next() {
                tick()
                DispatchQueue.main.asyncAfter(deadline: .now() + wait) {
                    log("after \(steps[i]): " + state())
                    step(i + 1)
                }
            }
            switch parts[0] {
            case "shot": wait = 0.05; shot(parts[1], then: next); return
            case "open", "pick":
                let wantOpen = parts[0] == "open"
                func attempt(_ k: Int) {
                    mouse(.leftMouseDown, n[0], n[1]); mouse(.leftMouseUp, n[0], n[1])
                    tick()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                        if menus.isOpen != wantOpen && k < 4 { log("retry \(steps[i])"); attempt(k + 1) } else { next() }
                    }
                }
                attempt(0); return
            case "key":
                switch parts[1] {
                case "space": key(" ", 49)
                case "enter": key("\r", 36)
                case "del": key("\u{7f}", 51)
                case "left": key("\u{f702}", 123)
                case "right": key("\u{f703}", 124)
                case "up": key("\u{f700}", 126)
                case "down": key("\u{f701}", 125)
                case "comma": key(",", 43)
                case "stop": key(".", 47)
                case "esc": key("\u{1b}", 53)
                case "tab": key("\t", 48)
                default: key(parts[1], 0)
                }
            case "type": for c in parts[1] { key(String(c), 0) }
            case "clear": for _ in 0..<14 { key("\u{7f}", 51); key("\u{f728}", 117) }
            case "click": mouse(.leftMouseDown, n[0], n[1]); mouse(.leftMouseUp, n[0], n[1])
            case "scroll":
                // The scroll view under the point, moved by DY points down
                // its content, as a wheel would.
                var v = (window as? ChromelessWindow)?.viewUnder(NSPoint(x: n[0], y: window.contentView!.bounds.height - n[1]))
                while let view = v, !(view is NSScrollView) { v = view.superview }
                if let scroll = v as? NSScrollView {
                    let clip = scroll.contentView
                    var origin = clip.bounds.origin
                    origin.y += clip.isFlipped ? n[2] : -n[2]
                    clip.scroll(to: origin)
                    scroll.reflectScrolledClipView(clip)
                    log("SCROLL to \(Int(origin.y))")
                } else {
                    log("SCROLL no scroll view")
                }
            case "rclick": mouse(.rightMouseDown, n[0], n[1]); mouse(.rightMouseUp, n[0], n[1])
            case "qrclick", "qclick":
                // Through the app's event queue, as a real click comes, so
                // views that look at the current event (right-click menus
                // over SwiftUI) see it for what it is.
                let p = NSPoint(x: n[0], y: window.contentView!.bounds.height - n[1])
                let (down, up): (NSEvent.EventType, NSEvent.EventType) = parts[0] == "qrclick" ? (.rightMouseDown, .rightMouseUp) : (.leftMouseDown, .leftMouseUp)
                for type in [down, up] {
                    if let e = NSEvent.mouseEvent(with: type, location: p, modifierFlags: held.flags, timestamp: ProcessInfo.processInfo.systemUptime,
                                                  windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: held.clicks, pressure: 1) {
                        NSApp.postEvent(e, atStart: false)
                    }
                }
            case "drag":
                mouse(.leftMouseDown, n[0], n[1])
                for k in 1...10 {
                    let t = Double(k) / 10
                    mouse(.leftMouseDragged, n[0] + (n[2] - n[0]) * t, n[1] + (n[3] - n[1]) * t)
                }
                mouse(.leftMouseUp, n[2], n[3])
            case "hover":
                let p = NSPoint(x: n[0], y: window.contentView!.bounds.height - n[1])
                let e = NSEvent.mouseEvent(with: .mouseMoved, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                           windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0)!
                func find(_ v: NSView) -> NSView? {
                    if v is TimelineTracksView { return v }
                    for sub in v.subviews { if let f = find(sub) { return f } }
                    return nil
                }
                if let v = find(window.contentView!) { v.mouseMoved(with: e) }
            case "rhover":
                let p = NSPoint(x: n[0], y: window.contentView!.bounds.height - n[1])
                let e = NSEvent.mouseEvent(with: .mouseMoved, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                           windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0)!
                func findRuler(_ v: NSView) -> NSView? {
                    if v is TimelineRulerView { return v }
                    for sub in v.subviews { if let f = findRuler(sub) { return f } }
                    return nil
                }
                findRuler(window.contentView!)?.mouseMoved(with: e)
            case "chover":
                let p = NSPoint(x: n[0], y: window.contentView!.bounds.height - n[1])
                let e = NSEvent.mouseEvent(with: .mouseMoved, location: p, modifierFlags: held.flags, timestamp: ProcessInfo.processInfo.systemUptime,
                                           windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0)!
                func findCanvas(_ v: NSView) -> NSView? {
                    if v is CanvasNSView { return v }
                    for sub in v.subviews { if let f = findCanvas(sub) { return f } }
                    return nil
                }
                if let v = findCanvas(window.contentView!) { v.mouseMoved(with: e) }
                if let content = window.contentView, let top = content.hitTest(content.convert(p, from: nil)) {
                    var v: NSView? = top; var chain: [String] = []
                    while let cur = v { chain.append(String(describing: type(of: cur)).prefix(40).description); v = cur.superview }
                    log("HIT \(chain.prefix(4))")
                }
                log("HOVER \(controller.editor.hoveredLayer.flatMap { controller.project.layer(withID: $0)?.name } ?? "-")")
            case "clicksample":
                mouse(.leftMouseDown, n[0], n[1]); mouse(.leftMouseUp, n[0], n[1])
                for k in 0..<8 {
                    DispatchQueue.main.asyncAfter(deadline: .now() + Double(k) * 0.04) {
                        log("SAMPLE \(k * 40)ms time=\(String(format: "%.3f", controller.editor.time))")
                    }
                }
            case "add":
                // Adds an action of a kind, by name, as the Add Action menu does.
                if let kind = ActionKind(rawValue: parts[1]) { controller.addAction(kind) } else { log("unknown kind \(parts[1])") }
            case "warp":
                // Sets the selected layer's skew and tilt, as the Layer fields do: warp SX SY TX TY.
                let v = parts.dropFirst().compactMap(Double.init)
                if v.count == 4, let id = controller.selection.first {
                    controller.edit(id) { l in
                        l.transform.skew = Vec2(v[0], v[1])
                        l.transform.tilt = Tilt(x: v[2], y: v[3], depth: l.transform.tilt.depth)
                    }
                } else { log("warp needs four numbers and a selection") }
            case "template":
                // Adds a template by its id (`ring-stream`, `globe`...), as the picker does, and logs it.
                if let kind = TemplateKind(rawValue: parts[1]) {
                    controller.addTemplate(kind)
                    if let id = controller.selection.first, let frame = controller.project.layer(withID: id), let t = frame.template {
                        log("TEMPLATE \(t.kind.rawValue) slots=\(frame.templateSlots.count) filled=\(frame.templateSlots.compactMap { $0 }.count) cards=\(controller.scene.layers.filter { $0.parentID == id }.count) bar=\(controller.project.actions.contains { $0.targetLayerID == id && $0.spec.kind == .template })")
                    }
                } else { log("unknown template \(parts[1])") }
            case "tslot":
                // Puts the file at PATH (a picture or video) into slot N of the selected template, as choosing it does.
                if let id = controller.selection.first, let n = Int(parts[1]) {
                    controller.setTemplateMedia(id, from: n, urls: [URL(fileURLWithPath: parts[2])])
                }
            case "tdrop":
                // Drops the file at PATH on the canvas at composition point X Y, as dragging it from the Finder does.
                if let x = Double(parts[1]), let y = Double(parts[2]) {
                    let url = URL(fileURLWithPath: parts[3])
                    if let card = controller.canvas?.templateCard(at: Vec2(x, y)) {
                        log("TDROP card of \(card.template == controller.selection.first ? "the selected template" : "another layer")")
                        controller.dropOnTemplate(card.template, card: card.card, urls: [url])
                    } else {
                        log("TDROP no card there")
                        controller.importMedia([url], at: Vec2(x, y))
                    }
                }
            case "tcard":
                // Logs the template card at composition point X Y and the slot a double-click there goes in to.
                if let x = Double(parts[1]), let y = Double(parts[2]) {
                    if let card = controller.canvas?.templateCard(at: Vec2(x, y)) {
                        let slot = controller.templateSlotLayer(showing: card.card, in: card.template)
                        let name = slot.flatMap { controller.project.layer(withID: $0)?.name } ?? "-"
                        let deep = controller.canvas?.layer(at: Vec2(x, y), deep: true).flatMap { controller.project.layer(withID: $0)?.name } ?? "-"
                        log("TCARD slot=\(name) deep=\(deep)")
                    } else { log("TCARD none") }
                }
            case "tslots":
                // Logs the selected template's slots: p for a picture, v for a video, - for empty.
                if let id = controller.selection.first, let frame = controller.project.layer(withID: id), frame.isTemplate {
                    let kinds = frame.templateSlots.map { m in m.flatMap { m in controller.project.media.first { $0.id == m } }.map { $0.kind == .video ? "v" : "p" } ?? "-" }
                    log("TSLOTS \(kinds.joined())")
                }
            case "tsplit":
                // Split into Layers on the selected template, and logs what it made.
                if let id = controller.selection.first {
                    controller.splitTemplate(id)
                    let frame = controller.project.layer(withID: id)
                    log("SPLIT template=\(frame?.template != nil) children=\(frame?.children.count ?? 0) actions=\(controller.project.actions.count) scenes=\(controller.project.scenes.map(\.name))")
                }
            case "tset":
                // Sets a template setting by its key: tset KEY NUMBER, or tset KEY choice.
                if let id = controller.selection.first, parts.count > 2 {
                    controller.editTemplate(id) { setup in
                        setup.settings[parts[1]] = Double(parts[2]).map { .number($0) } ?? .choice(parts[2])
                    }
                }
            case "render":
                // Draws the composition as it shows now through the export
                // renderer into NAME.png in the shots folder: no screen needed.
                let size = controller.project.composition
                let renderer = OffscreenRenderer(pixelWidth: size.width, pixelHeight: size.height)
                // With the project's pictures and videos, as the canvas has them.
                renderer?.media = controller.media
                if let renderer, let image = renderer.image(of: controller.scene),
                   let out = CGImageDestinationCreateWithURL(URL(fileURLWithPath: shots + "/" + parts[1] + ".png") as CFURL,
                                                             "public.png" as CFString, 1, nil) {
                    CGImageDestinationAddImage(out, image, nil)
                    CGImageDestinationFinalize(out)
                    log("RENDER \(parts[1])")
                }
            case "preset":
                // Adds a preset by its id (`slide-in`, `text-letters-rise`...), as the picker does.
                if let preset = Presets.library.first(where: { $0.id == parts[1] }) {
                    controller.addPreset(preset)
                } else if let kind = PresetKind(rawValue: parts[1]) {
                    controller.addPreset(Presets.preset(kind))
                } else {
                    log("unknown preset \(parts[1])")
                }
            case "split":
                // Split into Actions, from the timeline's right-click menu.
                controller.splitSelectedPresets()
            case "drawn":
                // The selected layers' x where the scene draws them at each
                // of the composition's frames from F to G: what evaluation
                // gives, posterising and all, unlike `sample`.
                let rate = controller.project.composition.frameRate.perSecond
                let from = Int(parts[1]) ?? 0, to = parts.count > 2 ? Int(parts[2]) ?? from : from
                let ids = controller.selectedLayers.map(\.id)
                for id in ids {
                    let xs = (from...max(from, to)).map { f in
                        evaluate(controller.project, at: Double(f) / rate).layer(id).map { String(format: "%.1f", $0.position.x) } ?? "-"
                    }
                    log("DRAWN \(controller.project.layer(withID: id)?.name ?? "?") frames \(from)-\(to): " + xs.joined(separator: " "))
                }
            case "sample":
                // The selected layers' position and opacity at a time, as the canvas shows them.
                let t = Double(parts[1]) ?? 0
                let tracks = ActionTracks(controller.project.actions)
                log("SAMPLE t=\(parts[1]) " + controller.selectedLayers.map { l in
                    let st = tracks.state(of: l, at: t)
                    return "\(l.name)@\(Int(st.position.x.rounded())),\(Int(st.position.y.rounded())) o=\(String(format: "%.2f", st.opacity))"
                }.joined(separator: " "))
            case "offers":
                // What Add Action and Add Preset offer for the selection.
                log("OFFERS actions=\(controller.availableActions.map(\.rawValue)) presets=\(controller.availablePresets.map(\.name))")
            case "addsample":
                controller.addAction(parts[1] == "rotate" ? .rotate : .move)
                for k in 0..<8 {
                    DispatchQueue.main.asyncAfter(deadline: .now() + Double(k) * 0.1) {
                        log("SAMPLE \(k * 100)ms time=\(String(format: "%.3f", controller.editor.time))")
                    }
                }
            case "scrollpos":
                func findT(_ v: NSView) -> NSView? {
                    if v is TimelineTracksView { return v }
                    for sub in v.subviews { if let f = findT(sub) { return f } }
                    return nil
                }
                if let t = findT(window.contentView!), let clip = t.enclosingScrollView?.contentView {
                    log("SCROLL y=\(clip.bounds.origin.y) visible=\(clip.bounds.height) doc=\(t.bounds.height)")
                }
            case "arrowcheck":
                NSCursor.arrow.set()
                log("ARROW swapped=\(NSCursor.arrow === Cursors.arrow) current=\(NSCursor.current === Cursors.arrow) size=\(NSCursor.arrow.image.size) hot=\(NSCursor.arrow.hotSpot) iBeamIntact=\(NSCursor.iBeam !== Cursors.arrow)")
            case "swiftuicursor":
                Cursors.hand.set()
                let p = NSPoint(x: n[0], y: window.contentView!.bounds.height - n[1])
                if let e = NSEvent.enterExitEvent(with: .cursorUpdate, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                  windowNumber: window.windowNumber, context: nil, eventNumber: 0, trackingNumber: 0, userData: nil),
                   let hit = window.contentView?.hitTest(window.contentView!.convert(p, from: nil)) {
                    var v: NSView? = hit
                    var chain: [String] = []
                    while let cur = v { chain.append(String(describing: type(of: cur)).prefix(30).description); v = cur.superview }
                    hit.cursorUpdate(with: e)
                    window.contentView?.cursorUpdate(with: e)
                    log("SWIFTUI current=\(NSCursor.current === Cursors.arrow ? "app arrow" : NSCursor.current === Cursors.hand ? "unchanged" : "other") hit=\(chain.prefix(3))")
                }
            case "scanguard":
                let content = window.contentView!
                let h = content.bounds.height
                log("SCAN content=\(content.frame) flipped=\(content.isFlipped) super=\(String(describing: content.superview.map { type(of: $0) }))")
                var rowsOut: [String] = []
                for y in stride(from: 40.0, to: h - 20, by: 40) {
                    var line = String(format: "%4.0f ", y)
                    for x in stride(from: 260.0, to: 1190, by: 40) {
                        let loc = NSPoint(x: x, y: h - y)
                        let wrong = content.hitTest(content.convert(loc, from: nil))
                        let right = content.superview?.hitTest(loc)
                        func tag(_ v: NSView?) -> String {
                            guard let v else { return "_" }
                            var cur: NSView? = v
                            while let c = cur { if c is CanvasNSView { return "C" }; cur = c.superview }
                            return "x"
                        }
                        line += tag(wrong) + tag(right) + " "
                    }
                    rowsOut.append(line)
                }
                for r in rowsOut { log("SCAN " + r) }
            case "zoom":
                // Zooms the canvas by n[0] about its middle, as View > Zoom In does.
                controller.canvas?.zoom(by: n.first ?? 2)
                log("ZOOM by \(n.first ?? 2)")
            case "pan":
                // Pans the canvas by DX DY points, as a trackpad's two-finger scroll does.
                if let cg = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2,
                                    wheel1: Int32(n[1]), wheel2: Int32(n[0]), wheel3: 0),
                   let e = NSEvent(cgEvent: cg) {
                    controller.canvas?.scrollWheel(with: e)
                }
                log("PAN \(n[0]) \(n[1])")
            case "menukey":
                let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: ProcessInfo.processInfo.systemUptime,
                                         windowNumber: window.windowNumber, context: nil, characters: parts[1], charactersIgnoringModifiers: parts[1],
                                         isARepeat: false, keyCode: 44)!
                let handled = NSApp.mainMenu?.performKeyEquivalent(with: e) ?? false
                log("MENUKEY handled=\(handled) shortcuts=\(controller.editor.showShortcuts)")
            case "perfplay":
                // Plays for n[0] seconds and reports how often the playhead
                // actually moved (frames shown) and the longest gap.
                // `perfplay S FROM` starts FROM seconds in; the whole app's
                // memory, as Activity Monitor counts it, is logged after.
                controller.editor.time = n.count > 1 ? n[1] : 0
                controller.togglePlay()
                func megabytes() -> Int {
                    var info = task_vm_info_data_t()
                    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
                    let ok = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                        task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) } }
                    return ok == KERN_SUCCESS ? Int(info.phys_footprint / 1_048_576) : 0
                }
                var stamps: [CFTimeInterval] = []
                var moments: [Double] = []
                var last = controller.editor.time
                let began = CACurrentMediaTime()
                func tick() {
                    if controller.editor.time != last {
                        stamps.append(CACurrentMediaTime()); last = controller.editor.time; moments.append(last)
                    }
                    if CACurrentMediaTime() - began < n[0] {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.001) { tick() }
                    } else {
                        controller.stop()
                        let gaps = zip(stamps.dropFirst(), stamps).map { ($0 - $1) * 1000 }.sorted()
                        let fps = Double(stamps.count) / n[0]
                        let p95 = gaps.isEmpty ? 0 : gaps[Int(Double(gaps.count) * 0.95)]
                        log(String(format: "PERF play fps=%.1f median=%.1fms p95=%.1fms worst=%.1fms memory=%dMB", fps,
                                   gaps.isEmpty ? 0 : gaps[gaps.count / 2], p95, gaps.last ?? 0, megabytes()))
                        // Where the longest waits were: the gap, and the
                        // moment of the scene the playhead had reached.
                        let long = zip(stamps.indices.dropFirst(), stamps.indices).map { (gap: (stamps[$0] - stamps[$1]) * 1000, at: moments[$0]) }
                            .sorted { $0.gap > $1.gap }.prefix(6).filter { $0.gap > 30 }
                        if !long.isEmpty {
                            log("PERF play long: " + long.map { String(format: "%.0f ms at %.2f s", $0.gap, $0.at) }.joined(separator: ", "))
                        }
                        next()
                    }
                }
                tick(); return
            case "perfpreview":
                // Plays the export panel's preview for n[0] seconds and reports
                // how often its picture moved on.
                guard let player = controller.editor.exportPlayer else { log("PERF preview: no panel"); break }
                player.seek(0)
                player.play()
                var stamps: [CFTimeInterval] = []
                var last = player.shownTime
                let began = CACurrentMediaTime()
                func sample() {
                    if player.shownTime != last { stamps.append(CACurrentMediaTime()); last = player.shownTime }
                    if CACurrentMediaTime() - began < n[0] {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.001) { sample() }
                    } else {
                        player.pause()
                        let gaps = zip(stamps.dropFirst(), stamps).map { ($0 - $1) * 1000 }.sorted()
                        log(String(format: "PERF preview fps=%.1f median=%.1fms worst=%.1fms", Double(stamps.count) / n[0],
                                   gaps.isEmpty ? 0 : gaps[gaps.count / 2], gaps.last ?? 0))
                        next()
                    }
                }
                sample(); return
            case "perfscrub":
                // Seeks through n[0] frames as fast as they draw, like a quick scrub.
                let began = CACurrentMediaTime()
                var k = 0
                func step() {
                    guard k < Int(n[0]) else {
                        let each = (CACurrentMediaTime() - began) / n[0] * 1000
                        log(String(format: "PERF scrub %.1f ms per seek", each))
                        next(); return
                    }
                    controller.seek(to: Double(k) / 60)
                    k += 1
                    DispatchQueue.main.async { step() }
                }
                step(); return
            case "perfdrag":
                // Drags the first top-level shape across the canvas in n[0]
                // steps, one per turn of the run loop, and reports the time
                // each step takes to reach the screen.
                func findCanvas(_ v: NSView) -> CanvasNSView? {
                    if let c = v as? CanvasNSView { return c }
                    for sub in v.subviews { if let f = findCanvas(sub) { return f } }
                    return nil
                }
                guard let canvas = findCanvas(window.contentView!), let scene = canvas.scene,
                      let target = scene.layers.first(where: { if case .shape = $0.content { return $0.parentID == nil }; return false }),
                      let corners = scene.worldCorners(of: target.id) else { log("PERF drag: no layer"); break }
                let mid = Vec2(corners.map(\.x).reduce(0, +) / 4, corners.map(\.y).reduce(0, +) / 4)
                let v = canvas.convert(canvas.compositionToView(mid), to: nil)
                let h = window.contentView!.bounds.height
                let start = (x: Double(v.x), y: Double(h - v.y))
                mouse(.leftMouseDown, start.x, start.y)
                let began = CACurrentMediaTime()
                var k = 0
                var worst = 0.0
                var lastT = began
                func step() {
                    let now = CACurrentMediaTime()
                    worst = max(worst, now - lastT); lastT = now
                    guard k < Int(n[0]) else {
                        mouse(.leftMouseUp, start.x + Double(k), start.y + Double(k) / 2)
                        log(String(format: "PERF drag %.1f ms per step, worst %.1f ms (%@)", (now - began) / n[0] * 1000, worst * 1000, target.id.uuidString.prefix(4) as CVarArg))
                        next(); return
                    }
                    k += 1
                    mouse(.leftMouseDragged, start.x + Double(k), start.y + Double(k) / 2)
                    DispatchQueue.main.async { step() }
                }
                step(); return
            case "perfselect":
                // Selects layers in turn, n[0] times, with nothing selected
                // in between, and times each until the next turn of the run loop.
                let ids = controller.project.layers.prefix(20).map(\.id)
                var k = 0
                var times: [Double] = []
                var mark = CACurrentMediaTime()
                func step() {
                    let now = CACurrentMediaTime()
                    if k > 0 { times.append((now - mark) * 1000) }
                    guard k < Int(n[0]) else {
                        let sorted = times.sorted()
                        log(String(format: "PERF select median %.1f ms, worst %.1f ms", sorted[sorted.count / 2], sorted.last ?? 0))
                        next(); return
                    }
                    mark = CACurrentMediaTime()
                    if k % 2 == 0 { controller.select([ids[(k / 2) % ids.count]]) } else { controller.deselectAll() }
                    k += 1
                    DispatchQueue.main.async { step() }
                }
                step(); return
            case "perfdragat":
                // Presses at (n[0], n[1]) and drags right a point a step for n[2] steps.
                let pressed = CACurrentMediaTime()
                mouse(.leftMouseDown, n[0], n[1])
                log(String(format: "PERF press %.1f ms", (CACurrentMediaTime() - pressed) * 1000))
                let began = CACurrentMediaTime()
                // The whole app's processor time, every thread's, so work
                // handed to other threads (drawing off screen) is counted.
                func processor() -> Double {
                    var u = rusage(); getrusage(RUSAGE_SELF, &u)
                    return Double(u.ru_utime.tv_sec + u.ru_stime.tv_sec) + Double(u.ru_utime.tv_usec + u.ru_stime.tv_usec) / 1e6
                }
                let cpuBegan = processor()
                var k = 0
                var worst = 0.0
                var lastT = began
                func step() {
                    let now = CACurrentMediaTime()
                    if k > 1 { worst = max(worst, now - lastT) }
                    lastT = now
                    guard k < Int(n[2]) else {
                        mouse(.leftMouseUp, n[0] + Double(k), n[1])
                        log(String(format: "PERF dragat %.1f ms per step, worst %.1f ms, processor %.1f ms per step",
                                   (now - began) / n[2] * 1000, worst * 1000, (processor() - cpuBegan) / n[2] * 1000))
                        next(); return
                    }
                    k += 1
                    mouse(.leftMouseDragged, n[0] + Double(k), n[1])
                    DispatchQueue.main.async { step() }
                }
                step(); return
            case "front":
                // Shows the window on screen, in front, without making the
                // test copy the active app. A window hidden behind others is
                // not drawn by the window server at all, so its timings leave
                // out everything the screen costs (motion blur's copies,
                // blurs, glass): steps that time those come between `front`
                // and `back`. It covers what the user is looking at, so keep
                // the stretch short.
                window.orderFrontRegardless()
            case "back":
                window.orderBack(nil)
            case "occl":
                log("OCCL visible=\(window.occlusionState.contains(.visible)) scale=\(window.backingScaleFactor) frame=\(window.frame) memory=\(footprint())MB")
            case "pics":
                // How many pictures the canvas holds and how many are being read.
                let c = controller.media.pictureCounts
                log("PICS read=\(c.read) reading=\(c.reading) memory=\(footprint())MB")
            case "ppics":
                // Waits until no picture is being read, and logs how long that
                // took and the longest the main thread went without a turn.
                // `ppics letgo` first has the showing tab let go of its
                // pictures, so all of them are read again: the wait a tab
                // coming back after a while out of sight has.
                if parts.count > 1, parts[1] == "letgo" { OpenProjects.shared.activeEditor?.letGoOfPictures() }
                final class Wait { var last = CACurrentMediaTime(); var worst = 0.0; let began = CACurrentMediaTime() }
                let w = Wait()
                func pulse() {
                    let now = CACurrentMediaTime()
                    w.worst = max(w.worst, (now - w.last) * 1000)
                    w.last = now
                    let c = controller.media.pictureCounts
                    if c.reading == 0 || now - w.began > 60 {
                        log(String(format: "PERF ppics read=%d reading=%d after %.0f ms, main thread held %.1f ms at most, memory=%dMB",
                                   c.read, c.reading, (now - w.began) * 1000, w.worst, footprint()))
                        next()
                    } else {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.001) { pulse() }
                    }
                }
                pulse(); return
            case "letgo":
                // The showing tab lets go of its pictures, as one left out of
                // sight does; `letgo aside` does it for every tab not showing,
                // as when the system is short of memory.
                if parts.count > 1, parts[1] == "aside" { OpenProjects.shared.memoryIsShort() }
                else { OpenProjects.shared.activeEditor?.letGoOfPictures() }
            case "panel":
                // panel layers|inspector on|off: shows or hides a side panel, to
                // find which of them a step's time goes on.
                if parts[1] == "layers" { controller.editor.showLayers = parts[2] == "on" } else { controller.editor.showInspector = parts[2] == "on" }
            case "mem":
                log("MEM \(footprint())MB")
            case "comments":
                // Every comment (newest first) with its frame, moment and
                // words, then what shows: the pins with their tips in window
                // points, the open card and its box, the comment being
                // written, and whether comments are hidden.
                let e = controller.editor
                let h = window.contentView!.bounds.height
                var line = "COMMENTS shows=\(e.showsComments) open=\(e.openComment.map { String($0.uuidString.prefix(4)) } ?? "-")"
                line += " draft=\(e.commentDraft.map { "\"\($0.text)\" line=\($0.stroke.count)" } ?? "-") undo=\(controller.store.undoManager.undoActionName)"
                for c in controller.project.commentsNewestFirst {
                    let frame = c.frameID.flatMap { controller.project.layer(withID: $0)?.name } ?? (c.frameID == nil ? "loose" : "gone")
                    line += " | \(c.id.uuidString.prefix(4)) \"\(c.text)\" t=\(String(format: "%.3f", c.time)) in=\(frame)"
                    line += " at=\(Int(c.point.x)),\(Int(c.point.y)) line=\(c.stroke.count)\(c.isResolved ? " resolved" : "")"
                }
                if let canvas = controller.canvas {
                    line += " pins=" + canvas.shownComments().map { pin -> String in
                        let v = canvas.convert(pin.tip, to: nil)
                        return "\(pin.id.uuidString.prefix(4))@\(Int(v.x.rounded())),\(Int((h - v.y).rounded()))"
                    }.joined(separator: ",")
                    if let card = canvas.commentCard, !card.isHidden {
                        let f = card.convert(card.bounds, to: nil)
                        line += " card=\(Int(f.minX)),\(Int(h - f.maxY)) \(Int(f.width))x\(Int(f.height))"
                    } else {
                        line += " card=-"
                    }
                }
                log(line)
            case "menuicons":
                // Every menu command the ⌘K card can list, and whether it has
                // an icon of its own (the rest take their menu's).
                var missing: [String] = [], count = 0
                for top in NSApp.mainMenu?.items ?? [] {
                    guard let menu = top.submenu, menu !== NSApp.windowsMenu else { continue }
                    for entry in menu.items {
                        guard let action = entry.action, entry.submenu == nil, !entry.isSeparatorItem else { continue }
                        count += 1
                        if !MainMenu.hasOwnIcon(action) { missing.append("\(menu.title)/\(entry.title)") }
                    }
                }
                log("MENUICONS commands=\(count) withoutOwn=\(missing)")
            case "kept":
                // How many layers' drawing the canvas keeps aside (those a
                // Hide has taken out of the scene) and how many surfaces
                // texts hold.
                log("KEPT aside=\(controller.canvas?.layersKeptAside ?? -1) textSurfaces=\(controller.canvas?.textSurfacesHeld ?? -1)")
            case "pselect":
                // pselect KIND N: selects N layers of a kind (top, text, shape, group) in turn.
                var ids: [UUID] = []
                let kind = parts[1]
                controller.project.forEachLayer { l in
                    switch (kind, l.content) {
                    case ("text", .text), ("shape", .shape), ("group", .group): ids.append(l.id)
                    default: break
                    }
                }
                if kind == "top" { ids = controller.project.layers.map(\.id) }
                guard !ids.isEmpty else { log("PSELECT none"); break }
                let picks = Swift.stride(from: 0, to: ids.count, by: max(ids.count / 20, 1)).map { ids[$0] }
                turns(Int(n.first ?? 20) * 2, { k in
                    if k % 2 == 0 { controller.select([picks[(k / 2) % picks.count]]) } else { controller.deselectAll() }
                }) { t in
                    let h = halves(t)
                    log("PERF pselect \(kind) of \(ids.count): select \(h.0); deselect \(h.1)")
                    next()
                }
                return
            case "pselectall":
                turns(Int(n.first ?? 3) * 2, { k in if k % 2 == 0 { controller.selectAll() } else { controller.deselectAll() } }) { t in
                    let h = halves(t)
                    log("PERF pselectall: select \(h.0); deselect \(h.1)")
                    next()
                }
                return
            case "pnudge":
                turns(Int(n.first ?? 20), { k in controller.nudge(by: Vec2(k % 2 == 0 ? 1 : -1, 0)) }) { t in
                    log("PERF pnudge \(stats(t)) sel=\(controller.selection.count)"); next()
                }
                return
            case "pundo":
                turns(Int(n.first ?? 10), { k in if k % 2 == 0 { window.undoManager?.undo() } else { window.undoManager?.redo() } }) { t in
                    let h = halves(t)
                    log("PERF pundo: undo \(h.0); redo \(h.1)"); next()
                }
                return
            case "pscrub":
                // pscrub FROM N [FRAMES]: seeks N times from FROM seconds, FRAMES frames apart.
                let hop = n.count > 2 ? n[2] : 1
                turns(Int(n[1]), { k in controller.seek(to: n[0] + Double(k) * hop / 60) }) { t in
                    log("PERF pscrub from \(n[0]): \(stats(t)) memory=\(footprint())MB"); next()
                }
                return
            case "pzoom":
                turns(Int(n.first ?? 20), { k in controller.canvas?.zoom(by: k % 2 == 0 ? 1.25 : 0.8) }) { t in
                    log("PERF pzoom \(stats(t))"); next()
                }
                return
            case "pzoomin":
                // Zooms in by a tenth a step, as a pinch does, then back out.
                let count = Int(n.first ?? 20)
                turns(count * 2, { k in controller.canvas?.zoom(by: k < count ? 1.1 : 1 / 1.1) }) { t in
                    log("PERF pzoomin \(stats(t)) memory=\(footprint())MB"); next()
                }
                return
            case "ppan":
                turns(Int(n.first ?? 20), { k in
                    if let cg = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: 0, wheel2: k % 2 == 0 ? 12 : -12, wheel3: 0),
                       let e = NSEvent(cgEvent: cg) { controller.canvas?.scrollWheel(with: e) }
                }) { t in log("PERF ppan \(stats(t))"); next() }
                return
            case "phover":
                // phover X Y N: the pointer moving right over the canvas, three points a step.
                turns(Int(n[2]), { k in
                    let p = NSPoint(x: n[0] + Double(k) * 3, y: window.contentView!.bounds.height - n[1])
                    let e = NSEvent.mouseEvent(with: .mouseMoved, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                               windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0)!
                    controller.canvas?.mouseMoved(with: e)
                }) { t in log("PERF phover \(stats(t))"); next() }
                return
            case "ptzoom":
                turns(Int(n.first ?? 20), { k in controller.editor.viewport.pointsPerSecond *= (k % 2 == 0 ? 1.1 : 1 / 1.1) }) { t in
                    log("PERF ptzoom \(stats(t))"); next()
                }
                return
            case "ptscroll":
                turns(Int(n.first ?? 20), { k in controller.editor.viewport.start += (k % 2 == 0 ? 0.3 : -0.3) }) { t in
                    log("PERF ptscroll \(stats(t))"); next()
                }
                return
            case "pscroll":
                // pscroll X Y DY N: the scroll view under the point, DY further down a step.
                var v = (window as? ChromelessWindow)?.viewUnder(NSPoint(x: n[0], y: window.contentView!.bounds.height - n[1]))
                while let view = v, !(view is NSScrollView) { v = view.superview }
                guard let scroll = v as? NSScrollView else { log("PSCROLL no scroll view"); break }
                turns(Int(n[3]), { _ in
                    let clip = scroll.contentView
                    var origin = clip.bounds.origin
                    origin.y += clip.isFlipped ? n[2] : -n[2]
                    clip.scroll(to: origin)
                    scroll.reflectScrolledClipView(clip)
                }) { t in log("PERF pscroll \(stats(t)) to \(Int(scroll.contentView.bounds.origin.y)) of \(Int(scroll.documentView?.frame.height ?? 0))"); next() }
                return
            case "pdrag":
                // pdrag X Y N: presses and drags right a point a turn.
                let pressed = CACurrentMediaTime()
                mouse(.leftMouseDown, n[0], n[1])
                let press = (CACurrentMediaTime() - pressed) * 1000
                turns(Int(n[2]), { k in mouse(.leftMouseDragged, n[0] + Double(k + 1), n[1]) }) { t in
                    let lifted = CACurrentMediaTime()
                    mouse(.leftMouseUp, n[0] + n[2], n[1])
                    log(String(format: "PERF pdrag press %.1f ms, steps ", press) + stats(t) + String(format: ", release %.1f ms", (CACurrentMediaTime() - lifted) * 1000) + " sel=\(controller.selectedLayers.map(\.name))")
                    next()
                }
                return
            case "popen":
                let began = CACurrentMediaTime()
                NSDocumentController.shared.openDocument(withContentsOf: URL(fileURLWithPath: parts.dropFirst().joined(separator: " ")), display: true) { _, _, error in
                    MainActor.assumeIsolated {
                        let opened = (CACurrentMediaTime() - began) * 1000
                        turns(4, { _ in }) { t in
                            log(String(format: "PERF popen %.0f ms to shown, next turns ", opened) + t.map { String(format: "%.0f", $0) }.joined(separator: " ") + " ms, memory=\(footprint())MB")
                            next()
                        }
                    }
                }
                return
            case "ptab":
                turns(Int(n.first ?? 6), { k in OpenProjects.shared.showTab(number: k % 2 == 0 ? 1 : 2) }) { t in
                    let h = halves(t)
                    log("PERF ptab: to Home \(h.0); to project \(h.1)"); next()
                }
                return
            case "pdragsel":
                // pdragsel N: presses on the middle of the selected layer and drags it right a point a turn.
                guard let canvas = controller.canvas, let scene = canvas.scene, let id = controller.selection.first,
                      let corners = scene.worldCorners(of: id) else { log("PDRAGSEL none"); break }
                let mid = Vec2(corners.map(\.x).reduce(0, +) / 4, corners.map(\.y).reduce(0, +) / 4)
                let v = canvas.convert(canvas.compositionToView(mid), to: nil)
                let x = Double(v.x), y = Double(window.contentView!.bounds.height - v.y)
                let pressed = CACurrentMediaTime()
                mouse(.leftMouseDown, x, y)
                let press = (CACurrentMediaTime() - pressed) * 1000
                turns(Int(n[0]), { k in mouse(.leftMouseDragged, x + Double(k + 1), y) }) { t in
                    let lifted = CACurrentMediaTime()
                    mouse(.leftMouseUp, x + n[0], y)
                    log(String(format: "PERF pdragsel at %.0f,%.0f press %.1f ms, steps ", x, y, press) + stats(t) + String(format: ", release %.1f ms", (CACurrentMediaTime() - lifted) * 1000) + " sel=\(controller.selectedLayers.map(\.name))")
                    next()
                }
                return
            case "pmode":
                turns(Int(n.first ?? 4), { k in controller.setMode(controller.editor.mode == .design ? .animate : .design) }) { t in
                    log("PERF pmode " + t.map { String(format: "%.0f", $0) }.joined(separator: " ") + " ms, now \(controller.editor.mode) memory=\(footprint())MB"); next()
                }
                return
            case "pselectmany":
                // pselectmany N TIMES: selects the first N layers found, walking the tree, at once
                // (twice, or TIMES times: the first is the dearest, as the panels make what they show).
                var ids: [UUID] = []
                controller.project.forEachLayer { l in if ids.count < Int(n[0]) { ids.append(l.id) } }
                turns(Int(n.count > 1 ? n[1] : 2) * 2, { k in if k % 2 == 0 { controller.select(ids) } else { controller.deselectAll() } }) { t in
                    let h = halves(t)
                    log("PERF pselectmany \(ids.count): select \(h.0); deselect \(h.1)"); next()
                }
                return
            case "cursor":
                let names: [(String, NSCursor)] = [("arrow", Cursors.arrow), ("crosshair", Cursors.crosshair), ("hand", Cursors.hand),
                    ("grabbed", Cursors.handGrabbed), ("h", Cursors.resizeHorizontal), ("v", Cursors.resizeVertical),
                    ("nwse", Cursors.resizeNWSE), ("nesw", Cursors.resizeNESW), ("rTL", Cursors.rotateTopLeft),
                    ("rTR", Cursors.rotateTopRight), ("rBL", Cursors.rotateBottomLeft), ("rBR", Cursors.rotateBottomRight),
                    ("pen", Cursors.pen), ("penAdd", Cursors.penAdd), ("penMove", Cursors.penMove), ("penConnect", Cursors.penConnect),
                    ("moveAll", Cursors.moveAll), ("text", Cursors.text), ("comment", Cursors.comment)]
                log("CURSOR " + (names.first { $0.1 === NSCursor.current }?.0 ?? "other") + " size=\(Cursors.arrow.image.size)"
                    + " ibeamIsOurs=\(NSCursor.iBeam === Cursors.text) arrowIsOurs=\(NSCursor.arrow === Cursors.arrow)")
            case "spacedown":
                let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                         windowNumber: window.windowNumber, context: nil, characters: " ", charactersIgnoringModifiers: " ", isARepeat: false, keyCode: 49)!
                window.sendEvent(e)
            case "spaceup":
                let e = NSEvent.keyEvent(with: .keyUp, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                         windowNumber: window.windowNumber, context: nil, characters: " ", charactersIgnoringModifiers: " ", isARepeat: false, keyCode: 49)!
                window.sendEvent(e)
            case "keycode": key("x", UInt16(n[0]))
            case "down": mouse(.leftMouseDown, n[0], n[1])
            case "to": mouse(.leftMouseDragged, n[0], n[1])
            case "up": mouse(.leftMouseUp, n[0], n[1])
            case "seek": controller.seek(to: n[0])
            case "call":
                switch parts[1] {
                case "duplicate": controller.duplicateSelection()
                // Edit > Select All, which a menu key cannot reach while the
                // test copy is in the background.
                case "selectall": controller.selectAll()
                // File > Duplicate: a copy of the project, opened in the window.
                case "duplicateproject": OpenProjects.shared.active?.duplicate(nil)
                case "shortcuts": OpenProjects.shared.activeEditor?.toggleShortcuts(nil)
                // ⌘K, in the editor or on the home screen, whichever has the window.
                case "search":
                    if let editor = OpenProjects.shared.activeEditor { editor.showSearch(nil) }
                    else { HomeWindowController.shared.showSearch(nil) }
                // Layers go by a clipboard of the kit's own, so a test never
                // writes over what the person has copied. (Copied actions
                // still use the real one.)
                case "copy": controller.copySelection(to: Self.board)
                case "paste": controller.paste(from: Self.board.data(forType: EditorController.pasteboardType) != nil ? Self.board : .general)
                case "undo": controller.store.undoManager.undo()
                case "focuscanvas": controller.editor.focus = .canvas
                case "copyeasing": controller.copyEasing()
                case "pasteeasing": controller.pasteEasing()
                case "copystyle": controller.copyStyle()
                case "pastestyle": controller.pasteStyle()
                case "exportmovie": OpenProjects.shared.activeEditor?.exportFile(nil)
                case "exportframe": OpenProjects.shared.activeEditor?.exportFrame(nil)
                case "staggermenu": OpenProjects.shared.activeEditor?.staggerActions(nil)
                case "frameselection": controller.frameSelection()
                case "group": controller.groupSelection()
                default: log("unknown call \(parts[1])")
                }
            case "spec":
                log("SPEC " + controller.selectedActions.map { "\($0.name) \(String(format: "%.3f", $0.start))+\(String(format: "%.3f", $0.duration)) \($0.easing) \($0.spec)" }.joined(separator: " | ")
                    .replacingOccurrences(of: "MotionModel.", with: ""))
            case "actions":
                log("ACTIONS " + controller.project.actions.sorted { ($0.targetLayerID.uuidString, $0.rowOrder) < ($1.targetLayerID.uuidString, $1.rowOrder) }
                    .map { "\($0.name)[\(controller.project.layer(withID: $0.targetLayerID)?.name ?? "?") r\($0.rowOrder) \(String(format: "%.3f", $0.start))+\(String(format: "%.3f", $0.duration))\($0.isEnabled ? "" : " off")]" }
                    .joined(separator: " ") + " sel=\(controller.selectedActions.map(\.name))")
            case "wait": wait = n[0]
            case "selectlayer":
                // Selects the layer with this name, as a click on its row does.
                let name = parts.dropFirst().joined(separator: " ")
                var found: UUID?
                controller.project.forEachLayer { if $0.name == name, found == nil { found = $0.id } }
                if let found { controller.editor.selection = [found] } else { log("no layer \(name)") }
            case "layeractions":
                // Picks every action of the selected layers, as a marquee over their rows does.
                controller.selectActions(Set(controller.project.actions.filter { controller.editor.selection.contains($0.targetLayerID) }.map(\.id)))
            case "pickbar":
                // Picks the selected layers' Nth Play bar (from 0, in the
                // order they start), as a click on it does.
                let bars = controller.project.actions.filter {
                    guard case .play = $0.spec else { return false }
                    return controller.editor.selection.contains($0.targetLayerID)
                }.sorted { ($0.start, $0.rowOrder) < ($1.start, $1.rowOrder) }
                let i = Int(n.first ?? 0)
                if bars.indices.contains(i) { controller.selectActions([bars[i].id]) } else { log("no bar \(i)") }
            case "level":
                // Sets the selected Play bars' level in percent, or with no
                // bar picked the selected layer's, as the Sound section's
                // slider does (its drag is SwiftUI's, which posted events
                // do not reliably reach).
                let bars = Set(controller.selectedActions.map(\.id))
                let command = bars.isEmpty
                    ? controller.selection.first.flatMap { SoundLevels.setting((n.first ?? 100) / 100, onLayer: $0, in: controller.project) }
                    : SoundLevels.setting((n.first ?? 100) / 100, onBars: bars, in: controller.project)
                controller.begin("Volume")
                if let command { controller.update(command) } else { log("LEVEL nothing to set") }
                controller.end()
            case "levels":
                // Every sound's own level, then each of its Play bars' (a
                // star where the bar holds one of its own), then the clips
                // as they are heard.
                let p = controller.project
                var lines: [String] = []
                p.forEachLayer { layer in
                    guard let sound = layer.content.sound else { return }
                    let bars = p.actions.filter { $0.targetLayerID == layer.id }.sorted { $0.start < $1.start }.compactMap { a -> String? in
                        guard case .play(let play) = a.spec, let level = SoundLevels.level(of: a, in: p) else { return nil }
                        return String(format: "%.2f@%.2f", level, a.start) + (play.volume == nil ? "" : "*")
                    }
                    lines.append("\(layer.name)=\(String(format: "%.2f", sound.volume))[\(bars.joined(separator: " "))]")
                }
                log("LEVELS " + lines.joined(separator: " ") + " heard=" + audioClips(p).map { String(format: "%.2f", $0.volume) }.joined(separator: ","))
            case "groupscene": controller.groupSelectedActionsIntoScene()
            case "copyactions": controller.copySelectedActions()
            case "pasteactions": controller.pasteActions()
            case "duplicateactions": controller.duplicateSelectedActions()
            case "scenes":
                // Every scene, with each member's name, layer and time.
                let p = controller.project
                log("SCENES " + p.scenes.map { scene in
                    scene.name + "{" + scene.actionIDs.compactMap { id in p.actions.first { $0.id == id } }
                        .map { "\($0.name)@\(p.layer(withID: $0.targetLayerID)?.name ?? "?") \(String(format: "%.2f", $0.start))" }
                        .joined(separator: ", ") + "}"
                }.joined(separator: " "))
            case "savepanel":
                if let panel = window.attachedSheet as? NSSavePanel {
                    let url = URL(fileURLWithPath: parts[1])
                    panel.directoryURL = url.deletingLastPathComponent()
                    panel.nameFieldStringValue = url.lastPathComponent
                    log("PANEL name=\(panel.nameFieldStringValue) types=\(panel.allowedContentTypes.map(\.identifier))")
                    window.endSheet(panel, returnCode: .OK)
                } else { log("PANEL none") }
            case "canvasundo":
                controller.canvas?.undo(nil)
            case "text":
                if case .text(let t)? = controller.selectedLayers.first?.content {
                    let c = controller.canvas
                    log("TEXT \(t.text.debugDescription) name=\(controller.selectedLayers.first!.name) editing=\(c?.isEditingText ?? false) sel=\(c?.textSession.map { "\($0.text.selection)" } ?? "-") undo=\(controller.store.undoManager.undoActionName)")
                } else { log("TEXT none") }
            case "path":
                // The selected shape's points and style, and what the canvas
                // is doing with them; with "xy", each point's place in the
                // window, in the steps' coordinates, to click on.
                guard let layer = controller.selectedLayers.first, case .shape(let shape) = layer.content else { log("PATH none"); break }
                let c = controller.canvas
                let session = c?.pathSession
                func f(_ v: Double) -> String { String(format: "%.1f", v) }
                var line = "PATH \(layer.name) "
                if case .path(let p) = shape.geometry {
                    line += p.subpaths.map { sub in
                        (sub.isClosed ? "closed[" : "open[") + sub.points.map { pt in
                            "\(f(pt.position.x)),\(f(pt.position.y))" + (pt.inHandle == .zero && pt.outHandle == .zero ? ""
                                : " i\(f(pt.inHandle.x)),\(f(pt.inHandle.y)) o\(f(pt.outHandle.x)),\(f(pt.outHandle.y))")
                        }.joined(separator: "; ") + "]"
                    }.joined(separator: " ")
                } else {
                    line += "geometry=\(shape.geometry)".replacingOccurrences(of: "MotionModel.", with: "")
                }
                line += " size=\(f(layer.size.width)),\(f(layer.size.height)) pos=\(f(layer.transform.position.x)),\(f(layer.transform.position.y))"
                line += " anchor=\(f(layer.transform.anchor.x)),\(f(layer.transform.anchor.y)) fills=\(shape.fills.count) strokes=\(shape.strokes.count)"
                line += " editing=\(c?.isEditingPoints ?? false) drawing=\(session?.drawingFrom.map { "\($0.subpath).\($0.index)" } ?? "-")"
                line += " picked=\(session?.selected.sorted().map { "\($0.subpath).\($0.index)" } ?? []) undo=\(controller.store.undoManager.undoActionName)"
                if parts.count > 1, parts[1] == "xy", let c, let s = session, let path = c.sessionPath(s), let t = c.pathTransform(s) {
                    let h = window.contentView!.bounds.height
                    func xy(_ p: Vec2) -> String {
                        let v = c.convert(c.compositionToView(t.apply(p)), to: nil)
                        return "\(Int(v.x.rounded())),\(Int((h - v.y).rounded()))"
                    }
                    line += " xy=" + PathEditing.refs(in: path).map { ref -> String in
                        let p = PathEditing.point(ref, in: path)!
                        return "\(ref.subpath).\(ref.index)@\(xy(p.position))"
                            + (p.inHandle == .zero ? "" : " in@\(xy(p.position + p.inHandle))")
                            + (p.outHandle == .zero ? "" : " out@\(xy(p.position + p.outHandle))")
                    }.joined(separator: " ")
                }
                log(line)
            case "actiongradient", "fillgradient":
                // Makes the selected Colour or Stroke actions end on a
                // gradient from red to blue (linear, left to right, or with
                // "radial" from the middle), or the selected layer's top
                // fill, as picking it in the inspector does with stops of
                // the kit's choosing.
                let radial = parts.count > 1 && parts[1] == "radial"
                let g = MotionModel.Gradient(stops: [GradientStop(position: 0, color: RGBA(1, 0, 0)),
                                                     GradientStop(position: 1, color: RGBA(0, 0, 1))],
                                             start: radial ? Vec2(0.5, 0.5) : Vec2(0, 0.5), end: Vec2(1, 0.5))
                let paint: Paint = radial ? .radialGradient(g) : .linearGradient(g)
                if parts[0] == "actiongradient" {
                    controller.editActions("Gradient") { a in a = a.with(paint, initial: false) }
                } else if var layer = controller.selectedLayers.first, var look = layer.look, let top = look.topFillIndex {
                    look.fills[top].paint = paint
                    layer.look = look
                    controller.perform(.batch([.updateLayers([layer])], name: "Gradient"))
                } else { log("FILLGRADIENT none") }
            case "gradient":
                // The gradient line the canvas shows: whose, which paint, its
                // stops, and its ends and stops in the window, to drag.
                guard let c = controller.canvas, let place = c.gradientPlace() else { log("GRADIENT none"); break }
                let h = window.contentView!.bounds.height
                func xy(_ p: CGPoint) -> String {
                    let v = c.convert(p, to: nil)
                    return "\(Int(v.x.rounded())),\(Int((h - v.y).rounded()))"
                }
                func f(_ v: Double) -> String { String(format: "%.3f", v) }
                let g = place.gradient
                log("GRADIENT \(place.layer.name) slot=\(place.edit.slot) action=\(place.action?.name ?? "-") start=\(f(g.start.x)),\(f(g.start.y)) end=\(f(g.end.x)),\(f(g.end.y))"
                    + " stops=\(g.stops.map { f($0.position) }) startxy=\(xy(place.start)) endxy=\(xy(place.end))"
                    + " aspect=\(f(g.aspect)) acrossxy=\(place.across.map(xy) ?? "-")"
                    + " time=\(String(format: "%.3f", controller.editor.time)) undo=\(controller.store.undoManager.undoActionName)")
            case "library":
                // The home screen's folders and projects, each with its folder.
                let lib = HomeWindowController.shared.library
                lib.refresh()
                log("LIBRARY folders=\(lib.folders.map { "\($0.name)(\(lib.count(in: $0)))" }) shown=\(lib.showsTrash ? "Trash" : lib.selectedFolder?.lastPathComponent ?? "All") items=\(lib.items.map { "\($0.folder?.lastPathComponent ?? "-")/\($0.name)" }.sorted())"
                    + " trash=\(lib.trashed.map { "\($0.folder?.lastPathComponent ?? "-")/\($0.name)(\(lib.daysLeft($0).map(String.init) ?? "forever"))" })")
            case "trashproject":
                // A home screen project to Twine's Trash, as its menu's Move to Trash does.
                let lib = HomeWindowController.shared.library
                if let item = lib.items.first(where: { $0.name == parts[1] }) { lib.moveToTrash(item) } else { log("no project \(parts[1])") }
            case "trashfolder":
                // A folder to the Trash, as its menu does (asking first only when it holds other things).
                let lib = HomeWindowController.shared.library
                if let folder = lib.folders.first(where: { $0.name == parts[1] }) { lib.moveToTrash(folder) } else { log("no folder \(parts[1])") }
            case "newfolder":
                HomeWindowController.shared.library.newFolder(named: parts[1])
            case "putback":
                // A project in the Trash back where it came from, as its menu's Put Back does.
                let lib = HomeWindowController.shared.library
                if let item = lib.trashed.first(where: { $0.name == parts[1] }) { lib.putBack(item) } else { log("no trashed project \(parts[1])") }
            case "showtrash":
                HomeWindowController.shared.library.showTrash()
            case "trashage":
                // Makes a project in the Trash look DAYS days old there, then refreshes, which
                // deletes it if the Trash keeps projects for less.
                let file = Creations.trashFolder.appendingPathComponent("Trashed.json")
                if var all = (try? Data(contentsOf: file)).flatMap({ try? JSONSerialization.jsonObject(with: $0) as? [String: [String: Any]] }),
                   let key = all.keys.first(where: { ($0 as NSString).deletingPathExtension == parts[1] }), let days = Double(parts[2]) {
                    all[key]?["trashed"] = Date().addingTimeInterval(-days * 86_400).timeIntervalSinceReferenceDate
                    try? JSONSerialization.data(withJSONObject: all).write(to: file)
                    HomeWindowController.shared.library.refresh()
                } else { log("no trashed project \(parts[1])") }
            case "moveproject":
                // Moves a home screen project into a folder by name, or out with "-",
                // as dropping its card on a folder or All Projects does.
                let lib = HomeWindowController.shared.library
                if let item = lib.items.first(where: { $0.name == parts[1] }) {
                    lib.move(item.url, to: parts[2] == "-" ? nil : lib.folders.first { $0.name == parts[2] }?.url)
                } else { log("no project \(parts[1])") }
            case "templategallery":
                // Raises Home's New from Template card, as its button does.
                HomeWindowController.shared.library.pickingTemplate = true
            case "newfromtemplate":
                // A project from a template by its id, as picking it on Home's card does.
                if let kind = TemplateKind(rawValue: parts[1]) {
                    HomeWindowController.shared.library.newProject(from: kind)
                } else { log("unknown template \(parts[1])") }
            case "showfolder":
                let lib = HomeWindowController.shared.library
                lib.selectedFolder = parts[1] == "-" ? nil : lib.folders.first { $0.name == parts[1] }?.url
            case "info":
                // A home screen project's Info card, as its right-click menu's Info does.
                let lib = HomeWindowController.shared.library
                if let item = lib.items.first(where: { $0.name == parts[1] }) { lib.info = item } else { log("no project \(parts[1])") }
            case "onboarding":
                // Raises the onboarding card, as Help > Show Onboarding does.
                OnboardingState.shared.show()
                if parts.count > 1, let page = Int(parts[1]) {
                    OnboardingState.shared.page = page
                    // As landing on the folder page does to its video: the
                    // turn's last part, then the wait.
                    if page == 1 {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.26 + OnboardingState.folderVideoWait) {
                            OnboardingState.shared.folderPageLanded = true
                            OnboardingState.shared.folderPlays += 1
                        }
                    }
                }
            case "folderchosen":
                // As choosing a different folder on the onboarding's folder
                // page does to its video, without the panel.
                OnboardingState.shared.folderPlays += 1
            case "home":
                // Home, as its tab does.
                HomeWindowController.shared.showWindow(nil)
            case "settings":
                // Home's Settings page, as its sidebar row shows it.
                HomeWindowController.shared.showWindow(nil)
                HomeWindowController.shared.library.showsSettings = true
            case "canvasblur":
                // Settings > Canvas > Motion blur, as its switch sets it
                // (the test copy's own settings, never the user's).
                if parts.count > 1 { AppSettings.shared.showsMotionBlur = parts[1] == "on" }
                log("CANVASBLUR \(AppSettings.shared.showsMotionBlur ? "on" : "off")")
            case "target":
                // Who would answer a menu command (`target saveDocument:`),
                // found as AppKit finds it: up the window's responder chain
                // from whatever has the keyboard. Menu commands cannot be
                // sent to the test copy, whose window is never active, so
                // this checks the road they take. `run` sends it as well.
                let action = Selector(parts[1])
                var responder: NSResponder? = window.firstResponder
                var found: NSResponder?
                while let r = responder, found == nil {
                    if r.responds(to: action) { found = r }
                    responder = r.nextResponder
                }
                let named = found.map { r -> String in
                    let project = ((r as? NSWindowController)?.document as? ProjectDocument)?.name
                    return String(describing: type(of: r)) + (project.map { "(\($0))" } ?? "")
                } ?? "-"
                log("TARGET \(parts[1]) \(named)")
                if parts.count > 2, parts[2] == "run", let found { _ = found.perform(action, with: nil) }
            case "tabs":
                // The tabs in order, the showing one starred, and what the
                // window would undo.
                let undo = window.undoManager
                log("TABS \(tabs()) undo=\(undo?.canUndo == true ? undo?.undoActionName ?? "?" : "-") title=\(window.title)")
            case "tab":
                // A tab by its Command-number: 1 is Home, 9 the last.
                OpenProjects.shared.showTab(number: Int(n.first ?? 1))
            case "nexttab": OpenProjects.shared.showNeighbour(forward: true)
            case "prevtab": OpenProjects.shared.showNeighbour(forward: false)
            case "closetab":
                // The showing project's tab, or the one with that Command-number.
                if let number = n.first.map({ Int($0) - 2 }), OpenProjects.shared.tabs.indices.contains(number) {
                    OpenProjects.shared.close(OpenProjects.shared.tabs[number])
                } else {
                    OpenProjects.shared.closeActive()
                }
            case "movetab":
                // A project's tab from one place to another, counted from 0.
                if n.count > 1 { OpenProjects.shared.move(from: Int(n[0]), to: Int(n[1])) }
            case "newtab":
                // The New project tab, as the plus button and Command-T open it.
                (NSApp.delegate as? AppDelegate)?.showNewTabMenu(nil)
            case "tabkey":
                // The window's own tab keys, handed to it as a key press
                // would be: a digit is Command with it, `tab` Control-Tab,
                // `shifttab` Control-Shift-Tab.
                let digit = parts[1].count == 1
                let flags: NSEvent.ModifierFlags = digit ? .command : parts[1] == "shifttab" ? [.control, .shift] : .control
                let chars = digit ? parts[1] : "\t"
                let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                                         windowNumber: window.windowNumber, context: nil, characters: chars, charactersIgnoringModifiers: chars,
                                         isARepeat: false, keyCode: digit ? 18 : 48)!
                log("TABKEY handled=\(window.performKeyEquivalent(with: e))")
            case "closewindow":
                // Closes the window, as its red button does, which quits:
                // the last step of a script. With a number, that tab is
                // shown first and the window closed at once, so a change
                // just made in another tab is still unsaved in the background.
                if let number = n.first { OpenProjects.shared.showTab(number: Int(number)) }
                log("done closing the window, tabs=[\(tabs())]")
                window.performClose(nil)
                return
            case "openfile":
                // Opens a project in a tab, as a double-click in the Finder does.
                NSDocumentController.shared.openDocument(withContentsOf: URL(fileURLWithPath: parts[1]), display: true) { _, _, error in
                    if let error { log("OPEN error \(error.localizedDescription)") }
                }
            case "import":
                controller.importMedia(parts.dropFirst().map { URL(fileURLWithPath: $0) })
            case "usemask":
                // Object > Use as Mask on the selection.
                controller.useSelectionAsMask()
            case "turn3d":
                // The selected 3D object's own turn, as its section's fields set it: turn3d X Y Z.
                let v = parts.dropFirst().compactMap(Double.init)
                if v.count == 3, let id = controller.selection.first {
                    controller.edit(id) { $0.model?.turn = Turn3D(x: v[0], y: v[1], z: v[2]) }
                } else { log("TURN3D none") }
            case "motionblur":
                // Motion blur on the picked bars, as its switch and Amount set it: motionblur PERCENT, 0 for off.
                let v = (Double(parts.count > 1 ? parts[1] : "") ?? 0) / 100
                controller.editActions("Motion Blur") { $0.motionBlur = v > 0 ? min(v, 1) : nil }
            case "frame3d":
                // The selected frame put in 3D, its space turned: frame3d ORBITX ORBITY.
                if let id = controller.selection.first {
                    controller.edit(id) { l in
                        var space = l.space3D ?? Space3D()
                        space.orbit = Vec2(Double(parts.count > 1 ? parts[1] : "") ?? 0, Double(parts.count > 2 ? parts[2] : "") ?? 0)
                        l.space3D = space
                    }
                }
            case "surface":
                // The selected layer's Surface, as its Mask section sets it: surface NAME, or surface alone for the whole object. Logs what there is to choose.
                if let id = controller.selection.first, let object = controller.project.mask(over: id)?.model {
                    let name = parts.dropFirst().joined(separator: " ")
                    controller.edit(id) { $0.maskSurface = name.isEmpty ? nil : name }
                    log("SURFACE \(name.isEmpty ? "whole" : name) of \(controller.media.object(object.mediaID)?.surfaces ?? [])")
                } else { log("SURFACE none") }
            case "object":
                // The selected 3D object's look, as its section's fields set it: object perspective|light|colour|shading V [V].
                if let id = controller.selection.first, parts.count > 2 {
                    let v = Double(parts[2]) ?? 0
                    controller.edit(id) { l in
                        switch parts[1] {
                        case "perspective": l.model?.perspective = v / 100
                        case "light": l.model?.light = ObjectLight(angle: v, height: parts.count > 3 ? Double(parts[3]) ?? 40 : 40)
                        case "colour": l.model?.color = RGBA(hex: parts[2])
                        case "shading": l.model?.shading = v / 100
                        default: log("OBJECT unknown \(parts[1])")
                        }
                    }
                } else { log("OBJECT none") }
            case "pastefigma":
                // As Paste with a copy from the Figma plugin on the clipboard,
                // without touching the clipboard in use.
                guard let text = try? String(contentsOfFile: parts[1], encoding: .utf8) else { log("PASTEFIGMA unreadable"); break }
                controller.pasteFromFigma(text)
            case "pastefigmacopy":
                // As Paste with Figma's own copy on the clipboard (its HTML
                // saved to a file), downloading its pictures from Figma.
                guard let html = try? String(contentsOfFile: parts[1], encoding: .utf8) else { log("PASTEFIGMACOPY unreadable"); break }
                controller.pasteFigmaCopy(html)
            case "pasteimage", "pastefile":
                // As Paste with a copied picture (its bytes as `parts[2]`: png,
                // tiff or jpeg, png by default) or a file copied in the Finder,
                // on a pasteboard of the kit's own, leaving the clipboard alone.
                let board = NSPasteboard(name: NSPasteboard.Name("com.nidhin.twine.selftest"))
                board.clearContents()
                let url = URL(fileURLWithPath: parts[1])
                if parts[0] == "pastefile" {
                    board.writeObjects([url as NSURL])
                } else {
                    guard let data = try? Data(contentsOf: url) else { log("PASTEIMAGE unreadable"); break }
                    let kind = parts.count > 2 ? parts[2] : "png"
                    board.setData(data, forType: kind == "tiff" ? .tiff : kind == "jpeg" ? NSPasteboard.PasteboardType("public.jpeg") : .png)
                }
                controller.paste(from: board)
            case "window":
                // The window's size and the smallest it may be made.
                log("WINDOW frame=\(window.frame.size) min=\(window.minSize) contentMin=\(window.contentMinSize)")
            case "audio":
                // The preview's sound: whether its renderer is playing, its
                // clock against the playhead, and its reading.
                log("AUDIO time=\(String(format: "%.3f", controller.editor.time)) \(controller.audioState)")
            case "composition":
                let c = controller.project.composition
                log("COMPOSITION \(c.width)x\(c.height) notice=\(controller.editor.notice?.text ?? "-")")
            case "replace":
                // As Replace in the inspector, with the file handed in rather
                // than chosen in the panel, which runs in another process.
                guard let id = controller.selection.first else { log("REPLACE none"); break }
                controller.replaceMedia(of: id, with: URL(fileURLWithPath: parts[1]))
            case "fillpicture":
                guard let id = controller.selection.first else { log("FILLPICTURE none"); break }
                controller.fillWithPicture(id, from: URL(fileURLWithPath: parts[1]))
            case "mode":
                guard let id = controller.selection.first, let mode = ImageScaleMode(rawValue: parts[1]) else { log("MODE none"); break }
                controller.setPictureMode(id, mode)
            case "turn":
                guard let id = controller.selection.first else { log("TURN none"); break }
                controller.turnPicture(id)
            case "blend":
                guard let mode = BlendMode(rawValue: parts[1]) else { log("BLEND unknown"); break }
                controller.editSelection { $0.blendMode = mode }
            case "effect":
                // Adds a drop or inner shadow, as the Effects menu does, with
                // an offset and colour to see: effect inner|drop DX DY BLUR HEX.
                // `effect hatching` adds Charcoal Hatching as it starts.
                if parts[1] == "hatching" {
                    controller.editSelection { $0.effects.append(Effect(kind: .hatching(Hatching()))) }
                    break
                }
                let shadow = DropShadow(color: RGBA(hex: parts[5]) ?? .black, offset: Vec2(n[0], n[1]), blur: n[2], opacity: 1)
                controller.editSelection { $0.effects.append(Effect(kind: parts[1] == "inner" ? .innerShadow(shadow) : .dropShadow(shadow))) }
            case "tree":
                // Every layer, indented under its parent, with its kind, box,
                // place in its parent and clipping.
                func walk(_ layers: [Layer], _ depth: Int) {
                    for l in layers.reversed() {
                        let kind = l.isFrame ? "frame" : l.isGroup ? "group" : l.picture != nil ? "picture" : "\(l.content)".prefix(5).description
                        var clip = ""
                        if case .group(let g) = l.content { clip = g.clipsContent ? " clips" : "" }
                        let fills = l.look.map { " fills=\($0.fills.count) strokes=\($0.strokes.count)" } ?? ""
                        log("TREE " + String(repeating: "  ", count: depth) + "\(l.name) \(kind) pos=\(Int(l.transform.position.x)),\(Int(l.transform.position.y)) size=\(Int(l.size.width))x\(Int(l.size.height)) scale=\(l.transform.scale.x)\(clip)\(fills)")
                        walk(l.children, depth + 1)
                    }
                }
                walk(controller.project.layers, 0)
                log("TREE undo=\(controller.store.undoManager.undoActionName) sel=\(controller.selectedLayers.map(\.name))")
            case "picture":
                // The selected layer's picture or video, and while cropping,
                // where the picture's corners and the layer's are in the
                // window, in the steps' coordinates, to drag.
                guard let layer = controller.selectedLayers.first else { log("PICTURE none"); break }
                func f(_ v: Double) -> String { String(format: "%.3f", v) }
                var line = "PICTURE \(layer.name) size=\(Int(layer.size.width))x\(Int(layer.size.height))"
                line += " pos=\(Int(layer.transform.position.x)),\(Int(layer.transform.position.y))"
                if let (i, p) = layer.picture {
                    let file = controller.project.media.first { $0.id == p.mediaID }?.originalName ?? "?"
                    line += " fill=\(i) file=\(file) mode=\(p.mode.rawValue) turns=\(p.turns) opacity=\(f(p.opacity))"
                    line += " crop=\(f(p.crop.x)),\(f(p.crop.y)),\(f(p.crop.width)),\(f(p.crop.height)) tile=\(f(p.tileScale))"
                } else if case .video(let v) = layer.content {
                    let file = controller.project.media.first { $0.id == v.mediaID }?.originalName ?? "?"
                    line += " video=\(file) fit=\(v.fit.rawValue)"
                } else {
                    line += " no picture"
                }
                line += " actions=\(controller.project.actions(on: layer.id).count) media=\(controller.project.media.count)"
                line += " cropping=\(controller.canvas?.isCropping ?? false) undo=\(controller.store.undoManager.undoActionName)"
                if let c = controller.canvas, let marks = c.cropMarks(), let box = c.cropBoxCorners {
                    let h = window.contentView!.bounds.height
                    func xy(_ p: CGPoint) -> String {
                        let v = c.convert(p, to: nil)
                        return "\(Int(v.x.rounded())),\(Int((h - v.y).rounded()))"
                    }
                    line += " picturexy=" + marks.corners.map(xy).joined(separator: " ") + " boxxy=" + box.map(xy).joined(separator: " ")
                }
                log(line)
            case "save":
                // How long the save took from start to finish. It is written
                // on a background thread, so this is not how long the app
                // froze: `psave` measures that.
                let began = Date()
                OpenProjects.shared.active?.autosave(withImplicitCancellability: false) { _ in
                    log("SAVE \(Int(Date().timeIntervalSince(began) * 1000)) ms")
                }
            case "quit":
                // Quits as Quit Twine does, at once: after an edit or a
                // `save`, to check the quit waits for the save.
                NSApp.terminate(nil)
            case "psave":
                // Saves, and logs how long the main thread was held: by the
                // call that starts the save, and the longest it then went
                // without a turn until the save finished.
                final class Beat { var last = 0.0; var worst = 0.0; var total: Double?; var edited = false }
                let beat = Beat()
                let began = CACurrentMediaTime()
                beat.edited = OpenProjects.shared.active?.isDocumentEdited ?? false
                OpenProjects.shared.active?.autosave(withImplicitCancellability: false) { error in
                    MainActor.assumeIsolated {
                        beat.total = (CACurrentMediaTime() - began) * 1000
                        if let error { log("PSAVE error \(error.localizedDescription)") }
                    }
                }
                let call = (CACurrentMediaTime() - began) * 1000
                beat.last = CACurrentMediaTime()
                func pulse() {
                    let now = CACurrentMediaTime()
                    beat.worst = max(beat.worst, (now - beat.last) * 1000)
                    beat.last = now
                    if let total = beat.total {
                        log(String(format: "PERF psave edited=%@ main thread held %.1f ms by the call, then %.1f ms at most; done after %.0f ms",
                                   beat.edited ? "yes" : "no", call, beat.worst, total))
                        next()
                    } else {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.001) { pulse() }
                    }
                }
                pulse(); return
            case "waitexport":
                func poll() {
                    if controller.editor.exports.isExporting { DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { poll() } } else { next() }
                }
                poll(); return
            default: log("unknown step \(steps[i])")
            }
            next()
        }
    }
}
#else
/// Compiled only into the test copy (make-test-app.sh): anywhere else the
/// hook does nothing, even if it was left in.
enum SelfTest {
    static func run(window: NSWindow, controller: EditorController, menus: MenuHost) {}
}
#endif
