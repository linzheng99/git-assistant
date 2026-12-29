import AppKit

enum AppCommand: String, CaseIterable {
    case add, find, previous, next, branches, refresh
    case history, stats, terminal, editor, settings, quit
    case showWindow
}

extension NSMenuItem {
    var appCommand: AppCommand? { identifier.flatMap { AppCommand(rawValue:$0.rawValue) } }
}

struct Shortcut: Equatable, Codable {
    let key: String
    private let modifierBits: UInt
    private let shiftedSymbol: String?
    var modifiers: NSEvent.ModifierFlags { .init(rawValue:modifierBits) }
    private static let allowed: NSEvent.ModifierFlags = [.command,.control,.option,.shift]
    private static let symbols: [(NSEvent.ModifierFlags,String)] = [
        (.control,"⌃"),(.option,"⌥"),(.shift,"⇧"),(.command,"⌘")
    ]
    // AppKit compares the shifted character as well as the modifier flags.
    var keyEquivalent: String { shiftedSymbol ?? (modifiers.contains(.shift) ? key.uppercased() : key) }
    var label: String {
        Self.symbols.filter { modifiers.contains($0.0) }.map(\.1).joined() + key.uppercased()
    }
    @MainActor init(_ item:NSMenuItem) {
        key = item.keyEquivalent.lowercased()
        shiftedSymbol = nil
        modifierBits = item.keyEquivalentModifierMask.union(key == item.keyEquivalent ? [] : .shift).rawValue
    }
    init?(_ event:NSEvent) {
        modifierBits = event.modifierFlags.intersection(Self.allowed).rawValue
        let text = event.characters(byApplyingModifiers:[]) ?? event.charactersIgnoringModifiers ?? ""
        key = text.lowercased()
        // Let the active keyboard layout supply symbols such as ':' for Shift + ';'.
        // Keep the unshifted key for the keycap, including after restarting the app.
        let shifted = event.modifierFlags.contains(.shift) ? event.characters(byApplyingModifiers:.shift) : nil
        shiftedSymbol = shifted == key.uppercased() ? nil : shifted
        guard isValid else { return nil }
    }

    var isValid: Bool {
        if let shiftedSymbol {
            guard modifiers.contains(.shift), shiftedSymbol.count == 1,
                  shiftedSymbol.first?.isPunctuation == true || shiftedSymbol.first?.isSymbol == true else { return false }
        }
        return modifiers.isSubset(of:Self.allowed) && !modifiers.intersection([.command,.control,.option]).isEmpty &&
            key.count == 1 && "abcdefghijklmnopqrstuvwxyz0123456789-=[]\\;',./".contains(key)
    }
    func conflicts(with other:Shortcut) -> Bool {
        modifiers == other.modifiers && (key == other.key || keyEquivalent == other.keyEquivalent)
    }
    var isReserved: Bool {
        switch key {
        case "q": return modifiers.contains(.command) && !modifiers.intersection([.control,.shift]).isEmpty
        case "f": return modifiers == [.control,.command]
        case "3","4","5","6": return modifiers.contains([.command,.shift])
        default: return false
        }
    }
}

/// Use the actual application menus as the source of action names and defaults.
@MainActor
final class Shortcuts {
    let items: [NSMenuItem]
    private let file: URL
    private let status: NSMenu
    private let otherItems: [NSMenuItem]
    private let defaults: [String:Shortcut]
    private(set) var overrides: [String:Shortcut] = [:]
    var onChange: () -> Void = {}

    init(menu:NSMenu, status:NSMenu, file:URL) {
        self.file = file
        self.status = status
        let commands = menu.items.flatMap { $0.submenu?.items ?? [] }
        otherItems = commands.filter { $0.appCommand == nil && !$0.keyEquivalent.isEmpty }
        items = AppCommand.allCases.compactMap { command in
            commands.first { $0.appCommand == command && !$0.keyEquivalent.isEmpty }
        }
        defaults = Dictionary(uniqueKeysWithValues:items.compactMap { item in
            item.appCommand.map { ($0.rawValue,Shortcut(item)) }
        })
        if let data = try? Data(contentsOf:file),
           let saved = try? JSONDecoder().decode([String:Shortcut].self,from:data) {
            let known = saved.filter { defaults[$0.key] != nil && defaults[$0.key] != $0.value }
            if validate(known) == nil { apply(known) }
        }
    }

    subscript(_ command:AppCommand) -> String {
        (overrides[command.rawValue] ?? defaults[command.rawValue])?.label ?? ""
    }

    // Check the entire proposed mapping so previously freed keys can be reused after a restart.
    private func validate(_ proposed:[String:Shortcut], editing:NSMenuItem? = nil) -> String? {
        // Test the edited command first so the error always names the existing owner.
        for item in (editing.map { [$0] } ?? items) {
            guard let id = item.appCommand?.rawValue, let shortcut = proposed[id] ?? defaults[id] else { continue }
            if !shortcut.isValid { return "请使用有效的组合键。" }
            if shortcut.isReserved { return "\(shortcut.label) 是系统快捷键，请换一个组合。" }
            let owner = items.first { other in
                guard let otherID = other.appCommand?.rawValue, otherID != id else { return false }
                return (proposed[otherID] ?? defaults[otherID])?.conflicts(with:shortcut) == true
            } ?? otherItems.first { Shortcut($0).conflicts(with:shortcut) }
            if let owner { return "\(shortcut.label) 已用于「\(owner.title)」，请换一个组合。" }
        }
        return nil
    }

    private func apply(_ proposed:[String:Shortcut]) {
        overrides = proposed
        for target in items + status.items {
            guard let id = target.appCommand?.rawValue, let shortcut = proposed[id] ?? defaults[id] else { continue }
            target.keyEquivalent = shortcut.keyEquivalent
            target.keyEquivalentModifierMask = shortcut.modifiers
        }
        onChange()
    }

    func assign(_ shortcut:Shortcut, to item:NSMenuItem) -> String? {
        guard let id = item.appCommand?.rawValue, defaults[id] != nil else { return "未找到这项操作。" }
        var proposed = overrides
        proposed[id] = shortcut == defaults[id] ? nil : shortcut
        if let message = validate(proposed,editing:item) { return message }
        return save(proposed)
    }

    func save(_ proposed:[String:Shortcut]) -> String? {
        if proposed == overrides { return nil }
        if let message = validate(proposed) { return message }
        do {
            try FileManager.default.createDirectory(at:file.deletingLastPathComponent(),withIntermediateDirectories:true)
            try JSONEncoder().encode(proposed).write(to:file,options:.atomic)
        } catch { return "无法保存快捷键，请检查配置目录的写入权限。" }
        apply(proposed)
        return nil
    }
}
