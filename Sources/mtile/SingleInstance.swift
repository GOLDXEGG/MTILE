import Darwin
import Foundation
import Security

/// Ensures only one mtile runs: on launch, terminate other mtile processes so
/// the newest instance wins ("kill old on start").
enum SingleInstance {
    private static let maxPathLen = 4096   // PROC_PIDPATHINFO_MAXSIZE

    /// Code-signing identifiers our builds carry (Scripts/build.sh): the bare
    /// CLI binary and the .app bundle.
    private static let ourIdentifiers: Set<String> = ["mtile", "com.mtile.app"]

    static func killOthers() {
        guard let myName = Bundle.main.executablePath.map({ ($0 as NSString).lastPathComponent }) else { return }
        let myPid = getpid()
        let myUID = getuid()
        var killed = 0
        for pid in allPids() where pid != myPid {
            // A matching file name alone is not enough: any unrelated program
            // called "mtile" would be killed too. Require the same user and
            // one of our signing identifiers.
            guard let path = pidPath(pid),
                  (path as NSString).lastPathComponent == myName,
                  ownerUID(pid) == myUID,
                  let id = signingIdentifier(pid), ourIdentifiers.contains(id) else { continue }
            kill(pid, SIGTERM)
            killed += 1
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

    private static func ownerUID(_ pid: pid_t) -> uid_t? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        return info.pbi_uid
    }

    /// The code-signing identifier of a running process, if it is signed.
    private static func signingIdentifier(_ pid: pid_t) -> String? {
        var code: SecCode?
        let attrs = [kSecGuestAttributePid: pid] as CFDictionary
        guard SecCodeCopyGuestWithAttributes(nil, attrs, [], &code) == errSecSuccess, let code else { return nil }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode else { return nil }
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let dict = info as? [String: Any] else { return nil }
        return dict[kSecCodeInfoIdentifier as String] as? String
    }
}
