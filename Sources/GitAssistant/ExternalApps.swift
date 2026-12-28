import AppKit

enum AppKind: String {
    case terminal = "终端"
    case editor = "编辑器"
}

struct ExternalApplication: Equatable {
    let name: String
    let url: URL
}

@MainActor
final class AppChoice {
    let candidates: [ExternalApplication]
    private(set) var current: ExternalApplication?
    private(set) var icon: NSImage?

    init(_ candidates: [ExternalApplication]) {
        self.candidates = candidates
        select(nil)
    }

    func select(_ path: String?) {
        var app = candidates.first
        if let path {
            if current?.url.path == path { return }
            let url = URL(fileURLWithPath:path,isDirectory:true)
            app = candidates.first { $0.url.path == path }
                ?? ExternalApplication(name:url.deletingPathExtension().lastPathComponent,url:url)
        }
        guard app != current else { return }
        current = app
        icon = app.flatMap { $0.name == "VS Code" ? nil : NSWorkspace.shared.icon(forFile:$0.url.path) }
    }
}

/// Send the directory URL to the application through Launch Services. No shell
/// commands or quoting rules are involved, even for projects with spaces.
@MainActor
final class ExternalApps {
    let editor: AppChoice
    let terminal: AppChoice
    subscript(kind:AppKind) -> AppChoice { kind == .terminal ? terminal : editor }
    var report: (String,String) -> Void = { _,_ in }
    var launch: (URL,URL,@escaping (Error?) -> Void) -> Void = { folder, app, done in
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        NSWorkspace.shared.open([folder],withApplicationAt:app,configuration:config) { _,error in
            DispatchQueue.main.async { done(error) }
        }
    }
    init() {
        editor = AppChoice(Self.installed([
            ("VS Code","com.microsoft.VSCode","Visual Studio Code"),
            ("Cursor","com.todesktop.230313mzl4w4u92","Cursor"),
            ("Zed","dev.zed.Zed","Zed"),
            ("WebStorm","com.jetbrains.WebStorm","WebStorm"),
            ("VS Code Insiders","com.microsoft.VSCodeInsiders","Visual Studio Code - Insiders"),
            ("Sublime Text","com.sublimetext.4","Sublime Text"),
            ("Windsurf","com.exafunction.windsurf","Windsurf"),
            ("IntelliJ IDEA","com.jetbrains.intellij","IntelliJ IDEA"),
            ("GoLand","com.jetbrains.goland","GoLand"),
            ("Xcode","com.apple.dt.Xcode","Xcode")
        ]))
        let system = URL(fileURLWithPath:"/System/Applications/Utilities/Terminal.app",isDirectory:true)
        let alternatives = Self.installed([
            ("iTerm2","com.googlecode.iterm2","iTerm"),
            ("Ghostty","com.mitchellh.ghostty","Ghostty"),
            ("Warp","dev.warp.Warp-Stable","Warp"),
            ("kitty","net.kovidgoyal.kitty","kitty"),
            ("WezTerm","com.github.wez.wezterm","WezTerm"),
            ("Alacritty","org.alacritty","Alacritty")
        ])
        // Only suggest terminals that advertise support for opening folders.
        let handlers = NSWorkspace.shared.urlsForApplications(toOpen:URL(fileURLWithPath:"/Applications",isDirectory:true))
        let paths = Set(handlers.map(\.path))
        terminal = AppChoice([ExternalApplication(name:"终端",url:system)] +
                             alternatives.filter { paths.contains($0.url.path) })
    }

    private static func installed(_ apps:[(String,String,String)]) -> [ExternalApplication] {
        apps.compactMap { name,id,filename in
            let standard = URL(fileURLWithPath:"/Applications/\(filename).app",isDirectory:true)
            let path = Bundle(url:standard)?.bundleIdentifier == id ? standard : NSWorkspace.shared.urlForApplication(withBundleIdentifier:id)
            guard let url = path,FileManager.default.fileExists(atPath:url.path) else { return nil }
            return ExternalApplication(name:name,url:url)
        }
    }

    func open(folder:URL, with kind:AppKind) {
        guard let app = self[kind].current?.url, app.pathExtension.lowercased()=="app", FileManager.default.fileExists(atPath:app.path) else {
            report("找不到应用","请在\(kind.rawValue)下拉菜单中重新选择已安装的应用。")
            return
        }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath:folder.path,isDirectory:&isDirectory), isDirectory.boolValue else {
            report("项目目录不存在",folder.path)
            return
        }
        launch(folder,app) { [weak self] error in
            if let error { self?.report("无法打开项目",error.localizedDescription) }
        }
    }
}
