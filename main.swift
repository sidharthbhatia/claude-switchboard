// Claude Switchboard: turn Claude Code skills, MCP servers and plugins on and off from the menu bar.
import Cocoa
import SwiftUI
import ServiceManagement

let appName = "Claude Switchboard"
let fm = FileManager.default
// CLAUDE_SWITCHBOARD_HOME points the app at a throwaway folder for testing.
let testHome = ProcessInfo.processInfo.environment["CLAUDE_SWITCHBOARD_HOME"]
let home = URL(fileURLWithPath: testHome ?? NSHomeDirectory())
let onDir = home.appendingPathComponent(".claude/skills")
let offDir = home.appendingPathComponent(".claude/skills-off")
let settingsLink = home.appendingPathComponent(".claude/settings.json")
let configFile = home.appendingPathComponent(".claude.json")
let installedFile = home.appendingPathComponent(".claude/plugins/installed_plugins.json")

struct Failure: LocalizedError {
    let errorDescription: String?
    init(_ text: String) { errorDescription = text }
}

// MARK: Skills

struct Skill { let name: String; let on: Bool }

func entries(_ dir: URL) -> [String] {
    ((try? fm.contentsOfDirectory(atPath: dir.path)) ?? []).filter { name in
        var isDir: ObjCBool = false
        // "synced" is managed by Claude itself.
        return !name.hasPrefix(".") && name != "synced"
            && fm.fileExists(atPath: dir.appendingPathComponent(name).path, isDirectory: &isDir) && isDir.boolValue
    }
}

func skills() -> [Skill] {
    (entries(onDir).map { Skill(name: $0, on: true) } + entries(offDir).map { Skill(name: $0, on: false) })
        .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
}

/// Skills sharing a first word ("web-deploy", "web-test") form a group; the rest stay single.
func grouped(_ all: [Skill]) -> (groups: [(String, [Skill])], singles: [Skill]) {
    let byPrefix = Dictionary(grouping: all) { skill in
        String(skill.name.prefix { $0 != "-" && $0 != "_" }).lowercased()
    }
    let groups = byPrefix.filter { $0.value.count > 1 }
        .map { key, members in (String(members[0].name.prefix(key.count)), members) }
        .sorted { $0.0.localizedCaseInsensitiveCompare($1.0) == .orderedAscending }
    let singles = all.filter { skill in !groups.contains { $0.1.contains { $0.name == skill.name } } }
    return (groups, singles)
}

func setSkill(_ name: String, on: Bool) throws {
    let from = (on ? offDir : onDir).appendingPathComponent(name)
    let to = (on ? onDir : offDir).appendingPathComponent(name)
    try fm.createDirectory(at: on ? onDir : offDir, withIntermediateDirectories: true)
    if (try? fm.attributesOfItem(atPath: to.path)) != nil {
        throw Failure("\"\(name)\" exists in both skills and skills-off. Remove or rename one of them.")
    }
    try fm.moveItem(at: from, to: to)
}

// MARK: MCP servers

func object(_ data: Data, _ file: URL) throws -> [String: Any] {
    guard let result = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
        throw Failure("\(file.lastPathComponent) is not valid JSON, so nothing was changed.")
    }
    return result
}

func load(_ file: URL) throws -> [String: Any] {
    guard fm.fileExists(atPath: file.path) else { return [:] }
    return try object(Data(contentsOf: file), file)
}

func configured() throws -> Set<String> {
    let config = try load(configFile)
    var names = Set((config["mcpServers"] as? [String: Any] ?? [:]).keys)
    for case let project as [String: Any] in (config["projects"] as? [String: Any] ?? [:]).values {
        names.formUnion((project["mcpServers"] as? [String: Any] ?? [:]).keys)
    }
    names.formUnion(config["claudeAiMcpEverConnected"] as? [String] ?? [])
    return names
}

func denied(_ settings: [String: Any]) -> [[String: Any]] {
    settings["deniedMcpServers"] as? [[String: Any]] ?? []
}

func servers() throws -> [(name: String, on: Bool)] {
    let off = Set(denied(try load(settingsLink.resolvingSymlinksInPath())).compactMap { $0["serverName"] as? String })
    return try configured().union(off)
        .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        .map { ($0, !off.contains($0)) }
}

/// Replaces (or adds) one value in a JSON object and leaves every other byte alone,
/// so the order and layout of the user's settings file survive.
/// `change` gets the old value's bytes, or nil if the key is new.
func splice(_ text: [UInt8], key: String, indent: String = "  ", change: ([UInt8]?) throws -> [UInt8]) throws -> [UInt8] {
    var depth = 0, i = 0
    var valueStart: Int?, valueEnd: Int?
    var last = 0          // end of the latest non-blank byte
    var found = false
    while i < text.count {
        let c = text[i]
        if c == UInt8(ascii: "\"") {
            var j = i + 1
            while j < text.count && text[j] != UInt8(ascii: "\"") { j += text[j] == UInt8(ascii: "\\") ? 2 : 1 }
            guard j < text.count else { break }
            if depth == 1 && !found && Array(text[(i + 1)..<j]) == Array(key.utf8) {
                var k = j + 1
                while k < text.count && [32, 9, 10, 13].contains(text[k]) { k += 1 }
                if k < text.count && text[k] == UInt8(ascii: ":") {
                    k += 1
                    while k < text.count && [32, 9, 10, 13].contains(text[k]) { k += 1 }
                    found = true; valueStart = k; i = k; last = k
                    continue
                }
            }
            i = j + 1; last = i
            continue
        }
        if found && valueEnd == nil && depth == 1 && (c == UInt8(ascii: ",") || c == UInt8(ascii: "}")) { valueEnd = last }
        if c == UInt8(ascii: "{") || c == UInt8(ascii: "[") { depth += 1 }
        if c == UInt8(ascii: "}") || c == UInt8(ascii: "]") {
            depth -= 1
            if depth == 0 && !found {
                let empty = last > 0 && text[last - 1] == UInt8(ascii: "{")
                let addition = Array("\(empty ? "" : ",")\n\(indent)\"\(key)\": ".utf8) + (try change(nil))
                    + Array("\n\(indent.dropLast(2))".utf8)
                return Array(text[..<last]) + addition + Array(text[i...])
            }
        }
        i += 1
        if ![32, 9, 10, 13].contains(c) { last = i }
    }
    guard let start = valueStart, let end = valueEnd else { throw Failure("Could not edit settings.json, so nothing was changed.") }
    return Array(text[..<start]) + (try change(Array(text[start..<end]))) + Array(text[end...])
}

/// settings.json as it is now (`{}` if there is none).
func readSettings() throws -> (file: URL, data: Data, json: [String: Any]) {
    let file = settingsLink.resolvingSymlinksInPath()
    let data = fm.fileExists(atPath: file.path) ? try Data(contentsOf: file) : Data("{}\n".utf8)
    return (file, data, try object(data, file))
}

/// Writes the new settings only if they parse to exactly what was intended, keeping a backup.
func writeSettings(_ updated: Data, to file: URL, expected: [String: Any]) throws {
    guard NSDictionary(dictionary: try object(updated, file)).isEqual(to: expected) else {
        throw Failure("The edit to settings.json did not check out, so nothing was changed.")
    }
    let exists = fm.fileExists(atPath: file.path)
    try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    let temp = file.deletingLastPathComponent().appendingPathComponent("settings.json.\(UUID().uuidString).tmp")
    defer { try? fm.removeItem(at: temp) }
    let mode = exists ? try fm.attributesOfItem(atPath: file.path)[.posixPermissions] : 0o600
    if exists {
        let backup = file.appendingPathExtension("bak")
        try? fm.removeItem(at: backup)
        try fm.copyItem(at: file, to: backup)
    }
    guard fm.createFile(atPath: temp.path, contents: updated, attributes: [.posixPermissions: mode ?? 0o600]) else {
        throw Failure("Could not write a temporary file next to settings.json.")
    }
    guard rename(temp.path, file.path) == 0 else { throw Failure("Could not replace settings.json.") }
}

func setServers(_ names: [String], on: Bool) throws {
    let (file, original, settings) = try readSettings()
    var expected = settings
    if let current = expected["deniedMcpServers"], !(current is [[String: Any]]) {
        throw Failure("deniedMcpServers in settings.json has an unexpected shape, so nothing was changed.")
    }
    var list = denied(expected)
    let off = Set(list.compactMap { $0["serverName"] as? String })
    let changing = names.filter { off.contains($0) == on }
    if changing.isEmpty { return }
    if on { list.removeAll { changing.contains($0["serverName"] as? String ?? "") } }
    else { list += changing.map { ["serverName": $0] } }
    expected["deniedMcpServers"] = list

    let items = try list.map { entry -> String in
        let data = try JSONSerialization.data(withJSONObject: entry, options: [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes])
        let text = String(decoding: data, as: UTF8.self).replacingOccurrences(of: "\" : ", with: "\": ")
        return text.split(separator: "\n").map { "    " + $0 }.joined(separator: "\n")
    }
    let value = items.isEmpty ? "[]" : "[\n" + items.joined(separator: ",\n") + "\n  ]"
    let updated = try splice([UInt8](original), key: "deniedMcpServers") { _ in Array(value.utf8) }
    try writeSettings(Data(updated), to: file, expected: expected)
}

// MARK: Plugins

struct Plugin { let id: String; let name: String; let on: Bool }

/// Claude Code loads a plugin only when enabledPlugins has a value for it other than false.
func isEnabled(_ value: Any?) -> Bool { value != nil && (value as? Bool) != false }

/// The plugins installed for this user. Project-only installs belong to their project.
func plugins() throws -> [Plugin] {
    let installed = try load(installedFile)["plugins"] as? [String: Any] ?? [:]
    let ids = installed.filter { ($0.value as? [[String: Any]] ?? []).contains { $0["scope"] as? String == "user" } }.map(\.key)
    let enabled = try readSettings().json["enabledPlugins"] as? [String: Any] ?? [:]
    let short = { (id: String) in String(id.prefix { $0 != "@" }) }
    let repeats = Dictionary(grouping: ids, by: short).filter { $0.value.count > 1 }
    // The marketplace is shown only when two plugins share a name.
    return ids.map { Plugin(id: $0, name: repeats[short($0)] == nil ? short($0) : $0, on: isEnabled(enabled[$0])) }
        .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
}

func setPlugins(_ ids: [String], on: Bool) throws {
    let (file, original, settings) = try readSettings()
    var expected = settings
    if let current = expected["enabledPlugins"], !(current is [String: Any]) {
        throw Failure("enabledPlugins in settings.json has an unexpected shape, so nothing was changed.")
    }
    var enabled = expected["enabledPlugins"] as? [String: Any] ?? [:]
    let changing = ids.filter { isEnabled(enabled[$0]) != on }
    if changing.isEmpty { return }
    changing.forEach { enabled[$0] = on }
    expected["enabledPlugins"] = enabled

    let updated = try splice([UInt8](original), key: "enabledPlugins") { old in
        try changing.reduce(old ?? Array("{}".utf8)) { inner, id in
            try splice(inner, key: id, indent: "    ") { _ in Array("\(on)".utf8) }
        }
    }
    try writeSettings(Data(updated), to: file, expected: expected)
}

// MARK: Menu

/// The app icon's patch board in one colour, so it follows the menu bar's light or dark look.
func menuBarIcon() -> NSImage {
    let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
        NSColor.black.set()
        for row in 0..<3 {
            for column in 0..<3 {
                let dot = NSRect(x: 1.5 + CGFloat(column) * 5.5, y: 1.5 + CGFloat(row) * 5.5, width: 4, height: 4)
                if (row + column * 2) % 3 == 0 {
                    NSBezierPath(ovalIn: dot).fill()
                } else {
                    NSBezierPath(ovalIn: dot.insetBy(dx: 0.5, dy: 0.5)).stroke()
                }
            }
        }
        return true
    }
    image.isTemplate = true
    image.accessibilityDescription = appName
    return image
}

// MARK: Window

struct Server { let name: String; let on: Bool }

final class Model: ObservableObject {
    @Published var allSkills: [Skill] = []
    @Published var allServers: [Server] = []
    @Published var serverError: String?
    @Published var allPlugins: [Plugin] = []
    @Published var pluginError: String?
    @Published var pluginsChanged = false
    @Published var tab = 0
    @Published var search = ""
    @Published var open: Set<String> = []     // expanded groups
    @Published var skillsChanged = false
    @Published var serversChanged = false
    @Published var atLogin = false
    var report: (String) -> Void = { _ in }

    func reload() {
        allSkills = skills()
        do { allServers = try servers().map { Server(name: $0.name, on: $0.on) }; serverError = nil }
        catch { allServers = []; serverError = error.localizedDescription }
        do { allPlugins = try plugins(); pluginError = nil }
        catch { allPlugins = []; pluginError = error.localizedDescription }
        atLogin = SMAppService.mainApp.status == .enabled
    }

    func setPlugin(_ ids: [String], on: Bool) {
        guard allPlugins.contains(where: { ids.contains($0.id) && $0.on != on }) else { return }
        do { try setPlugins(ids, on: on); pluginsChanged = true; reload() }
        catch { reload(); report(error.localizedDescription) }
    }

    func setSkills(_ names: [String], on: Bool) {
        var problems: [String] = []
        for skill in allSkills where names.contains(skill.name) && skill.on != on {
            do { try setSkill(skill.name, on: on); skillsChanged = true }
            catch { problems.append(error.localizedDescription) }
        }
        reload()
        if !problems.isEmpty { report(problems.joined(separator: "\n")) }
    }

    func setMCP(_ names: [String], on: Bool) {
        guard allServers.contains(where: { names.contains($0.name) && $0.on != on }) else { return }
        do { try setServers(names, on: on); serversChanged = true; reload() }
        catch { reload(); report(error.localizedDescription) }
    }
}

struct SwitchRow: View {
    let title: String
    let on: Bool
    var indent: CGFloat = 0
    let set: (Bool) -> Void

    var body: some View {
        HStack {
            Text(title).lineLimit(1).truncationMode(.middle).help(title)
            Spacer(minLength: 8)
            Toggle(title, isOn: Binding(get: { on }, set: set)).toggleStyle(.switch).controlSize(.mini).labelsHidden()
        }
        .padding(.leading, 18 + indent).frame(height: 26)
    }
}

struct Panel: View {
    @ObservedObject var model: Model
    let toggleLogin: () -> Void
    let openFolder: () -> Void
    let uninstall: () -> Void
    var scrolls = true     // off only for --snapshot, which cannot draw a scroll view
    static let size = NSSize(width: 340, height: 500)

    func matches(_ name: String) -> Bool { model.search.isEmpty || name.localizedCaseInsensitiveContains(model.search) }

    var body: some View {
        VStack(spacing: 8) {
            HStack {
                Text(appName).font(.headline)
                Spacer()
                Menu {
                    Button("Open Skills Folder", action: openFolder)
                    Button(model.atLogin ? "✓ Start at Login" : "Start at Login", action: toggleLogin)
                    Button("Uninstall…", action: uninstall)
                    Divider()
                    Button("Quit \(appName)") { NSApp.terminate(nil) }
                } label: { Image(systemName: "gearshape") }
                .menuStyle(.borderlessButton).fixedSize()
            }
            Picker("", selection: $model.tab) {
                Text("Skills \(model.allSkills.filter(\.on).count)/\(model.allSkills.count)").tag(0)
                Text("MCP \(model.allServers.filter(\.on).count)/\(model.allServers.count)").tag(1)
                Text("Plugins \(model.allPlugins.filter(\.on).count)/\(model.allPlugins.count)").tag(2)
            }.pickerStyle(.segmented).labelsHidden()
            TextField("Search", text: $model.search).textFieldStyle(.roundedBorder)
            HStack {
                let names = shown()
                let word = model.search.isEmpty ? "All" : "Shown"
                Button("\(word) On") { apply(names, true) }
                Button("\(word) Off") { apply(names, false) }
                Spacer()
            }.controlSize(.small)
            Divider()
            if scrolls { ScrollView { list.padding(.trailing, 12) } } else { list.padding(.trailing, 12); Spacer(minLength: 0) }
            if model.serversChanged || model.skillsChanged || model.pluginsChanged {
                Divider()
                Text(model.serversChanged || model.pluginsChanged ? "Restart Claude Code to apply changes" : "Open sessions may need a restart")
                    .font(.caption).foregroundColor(.secondary)
            }
        }
        .padding(12).frame(width: Panel.size.width, height: Panel.size.height)
    }

    /// What All On / All Off act on: the current tab's matches (plugins by id).
    func shown() -> [String] {
        switch model.tab {
        case 0: return model.allSkills.map(\.name).filter(matches)
        case 1: return model.allServers.map(\.name).filter(matches)
        default: return model.allPlugins.filter { matches($0.name) }.map(\.id)
        }
    }

    func apply(_ names: [String], _ on: Bool) {
        switch model.tab {
        case 0: model.setSkills(names, on: on)
        case 1: model.setMCP(names, on: on)
        default: model.setPlugin(names, on: on)
        }
    }

    @ViewBuilder var list: some View {
        VStack(alignment: .leading, spacing: 0) {
            if model.tab == 2 {
                if let error = model.pluginError { Text(error).foregroundColor(.secondary) }
                ForEach(model.allPlugins.filter { matches($0.name) }, id: \.id) { plugin in
                    SwitchRow(title: plugin.name, on: plugin.on) { model.setPlugin([plugin.id], on: $0) }
                }
            } else if model.tab == 1 {
                if let error = model.serverError { Text(error).foregroundColor(.secondary) }
                ForEach(model.allServers.filter { matches($0.name) }, id: \.name) { server in
                    SwitchRow(title: server.name, on: server.on) { model.setMCP([server.name], on: $0) }
                }
            } else if !model.search.isEmpty {
                ForEach(model.allSkills.filter { matches($0.name) }, id: \.name) { skillRow($0) }
            } else {
                let sorted = grouped(model.allSkills)
                ForEach(sorted.groups, id: \.0) { name, members in group(name, members) }
                if !sorted.groups.isEmpty && !sorted.singles.isEmpty { Divider().padding(.vertical, 4) }
                ForEach(sorted.singles, id: \.name) { skillRow($0) }
            }
        }
    }

    func skillRow(_ skill: Skill, indent: CGFloat = 0) -> some View {
        SwitchRow(title: skill.name, on: skill.on, indent: indent) { model.setSkills([skill.name], on: $0) }
    }

    /// The group switch is on only when every member is on; the count shows a partial group.
    @ViewBuilder func group(_ name: String, _ members: [Skill]) -> some View {
        let count = members.filter(\.on).count
        let expanded = model.open.contains(name)
        HStack {
            Button {
                if expanded { model.open.remove(name) } else { model.open.insert(name) }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: expanded ? "chevron.down" : "chevron.right").font(.caption).frame(width: 12)
                    Text(name).fontWeight(.semibold)
                    Text("\(count)/\(members.count)").foregroundColor(count > 0 && count < members.count ? .orange : .secondary)
                    Spacer()
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            Toggle("\(name) group", isOn: Binding(get: { count == members.count },
                                                  set: { model.setSkills(members.map(\.name), on: $0) }))
                .toggleStyle(.switch).controlSize(.mini).labelsHidden()
        }.frame(height: 28)
        if expanded { ForEach(members, id: \.name) { skillRow($0, indent: 8) } }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    var statusItem: NSStatusItem!
    let model = Model()
    let popover = NSPopover()

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = menuBarIcon()
        statusItem.button?.target = self
        statusItem.button?.action = #selector(togglePanel)
        popover.behavior = .transient
        // The size must be known before showing, or the popover is placed for an empty
        // view and then grows off the top of the screen.
        let host = NSHostingController(rootView: panel())
        host.sizingOptions = []
        host.preferredContentSize = Panel.size
        popover.contentViewController = host
        popover.contentSize = Panel.size
        model.report = { [weak self] text in
            self?.popover.close()
            DispatchQueue.main.async { self?.confirm("Not everything changed", text, buttons: ["OK"]) }
        }
        if testHome == nil && !UserDefaults.standard.bool(forKey: "didWelcome") {
            UserDefaults.standard.set(true, forKey: "didWelcome")
            // On by default; the gear menu turns it off.
            try? SMAppService.mainApp.register()
            welcome()
        }
    }

    func panel(scrolls: Bool = true) -> Panel {
        Panel(model: model, toggleLogin: { [weak self] in self?.toggleLogin() },
              openFolder: { NSWorkspace.shared.open(onDir) },
              uninstall: { [weak self] in self?.popover.close(); self?.uninstall() }, scrolls: scrolls)
    }

    @objc func togglePanel() {
        guard let button = statusItem.button else { return }
        if popover.isShown { popover.close(); return }
        model.search = ""
        model.reload()
        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        welcome()
        return false
    }

    func welcome() {
        confirm("\(appName) is in your menu bar",
                "Click the grid of nine dots at the top of the screen to switch skills, MCP servers and plugins. Restart Claude Code after changing MCP servers or plugins. It starts at login; you can turn that off under the gear.",
                buttons: ["OK"])
    }

    @discardableResult
    func confirm(_ title: String, _ text: String, buttons: [String]) -> Bool {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        buttons.forEach { alert.addButton(withTitle: $0) }
        NSApp.activate(ignoringOtherApps: true)
        return alert.runModal() == .alertFirstButtonReturn
    }

    func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
                if SMAppService.mainApp.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
            }
        } catch {
            NSLog("Login item: %@", error.localizedDescription)
            SMAppService.openSystemSettingsLoginItems()
        }
        model.atLogin = SMAppService.mainApp.status == .enabled
    }

    func uninstall() {
        guard confirm("Uninstall \(appName)?", "This removes the login item and settings, and moves the app to the Trash. Your skills, MCP servers and plugins stay as they are now.",
                      buttons: ["Uninstall", "Cancel"]) else { return }
        try? SMAppService.mainApp.unregister()
        if let id = Bundle.main.bundleIdentifier { UserDefaults.standard.removePersistentDomain(forName: id) }
        NSWorkspace.shared.recycle([Bundle.main.bundleURL]) { _, _ in
            DispatchQueue.main.async { NSApp.terminate(nil) }
        }
    }
}

if CommandLine.arguments.count == 3 && CommandLine.arguments[1] == "--snapshot" {
    _ = NSApplication.shared
    let delegate = AppDelegate()
    delegate.model.reload()
    delegate.model.open = Set(grouped(delegate.model.allSkills).groups.prefix(1).map(\.0))
    let view = NSHostingView(rootView: delegate.panel(scrolls: false))
    let window = NSWindow(contentRect: NSRect(x: -2000, y: -2000, width: 340, height: 500), styleMask: .borderless, backing: .buffered, defer: false)
    window.backgroundColor = .windowBackgroundColor
    window.appearance = NSAppearance(named: .aqua)
    window.contentView = view
    view.wantsLayer = true
    view.layer?.backgroundColor = .white
    window.orderFrontRegardless()
    RunLoop.current.run(until: Date().addingTimeInterval(1))
    let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
    view.cacheDisplay(in: view.bounds, to: rep)
    try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[2]))
    exit(0)
}

// Command line, for testing: --list, --skill on|off <name>, --mcp on|off <name>, --plugin on|off <name@marketplace>
let args = Array(CommandLine.arguments.dropFirst())
if let first = args.first, ["--list", "--skill", "--mcp", "--plugin"].contains(first) {
    do {
        if first == "--list" {
            let (groups, singles) = grouped(skills())
            for (name, members) in groups { print("group \(name): " + members.map { "\($0.name)=\($0.on ? "on" : "off")" }.joined(separator: " ")) }
            singles.forEach { print("skill \($0.name)=\($0.on ? "on" : "off")") }
            try servers().forEach { print("mcp \($0.name)=\($0.on ? "on" : "off")") }
            try plugins().forEach { print("plugin \($0.id)=\($0.on ? "on" : "off")") }
        } else {
            guard args.count == 3, ["on", "off"].contains(args[1]) else { throw Failure("usage: --skill|--mcp|--plugin on|off <name>") }
            let on = args[1] == "on"
            switch first {
            case "--skill": try setSkill(args[2], on: on)
            case "--mcp": try setServers([args[2]], on: on)
            default: try setPlugins([args[2]], on: on)
            }
        }
        exit(0)
    } catch {
        FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
        exit(1)
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = AppDelegate()
app.delegate = delegate
// --check-window: opens the window, prints where it landed and quits.
if CommandLine.arguments.contains("--check-window") {
    DispatchQueue.main.asyncAfter(deadline: .now() + 1) { delegate.togglePanel() }
    DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
        let window = delegate.popover.contentViewController?.view.window
        let button = delegate.statusItem.button?.window
        print("screen \(button?.screen?.frame ?? .zero)\nicon   \(button?.frame ?? .zero)\nwindow \(window?.frame ?? .zero)")
        exit(0)
    }
}
app.run()
