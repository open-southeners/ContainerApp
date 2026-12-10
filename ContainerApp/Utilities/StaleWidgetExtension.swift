import Darwin
import Foundation

/// Ends widget extension processes left over from before this launch.
///
/// macOS keeps a widget extension running between renders, and an update that
/// replaces the app (Sparkle, Homebrew, dragging in a new copy) doesn't stop it. The
/// old process then answers for the new bundle, and the widget host throws away every
/// render because the versions don't match ("Bundle version did not match"), so the
/// widgets stay blank placeholders until the Mac restarts. Ending it at launch makes
/// the host start the current extension on the next reload, which the first widget
/// snapshot triggers. An extension that was already current just starts again.
enum StaleWidgetExtension {
    /// The tail of the extension's executable path, wherever its app lives.
    static let executableSuffix = "/ContainerWidgets.appex/Contents/MacOS/ContainerWidgets"

    struct Process: Equatable {
        var pid: pid_t
        var uid: uid_t
        var path: String
        /// Seconds since 1970.
        var startTime: TimeInterval
    }

    /// The widget extensions among `processes` that belong to `uid` and started before
    /// `launchDate`.
    static func stale(_ processes: [Process], uid: uid_t, launchDate: Date) -> [pid_t] {
        processes
            .filter { $0.uid == uid && $0.path.hasSuffix(executableSuffix) }
            .filter { $0.startTime < launchDate.timeIntervalSince1970 }
            .map(\.pid)
    }

    /// Ends this user's widget extensions that started before this process. Returns
    /// how many it ended.
    @discardableResult
    static func terminate() -> Int {
        let ownPID = getpid()
        guard let launchDate = startDate(of: ownPID) else { return 0 }
        let pids = stale(processes(), uid: getuid(), launchDate: launchDate)
        var ended = 0
        for pid in pids where pid != ownPID {
            if kill(pid, SIGTERM) == 0 { ended += 1 }
        }
        if ended > 0 {
            WidgetShared.log.notice("Ended \(ended, privacy: .public) widget extension process(es) left from before this launch")
        }
        return ended
    }

    private static func processes() -> [Process] {
        let capacity = proc_listallpids(nil, 0)
        guard capacity > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: Int(capacity) + 32)
        let count = pids.withUnsafeMutableBytes { buffer in
            proc_listallpids(buffer.baseAddress, Int32(buffer.count))
        }
        guard count > 0 else { return [] }
        return pids.prefix(Int(count)).compactMap { pid in
            guard pid > 0, let info = bsdInfo(of: pid), let path = path(of: pid) else { return nil }
            return Process(pid: pid, uid: info.pbi_uid, path: path, startTime: startTime(info))
        }
    }

    private static func bsdInfo(of pid: pid_t) -> proc_bsdinfo? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        return info
    }

    /// The path the process was started from. Not `proc_pidpath`, which fails once the
    /// executable is gone, as it is for the extension an update replaced.
    private static func path(of pid: pid_t) -> String? {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return nil }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buffer, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return nil }
        // argc, then the executable path, NUL-terminated.
        let path = buffer[MemoryLayout<Int32>.size..<size].prefix { $0 != 0 }
        return path.isEmpty ? nil : String(decoding: path, as: UTF8.self)
    }

    private static func startTime(_ info: proc_bsdinfo) -> TimeInterval {
        TimeInterval(info.pbi_start_tvsec) + TimeInterval(info.pbi_start_tvusec) / 1_000_000
    }

    private static func startDate(of pid: pid_t) -> Date? {
        bsdInfo(of: pid).map { Date(timeIntervalSince1970: startTime($0)) }
    }
}
