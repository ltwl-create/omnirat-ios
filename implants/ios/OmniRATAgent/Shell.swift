import Foundation
import Darwin
import UIKit

/// iOS 沙箱禁止 posix_spawn("/bin/sh")，这里用 Swift 内置的命令解释器执行常用命令。
/// 支持 ; 串联、&& 串联、| 管道、单/双引号；相对路径以 App 容器为当前目录。
enum Shell {

    private static let home = NSHomeDirectory()
    private static var cwd = NSHomeDirectory()

    static func run(_ line: String) -> String {
        var outputs: [String] = []
        for seg in line.components(separatedBy: ";") {
            let s = seg.trimmingCharacters(in: .whitespacesAndNewlines)
            if s.isEmpty { continue }
            for andPart in s.components(separatedBy: "&&") {
                var carry = ""
                let pipes = andPart.components(separatedBy: "|")
                for (idx, p) in pipes.enumerated() {
                    let toks = tokenize(p)
                    if toks.isEmpty { continue }
                    carry = exec(toks, stdin: idx == 0 ? "" : carry)
                }
                outputs.append(carry)
            }
        }
        let text = outputs.joined(separator: "\n").trimmingCharacters(in: .newlines)
        return text.isEmpty ? "(无输出)" : text
    }

    private static func tokenize(_ s: String) -> [String] {
        var out: [String] = []
        var cur = ""
        var quote: Character? = nil
        var hasToken = false
        for ch in s {
            if let q = quote {
                if ch == q { quote = nil } else { cur.append(ch) }
            } else if ch == "\"" || ch == "'" {
                quote = ch
                hasToken = true
            } else if ch == " " || ch == "\t" {
                if hasToken || !cur.isEmpty { out.append(cur); cur = ""; hasToken = false }
            } else {
                cur.append(ch)
                hasToken = true
            }
        }
        if hasToken || !cur.isEmpty { out.append(cur) }
        return out
    }

    private static func expand(_ raw: String) -> String {
        var p = raw
        if p.isEmpty { return cwd }
        if p == "~" { return home }
        if p.hasPrefix("~/") {
            return ((home as NSString).appendingPathComponent(String(p.dropFirst(2))) as NSString).standardizingPath
        }
        if !p.hasPrefix("/") { p = (cwd as NSString).appendingPathComponent(p) }
        return (p as NSString).standardizingPath
    }

    private static let builtins: Set<String> = ["help", "echo", "pwd", "cd", "whoami", "id", "hostname",
        "uname", "sw_vers", "date", "uptime", "df", "free", "ls", "cat", "head", "tail", "wc", "grep",
        "mkdir", "rm", "cp", "mv", "touch", "stat", "env", "printenv", "sysctl", "ifconfig", "ps", "ping", "which"]

    private static let helpText = """
    iOS 内置 Shell 命令 (沙箱禁止 /bin/sh):
    echo pwd cd whoami id hostname uname sw_vers date uptime df free
    ls cat head tail wc grep mkdir rm cp mv touch stat env sysctl ifconfig ps ping which
    支持 ; && | 与引号, 相对路径基于 App 容器 (~/ 为容器根)
    """

    private static func exec(_ a: [String], stdin: String) -> String {
        let cmd = a[0]
        let args = Array(a.dropFirst())
        switch cmd {
        case "help":
            return helpText
        case "echo":
            var parts = args
            if parts.first == "-n" { parts.removeFirst() }
            return parts.joined(separator: " ")
        case "pwd":
            return cwd
        case "cd":
            let target = args.isEmpty ? home : expand(args[0])
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: target, isDirectory: &isDir) && isDir.boolValue {
                cwd = target
                return ""
            }
            return "cd: \(target): No such directory"
        case "whoami":
            return "mobile"
        case "id":
            return "uid=\(getuid()) gid=\(getgid()) mobile"
        case "hostname":
            return UIDevice.current.name
        case "uname":
            let rel = sysctlString("kern.osrelease") ?? "?"
            let ver = sysctlString("kern.osversion") ?? "?"
            if args.contains("-a") { return "Darwin \(ProcessInfo.processInfo.hostName) \(rel) \(ver) arm64e" }
            if args.contains("-r") { return rel }
            if args.contains("-m") { return "arm64e" }
            return "Darwin"
        case "sw_vers":
            let v = ProcessInfo.processInfo.operatingSystemVersion
            let build = sysctlString("kern.osversion") ?? "?"
            return "ProductName: iOS\nProductVersion: \(v.majorVersion).\(v.minorVersion).\(v.patchVersion)\nBuildVersion: \(build)"
        case "date":
            let now = Date()
            if let fmtArg = args.first, fmtArg.hasPrefix("+") {
                var fmt = String(fmtArg.dropFirst())
                if fmt.contains("%s") { return String(Int(now.timeIntervalSince1970)) }
                fmt = fmt.replacingOccurrences(of: "%Y", with: "yyyy")
                    .replacingOccurrences(of: "%m", with: "MM")
                    .replacingOccurrences(of: "%d", with: "dd")
                    .replacingOccurrences(of: "%H", with: "HH")
                    .replacingOccurrences(of: "%M", with: "mm")
                    .replacingOccurrences(of: "%S", with: "ss")
                    .replacingOccurrences(of: "%F", with: "yyyy-MM-dd")
                    .replacingOccurrences(of: "%T", with: "HH:mm:ss")
                let f = DateFormatter()
                f.locale = Locale(identifier: "en_US_POSIX")
                f.dateFormat = fmt
                return f.string(from: now)
            }
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.dateFormat = "EEE MMM d HH:mm:ss zzz yyyy"
            return f.string(from: now)
        case "uptime":
            var boot = timeval()
            var size = MemoryLayout<timeval>.size
            var mib: [Int32] = [CTL_KERN, KERN_BOOTTIME]
            var up: TimeInterval = 0
            if sysctl(&mib, 2, &boot, &size, nil, 0) == 0 {
                up = Date().timeIntervalSince1970 - Double(boot.tv_sec)
            }
            let days = Int(up) / 86400
            let h = (Int(up) % 86400) / 3600
            let m = (Int(up) % 3600) / 60
            return "\(Date()): up \(days) days, \(h):\(String(format: "%02d", m))"
        case "df":
            return dfText()
        case "free":
            return freeText()
        case "ls":
            return lsText(args)
        case "cat":
            return catText(args)
        case "head":
            return headTail(args, stdin: stdin, head: true)
        case "tail":
            return headTail(args, stdin: stdin, head: false)
        case "wc":
            return wcText(args, stdin: stdin)
        case "grep":
            return grepText(args, stdin: stdin)
        case "mkdir":
            return mkdirText(args)
        case "rm":
            return rmText(args)
        case "cp", "mv":
            return copyMove(cmd, args)
        case "touch":
            return touchText(args)
        case "stat":
            return statText(args)
        case "env", "printenv":
            if let k = args.first { return ProcessInfo.processInfo.environment[k] ?? "" }
            return ProcessInfo.processInfo.environment.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: "\n")
        case "sysctl":
            if let k = args.first { return sysctlString(k) ?? "sysctl: unknown oid \(k)" }
            return ["kern.osrelease", "kern.osversion", "hw.machine", "hw.model", "kern.hostname"]
                .compactMap { k in sysctlString(k).map { "\(k): \($0)" } }.joined(separator: "\n")
        case "ifconfig":
            return ifconfigText()
        case "ps":
            return psText()
        case "ping":
            guard let host = args.first else { return "usage: ping host" }
            return tcpPing(host)
        case "which":
            guard let n = args.first else { return "usage: which cmd" }
            return builtins.contains(n) ? n : "\(n): not found (内置命令见 help)"
        default:
            return "sh: \(cmd): command not found (iOS 沙箱禁用外部命令; 输入 help 查看内置命令)"
        }
    }

    // MARK: - 系统信息

    private static func sysctlString(_ name: String) -> String? {
        var size = 0
        if sysctlbyname(name, nil, &size, nil, 0) != 0 || size <= 0 { return nil }
        var buf = [CChar](repeating: 0, count: size)
        if sysctlbyname(name, &buf, &size, nil, 0) != 0 { return nil }
        return String(cString: buf)
    }

    private static func dfText() -> String {
        var st = statfs()
        if statfs("/", &st) != 0 { return "df: statfs failed" }
        let total = UInt64(st.f_blocks) * UInt64(st.f_bsize)
        let free = UInt64(st.f_bavail) * UInt64(st.f_bsize)
        let used = total > free ? total - free : 0
        let pct = total > 0 ? Int(Double(used) / Double(total) * 100) : 0
        return String(format: "Filesystem     1K-blocks      Used Available Use%% Mounted on\ndata            %10llu %9llu %9llu %3d%% /",
                      total / 1024, used / 1024, free / 1024, pct)
    }

    private static func freeText() -> String {
        var vm = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
        let kr = withUnsafeMutablePointer(to: &vm) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        let total = ProcessInfo.processInfo.physicalMemory
        guard kr == KERN_SUCCESS else { return "MemTotal: \(total / 1024) kB" }
        let page = UInt64(sysconf(_SC_PAGESIZE))
        let free = (UInt64(vm.free_count) + UInt64(vm.speculative_count)) * page
        let active = UInt64(vm.active_count) * page
        let inactive = UInt64(vm.inactive_count) * page
        let wired = UInt64(vm.wire_count) * page
        let compressed = UInt64(vm.compressor_page_count) * page
        return "MemTotal: \(total / 1024) kB\nMemFree: \(free / 1024) kB\nMemActive: \(active / 1024) kB\nMemInactive: \(inactive / 1024) kB\nMemWired: \(wired / 1024) kB\nMemCompressed: \(compressed / 1024) kB"
    }

    private static func ifconfigText() -> String {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return "ifconfig failed" }
        defer { freeifaddrs(ifaddr) }
        var lines: [String] = []
        var ptr: UnsafeMutablePointer<ifaddrs>? = first
        while let p = ptr {
            let ifa = p.pointee
            if let sa = ifa.ifa_addr {
                let fam = Int32(sa.pointee.sa_family)
                if fam == AF_INET || fam == AF_INET6 {
                    var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                    let len = fam == AF_INET ? socklen_t(MemoryLayout<sockaddr_in>.size) : socklen_t(MemoryLayout<sockaddr_in6>.size)
                    if getnameinfo(sa, len, &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                        let name = String(cString: ifa.ifa_name)
                        let addr = String(cString: host)
                        lines.append("\(name): \(fam == AF_INET ? "inet" : "inet6") \(addr)")
                    }
                }
            }
            ptr = ifa.ifa_next
        }
        return lines.joined(separator: "\n")
    }

    private static func psText() -> String {
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0]
        var size: size_t = 0
        if sysctl(&mib, 4, nil, &size, nil, 0) != 0 || size == 0 { return "ps: sysctl failed" }
        let count = size / MemoryLayout<kinfo_proc>.stride
        var procs = [kinfo_proc](repeating: kinfo_proc(), count: count)
        if sysctl(&mib, 4, &procs, &size, nil, 0) != 0 { return "ps: sysctl failed" }
        let n = size / MemoryLayout<kinfo_proc>.stride
        var lines = ["  PID   UID COMMAND"]
        for i in 0..<n {
            let p = procs[i]
            var comm = ""
            withUnsafeBytes(of: p.kp_proc.p_comm) { raw in
                let bytes = raw.prefix(while: { $0 != 0 })
                comm = String(decoding: bytes, as: UTF8.self)
            }
            let uid = Int(p.kp_eproc.e_ucred.cr_uid)
            lines.append(String(format: "%5d %5d %@", Int(p.kp_proc.p_pid), uid, comm))
        }
        return lines.joined(separator: "\n")
    }

    private static func tcpPing(_ host: String) -> String {
        var hints = addrinfo()
        hints.ai_family = AF_UNSPEC
        hints.ai_socktype = SOCK_STREAM
        var res: UnsafeMutablePointer<addrinfo>? = nil
        guard getaddrinfo(host, "80", &hints, &res) == 0, let first = res else { return "ping: cannot resolve \(host)" }
        defer { freeaddrinfo(res) }
        var ai: UnsafeMutablePointer<addrinfo>? = first
        while let cur = ai {
            let s = socket(cur.pointee.ai_family, cur.pointee.ai_socktype, cur.pointee.ai_protocol)
            if s >= 0 {
                let flags = fcntl(s, F_GETFL, 0)
                _ = fcntl(s, F_SETFL, flags | O_NONBLOCK)
                let t0 = Date()
                let rc = connect(s, cur.pointee.ai_addr, cur.pointee.ai_addrlen)
                var ok = false
                if rc == 0 {
                    ok = true
                } else if errno == EINPROGRESS {
                    var pfd = pollfd(fd: s, events: Int16(POLLOUT), revents: 0)
                    let pr = poll(&pfd, 1, 2000)
                    if pr > 0 {
                        var soErr: Int32 = 0
                        var len = socklen_t(MemoryLayout<Int32>.size)
                        getsockopt(s, SOL_SOCKET, SO_ERROR, &soErr, &len)
                        ok = soErr == 0
                    }
                }
                let ms = Int(Date().timeIntervalSince(t0) * 1000)
                close(s)
                if ok {
                    var hostBuf = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                    if getnameinfo(cur.pointee.ai_addr, cur.pointee.ai_addrlen, &hostBuf, socklen_t(hostBuf.count), nil, 0, NI_NUMERICHOST) == 0 {
                        return "PING \(host) (\(String(cString: hostBuf))): time=\(ms) ms"
                    }
                    return "PING \(host): time=\(ms) ms"
                }
            }
            ai = cur.pointee.ai_next
        }
        return "ping: \(host): timeout"
    }

    // MARK: - 文件

    private static func lsText(_ args: [String]) -> String {
        var long = false, all = false
        var target: String? = nil
        for a in args {
            if a.hasPrefix("-") {
                if a.contains("l") { long = true }
                if a.contains("a") { all = true }
            } else { target = a }
        }
        let dir = expand(target ?? ".")
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: dir, isDirectory: &isDir) else { return "ls: \(dir): No such file or directory" }
        if !isDir.boolValue {
            return long ? longLine(dir, name: (dir as NSString).lastPathComponent) : (dir as NSString).lastPathComponent
        }
        guard let items = try? fm.contentsOfDirectory(atPath: dir) else { return "ls: \(dir): Permission denied" }
        var lines: [String] = []
        for n in items.sorted() {
            if !all && n.hasPrefix(".") { continue }
            if long { lines.append(longLine((dir as NSString).appendingPathComponent(n), name: n)) } else { lines.append(n) }
        }
        return lines.isEmpty ? "(空目录)" : lines.joined(separator: "\n")
    }

    private static func longLine(_ path: String, name: String) -> String {
        let attrs = try? FileManager.default.attributesOfItem(atPath: path)
        let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
        let isDir = (attrs?[.type] as? FileAttributeType) == .typeDirectory
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "MMM d HH:mm"
        let date = (attrs?[.modificationDate] as? Date).map { df.string(from: $0) } ?? "-"
        let perm = isDir ? "drwxr-xr-x" : "-rw-r--r--"
        return perm + " " + String(format: "%10lld", size) + " " + date + " " + name
    }

    private static func catText(_ args: [String]) -> String {
        guard let first = args.first else { return "usage: cat file" }
        let path = expand(first)
        guard let data = FileManager.default.contents(atPath: path) else { return "cat: \(path): No such file or cannot read" }
        if let s = String(data: data, encoding: .utf8) { return s }
        return "<binary \(data.count) bytes>"
    }

    private static func headTail(_ args: [String], stdin: String, head: Bool) -> String {
        var n = 10
        var file: String? = nil
        var i = 0
        while i < args.count {
            if args[i] == "-n", i + 1 < args.count, let v = Int(args[i + 1]) { n = v; i += 2; continue }
            if args[i].hasPrefix("-"), let v = Int(args[i].dropFirst()) { n = v; i += 1; continue }
            file = args[i]
            i += 1
        }
        let text: String
        if let f = file {
            let p = expand(f)
            guard let d = FileManager.default.contents(atPath: p), let s = String(data: d, encoding: .utf8) else {
                return "\(head ? "head" : "tail"): \(p): No such file"
            }
            text = s
        } else {
            text = stdin
        }
        let lines = text.components(separatedBy: "\n")
        let k = max(0, min(n, lines.count))
        return head ? lines.prefix(k).joined(separator: "\n") : lines.suffix(k).joined(separator: "\n")
    }

    private static func wcText(_ args: [String], stdin: String) -> String {
        var text = stdin
        var name = ""
        if let f = args.last, !f.hasPrefix("-") {
            let p = expand(f)
            guard let d = FileManager.default.contents(atPath: p), let s = String(data: d, encoding: .utf8) else {
                return "wc: \(p): No such file"
            }
            text = s
            name = f
        }
        let nl = text.filter { $0 == "\n" }.count
        let words = text.split(whereSeparator: { $0 == " " || $0 == "\n" || $0 == "\t" }).count
        return String(format: "%7d %7d %7d %@", nl, words, text.utf8.count, name)
    }

    private static func grepText(_ args: [String], stdin: String) -> String {
        guard let pat = args.first else { return "usage: grep pattern [file]" }
        var text = stdin
        if args.count > 1 {
            let p = expand(args[1])
            guard let d = FileManager.default.contents(atPath: p), let s = String(data: d, encoding: .utf8) else {
                return "grep: \(p): No such file"
            }
            text = s
        }
        return text.components(separatedBy: "\n").filter { $0.contains(pat) }.joined(separator: "\n")
    }

    private static func mkdirText(_ args: [String]) -> String {
        let ps = args.filter { !$0.hasPrefix("-") }
        guard !ps.isEmpty else { return "usage: mkdir [-p] dir" }
        for p in ps {
            do { try FileManager.default.createDirectory(atPath: expand(p), withIntermediateDirectories: true) }
            catch { return "mkdir: \(error.localizedDescription)" }
        }
        return ""
    }

    private static func rmText(_ args: [String]) -> String {
        let ps = args.filter { !$0.hasPrefix("-") }
        guard !ps.isEmpty else { return "usage: rm [-rf] path" }
        for p in ps {
            let path = expand(p)
            do { try FileManager.default.removeItem(atPath: path) }
            catch { return "rm: \(path): \(error.localizedDescription)" }
        }
        return ""
    }

    private static func copyMove(_ cmd: String, _ args: [String]) -> String {
        let ps = args.filter { !$0.hasPrefix("-") }
        guard ps.count >= 2 else { return "usage: \(cmd) src dst" }
        let src = expand(ps[0]), dst = expand(ps[1])
        do {
            if cmd == "mv" { try FileManager.default.moveItem(atPath: src, toPath: dst) }
            else { try FileManager.default.copyItem(atPath: src, toPath: dst) }
            return ""
        } catch { return "\(cmd): \(error.localizedDescription)" }
    }

    private static func touchText(_ args: [String]) -> String {
        guard let f = args.first else { return "usage: touch file" }
        let p = expand(f)
        if !FileManager.default.fileExists(atPath: p) {
            FileManager.default.createFile(atPath: p, contents: Data())
            return ""
        }
        do { try FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: p) }
        catch { return "touch: \(error.localizedDescription)" }
        return ""
    }

    private static func statText(_ args: [String]) -> String {
        guard let f = args.first else { return "usage: stat file" }
        let p = expand(f)
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: p) else { return "stat: \(p): No such file" }
        let size = (attrs[.size] as? NSNumber)?.int64Value ?? 0
        let mod = (attrs[.modificationDate] as? Date).map { ISO8601DateFormatter().string(from: $0) } ?? "-"
        let typ = (attrs[.type] as? FileAttributeType) == .typeDirectory ? "directory" : "file"
        return "path: \(p)\ntype: \(typ)\nsize: \(size)\nmodified: \(mod)"
    }
}
