import CanopyToolWire
import Darwin
import Foundation

/// 监听端口扫描与进程终止工具。仅由独立的 `CanopyPorts` 进程调用。
enum PortScanner {
    /// 单进程文件描述符枚举上限，避免异常进程耗尽内存。
    private static let MAX_FDS_PER_PROCESS = 65_536
    private static let INITIAL_PID_HEADROOM = 128
    private static let MAX_PID_ENUM_ATTEMPTS = 3
    private static let MAX_ANCESTOR_DEPTH = 64
    /// 等价于 `<sys/proc_info.h>` 中的 `PROC_PIDPATHINFO_MAXSIZE`（`4 * MAXPATHLEN`）。
    private static let PID_PATH_MAX_BYTES = 4 * Int(MAXPATHLEN)
    /// 等价于 `<sys/proc_info.h>` 中的 `INI_IPV4` / `INI_IPV6`。
    private static let INI_FLAG_IPV4: UInt8 = 0x1
    private static let INI_FLAG_IPV6: UInt8 = 0x2

    /// 扫描当前用户有权限读取的全部监听 TCP 端口，并按 `(pid, port)` 合并双栈条目。
    static func scanListeningPorts() -> [ListeningPort] {
        guard let pids = enumeratePIDs() else { return [] }
        var results: [ListeningPort] = []
        for pid in pids where pid > 0 {
            results.append(contentsOf: listeningPorts(forPID: pid))
        }
        return results.sorted { lhs, rhs in
            if lhs.port != rhs.port { return lhs.port < rhs.port }
            return lhs.pid < rhs.pid
        }
    }

    /// 仅扫描指定 PID 的监听 TCP 端口。
    static func listeningPorts(forPID pid: pid_t) -> [ListeningPort] {
        let sockets = listeningSockets(forPID: pid)
        guard !sockets.isEmpty else { return [] }

        let executablePath = readExecutablePath(forPID: pid)
        let processName = resolveProcessName(forPID: pid, executablePath: executablePath)
        let workingDirectory = readWorkingDirectory(forPID: pid)
        let isSystem = isProtectedSystemPath(executablePath)
        let bsdInfo = readBSDInfo(forPID: pid).info
        let startSec = bsdInfo?.pbi_start_tvsec ?? 0
        let startUsec = bsdInfo?.pbi_start_tvusec ?? 0

        var grouped: [Int: PortAccumulator] = [:]
        for socket in sockets {
            var acc = grouped[socket.port] ?? PortAccumulator()
            acc.bindAddresses.insert(socket.bindAddress)
            acc.families.formUnion(socket.families)
            acc.allLoopback = acc.allLoopback && socket.isLoopback
            grouped[socket.port] = acc
        }

        return grouped.map { port, acc in
            let addresses = acc.bindAddresses.sorted()
            let families = acc.families.sorted()
            let openURL = makeOpenURL(port: port, bindAddresses: addresses, families: families)
            return ListeningPort(
                pid: pid,
                port: port,
                bindAddresses: addresses,
                families: families,
                isLoopback: acc.allLoopback,
                isSystemProcess: isSystem,
                processName: processName,
                executablePath: executablePath,
                workingDirectory: workingDirectory,
                openURL: openURL,
                startTimeSec: startSec,
                startTimeUsec: startUsec
            )
        }
    }

    /// 仅检查指定 PID 是否正在监听目标端口，供终止前最小化 TOCTOU 窗口复核使用。
    static func isPIDListening(_ pid: pid_t, on port: Int) -> Bool {
        listeningSockets(forPID: pid).contains { $0.port == port }
    }

    /// 系统路径 Fail-Closed 判定：空路径一律受保护；`/usr/local/` 视为用户软件。
    static func isProtectedSystemPath(_ path: String) -> Bool {
        guard !path.isEmpty else { return true }
        if path.hasPrefix("/usr/local/") { return false }
        return path.hasPrefix("/System/")
            || path.hasPrefix("/usr/")
            || path.hasPrefix("/bin/")
            || path.hasPrefix("/sbin/")
            || path.hasPrefix("/Library/Apple/")
    }

    static func readExecutablePath(forPID pid: pid_t) -> String {
        var buffer = [CChar](repeating: 0, count: PID_PATH_MAX_BYTES)
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return "" }
        return decodeCString(buffer)
    }

    enum BSDInfoResult {
        case ok(proc_bsdinfo)
        case exited
        case failed

        var info: proc_bsdinfo? {
            if case .ok(let value) = self { return value }
            return nil
        }
    }

    static func readBSDInfo(forPID pid: pid_t) -> BSDInfoResult {
        var bsdInfo = proc_bsdinfo()
        let bsdSize = Int32(MemoryLayout<proc_bsdinfo>.size)
        errno = 0
        let readBytes = proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &bsdInfo, bsdSize)
        if readBytes == bsdSize {
            return .ok(bsdInfo)
        }
        if readBytes <= 0 && errno == ESRCH {
            return .exited
        }
        return .failed
    }

    static func ancestorPIDs(startingFrom pid: pid_t) -> Set<pid_t> {
        var result: Set<pid_t> = [pid]
        var current = pid
        for _ in 0..<MAX_ANCESTOR_DEPTH {
            guard let info = readBSDInfo(forPID: current).info else { break }
            let parent = pid_t(info.pbi_ppid)
            if parent <= 1 || result.contains(parent) { break }
            result.insert(parent)
            current = parent
        }
        return result
    }

    private static func enumeratePIDs() -> [pid_t]? {
        var estimated = Int(proc_listallpids(nil, 0))
        guard estimated > 0 else { return nil }
        var capacity = estimated + INITIAL_PID_HEADROOM

        for _ in 0..<MAX_PID_ENUM_ATTEMPTS {
            var pids = [pid_t](repeating: 0, count: capacity)
            let bufferBytes = Int32(capacity * MemoryLayout<pid_t>.stride)
            let filled = pids.withUnsafeMutableBytes { raw -> Int32 in
                proc_listallpids(raw.baseAddress, bufferBytes)
            }
            guard filled > 0 else { return nil }
            let count = Int(filled)
            if count < capacity {
                return Array(pids.prefix(count))
            }
            estimated = capacity
            capacity = estimated * 2
        }
        return nil
    }

    private static func decodeCString(_ buffer: [CChar]) -> String {
        let bytes = buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
        return String(decoding: bytes, as: UTF8.self)
    }

    private struct RawListeningSocket {
        let port: Int
        let bindAddress: String
        let families: [String]
        let isLoopback: Bool
    }

    private struct PortAccumulator {
        var bindAddresses: Set<String> = []
        var families: Set<String> = []
        var allLoopback = true
    }

    private static func listeningSockets(forPID pid: pid_t) -> [RawListeningSocket] {
        let requiredBytes = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        guard requiredBytes > 0 else { return [] }

        let stride = MemoryLayout<proc_fdinfo>.stride
        let neededCount = Int(requiredBytes) / stride
        let estimatedCount = min(neededCount + 32, MAX_FDS_PER_PROCESS)
        guard estimatedCount > 0 else { return [] }

        var fds = [proc_fdinfo](repeating: proc_fdinfo(), count: estimatedCount)
        let bytesWritten = fds.withUnsafeMutableBytes { raw -> Int32 in
            proc_pidinfo(pid, PROC_PIDLISTFDS, 0, raw.baseAddress, Int32(estimatedCount * stride))
        }
        guard bytesWritten > 0 else { return [] }

        let fdCount = min(Int(bytesWritten) / stride, estimatedCount)
        if neededCount >= MAX_FDS_PER_PROCESS {
            FileHandle.standardError.write(Data("[CanopyPorts] fd list truncated at \(MAX_FDS_PER_PROCESS) for pid \(pid)\n".utf8))
        }

        var sockets: [RawListeningSocket] = []
        let socketInfoSize = Int32(MemoryLayout<socket_fdinfo>.size)

        for index in 0..<fdCount {
            let descriptor = fds[index]
            guard descriptor.proc_fdtype == PROX_FDTYPE_SOCKET else { continue }

            var info = socket_fdinfo()
            let readBytes = proc_pidfdinfo(pid, descriptor.proc_fd, PROC_PIDFDSOCKETINFO, &info, socketInfoSize)
            guard readBytes == socketInfoSize else { continue }

            let socketInfo = info.psi
            guard socketInfo.soi_kind == SOCKINFO_TCP else { continue }
            guard socketInfo.soi_proto.pri_tcp.tcpsi_state == TSI_S_LISTEN else { continue }

            let inetInfo = socketInfo.soi_proto.pri_tcp.tcpsi_ini
            let port = Int(UInt16(bigEndian: UInt16(truncatingIfNeeded: inetInfo.insi_lport)))
            guard port > 0 else { continue }

            if socketInfo.soi_family == AF_INET {
                var addr = inetInfo.insi_laddr.ina_46.i46a_addr4
                let (text, isLoopback) = formatIPv4(&addr)
                sockets.append(RawListeningSocket(port: port, bindAddress: text, families: ["IPv4"], isLoopback: isLoopback))
            } else if socketInfo.soi_family == AF_INET6 {
                let vflag = inetInfo.insi_vflag
                // XNU 对双栈 IPv4-mapped 监听返回 INI_IPV4 且地址前 12 字节全 0，需按 IPv4 分支读取。
                if (vflag & INI_FLAG_IPV4) != 0 && (vflag & INI_FLAG_IPV6) == 0 {
                    var addr = inetInfo.insi_laddr.ina_46.i46a_addr4
                    let (text, isLoopback) = formatIPv4(&addr)
                    sockets.append(RawListeningSocket(port: port, bindAddress: text, families: ["IPv4"], isLoopback: isLoopback))
                } else if (vflag & INI_FLAG_IPV4) != 0 && (vflag & INI_FLAG_IPV6) != 0 {
                    sockets.append(RawListeningSocket(port: port, bindAddress: "*", families: ["IPv4", "IPv6"], isLoopback: false))
                } else {
                    var addr6 = inetInfo.insi_laddr.ina_6
                    let (text, isLoopback) = formatIPv6(&addr6)
                    sockets.append(RawListeningSocket(port: port, bindAddress: text, families: ["IPv6"], isLoopback: isLoopback))
                }
            }
        }
        return sockets
    }

    private static func formatIPv4(_ address: inout in_addr) -> (String, Bool) {
        if address.s_addr == 0 {
            return ("*", false)
        }
        let isLoopback = withUnsafeBytes(of: &address) { raw in
            raw.count >= 1 && raw[0] == 127
        }
        var buffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
        guard inet_ntop(AF_INET, &address, &buffer, socklen_t(buffer.count)) != nil else {
            return ("*", false)
        }
        return (decodeCString(buffer), isLoopback)
    }

    private static func formatIPv6(_ address: inout in6_addr) -> (String, Bool) {
        let bytes = withUnsafeBytes(of: &address) { Array($0) }
        if bytes.count == 16 {
            if bytes.allSatisfy({ $0 == 0 }) {
                return ("*", false)
            }
            if bytes[0..<15].allSatisfy({ $0 == 0 }) && bytes[15] == 1 {
                return ("::1", true)
            }
            if bytes[0..<10].allSatisfy({ $0 == 0 }) && bytes[10] == 0xFF && bytes[11] == 0xFF {
                let isLoopback = bytes[12] == 127
                return ("\(bytes[12]).\(bytes[13]).\(bytes[14]).\(bytes[15])", isLoopback)
            }
        }
        var buffer = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
        guard inet_ntop(AF_INET6, &address, &buffer, socklen_t(buffer.count)) != nil else {
            return ("*", false)
        }
        return (decodeCString(buffer), false)
    }

    private static func resolveProcessName(forPID pid: pid_t, executablePath: String) -> String {
        if !executablePath.isEmpty {
            let base = URL(fileURLWithPath: executablePath).lastPathComponent
            if !base.isEmpty { return base }
        }
        var nameBuffer = [CChar](repeating: 0, count: Int(MAXCOMLEN) * 2 + 1)
        let length = proc_name(pid, &nameBuffer, UInt32(nameBuffer.count))
        if length > 0 {
            return decodeCString(nameBuffer)
        }
        return "pid-\(pid)"
    }

    private static func readWorkingDirectory(forPID pid: pid_t) -> String {
        var vnodeInfo = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        let written = proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &vnodeInfo, size)
        guard written == size else { return "" }
        let pathBytes = withUnsafeBytes(of: &vnodeInfo.pvi_cdir.vip_path) { raw in
            raw.prefix { $0 != 0 }
        }
        return String(decoding: pathBytes, as: UTF8.self)
    }

    private static func makeOpenURL(port: Int, bindAddresses: [String], families: [String]) -> String {
        if bindAddresses.contains("127.0.0.1") {
            return "http://127.0.0.1:\(port)"
        }
        if bindAddresses.contains("*") {
            return families.contains("IPv4") ? "http://127.0.0.1:\(port)" : "http://[::1]:\(port)"
        }
        if bindAddresses.contains("::1") {
            return "http://[::1]:\(port)"
        }
        guard let first = bindAddresses.first else {
            return "http://127.0.0.1:\(port)"
        }
        if first.contains(":") {
            return "http://[\(first)]:\(port)"
        }
        return "http://\(first):\(port)"
    }
}

/// 在发信号前现场复核 UID、祖先/兄弟保护、系统路径 Fail-Closed 与进程启动时间，防止 PID 复用误杀。
enum PortProcessKiller {
    struct Outcome {
        let message: String
        let isFailure: Bool
    }

    private static let selfBundleMacOSPrefix: String = {
        // 与 readExecutablePath(forPID:) 保持同源（保留 /private 等内核规范前缀），避免 URL.resolvingSymlinksInPath 剥离前缀失配。
        let selfPath = PortScanner.readExecutablePath(forPID: getpid())
        guard let slash = selfPath.lastIndex(of: "/") else { return "" }
        let directory = String(selfPath[...slash])
        guard directory.contains(".app/Contents/MacOS/") else { return "" }
        return directory
    }()

    static func stop(
        pid: Int32,
        port: Int,
        force: Bool,
        expectedStartTimeSec: UInt64? = nil,
        expectedStartTimeUsec: UInt64? = nil
    ) -> Outcome {
        guard pid > 0, (1...65535).contains(port) else {
            return Outcome(
                message: ProcessLocalization.string("无效的 PID 或端口", bundle: .module),
                isFailure: true
            )
        }

        let protectedPIDs = PortScanner.ancestorPIDs(startingFrom: getpid())
        guard !protectedPIDs.contains(pid) else {
            return Outcome(
                message: ProcessLocalization.string("不能停止 CanopyDeck 自身或祖先进程", bundle: .module),
                isFailure: true
            )
        }

        let initialInfo: proc_bsdinfo
        switch PortScanner.readBSDInfo(forPID: pid) {
        case .ok(let info):
            initialInfo = info
        case .exited:
            return Outcome(
                message: ProcessLocalization.string("进程 %@ 已退出", bundle: .module, String(pid)),
                isFailure: true
            )
        case .failed:
            return Outcome(
                message: ProcessLocalization.string("无法读取进程 %@ 信息", bundle: .module, String(pid)),
                isFailure: true
            )
        }

        guard initialInfo.pbi_uid == getuid() else {
            return Outcome(
                message: ProcessLocalization.string("无权停止其他用户的进程 %@", bundle: .module, String(pid)),
                isFailure: true
            )
        }

        let startSec = initialInfo.pbi_start_tvsec
        let startUsec = initialInfo.pbi_start_tvusec
        if let expectedSec = expectedStartTimeSec, let expectedUsec = expectedStartTimeUsec,
           (startSec != expectedSec || startUsec != expectedUsec) {
            return Outcome(
                message: ProcessLocalization.string("进程 %@ 身份已变化，已取消", bundle: .module, String(pid)),
                isFailure: true
            )
        }

        let executablePath = PortScanner.readExecutablePath(forPID: pid)
        if !selfBundleMacOSPrefix.isEmpty && executablePath.hasPrefix(selfBundleMacOSPrefix) {
            return Outcome(
                message: ProcessLocalization.string("不能停止 CanopyDeck 同组进程", bundle: .module),
                isFailure: true
            )
        }
        guard !PortScanner.isProtectedSystemPath(executablePath) else {
            return Outcome(
                message: ProcessLocalization.string("已阻止停止系统或受保护进程 %@", bundle: .module, String(pid)),
                isFailure: true
            )
        }

        guard PortScanner.isPIDListening(pid, on: port) else {
            return Outcome(
                message: ProcessLocalization.string("进程 %@ 当前未监听端口 %@，已取消", bundle: .module, String(pid), String(port)),
                isFailure: true
            )
        }

        // 发信号前再复核一次进程启动时间，尽可能压缩 PID 复用窗口。
        guard case .ok(let finalInfo) = PortScanner.readBSDInfo(forPID: pid),
              finalInfo.pbi_start_tvsec == startSec,
              finalInfo.pbi_start_tvusec == startUsec else {
            return Outcome(
                message: ProcessLocalization.string("进程 %@ 身份已变化，已取消", bundle: .module, String(pid)),
                isFailure: true
            )
        }

        let signalNumber = force ? SIGKILL : SIGTERM
        guard kill(pid, signalNumber) == 0 else {
            let reason = String(cString: strerror(errno))
            return Outcome(
                message: ProcessLocalization.string("停止进程 %@ 失败：%@", bundle: .module, String(pid), reason),
                isFailure: true
            )
        }

        let signalLabel = force ? "SIGKILL" : "SIGTERM"
        return Outcome(
            message: ProcessLocalization.string("已向 %@（:%@）发送 %@", bundle: .module, String(pid), String(port), signalLabel),
            isFailure: false
        )
    }
}
