import CanopyToolWire
import Darwin
import Foundation

/// 监听端口扫描与进程终止原语。仅由独立工具进程（`CanopyPorts`、`CanopyServices`）依赖。
public enum PortScanner {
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

    /// 等价于 `<sys/proc.h>` 中的 `SZOMB`。
    private static let BSD_STATUS_ZOMBIE: UInt32 = 5

    /// 当前进程所属 `.app/Contents/MacOS/` 前缀，用于保护宿主及同组工具不被误杀。
    static let selfBundleMacOSPrefix: String = {
        let selfPath = readExecutablePath(forPID: getpid())
        guard let slash = selfPath.lastIndex(of: "/") else { return "" }
        let directory = String(selfPath[...slash])
        guard directory.contains(".app/Contents/MacOS/") else { return "" }
        return directory
    }()

    /// 一个存活于目标进程组内的当前用户进程快照。
    public struct GroupMemberInfo: Sendable, Equatable {
        public var pid: Int32
        public var pgid: Int32
        public var startTimeSec: UInt64
        public var startTimeUsec: UInt64
        public var executablePath: String
        public var workingDirectory: String
        public var isSystemProcess: Bool

        public init(
            pid: Int32,
            pgid: Int32,
            startTimeSec: UInt64,
            startTimeUsec: UInt64,
            executablePath: String,
            workingDirectory: String,
            isSystemProcess: Bool
        ) {
            self.pid = pid
            self.pgid = pgid
            self.startTimeSec = startTimeSec
            self.startTimeUsec = startTimeUsec
            self.executablePath = executablePath
            self.workingDirectory = workingDirectory
            self.isSystemProcess = isSystemProcess
        }
    }

    public struct ProcessGroupState: Sendable, Equatable {
        public var members: [GroupMemberInfo]
        public var ports: [ListeningPort]

        public init(members: [GroupMemberInfo] = [], ports: [ListeningPort] = []) {
            self.members = members
            self.ports = ports
        }
    }

    public struct ProcessGroupsSnapshot: Sendable, Equatable {
        public var enumeratedOK: Bool
        public var groups: [pid_t: ProcessGroupState]

        public init(enumeratedOK: Bool, groups: [pid_t: ProcessGroupState]) {
            self.enumeratedOK = enumeratedOK
            self.groups = groups
        }
    }

    /// 扫描当前用户有权限读取的全部监听 TCP 端口，并按 `(pid, port)` 合并双栈条目。
    public static func scanListeningPorts() -> [ListeningPort] {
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

    /// 单趟枚举全部进程并按 `pbi_pgid` 聚合成员与监听端口，避免多服务轮询 `O(N × PIDs)` 放大。
    public static func snapshotProcessGroups(_ targetPGIDs: Set<pid_t>) -> ProcessGroupsSnapshot {
        let filteredTargets = targetPGIDs.filter { $0 > 0 }
        guard !filteredTargets.isEmpty else {
            return ProcessGroupsSnapshot(enumeratedOK: true, groups: [:])
        }
        guard let pids = enumeratePIDs() else {
            return ProcessGroupsSnapshot(enumeratedOK: false, groups: [:])
        }
        let uid = getuid()
        var groups: [pid_t: ProcessGroupState] = [:]
        for pid in pids where pid > 0 {
            guard let info = readBSDInfo(forPID: pid).info,
                  info.pbi_uid == uid else { continue }
            let pgid = pid_t(info.pbi_pgid)
            guard filteredTargets.contains(pgid) else { continue }
            let execPath = readExecutablePath(forPID: pid)
            let cwd = readWorkingDirectory(forPID: pid)
            let member = GroupMemberInfo(
                pid: pid,
                pgid: pgid,
                startTimeSec: info.pbi_start_tvsec,
                startTimeUsec: info.pbi_start_tvusec,
                executablePath: execPath,
                workingDirectory: cwd,
                isSystemProcess: isProtectedSystemPath(execPath)
            )
            var state = groups[pgid] ?? ProcessGroupState()
            state.members.append(member)
            state.ports.append(contentsOf: listeningPorts(forPID: pid))
            groups[pgid] = state
        }
        for (pgid, var state) in groups {
            state.ports.sort { lhs, rhs in
                if lhs.port != rhs.port { return lhs.port < rhs.port }
                return lhs.pid < rhs.pid
            }
            groups[pgid] = state
        }
        return ProcessGroupsSnapshot(enumeratedOK: true, groups: groups)
    }

    /// 扫描指定进程组（`pbi_pgid == pgid`）内所有进程正在监听的 TCP 端口。
    public static func listeningPorts(forProcessGroup pgid: pid_t) -> [ListeningPort] {
        snapshotProcessGroups([pgid]).groups[pgid]?.ports ?? []
    }

    /// 判断进程组是否与 CanopyDeck 自身、祖先进程或其同组工具进程重叠（枚举失败时 Fail-Closed 返回 true）。
    public static func isProtectedProcessGroup(_ pgid: pid_t, members: [GroupMemberInfo]? = nil) -> Bool {
        if pgid <= 1 || pgid == getpgrp() {
            return true
        }
        let ancestors = ancestorPIDs(startingFrom: getpid())
        if ancestors.contains(pgid) {
            return true
        }
        for ancestor in ancestors {
            if let info = readBSDInfo(forPID: ancestor).info, pid_t(info.pbi_pgid) == pgid {
                return true
            }
        }
        let groupMembers: [GroupMemberInfo]
        if let members {
            groupMembers = members
        } else {
            let snap = snapshotProcessGroups([pgid])
            guard snap.enumeratedOK else { return true }
            groupMembers = snap.groups[pgid]?.members ?? []
        }
        if !selfBundleMacOSPrefix.isEmpty {
            for member in groupMembers where member.executablePath.hasPrefix(selfBundleMacOSPrefix) {
                return true
            }
        }
        return false
    }

    /// 仅扫描指定 PID 的监听 TCP 端口。
    public static func listeningPorts(forPID pid: pid_t) -> [ListeningPort] {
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
    public static func isPIDListening(_ pid: pid_t, on port: Int) -> Bool {
        listeningSockets(forPID: pid).contains { $0.port == port }
    }

    /// 系统路径 Fail-Closed 判定：空路径一律受保护；`/usr/local/` 视为用户软件。
    public static func isProtectedSystemPath(_ path: String) -> Bool {
        guard !path.isEmpty else { return true }
        if path.hasPrefix("/usr/local/") { return false }
        return path.hasPrefix("/System/")
            || path.hasPrefix("/usr/")
            || path.hasPrefix("/bin/")
            || path.hasPrefix("/sbin/")
            || path.hasPrefix("/Library/Apple/")
    }

    public static func readExecutablePath(forPID pid: pid_t) -> String {
        var buffer = [CChar](repeating: 0, count: PID_PATH_MAX_BYTES)
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return "" }
        return decodeCString(buffer)
    }

    public enum BSDInfoResult {
        case ok(proc_bsdinfo)
        case exited
        case failed

        public var info: proc_bsdinfo? {
            if case .ok(let value) = self { return value }
            return nil
        }
    }

    public static func isZombie(_ info: proc_bsdinfo) -> Bool {
        info.pbi_status == BSD_STATUS_ZOMBIE
    }

    public static func readBSDInfo(forPID pid: pid_t) -> BSDInfoResult {
        var bsdInfo = proc_bsdinfo()
        let bsdSize = Int32(MemoryLayout<proc_bsdinfo>.size)
        errno = 0
        let readBytes = proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &bsdInfo, bsdSize)
        if readBytes == bsdSize {
            return isZombie(bsdInfo) ? .exited : .ok(bsdInfo)
        }
        if readBytes <= 0 && errno == ESRCH {
            return .exited
        }
        return .failed
    }

    public static func ancestorPIDs(startingFrom pid: pid_t) -> Set<pid_t> {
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

    public enum ProcessGroupLiveness: Equatable, Sendable {
        case alive
        case exited
        case unknown
    }

    /// 检查进程组是否仍有当前用户的存活（非僵尸）成员，并区分枚举失败。
    public static func groupLiveness(_ pgid: pid_t) -> ProcessGroupLiveness {
        let snapshot = snapshotProcessGroups([pgid])
        guard snapshot.enumeratedOK else { return .unknown }
        return (snapshot.groups[pgid]?.members.isEmpty ?? true) ? .exited : .alive
    }

    /// 检查进程组中是否仍存在任意属于当前用户的存活（非僵尸）成员。
    public static func hasLiveProcessInGroup(_ pgid: pid_t) -> Bool {
        groupLiveness(pgid) != .exited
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
            FileHandle.standardError.write(Data("[CanopyProcessKit] fd list truncated at \(MAX_FDS_PER_PROCESS) for pid \(pid)\n".utf8))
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

    public static func readWorkingDirectory(forPID pid: pid_t) -> String {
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
public enum PortProcessKiller {
    public enum Outcome: Sendable, Equatable {
        case sent(pid: Int32, port: Int, signalName: String)
        case invalidTarget
        case protectedSelfOrAncestor
        case protectedCompanion
        case protectedSystem(pid: Int32)
        case exited(pid: Int32)
        case infoFailed(pid: Int32)
        case permissionDenied(pid: Int32)
        case identityChanged(pid: Int32)
        case notListening(pid: Int32, port: Int)
        case killFailed(pid: Int32, reason: String)
    }

    private static var selfBundleMacOSPrefix: String {
        PortScanner.selfBundleMacOSPrefix
    }

    public static func stop(
        pid: Int32,
        port: Int,
        force: Bool,
        expectedStartTimeSec: UInt64? = nil,
        expectedStartTimeUsec: UInt64? = nil
    ) -> Outcome {
        guard pid > 0, (1...65535).contains(port) else {
            return .invalidTarget
        }

        let protectedPIDs = PortScanner.ancestorPIDs(startingFrom: getpid())
        guard !protectedPIDs.contains(pid) else {
            return .protectedSelfOrAncestor
        }

        let initialInfo: proc_bsdinfo
        switch PortScanner.readBSDInfo(forPID: pid) {
        case .ok(let info):
            initialInfo = info
        case .exited:
            return .exited(pid: pid)
        case .failed:
            return .infoFailed(pid: pid)
        }

        guard initialInfo.pbi_uid == getuid() else {
            return .permissionDenied(pid: pid)
        }

        let startSec = initialInfo.pbi_start_tvsec
        let startUsec = initialInfo.pbi_start_tvusec
        if let expectedSec = expectedStartTimeSec, let expectedUsec = expectedStartTimeUsec,
           (startSec != expectedSec || startUsec != expectedUsec) {
            return .identityChanged(pid: pid)
        }

        let executablePath = PortScanner.readExecutablePath(forPID: pid)
        if !selfBundleMacOSPrefix.isEmpty && executablePath.hasPrefix(selfBundleMacOSPrefix) {
            return .protectedCompanion
        }
        guard !PortScanner.isProtectedSystemPath(executablePath) else {
            return .protectedSystem(pid: pid)
        }

        guard PortScanner.isPIDListening(pid, on: port) else {
            return .notListening(pid: pid, port: port)
        }

        // 发信号前再复核一次进程启动时间，尽可能压缩 PID 复用窗口。
        guard case .ok(let finalInfo) = PortScanner.readBSDInfo(forPID: pid),
              finalInfo.pbi_start_tvsec == startSec,
              finalInfo.pbi_start_tvusec == startUsec else {
            return .identityChanged(pid: pid)
        }

        let signalNumber = force ? SIGKILL : SIGTERM
        guard kill(pid, signalNumber) == 0 else {
            return .killFailed(pid: pid, reason: String(cString: strerror(errno)))
        }

        return .sent(pid: pid, port: port, signalName: force ? "SIGKILL" : "SIGTERM")
    }
}
