import Foundation
import InjectionLite
import UIKit

private let marker = "\u{1}hotreload "
private var log: FileHandle?
private var console: FileHandle?
private var started = Date()
private var current = ""
private var errors: [String] = []
private var pill: UIWindow?
private let missingCommand = try! Regex(#"Could not locate command for (\S+\.swift)"#)

@_cdecl("hotreload_start")
public func start() {
    guard let path = ProcessInfo.processInfo.environment["HOTRELOAD_LOG"] else { return }
    signal(SIGPIPE, SIG_IGN)
    FileManager.default.createFile(atPath: path, contents: nil)
    log = FileHandle(forWritingAtPath: path)
    log?.seekToEndOfFile()
    teeStandardOutput()
    Recompiler.onCompilationEvent = { file, status, _ in
        switch status {
        case "compiling":
            current = file
            started = Date()
            show("Compiling \(file)…")
            emit(["event": "compiling", "file": file])
        case "failed":
            show("\(file) didn't compile")
            emit(["event": "failed", "file": file])
        default:
            break
        }
    }
    NotificationCenter.default.addObserver(forName: Notification.Name("INJECTION_BUNDLE_NOTIFICATION"), object: nil, queue: .main) { _ in
        refreshWindows()
        DispatchQueue.main.async {
            let ms = Int(Date().timeIntervalSince(started) * 1000)
            show("Reloaded \(current) · \(ms) ms")
            emit(["event": "reloaded", "file": current, "ms": ms])
        }
    }
}

private func emit(_ event: [String: Any]) {
    var event = event
    event["time"] = Date().timeIntervalSince1970
    let json = try! JSONSerialization.data(withJSONObject: event, options: .sortedKeys)
    print(marker + String(decoding: json, as: UTF8.self))
}

private func teeStandardOutput() {
    var fds: [Int32] = [0, 0]
    pipe(&fds)
    console = FileHandle(fileDescriptor: dup(STDOUT_FILENO))
    dup2(fds[1], STDOUT_FILENO)
    setvbuf(stdout, nil, _IOLBF, 0)
    let reader = FileHandle(fileDescriptor: fds[0])
    Thread.detachNewThread {
        var pending = Data()
        while case let chunk = reader.availableData, !chunk.isEmpty {
            pending.append(chunk)
            while let end = pending.firstIndex(of: UInt8(ascii: "\n")) {
                read(line: String(decoding: pending[..<end], as: UTF8.self))
                pending.removeSubrange(...end)
            }
        }
    }
}

private func read(line: String) {
    guard line.hasPrefix(marker) else {
        do {
            try console?.write(contentsOf: Data((line + "\n").utf8))
        } catch {
            console = nil
        }
        if line.contains("Watching for source changes") {
            write(["event": "watching", "time": Date().timeIntervalSince1970])
        } else if line.range(of: #"^/.+:\d+:\d+: error: "#, options: .regularExpression) != nil {
            errors.append(line)
        } else if let match = line.firstMatch(of: missingCommand) {
            let file = URL(fileURLWithPath: String(match.output[1].substring!)).lastPathComponent
            write(["event": "compiling", "file": file, "time": Date().timeIntervalSince1970])
            write(["event": "failed", "file": file, "errors": [line], "time": Date().timeIntervalSince1970])
        }
        return
    }
    guard var event = try? JSONSerialization.jsonObject(with: Data(line.dropFirst(marker.count).utf8)) as? [String: Any] else { return }
    switch event["event"] as? String {
    case "compiling": errors = []
    case "failed": event["errors"] = errors
    default: break
    }
    write(event)
}

private func write(_ event: [String: Any]) {
    let json = try! JSONSerialization.data(withJSONObject: event, options: .sortedKeys)
    do {
        try log?.write(contentsOf: json + Data("\n".utf8))
    } catch {
        log = nil
    }
}

private func refreshWindows() {
    for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
        for window in scene.windows where window !== pill {
            dirty(window)
            window.rootViewController.map(update)
        }
    }
}

private func dirty(_ view: UIView) {
    view.setNeedsLayout()
    view.setNeedsDisplay()
    view.subviews.forEach(dirty)
}

private func update(_ controller: UIViewController) {
    controller.setNeedsUpdateProperties()
    controller.children.forEach(update)
    controller.presentedViewController.map(update)
}

private func show(_ text: String) {
    guard let scene = UIApplication.shared.connectedScenes.first(where: { $0.activationState == .foregroundActive }) as? UIWindowScene else { return }
    let window = pill ?? UIWindow(windowScene: scene)
    pill = window
    window.windowLevel = .statusBar + 1
    window.isUserInteractionEnabled = false
    let label = window.subviews.first as? UILabel ?? UILabel()
    label.text = text
    label.font = .monospacedSystemFont(ofSize: 12, weight: .medium)
    label.textColor = .white
    label.textAlignment = .center
    label.backgroundColor = UIColor.black.withAlphaComponent(0.8)
    label.layer.cornerRadius = 14
    label.clipsToBounds = true
    let size = label.sizeThatFits(CGSize(width: scene.screen.bounds.width - 40, height: 28))
    window.frame = CGRect(x: (scene.screen.bounds.width - size.width - 24) / 2, y: scene.windows.first?.safeAreaInsets.top ?? 54, width: size.width + 24, height: 28)
    label.frame = window.bounds
    window.addSubview(label)
    window.isHidden = false
    let shown = text
    DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
        if label.text == shown { window.isHidden = true }
    }
}
