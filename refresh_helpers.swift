// Invoked after a successful deployment. Reads window metadata without capturing the screen.
import AppKit
import Darwin

// The responsible application can differ from the XPC service's parent (launchd).
typealias ResponsiblePID = @convention(c) (pid_t) -> pid_t
let resolveHost = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid")
    .map { unsafeBitCast($0, to: ResponsiblePID.self) }

func refreshError(_ message: String) -> NSError {
    NSError(domain: "Word Origins", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
}

struct Helper {
    let pid: pid_t
    let start: UInt64

    init?(_ pid: pid_t) {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout.size(ofValue: info))
        var path = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size,
              info.pbi_uid == getuid(),
              proc_pidpath(pid, &path, UInt32(path.count)) > 0,
              String(cString: path).hasPrefix("/System/Library/") else { return nil }
        let executable = URL(fileURLWithPath: String(cString: path))
        let bundle = executable.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        guard executable.lastPathComponent == "LookupViewService",
              Bundle(url: bundle)?.bundleIdentifier == "com.apple.LookupViewService" else { return nil }
        self.pid = pid
        self.start = info.pbi_start_tvsec * 1_000_000 + info.pbi_start_tvusec
    }

    var stillRunning: Bool { Helper(pid)?.start == start }

    func popupMayBeVisible(in windows: [[String: Any]], host: pid_t) -> Bool {
        for window in windows {
            guard let owner = window[kCGWindowOwnerPID as String] as? pid_t else { continue }
            if owner == pid { return true }
            // AppKit can attach Look Up to its host as an untitled window.
            guard owner == host,
                  (window[kCGWindowName as String] as? String ?? "").isEmpty,
                  let bounds = window[kCGWindowBounds as String] as? [String: CGFloat],
                  let width = bounds["Width"], let height = bounds["Height"] else { continue }
            if (200...650).contains(width) && height >= 65 { return true }
        }
        return false
    }
}

func visibleWindows() throws -> [[String: Any]] {
    guard let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                   kCGNullWindowID) as? [[String: Any]] else {
        throw NSError(domain: "Word Origins", code: 1, userInfo: [
            NSLocalizedDescriptionKey: "Window state is unavailable. Run the deploy command again from your Mac session."
        ])
    }
    return windows
}

func refresh() throws {
    let list = Process()
    list.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
    list.arguments = ["-U", String(getuid()), "-x", "LookupViewService"]
    let pipe = Pipe()
    list.standardOutput = pipe
    try list.run()
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    list.waitUntilExit()
    guard list.terminationStatus == 0 || list.terminationStatus == 1 else {
        throw NSError(domain: "Word Origins", code: Int(list.terminationStatus),
                      userInfo: [NSLocalizedDescriptionKey: "Unable to list running Look Up helpers."])
    }
    var pending = String(decoding: data, as: UTF8.self).split(whereSeparator: \.isWhitespace)
        .compactMap { pid_t($0) }.compactMap(Helper.init)
    if pending.isEmpty { print("No running Look Up helpers need refreshing."); return }

    guard let resolveHost else {
        throw refreshError("macOS did not provide lookup host information. Check refresh_helpers.swift before retrying.")
    }
    var waiting = Set<pid_t>()
    while !pending.isEmpty {
        var remaining = [Helper]()
        for helper in pending where helper.stillRunning {
            let hostPID = resolveHost(helper.pid)
            if !helper.stillRunning { continue }
            guard hostPID > 1 else { throw refreshError("Cannot identify the host of lookup helper PID \(helper.pid).") }
            let host = NSRunningApplication(processIdentifier: hostPID)?.localizedName ?? "PID \(hostPID)"
            if helper.popupMayBeVisible(in: try visibleWindows(), host: hostPID) {
                if waiting.insert(helper.pid).inserted {
                    print("Waiting for the lookup panel in \(host) to close.")
                }
                remaining.append(helper)
                continue
            }
            // This on-demand XPC service can ignore SIGTERM. Never signal its host.
            if helper.stillRunning && kill(helper.pid, SIGKILL) != 0 && errno != ESRCH {
                throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
            }
            for _ in 0..<20 where helper.stillRunning { Thread.sleep(forTimeInterval: 0.05) }
            guard !helper.stillRunning else { throw refreshError("Lookup helper PID \(helper.pid) is still running.") }
            print("Refreshed the Look Up helper for \(host) (PID \(helper.pid)).")
        }
        pending = remaining
        if !pending.isEmpty { Thread.sleep(forTimeInterval: 1) }
    }
}

do { try refresh() } catch {
    FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
    exit(1)
}
