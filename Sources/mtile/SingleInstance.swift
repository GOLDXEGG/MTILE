import Darwin
import Foundation

/// Ensures only one mtile runs: on launch, terminate other processes of the
/// same executable so the newest instance wins ("kill old on start").
enum SingleInstance {
    private static let maxPathLen = 4096   // PROC_PIDPATHINFO_MAXSIZE

    static func killOthers() {
        guard let myName = Bundle.main.executablePath.map({ ($0 as NSString).lastPathComponent }) else { return }
        let myPid = getpid()
        var killed = 0
        for pid in allPids() where pid != myPid {
            guard let path = pidPath(pid) else { continue }
            if (path as NSString).lastPathComponent == myName {
                kill(pid, SIGTERM)
                killed += 1
            }
        }
        if killed > 0 { log("terminated \(killed) existing mtile instance(s)") }
    }

    private static func allPids() -> [pid_t] {
        let n = proc_listallpids(nil, 0)
        guard n > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: Int(n) + 32)
        let written = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        guard written > 0 else { return [] }
        return Array(pids.prefix(Int(written)))
    }

    private static func pidPath(_ pid: pid_t) -> String? {
        var buf = [CChar](repeating: 0, count: maxPathLen)
        let len = proc_pidpath(pid, &buf, UInt32(buf.count))
        guard len > 0 else { return nil }   // 0 = not ours / gone
        return String(cString: buf)
    }
}
