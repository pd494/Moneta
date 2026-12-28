import Foundation
import InjectionImpl
import Pill
import UIKit

/// Written into the app by `phone.ts`. A build without it never connects.
private struct Config: Decodable {
    let host: String
    let token: String
    let build: String
}

private struct Patch: Decodable {
    let build: String
    let seq: Int
    /// Everything since the build, for a phone that missed a step.
    let all: Bool
    let files: [String]
}

@MainActor private var phone: Phone?

@_cdecl("phonereload_start")
public func start() {
    guard let url = Bundle.main.url(forResource: "reload", withExtension: "json"),
          let config = try? JSONDecoder().decode(Config.self, from: Data(contentsOf: url)) else { return }
    MainActor.assumeIsolated {
        phone = Phone(config)
        phone?.restore()
        phone?.connect()
    }
}

@MainActor private final class Phone {
    private let config: Config
    private let folder = URL.cachesDirectory.appending(path: "Reload")
    private var reloader = Reloader()
    private var socket: URLSessionWebSocketTask?
    private var seq = 0
    private var blocked = false

    private var saved: URL { folder.appending(path: "\(config.build).patch") }
    /// Exists only while a saved patch is being tried, so one that crashes is not loaded twice.
    private var trying: URL { folder.appending(path: "trying") }

    init(_ config: Config) {
        self.config = config
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { if self?.socket == nil { self?.connect() } }
        }
        NotificationCenter.default.addObserver(forName: Notification.Name("INJECTION_BUNDLE_NOTIFICATION"), object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { refreshWindows() }
        }
    }

    /// Brings back the changes this build already had before it was closed.
    func restore() {
        let files = FileManager.default
        for old in (try? files.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        where old.lastPathComponent != saved.lastPathComponent && old.lastPathComponent != "trying" {
            try? files.removeItem(at: old)
        }
        if files.fileExists(atPath: trying.path) {
            try? files.removeItem(at: trying)
            try? files.removeItem(at: saved)
            return
        }
        guard let data = try? Data(contentsOf: saved), let (patch, code) = split(data) else { return }
        files.createFile(atPath: trying.path, contents: nil)
        if load(code, seq: patch.seq) == nil { seq = patch.seq }
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [trying] in try? files.removeItem(at: trying) }
    }

    func connect() {
        var request = URLRequest(url: URL(string: "wss://\(config.host)/phone?build=\(config.build)&seq=\(seq)")!)
        request.setValue("Bearer \(config.token)", forHTTPHeaderField: "Authorization")
        let socket = URLSession.shared.webSocketTask(with: request)
        socket.maximumMessageSize = 32 << 20
        self.socket = socket
        socket.resume()
        Task {
            do {
                while true { receive(try await socket.receive()) }
            } catch {
                guard self.socket === socket else { return }
                self.socket = nil
                try? await Task.sleep(for: .seconds(1))
                if self.socket == nil, UIApplication.shared.applicationState != .background { connect() }
            }
        }
        Task {
            while self.socket === socket {
                try? await Task.sleep(for: .seconds(20))
                try? await socket.send(.string("ping"))
            }
        }
    }

    private func receive(_ message: URLSessionWebSocketTask.Message) {
        switch message {
        case .data(let data):
            guard let (patch, code) = split(data), patch.build == config.build, patch.seq > seq, !blocked else { return }
            guard patch.all || patch.seq == seq + 1 else {
                // A step went missing. Connecting again brings everything since the build.
                socket?.cancel(with: .goingAway, reason: nil)
                return
            }
            let started = Date()
            let failure = load(code, seq: patch.seq)
            if failure == nil {
                seq = patch.seq
                if patch.all { try? data.write(to: saved, options: .atomic) }
            } else {
                blocked = true
            }
            let name = patch.files.count == 1 ? patch.files[0] : "\(patch.files.count) files"
            show(failure == nil ? "Updated \(name)" : "\(name) needs a new build")
            // Two frames later the new code is on the screen.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.034) { [self] in
                report(["seq": patch.seq, "ms": Int(Date().timeIntervalSince(started) * 1000), "failure": (failure as Any?) ?? NSNull()])
            }
        case .string(let text):
            guard let message = try? JSONDecoder().decode([String: String].self, from: Data(text.utf8)) else { return }
            if let note = message["note"] { show(note) }
            if let install = message["install"].flatMap(URL.init) { UIApplication.shared.open(install) }
        @unknown default:
            break
        }
    }

    private func report(_ event: [String: Any]) {
        guard let json = try? JSONSerialization.data(withJSONObject: event) else { return }
        socket?.send(.string(String(decoding: json, as: UTF8.self))) { _ in }
    }

    /// Returns why the code could not be loaded, or nil when it is running.
    private func load(_ code: Data, seq: Int) -> String? {
        let file = URL.temporaryDirectory.appending(path: "\(config.build)-\(seq)-\(UUID().uuidString.prefix(4)).dylib")
        do {
            try code.write(to: file)
        } catch {
            return error.localizedDescription
        }
        Reloader.injectionNumber += 1
        guard let (image, classes) = reloader.loadAndPatch(in: file.path) else {
            return dlopen(file.path, RTLD_NOW) == nil ? String(cString: dlerror()) : "A type changed its stored properties."
        }
        reloader.sweeper.sweepAndRunTests(image: image, classes: classes)
        return nil
    }

    private func split(_ data: Data) -> (Patch, Data)? {
        guard let end = data.firstIndex(of: UInt8(ascii: "\n")), let patch = try? JSONDecoder().decode(Patch.self, from: data[..<end]) else { return nil }
        return (patch, Data(data[(end + 1)...]))
    }
}
