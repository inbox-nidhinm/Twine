import Foundation
import MotionModel
import MotionEvaluation
import MotionEditing
import MotionExport

/// Twine's tools for AI apps (Claude, Cursor and anything else that speaks
/// the Model Context Protocol). Every change goes through `EditorCommand`
/// as one undo step, the same road the canvas and the inspector take, so
/// it shows at once and undoes with ⌘Z.
@MainActor
public final class TwineAgent {
    public let host: AgentHost

    public init(host: AgentHost) { self.host = host }

    /// A protocol server answering with these tools. It keeps them (and
    /// so the host) for as long as it lives.
    public func server(version: String) -> MCPServer {
        MCPServer(name: "twine", version: version, instructions: Self.instructions, tools: Self.tools) { name, arguments in
            await self.call(name, arguments)
        }
    }

    /// A server that knows the tools but has no project, for the bridge:
    /// it answers the handshake and the tool list, and hands tool calls on.
    public static func listing(version: String) -> MCPServer {
        MCPServer(name: "twine", version: version, instructions: instructions, tools: tools) { _, _ in
            .error("Tools are run by Twine itself.")
        }
    }

    public func call(_ name: String, _ arguments: JSONValue) async -> ToolOutput {
        do {
            return try await run(name, Arguments(arguments))
        } catch let error as AgentError {
            return .error(error.description)
        } catch let error as LocalizedError {
            return .error(error.errorDescription ?? "\(error)")
        } catch {
            return .error("\(error)")
        }
    }

    private func run(_ name: String, _ a: Arguments) async throws -> ToolOutput {
        switch name {
        case "get_status": return .json(status())
        case "list_projects": return .json(listProjects())
        case "open_project": return try await openProject(a)
        case "new_project": return try await newProject(a)
        case "get_project": return try getProject(a)
        case "describe": return try describe(a)
        case "add_layer": return try addLayer(a)
        case "update_layers": return try updateLayers(a)
        case "delete": return try delete(a)
        case "arrange_layers": return try arrange(a)
        case "add_action": return try addAction(a)
        case "add_preset": return try addPreset(a)
        case "update_actions": return try updateActions(a)
        case "add_template": return try await addTemplate(a)
        case "set_composition": return try setComposition(a)
        case "set_view": return try setView(a)
        case "undo": return try undo(a)
        case "render_frame": return try await render(a)
        case "import_media": return try await importMedia(a)
        case "export": return try await export(a)
        case "add_comment": return try addComment(a)
        case "update_comment": return try updateComment(a)
        default: throw AgentError("There is no tool called \(name)")
        }
    }

    // MARK: Reading

    private func project() throws -> Project {
        guard let project = host.store?.project else {
            throw AgentError("No project is open in Twine. Use list_projects and open_project, or new_project.")
        }
        return project
    }

    private func perform(_ command: EditorCommand) throws {
        do {
            try host.perform(command)
        } catch let error as EditorError {
            throw Self.agentError(error)
        }
    }

    static func agentError(_ error: EditorError) -> AgentError {
        switch error {
        case .notFound(let id): AgentError("Nothing in the project has the id \(id.uuidString)")
        case .duplicateID(let id): AgentError("The id \(id.uuidString) is already used")
        case .invalidMove: AgentError("A layer cannot go inside itself, and grouped layers must share a parent")
        case .invalidValue: AgentError("A value is out of range (times run from 0 to a day, sizes must be above 0)")
        }
    }

    func status() -> JSONValue {
        var o: [String: JSONValue] = [
            "app": "Twine",
            "showing": .string(host.store == nil ? "home" : "project"),
        ]
        if let project = host.store?.project {
            o["project"] = .string(host.projectURL?.deletingPathExtension().lastPathComponent ?? "Untitled")
            if let url = host.projectURL { o["path"] = .string(url.path) }
            o["mode"] = .string(host.isAnimating ? "animate" : "design")
            o["playhead"] = ProjectOutline.number(host.playhead)
            o["composition"] = ProjectOutline.composition(project.composition)
            var count = 0
            project.forEachLayer { _ in count += 1 }
            o["layer_count"] = .number(Double(count))
            o["action_count"] = .number(Double(project.actions.count))
            o["selected_layers"] = .array(host.selectedLayers.sorted { $0.precedes($1) }.map { .string($0.uuidString) })
            o["selected_actions"] = .array(host.selectedActions.sorted { $0.precedes($1) }.map { .string($0.uuidString) })
            if let undo = host.store?.undoManager.undoActionName, host.store?.undoManager.canUndo == true {
                o["undo"] = .string(undo)
            }
        }
        return .object(o)
    }

    private func listProjects() -> JSONValue {
        let formatter = ISO8601DateFormatter()
        return ["projects": .array(host.projects().sorted { $0.modified > $1.modified }.map { p in
            var o: [String: JSONValue] = ["name": .string(p.name), "path": .string(p.url.path),
                                          "modified": .string(formatter.string(from: p.modified))]
            if let folder = p.folder { o["folder"] = .string(folder) }
            if p.url.resolvingSymlinksInPath() == host.projectURL?.resolvingSymlinksInPath() { o["open"] = true }
            return .object(o)
        })]
    }

    private func openProject(_ a: Arguments) async throws -> ToolOutput {
        let url: URL
        if let path = a.string("path") {
            url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
            guard url.pathExtension == ProjectFormat.fileExtension, FileManager.default.fileExists(atPath: url.path) else {
                throw AgentError("There is no Twine project at \(path)")
            }
        } else if let name = a.string("name") {
            let all = host.projects()
            let wanted = name.lowercased()
            let found = all.first { $0.name.lowercased() == wanted }
                ?? all.filter { $0.name.lowercased().contains(wanted) }.max { $0.modified < $1.modified }
            guard let found else { throw AgentError("No project is called \(name). list_projects shows them all.") }
            url = found.url
        } else {
            throw AgentError("Give the project's name or path")
        }
        try await host.openProject(at: url)
        return .json(status())
    }

    private func newProject(_ a: Arguments) async throws -> ToolOutput {
        var composition = host.newComposition
        try setComposition(&composition, from: a)
        var made = Project(composition: composition)
        if let name = a.string("template") {
            let kind = try template(named: name)
            made = Templates.project(kind, composition: composition)
        }
        try await host.newProject(named: a.string("name"), project: made)
        return .json(status())
    }

    private func getProject(_ a: Arguments) throws -> ToolOutput {
        let p = try project()
        let layerIDs = try a.ids("layer_ids"), actionIDs = try a.ids("action_ids")
        if !layerIDs.isEmpty || !actionIDs.isEmpty {
            var layers: [JSONValue] = []
            for id in layerIDs {
                guard let layer = p.layer(withID: id) else { throw AgentError("No layer has the id \(id.uuidString)") }
                layers.append(try JSONValue.encoding(layer))
            }
            let wanted = Set(actionIDs), owners = Set(layerIDs)
            let actions = try p.actions.filter { wanted.contains($0.id) || owners.contains($0.targetLayerID) }
                .map { try JSONValue.encoding($0) }
            if let missing = wanted.first(where: { id in !p.actions.contains { $0.id == id } }) {
                throw AgentError("No action has the id \(missing.uuidString)")
            }
            return .json(["layers": .array(layers), "actions": .array(actions)])
        }
        if try a.bool("full") == true {
            return .json(try JSONValue.encoding(p))
        }
        let parent = try a.id("parent_id")
        if let parent, p.layer(withID: parent)?.isGroup != true { throw AgentError("parent_id must be a group or frame") }
        let include: ProjectOutline.Include?
        switch a.string("include") {
        case nil, "all", "both": include = nil
        case let name?:
            guard let half = ProjectOutline.Include(rawValue: name) else { throw AgentError("include is layers or actions") }
            include = half
        }
        let depth = try a.int("depth")
        if let depth, depth < 1 { throw AgentError("depth is 1 or more") }
        let offset = try a.int("offset") ?? 0
        if offset < 0 { throw AgentError("offset is 0 or more") }
        return .json(ProjectOutline.project(p, parent: parent, depth: depth, include: include, offset: offset))
    }

    private func describe(_ a: Arguments) throws -> ToolOutput {
        let topic = a.string("topic")?.lowercased() ?? "everything"
        guard let value = AgentCatalog.describe(topic) else {
            throw AgentError("Topics are layers, actions, presets, templates, easing or everything")
        }
        return .json(value)
    }

    // MARK: Layers

    private func addLayer(_ a: Arguments) throws -> ToolOutput {
        if a.has("layers") { return try addLayers(a) }
        let p = try project()
        let parentID = try a.id("parent_id")
        let layer = try makeLayer(a, in: p, parentID: parentID)
        try perform(.batch([.insertLayers([layer], parentID: parentID, index: try a.int("index"))], name: "Add \(layer.name)"))
        let added = host.store?.project.layer(withID: layer.id) ?? layer
        return .json(["id": .string(layer.id.uuidString), "layer": ProjectOutline.layer(added)])
    }

    /// Many layers in one call, as one undo step: each item over the call's
    /// own settings, made in order against the project as it grows, so an
    /// item can go inside a frame or group made earlier in the list, named
    /// by the `ref` given to it. Gives back the ids in order, and the refs.
    private func addLayers(_ a: Arguments) throws -> ToolOutput {
        var working = try project()
        let items = try a.objects("layers")
        guard !items.isEmpty else { throw AgentError("layers is empty") }
        var refs: [String: UUID] = [:]
        var commands: [EditorCommand] = []
        var ids: [JSONValue] = []
        for (n, raw) in items.enumerated() {
            let item = raw.over(a, except: ["layers", "ref"])
            try numbered("layers", n) {
                var parentID: UUID?
                if let parent = item.string("parent_id") { parentID = try refs[parent] ?? item.requiredID("parent_id") }
                let layer = try makeLayer(item, in: working, parentID: parentID)
                let index = try item.int("index")
                do {
                    try EditorCommand.insertLayers([layer], parentID: parentID, index: index).apply(to: &working)
                } catch let error as EditorError { throw Self.agentError(error) }
                // Layers going in front of the same parent go in as one
                // command, which the project takes in one walk.
                if index == nil, case .insertLayers(let earlier, let parent, nil)? = commands.last, parent == parentID {
                    commands[commands.count - 1] = .insertLayers(earlier + [layer], parentID: parentID, index: nil)
                } else {
                    commands.append(.insertLayers([layer], parentID: parentID, index: index))
                }
                if let ref = raw.string("ref") {
                    guard refs[ref] == nil else { throw AgentError("the ref \(ref) is given twice") }
                    refs[ref] = layer.id
                }
                ids.append(.string(layer.id.uuidString))
            }
        }
        try perform(.batch(commands, name: "Add \(items.count) Layers"))
        var o: [String: JSONValue] = ["ids": .array(ids)]
        if !refs.isEmpty { o["refs"] = .object(refs.mapValues { .string($0.uuidString) }) }
        return .json(.object(o))
    }

    /// An item's errors say which item it was.
    private func numbered<T>(_ list: String, _ n: Int, _ body: () throws -> T) throws -> T {
        do { return try body() } catch let error as AgentError { throw AgentError("\(list)[\(n)]: \(error.description)") }
    }

    /// A new layer as `a` asks, not yet in the project.
    private func makeLayer(_ a: Arguments, in p: Project, parentID: UUID?) throws -> Layer {
        guard let type = a.string("type")?.lowercased() else { throw AgentError("type is needed") }
        let parentSize: Size2
        if let parentID {
            guard let parent = p.layer(withID: parentID), parent.isGroup else {
                throw AgentError("parent_id must be a group or frame")
            }
            parentSize = parent.size
        } else {
            parentSize = p.composition.size
        }
        let name = a.string("name")
        func box(_ w: Double, _ h: Double) throws -> Box {
            let width = try a.number("width") ?? w, height = try a.number("height") ?? h
            guard width >= 0, height >= 0 else { throw AgentError("width and height cannot be below 0") }
            let x = try a.number("x") ?? (parentSize.width - width) / 2
            let y = try a.number("y") ?? (parentSize.height - height) / 2
            return Box(origin: Vec2(x, y), size: Size2(width, height))
        }

        var layer: Layer
        switch type {
        case "rectangle", "ellipse", "polygon", "star", "line":
            let kind = LayerFactory.ShapeKind(rawValue: type)!
            layer = LayerFactory.shape(kind, in: try box(200, type == "line" ? 0 : 200),
                                       name: name ?? LayerFactory.nextName(kind.title, in: p))
            if case .shape(var shape) = layer.content {
                if let sides = try a.int("sides"), case .polygon(_, let r) = shape.geometry {
                    shape.geometry = .polygon(sides: FileSafety.corners(sides), cornerRadius: r)
                }
                if let points = try a.int("points"), case .star(_, let inner, let r) = shape.geometry {
                    shape.geometry = .star(points: FileSafety.corners(points), innerRadius: inner, cornerRadius: r)
                }
                layer.content = .shape(shape)
            }
        case "frame":
            layer = LayerFactory.frame(in: try box(400, 300), name: name ?? LayerFactory.nextName("Frame", in: p))
        case "group":
            layer = LayerFactory.group(in: try box(0, 0), children: [], name: name ?? LayerFactory.nextName("Group", in: p))
        case "text":
            let at = Vec2(try a.number("x") ?? 0, try a.number("y") ?? 0)
            layer = LayerFactory.text(at: at, name: name ?? "Text")
        default:
            throw AgentError("type must be rectangle, ellipse, polygon, star, line, text, frame or group")
        }
        let (styled, _) = try style(layer, a, in: p)
        layer = styled
        if layer.isText {
            if let w = try a.number("width") { layer = layer.resized(width: w) }
            if name == nil, case .text(let t) = layer.content {
                layer.name = String(t.text.split(separator: "\n").first ?? "Text").prefix(40).description
            }
            layer = layer.fittedText()
            // Placed by its top-left, or in the middle of its parent.
            let size = layer.size
            let want = Vec2(try a.number("x") ?? (parentSize.width - size.width) / 2,
                            try a.number("y") ?? (parentSize.height - size.height) / 2)
            layer = layer.translated(by: want - ProjectOutline.topLeft(of: layer))
        }
        if let patch = a["patch"] { layer = try ModelJSON.patched(layer, with: patch) }
        return layer
    }

    private func updateLayers(_ a: Arguments) throws -> ToolOutput {
        let p = try project()
        let updates = try a.objects("updates")
        guard !updates.isEmpty else { throw AgentError("updates is needed: a list of {id, ...changes}") }
        var working = p
        var commands: [EditorCommand] = []
        var changed: [UUID] = []
        for u in updates {
            let id = try u.requiredID("id")
            guard var layer = working.layer(withID: id) else { throw AgentError("No layer has the id \(id.uuidString)") }
            layer = try placed(layer, u)
            let (styled, moved) = try style(layer, u, in: working)
            layer = styled
            if let patch = u["patch"] { layer = try ModelJSON.patched(layer, with: patch) }
            var step = [working.updating([layer])]
            if !moved.isEmpty { step.append(.updateActions(moved)) }
            for command in step { try? command.apply(to: &working) }
            commands += step
            changed.append(id)
        }
        try perform(.batch(commands, name: changed.count == 1 ? "Edit Layer" : "Edit Layers"))
        let now = try project()
        return .json(["layers": .array(changed.compactMap { now.layer(withID: $0).map { ProjectOutline.layer($0) } })])
    }

    /// Size, place, turn and scale, as the inspector's Position and Layout
    /// set them: the top-left stays put as the size changes.
    private func placed(_ layer: Layer, _ a: Arguments) throws -> Layer {
        var l = layer
        let w = try a.number("width"), h = try a.number("height")
        if w != nil || h != nil {
            if l.isGroup && !l.isFrame {
                throw AgentError("A group is the size of its children. Scale it instead (scale), or make it a frame.")
            }
            guard (w ?? 0) >= 0, (h ?? 0) >= 0 else { throw AgentError("width and height cannot be below 0") }
            l = l.resized(width: w, height: l.isText ? nil : h)
        }
        if let s = a["scale"] {
            if let n = s.number { l.transform.scale = Vec2(n, n) }
            else if let pair = s.array, pair.count == 2, let x = pair[0].number, let y = pair[1].number {
                l.transform.scale = Vec2(x, y)
                l.transform.isScaleLinked = x == y
            } else { throw AgentError("scale is a number or [x, y], 1 being 100%") }
        }
        if let r = try a.number("rotation") { l.transform.rotation = r }
        if let z = try a.number("z") { l.transform.z = z }
        let x = try a.number("x"), y = try a.number("y")
        if x != nil || y != nil {
            let corner = ProjectOutline.topLeft(of: l)
            l = l.translated(by: Vec2((x ?? corner.x) - corner.x, (y ?? corner.y) - corner.y))
        }
        return l
    }

    /// Everything but the box: name, look, text and switches. Returns the
    /// Path actions a corner radius carried along.
    private func style(_ layer: Layer, _ a: Arguments, in p: Project) throws -> (Layer, [Action]) {
        var l = layer
        // A new layer is named as it is made; this renames one.
        if a.has("id"), let name = a.string("name"), !name.trimmingCharacters(in: .whitespaces).isEmpty { l.name = name }
        if let o = try a.number("opacity") { l.opacity = min(max(o > 1 ? o / 100 : o, 0), 1) }
        if let v = try a.bool("visible") { l.isVisible = v }
        if let v = try a.bool("locked") { l.isLocked = v }
        if let v = try a.bool("guide") { l.isGuide = v && !l.isMask && !p.templateSlotIDs.contains(l.id) }
        if let name = a.string("mask_surface") {
            if name.lowercased() == "whole" { l.maskSurface = nil } else {
                guard let object = p.mask(over: l.id)?.model else { throw AgentError("mask_surface is for a layer a 3D object masks") }
                let names = host.objectSurfaces(object.mediaID)
                guard names.contains(name) else {
                    throw AgentError("That object has no surface called \(name). mask_surface is whole or one of: \(names.joined(separator: ", "))")
                }
                l.maskSurface = name
            }
        }
        if let mode = a.string("blend_mode") {
            guard let blend = BlendMode(rawValue: mode) else {
                throw AgentError("blend_mode is one of \(BlendMode.allCases.map(\.rawValue).joined(separator: ", "))")
            }
            l.blendMode = blend
        }

        if case .text(var t) = l.content {
            if let text = a.string("text") { t.text = text }
            if let family = a.string("font_family") { t.fontFamily = family }
            if let size = try a.number("font_size") { t.fontSize = min(max(size, 1), FileSafety.fontSizes.upperBound) }
            if let weight = try a.int("font_weight") { t.fontWeight = min(max(weight, 100), 900) }
            if let color = try a.color("color") ?? (a.string("fill") == "none" ? nil : a.color("fill")) { t.color = color }
            if a.string("fill") == "none" { t.hidesFill = true }
            if let align = a.string("alignment") {
                guard let alignment = TextAlignment(rawValue: align == "centre" ? "center" : align) else {
                    throw AgentError("alignment is left, center or right")
                }
                t.alignment = alignment
            }
            if let spacing = try a.number("letter_spacing") { t.letterSpacing = spacing }
            if let height = try a.number("line_height") { t.lineHeight = height }
            if let features = a["opentype_features"] {
                guard case .object(let set) = features else {
                    throw AgentError("opentype_features is an object of feature tags, such as {\"ss01\": true, \"liga\": false}")
                }
                for (tag, value) in set.sorted(by: { $0.key < $1.key }) {
                    guard TextFeatures.isTag(tag) else { throw AgentError("\(tag) is not an OpenType feature tag: four letters, such as ss01") }
                    switch value {
                    case .bool(let on): t.setFeature(tag, on ? 1 : 0)
                    case .number(let n) where n.isFinite: t.setFeature(tag, Int(saturating: n.rounded()))
                    case .null: t.features?[tag] = nil
                    default: throw AgentError("opentype_features values are true, false or a number")
                    }
                }
                if t.features?.isEmpty == true { t.features = nil }
            }
            l.content = .text(t)
            return (l.fittedText(), [])
        }

        if let settings = a["object"] {
            guard var model = l.model else { throw AgentError("\(l.name) is not a 3D object, so it has no object settings") }
            try Self.set(settings, on: &model)
            l.model = model
        }

        if var look = l.look {
            if a.string("fill")?.lowercased() == "none" {
                look.fills = []
            } else if let color = try a.color("fill") {
                if let top = look.topFillIndex, !look.fills[top].paint.isImage {
                    look.fills[top].paint = .solid(color)
                    look.fills[top].isEnabled = true
                } else {
                    look.fills.append(Fill(paint: .solid(color)))
                }
            }
            if a.string("stroke")?.lowercased() == "none" {
                look.strokes = []
            } else {
                let color = try a.color("stroke"), width = try a.number("stroke_width")
                if color != nil || width != nil {
                    if look.strokes.isEmpty {
                        var stroke = LayerFactory.lineStroke
                        stroke.width = 1
                        look.strokes.append(stroke)
                    }
                    if let color { look.strokes[0].paint = .solid(color) }
                    if let width { look.strokes[0].width = max(width, 0) }
                }
            }
            l.look = look
        }
        if let radius = try a.number("corner_radius") {
            guard l.look != nil else { throw AgentError("Only shapes and frames have corners to round") }
            if case .group(var g) = l.content, var frame = g.frame {
                frame.cornerRadii = CornerRadii(all: max(radius, 0))
                g.frame = frame
                l.content = .group(g)
            } else {
                let (rounded, moved) = CornerEditing.setting(radius, at: nil, of: l, actions: p.actions)
                return (rounded, moved)
            }
        }
        return (l, [])
    }

    /// A 3D object's settings as `update_layers` has them; those left out stay.
    private static func set(_ settings: JSONValue, on model: inout ModelContent) throws {
        guard let given = settings.object else { throw AgentError("object is {turn, depth, light, color, shading}") }
        func number(_ value: JSONValue, _ name: String) throws -> Double {
            guard let n = value.number, n.isFinite else { throw AgentError("object.\(name) is a number") }
            return n
        }
        func parts(_ value: JSONValue, _ name: String, _ keys: [String], _ change: (String, Double) -> Void) throws {
            guard let o = value.object else { throw AgentError("object.\(name) is {\(keys.joined(separator: ", "))}") }
            for (key, value) in o {
                guard keys.contains(key) else { throw AgentError("object.\(name) has no \(key); it has \(keys.joined(separator: ", "))") }
                change(key, try number(value, "\(name).\(key)"))
            }
        }
        for (key, value) in given {
            switch key {
            case "turn":
                try parts(value, key, ["x", "y", "z"]) { axis, n in
                    if axis == "x" { model.turn.x = n } else if axis == "y" { model.turn.y = n } else { model.turn.z = n }
                }
            case "depth": model.perspective = min(max(try number(value, key), 0), 1)
            case "light":
                try parts(value, key, ["angle", "height"]) { part, n in
                    if part == "angle" { model.light.angle = n } else { model.light.height = min(max(n, 0), 90) }
                }
            case "color":
                if value == .null || value.string?.lowercased() == "original" { model.color = nil; continue }
                guard let hex = value.string, var color = RGBA(hex: hex) else { throw AgentError("object.color is a hex colour, or original") }
                color.a = 1
                model.color = color
            case "shading": model.shading = min(max(try number(value, key), 0), 1)
            default: throw AgentError("object has no \(key); it has turn, depth, light, color and shading")
            }
        }
    }

    private func delete(_ a: Arguments) throws -> ToolOutput {
        let p = try project()
        let layers = try a.ids("layer_ids"), actions = try a.ids("action_ids"), comments = try a.ids("comment_ids")
        guard !layers.isEmpty || !actions.isEmpty || !comments.isEmpty else { throw AgentError("Give layer_ids, action_ids or comment_ids") }
        for id in layers where p.layer(withID: id) == nil { throw AgentError("No layer has the id \(id.uuidString)") }
        for id in actions where !p.actions.contains(where: { $0.id == id }) {
            throw AgentError("No action has the id \(id.uuidString)")
        }
        for id in comments where !p.comments.contains(where: { $0.id == id }) {
            throw AgentError("No comment has the id \(id.uuidString)")
        }
        var commands: [EditorCommand] = []
        if !actions.isEmpty { commands.append(.deleteActions(Set(actions))) }
        if !layers.isEmpty { commands.append(.deleteLayers(Set(layers))) }
        if !comments.isEmpty { commands.append(.deleteComments(Set(comments))) }
        let name = layers.isEmpty && comments.isEmpty ? "Delete Actions" : layers.isEmpty && actions.isEmpty ? "Delete Comments" : "Delete"
        try perform(.batch(commands, name: name))
        host.selectedLayers.subtract(layers)
        host.selectedActions.subtract(actions)
        return .json(["deleted_layers": .number(Double(layers.count)), "deleted_actions": .number(Double(actions.count)),
                      "deleted_comments": .number(Double(comments.count))])
    }

    // MARK: Comments

    private func addComment(_ a: Arguments) throws -> ToolOutput {
        let p = try project()
        guard let text = a.string("text")?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
            throw AgentError("text is needed")
        }
        guard let x = try a.number("x"), let y = try a.number("y") else { throw AgentError("x and y are needed") }
        let rate = p.composition.frameRate
        let time = rate.snapped(min(max(try a.number("time") ?? host.playhead, 0), p.composition.duration))
        // The front-most frame under the point at that moment, as the
        // Comment tool finds it on the canvas.
        let scene = evaluate(p, at: time)
        var frameID: UUID?
        var point = Vec2(x, y)
        for resolved in scene.layers.reversed() where resolved.frame != nil {
            guard let inverse = scene.worldTransform(of: resolved.id)?.inverted else { continue }
            let local = inverse.apply(point)
            if local.x >= 0, local.y >= 0, local.x <= resolved.size.width, local.y <= resolved.size.height {
                frameID = resolved.id
                point = local
                break
            }
        }
        let comment = Comment(text: text, time: time, frameID: frameID, point: point)
        try perform(.addComment(comment))
        return .json(ProjectOutline.comment(comment))
    }

    private func updateComment(_ a: Arguments) throws -> ToolOutput {
        let id = try a.requiredID("id")
        guard var comment = try project().comments.first(where: { $0.id == id }) else {
            throw AgentError("No comment has the id \(id.uuidString)")
        }
        if let text = a.string("text")?.trimmingCharacters(in: .whitespacesAndNewlines) {
            guard !text.isEmpty else { throw AgentError("text cannot be empty; delete the comment instead") }
            comment.text = text
        }
        if let resolved = try a.bool("resolved") { comment.isResolved = resolved }
        try perform(.updateComments([comment]))
        return .json(ProjectOutline.comment(comment))
    }

    private func arrange(_ a: Arguments) throws -> ToolOutput {
        let p = try project()
        guard let operation = a.string("operation") else { throw AgentError("operation is needed") }
        let ids = try a.ids("layer_ids")
        guard !ids.isEmpty else { throw AgentError("layer_ids is needed") }
        for id in ids where p.layer(withID: id) == nil { throw AgentError("No layer has the id \(id.uuidString)") }
        var result: [String: JSONValue] = [:]
        var affected = ids
        switch operation {
        case "group", "frame":
            let asFrame = operation == "frame"
            let name = a.string("name") ?? LayerFactory.nextName(asFrame ? "Frame" : "Group", in: p)
            let (command, id) = try Arrangement.group(ids, in: p, name: name, asFrame: asFrame)
            try perform(command)
            result["id"] = .string(id.uuidString)
            affected = [id]
        case "ungroup":
            var working = p, commands: [EditorCommand] = [], freed: [UUID] = []
            for id in ids {
                guard working.layer(withID: id)?.isGroup == true else { throw AgentError("\(id.uuidString) is not a group or frame") }
                let (command, children) = try Arrangement.ungroup(id, in: working)
                try command.apply(to: &working)
                commands.append(command)
                freed += children
            }
            try perform(.batch(commands, name: "Ungroup"))
            result["layer_ids"] = .array(freed.map { .string($0.uuidString) })
            affected = freed
        case "move":
            let parentID = try a.id("parent_id")
            if let parentID, p.layer(withID: parentID)?.isGroup != true { throw AgentError("parent_id must be a group or frame") }
            try perform(Arrangement.move(ids, to: parentID, index: try a.int("index"), in: p))
        case "bring_forward", "send_backward", "bring_to_front", "send_to_back":
            let direction: Arrangement.Direction = switch operation {
            case "bring_forward": .forward
            case "send_backward": .backward
            case "bring_to_front": .front
            default: .back
            }
            guard let command = Arrangement.restack(ids, direction, in: p) else { throw AgentError("Those layers do not share a parent") }
            try perform(command)
        case "use_as_mask":
            do {
                try perform(try Masking.useAsMask(ids, in: p))
            } catch let refusal as Masking.Refusal {
                switch refusal {
                case .apart: throw AgentError("Layers made into a mask must share a parent")
                case .cannotMask: throw AgentError("A group or a sound cannot be a mask")
                }
            }
        case "remove_mask":
            var working = p, commands: [EditorCommand] = []
            for id in ids {
                let command = try Masking.removeMask(id, in: working)
                try command.apply(to: &working)
                commands.append(command)
            }
            try perform(.batch(commands, name: "Remove Mask"))
        default:
            throw AgentError("operation is group, frame, ungroup, move, bring_forward, send_backward, bring_to_front, send_to_back, use_as_mask or remove_mask")
        }
        // Only the layers that moved, each with where it now sits: the whole
        // tree after every restack was thousands of tokens.
        let now = try project()
        let depth = operation == "group" || operation == "frame" ? 2 : 1
        result["layers"] = .array(affected.compactMap { id in
            guard let layer = now.layer(withID: id), let place = now.location(of: id) else { return nil }
            guard case .object(var o) = ProjectOutline.layer(layer, depth: depth) else { return nil }
            o["parent_id"] = place.parentID.map { .string($0.uuidString) } ?? .null
            o["index"] = .number(Double(place.index))
            return .object(o)
        })
        return .json(.object(result))
    }

    // MARK: Actions

    private func layers(_ a: Arguments, in p: Project) throws -> [Layer] {
        let ids = try a.ids("layer_ids") + (try a.id("layer_id").map { [$0] } ?? [])
        guard !ids.isEmpty else { throw AgentError("layer_ids is needed") }
        return try ids.map { id in
            guard let layer = p.layer(withID: id) else { throw AgentError("No layer has the id \(id.uuidString)") }
            return layer
        }
    }

    private func easing(_ a: Arguments, key: String = "easing") throws -> Easing? {
        guard let value = a[key] else { return nil }
        return try Self.easing(value)
    }

    static func easing(_ value: JSONValue) throws -> Easing {
        func preset(_ name: String) throws -> EasingPreset {
            let key = name.lowercased().replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "-", with: "")
            let known: [String: EasingPreset] = ["linear": .none, "none": .none, "elastic": .spring, "spring": .spring]
            if let p = known[key] { return p }
            if let p = EasingPreset.allCases.first(where: { $0.rawValue.lowercased() == key }) { return p }
            throw AgentError("easing is one of \(EasingPreset.allCases.map(\.agentName).joined(separator: ", ")), or [x1, y1, x2, y2]")
        }
        switch value {
        case .string(let s): return .preset(try preset(s), intensity: Easing.standardIntensity)
        case .array(let n) where n.count == 4:
            let v = n.compactMap(\.number)
            guard v.count == 4, v.allSatisfy(\.isFinite) else { throw AgentError("a custom easing is four numbers") }
            return .custom(CubicBezier(min(max(v[0], 0), 1), v[1], min(max(v[2], 0), 1), v[3]))
        case .object(let o):
            guard let name = o["preset"]?.string else { throw AgentError("easing needs a preset") }
            let intensity = o["intensity"]?.number ?? Easing.standardIntensity
            return .preset(try preset(name), intensity: min(max(intensity, 0), 1))
        default: throw AgentError("easing is a name such as smooth, or [x1, y1, x2, y2]")
        }
    }

    private func timing(_ a: Arguments, rate: FrameRate) throws -> (start: Double, duration: Double?) {
        let start = try a.number("start") ?? host.playhead
        guard start >= 0, start <= Composition.longest else { throw AgentError("start runs from 0") }
        let duration = try a.number("duration")
        if let duration, duration < 0 || duration > Composition.longest { throw AgentError("duration cannot be below 0") }
        return (rate.snapped(start), duration.map(rate.snapped))
    }

    private func addAction(_ a: Arguments) throws -> ToolOutput {
        try addActions(a, list: "actions") { item, p, on in
            let made = try makeActions(item, in: p, actionsOn: on)
            return (made, made.first.map { "Add \($0.name)" } ?? "Add Action")
        }
    }

    private func addPreset(_ a: Arguments) throws -> ToolOutput {
        try addActions(a, list: "presets") { item, p, _ in
            let (made, preset) = try makePresets(item, in: p)
            return (made, preset.name)
        }
    }

    /// One call's actions, or, with a list, each item's (the item's settings
    /// over the call's own) as one undo step, the ids given back item by
    /// item. Items are made in order, each picking up from the actions
    /// made before it on its layer, as separate calls would.
    private func addActions(_ a: Arguments, list key: String,
                            make: (Arguments, Project, (UUID) -> [Action]) throws -> (made: [Action], name: String)) throws -> ToolOutput {
        let p = try project()
        guard a.has(key) else {
            let (made, name) = try make(a, p) { id in p.actions.filter { $0.targetLayerID == id } }
            return try insert(made, name: name)
        }
        let items = try a.objects(key)
        guard !items.isEmpty else { throw AgentError("\(key) is empty") }
        // Each layer's actions, kept as the list grows: what an action picks
        // up from depends only on those on its own layer, and rereading the
        // whole project for every item would cost as many walks as items.
        var on = Dictionary(grouping: p.actions, by: \.targetLayerID)
        var row = ActionFactory.nextRowOrder(in: p)
        var all: [Action] = []
        var ids: [JSONValue] = []
        for (n, raw) in items.enumerated() {
            let item = raw.over(a, except: [key])
            var (made, _) = try numbered(key, n) { try make(item, p) { on[$0] ?? [] } }
            for i in made.indices {
                made[i].rowOrder = row
                row += 1
                on[made[i].targetLayerID, default: []].append(made[i])
            }
            all += made
            ids.append(.array(made.map { .string($0.id.uuidString) }))
        }
        guard !all.isEmpty else { throw AgentError("Nothing to add") }
        try perform(.batch([.insertActions(all)], name: "Add \(all.count) Actions"))
        return .json(["ids": .array(ids)])
    }

    /// The actions one add_action asks for, one a layer, not yet in the
    /// project. `actionsOn` gives a layer's actions, for what each picks up.
    private func makeActions(_ a: Arguments, in p: Project, actionsOn: (UUID) -> [Action]) throws -> [Action] {
        guard let name = a.string("kind"), let kind = ActionKind(rawValue: name) ?? ActionKind.allCases.first(where: {
            $0.defaultName.lowercased() == name.lowercased()
        }) else { throw AgentError("kind is needed; describe(topic: actions) lists them") }
        guard kind != .preset, kind != .template else { throw AgentError("Use add_preset or add_template for those") }
        let targets = try layers(a, in: p)
        let rate = p.composition.frameRate
        let (start, duration) = try timing(a, rate: rate)
        let easing = try easing(a) ?? host.newAction.easing
        var made: [Action] = []
        for layer in targets {
            let offered = ActionFactory.kinds(for: layer, in: p)
            guard offered.contains(kind) else {
                throw AgentError("\(layer.name) cannot take \(kind.rawValue). It takes \(offered.map(\.rawValue).joined(separator: ", ")).")
            }
            let mediaLength = p.mediaLength(of: layer)
            let state = ActionTracks(actionsOn(layer.id) + made.filter { $0.targetLayerID == layer.id }).state(of: layer, at: start)
            var action = ActionFactory.make(kind, for: layer, at: start, state: state,
                                            frameRate: rate, rowOrder: 0, mediaLength: mediaLength,
                                            duration: duration ?? host.newAction.duration, easing: easing)
            if kind == .dash || kind == .posterizeTime, duration == nil {
                action.easing = .linear
                action.duration = max(rate.snapped(p.composition.duration - action.start), action.duration)
            }
            if let duration, action.duration != duration, !kind.isAlwaysInstant { action.duration = duration }
            action = try finished(action, a)
            made.append(action)
        }
        return made
    }

    /// The action's name, values, blur and whole-action patch, as asked.
    private func finished(_ action: Action, _ a: Arguments) throws -> Action {
        var action = action
        if let values = a["values"] { action = try ModelJSON.withValues(action, values) }
        if let name = a.string("name") { action.name = name }
        if let blur = try a.number("motion_blur") { action.motionBlur = blur > 0 ? min(blur, 1) : nil }
        if let on = try a.bool("enabled") { action.isEnabled = on }
        if let patch = a["patch"] { action = try ModelJSON.patched(action, with: patch) }
        return action
    }

    private func insert(_ made: [Action], name: String) throws -> ToolOutput {
        let p = try project()
        let added = ActionEditing.appendingRows(made, in: p)
        guard !added.isEmpty else { throw AgentError("Nothing to add") }
        try perform(.batch([.insertActions(added)], name: name))
        return .json(["actions": .array(added.map(ProjectOutline.action))])
    }

    /// The presets one add_preset asks for, one a layer, not yet in the project.
    private func makePresets(_ a: Arguments, in p: Project) throws -> ([Action], Preset) {
        guard let name = a.string("preset") else { throw AgentError("preset is needed; describe(topic: presets) lists them") }
        let targets = try layers(a, in: p)
        let preset = try Self.preset(named: name) { preset in targets.allSatisfy { Presets.suits(preset, [$0], in: p) } }
        let rate = p.composition.frameRate
        let (start, duration) = try timing(a, rate: rate)
        var made: [Action] = []
        for layer in targets {
            guard Presets.suits(preset, [layer], in: p) else {
                throw AgentError("\(preset.name) does not suit \(layer.name) (\(ProjectOutline.kind(of: layer)))")
            }
            var action = Presets.action(preset, for: layer, at: start, frameRate: rate)
            if let duration { action.duration = max(duration, rate.frameDuration) }
            if let easing = try easing(a) { action.easing = easing }
            if let settings = a["settings"] { action = try ModelJSON.withValues(action, settings) }
            action = try finished(action, a)
            made.append(action)
        }
        return (made, preset)
    }

    /// A preset by its name as the picker shows it (Fade, Letters Rise), a
    /// direction's name (Fade Out) or its kind (`fade-out`). Of two with one
    /// name (a card's Spin and a 3D object's), the one that `suits`.
    static func preset(named name: String, suits: (Preset) -> Bool = { _ in false }) throws -> Preset {
        let wanted = name.lowercased().trimmingCharacters(in: .whitespaces)
        let named = Presets.library.filter { $0.id == wanted || $0.name.lowercased() == wanted }
        if let p = named.first(where: suits) ?? named.first { return p }
        if let kind = PresetKind(rawValue: wanted) ?? PresetKind.allCases.first(where: { Presets.name(of: $0).lowercased() == wanted }) {
            return Presets.library.first { $0.kind == kind && !$0.isText } ?? Presets.preset(kind)
        }
        throw AgentError("No preset is called \(name); describe(topic: presets) lists them")
    }

    private func updateActions(_ a: Arguments) throws -> ToolOutput {
        let p = try project()
        let updates = try a.objects("updates")
        guard !updates.isEmpty else { throw AgentError("updates is needed: a list of {id, ...changes}") }
        let rate = p.composition.frameRate
        var edited: [Action] = []
        for u in updates {
            let id = try u.requiredID("id")
            guard var action = edited.first(where: { $0.id == id }) ?? p.actions.first(where: { $0.id == id }) else {
                throw AgentError("No action has the id \(id.uuidString)")
            }
            if let start = try u.number("start") {
                guard start >= 0 else { throw AgentError("start runs from 0") }
                action.start = rate.snapped(start)
            }
            if let duration = try u.number("duration") {
                guard duration >= 0 else { throw AgentError("duration cannot be below 0") }
                action.duration = rate.snapped(duration)
            }
            if let easing = try easing(u) { action.easing = easing }
            if let layer = try u.id("layer_id") {
                guard p.layer(withID: layer) != nil else { throw AgentError("No layer has the id \(layer.uuidString)") }
                action.targetLayerID = layer
            }
            action = try finished(action, u)
            edited.removeAll { $0.id == id }
            edited.append(action)
        }
        try perform(.batch([.updateActions(edited)], name: edited.count == 1 ? "Edit Action" : "Edit Actions"))
        return .json(["actions": .array(edited.map(ProjectOutline.action))])
    }

    // MARK: Templates

    func template(named name: String) throws -> TemplateKind {
        let wanted = name.lowercased()
        if let kind = TemplateKind(rawValue: wanted) { return kind }
        if let info = Templates.library.first(where: { $0.name.lowercased() == wanted }) { return info.kind }
        throw AgentError("No template is called \(name); describe(topic: templates) lists them")
    }

    private func addTemplate(_ a: Arguments) async throws -> ToolOutput {
        let p = try project()
        guard let name = a.string("template") else { throw AgentError("template is needed") }
        let kind = try template(named: name)
        var (command, frameID) = Templates.adding(kind, to: p)
        if let settings = a["settings"]?.object {
            var draft = p
            try command.apply(to: &draft)
            guard var frame = draft.layer(withID: frameID), var setup = frame.template else { throw AgentError("The template did not go in") }
            try Self.apply(settings, to: &setup)
            frame.template = setup
            command = .batch([command, .updateLayers([frame])], name: "Add Template")
        }
        try perform(command)
        let pictures = a.strings("pictures").map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath) }
        if !pictures.isEmpty { try await host.fillTemplate(frameID, from: 0, with: pictures) }
        let frame = try project().layer(withID: frameID)
        return .json(["id": .string(frameID.uuidString), "layer": frame.map { ProjectOutline.layer($0) } ?? .null,
                      "settings": AgentCatalog.templateControls(kind)])
    }

    /// Template settings by key: numbers for number settings, an option's
    /// key for a choice.
    static func apply(_ settings: [String: JSONValue], to setup: inout TemplateSetup) throws {
        let controls = TemplateRecipes.controls(setup.kind)
        for (key, value) in settings {
            switch key {
            case "corner_radius", "cornerRadius":
                guard let n = value.number else { throw AgentError("corner_radius is a share of the card's shorter side, 0 to 0.5") }
                setup.cornerRadius = min(max(n, 0), 0.5)
                continue
            case "shadow":
                guard let b = value.bool else { throw AgentError("shadow is true or false") }
                setup.shadow = b
                continue
            default: break
            }
            guard let control = controls.first(where: { $0.key == key }) else {
                throw AgentError("\(setup.kind.rawValue) has no setting \(key); it has \(controls.map(\.key).joined(separator: ", "))")
            }
            switch control.kind {
            case .number(let lo, let hi, _, _):
                guard let n = value.number else { throw AgentError("\(key) is a number from \(lo) to \(hi)") }
                setup.settings[key] = .number(min(max(n, lo), hi))
            case .choice(let options, _):
                guard let s = value.string, options.contains(where: { $0.key == s }) else {
                    throw AgentError("\(key) is one of \(options.map(\.key).joined(separator: ", "))")
                }
                setup.settings[key] = .choice(s)
            }
        }
    }

    // MARK: The composition and the view

    private func setComposition(_ c: inout Composition, from a: Arguments) throws {
        if let w = try a.int("width") { c.width = w }
        if let h = try a.int("height") { c.height = h }
        guard (1...16_384).contains(c.width), (1...16_384).contains(c.height) else {
            throw AgentError("width and height run from 1 to 16384")
        }
        if let d = try a.number("duration") {
            guard d > 0, d <= Composition.longest else { throw AgentError("duration must be above 0") }
            c.duration = d
        }
        if let fps = try a.number("fps") {
            guard let rate = FrameRate.presets.min(by: {
                abs(Double($0.frames) / Double($0.seconds) - fps) < abs(Double($1.frames) / Double($1.seconds) - fps)
            }), fps > 0 else { throw AgentError("fps must be above 0") }
            c.frameRate = rate
        }
        if let color = try a.color("background") { c.background.color = color }
        if let clear = try a.bool("transparent") { c.background.isTransparent = clear }
    }

    private func setComposition(_ a: Arguments) throws -> ToolOutput {
        var c = try project().composition
        try setComposition(&c, from: a)
        try perform(.setComposition(c))
        return .json(ProjectOutline.composition(c))
    }

    private func setView(_ a: Arguments) throws -> ToolOutput {
        let p = try project()
        if let mode = a.string("mode") {
            guard mode == "design" || mode == "animate" else { throw AgentError("mode is design or animate") }
            host.isAnimating = mode == "animate"
        }
        if let t = try a.number("time") {
            host.playhead = p.composition.frameRate.snapped(min(max(t, 0), p.composition.duration))
        }
        if a.has("select_layers") {
            let ids = try a.ids("select_layers")
            for id in ids where p.layer(withID: id) == nil { throw AgentError("No layer has the id \(id.uuidString)") }
            host.selectedLayers = Set(ids)
        }
        if a.has("select_actions") {
            let ids = try a.ids("select_actions")
            let actions = ids.compactMap { id in p.actions.first { $0.id == id } }
            guard actions.count == ids.count else { throw AgentError("Some of select_actions are not in the project") }
            // An action shows once its layer is picked too.
            host.selectedLayers.formUnion(actions.map(\.targetLayerID))
            host.selectedActions = Set(ids)
        }
        return .json(status())
    }

    private func undo(_ a: Arguments) throws -> ToolOutput {
        _ = try project()
        let redo = try a.bool("redo") ?? false
        let steps = min(max(try a.int("steps") ?? 1, 1), 50)
        var names: [JSONValue] = []
        for _ in 0..<steps {
            guard let name = try host.undo(redo: redo) else { break }
            names.append(.string(name))
        }
        guard !names.isEmpty else { throw AgentError(redo ? "There is nothing to redo" : "There is nothing to undo") }
        return .json([redo ? "redone" : "undone": .array(names)])
    }

    // MARK: Pictures, files and export

    private func render(_ a: Arguments) async throws -> ToolOutput {
        let p = try project()
        let design = try a.bool("design")
        let time: Double? = design == true ? nil
            : try a.number("time").map { min(max($0, 0), p.composition.duration) } ?? (host.isAnimating || design == false ? host.playhead : nil)
        let side = min(max(try a.int("max_size") ?? 1024, 64), 2048)
        let png = try await host.render(at: time, maxSide: side)
        let caption = time.map { "The frame at \(ProjectOutline.number($0).text(pretty: false)) s" } ?? "The design"
        return ToolOutput([.text(caption), .png(png)])
    }

    private func importMedia(_ a: Arguments) async throws -> ToolOutput {
        _ = try project()
        let paths = a.strings("paths")
        guard !paths.isEmpty else { throw AgentError("paths is needed: files to bring in") }
        let urls = try paths.map { path -> URL in
            let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
            guard FileManager.default.isReadableFile(atPath: url.path) else { throw AgentError("Twine cannot read \(path)") }
            return url
        }
        let x = try a.number("x"), y = try a.number("y")
        let center = x != nil || y != nil ? Vec2(x ?? 0, y ?? 0) : nil
        let ids = try await host.importFiles(urls, center: center)
        let p = try project()
        return .json(["layers": .array(ids.compactMap { p.layer(withID: $0).map { ProjectOutline.layer($0) } })])
    }

    private func export(_ a: Arguments) async throws -> ToolOutput {
        let p = try project()
        let name = a.string("format")?.lowercased() ?? "mp4"
        let formats: [String: ExportFormat] = [
            "mp4": .h264, "h264": .h264, "hevc": .hevc, "hevc-alpha": .hevcAlpha, "hevcalpha": .hevcAlpha,
            "prores": .proRes422, "prores422": .proRes422, "prores4444": .proRes4444, "mov": .proRes422,
            "gif": .gif, "webm": .webm, "lottie": .lottie, "json": .lottie, "dotlottie": .dotLottie, "png": .png,
        ]
        guard let format = formats[name] else {
            throw AgentError("format is one of mp4, hevc, hevc-alpha, prores, prores4444, gif, webm, lottie, dotlottie or png")
        }
        let url = a.string("path").map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath) }
        let start = try a.number("start"), end = try a.number("end")
        var range: ClosedRange<Double>?
        if start != nil || end != nil {
            let s = max(start ?? 0, 0), e = min(end ?? p.composition.duration, p.composition.duration)
            guard e > s else { throw AgentError("end must come after start") }
            range = s...e
        }
        // A rate of nothing (an app's way of saying "the usual") is no
        // rate to make a movie at, and building one stops the app.
        let fps = try a.int("fps")
        if let fps, !(1...240).contains(fps) { throw AgentError("fps is from 1 to 240; leave it out for the project's own") }
        let request = AgentExport(format: format, url: url, scale: min(max(try a.number("scale") ?? 1, 0.1), 4),
                                  frameRate: fps, range: range, time: try a.number("time"))
        let written = try await host.export(request)
        return .json(["path": .string(written.path)])
    }
}

extension Project {
    /// How long a video's, a sound's or a moving 3D object's file runs, for
    /// a new Play bar.
    func mediaLength(of layer: Layer) -> Double? {
        let id: UUID
        switch layer.content {
        case .video(let v): id = v.mediaID
        case .audio(let s): id = s.mediaID
        case .model(let m): id = m.mediaID
        default: return nil
        }
        return media.first { $0.id == id }?.duration
    }
}
