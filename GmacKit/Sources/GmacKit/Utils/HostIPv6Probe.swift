//
//  HostIPv6Probe.swift
//  GmacKit
//
//  This file is part of Gmac, a fork of Whisky.
//
//  Gmac is free software: you can redistribute it and/or modify it under the terms
//  of the GNU General Public License as published by the Free Software Foundation,
//  either version 3 of the License, or (at your option) any later version.
//
//  Gmac is distributed in the hope that it will be useful, but WITHOUT ANY WARRANTY;
//  without even the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.
//  See the GNU General Public License for more details.
//
//  You should have received a copy of the GNU General Public License along with Gmac.
//  If not, see https://www.gnu.org/licenses/.
//

import Darwin
import Foundation

/// Summary of the active non-loopback network address families on the host.
struct HostNetworkStack: Equatable, Sendable {
    let hasIPv4: Bool
    let hasGlobalIPv6: Bool
    let fingerprint: String
}

/// Detects whether a dual-stack host network advertises global IPv6 addresses
/// whose external IPv6 connectivity is blackholed.
public enum HostIPv6Probe {
    static let defaultProbeEndpoints: [(host: String, port: UInt16)] = [
        ("2606:4700:4700::1111", 443),
        ("2001:4860:4860::8888", 443)
    ]

    private static let cacheTTL: TimeInterval = 300
    private static let cache = ProbeCache()

    /// Inspects active non-loopback interfaces via `getifaddrs`.
    static func inspectNetworkStack() -> HostNetworkStack {
        var ifaddrsPointer: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddrsPointer) == 0, let firstAddress = ifaddrsPointer else {
            return HostNetworkStack(hasIPv4: false, hasGlobalIPv6: false, fingerprint: "")
        }
        defer { freeifaddrs(ifaddrsPointer) }

        var hasIPv4 = false
        var hasGlobalIPv6 = false
        var entries: [String] = []
        var cursor: UnsafeMutablePointer<ifaddrs>? = firstAddress

        while let interface = cursor?.pointee {
            cursor = interface.ifa_next
            guard isActiveNonLoopback(flags: interface.ifa_flags),
                  let addr = interface.ifa_addr
            else {
                continue
            }

            let ifName = String(cString: interface.ifa_name)
            switch Int32(addr.pointee.sa_family) {
            case AF_INET:
                if let ipv4Address = ipv4String(from: addr), !isExcludedIPv4(addr: addr) {
                    hasIPv4 = true
                    entries.append("\(ifName):4:\(ipv4Address)")
                }
            case AF_INET6:
                if let ipv6Address = ipv6String(from: addr), isGlobalUnicastIPv6(addr: addr) {
                    hasGlobalIPv6 = true
                    entries.append("\(ifName):6:\(ipv6Address)")
                }
            default:
                break
            }
        }

        let fingerprint = entries.sorted().joined(separator: "|")
        return HostNetworkStack(hasIPv4: hasIPv4, hasGlobalIPv6: hasGlobalIPv6, fingerprint: fingerprint)
    }

    /// Returns whether IPv6 should be disabled for dual-stack clients on the host.
    ///
    /// Returns `false` for IPv4-only and IPv6-only networks so IPv6-only hosts
    /// are never broken.
    static func shouldDisableIPv6(
        stack: HostNetworkStack,
        probeIPv6Reachable: () -> Bool
    ) -> Bool {
        guard stack.hasIPv4, stack.hasGlobalIPv6 else {
            return false
        }
        return !probeIPv6Reachable()
    }

    /// Performs a bounded non-blocking IPv6 TCP reachability check against public endpoints.
    static func probeIPv6Connectivity(
        endpoints: [(host: String, port: UInt16)] = defaultProbeEndpoints,
        timeoutMilliseconds: Int32 = 1_200
    ) -> Bool {
        var activeSockets: [Int32] = []
        defer {
            for descriptor in activeSockets {
                close(descriptor)
            }
        }

        for endpoint in endpoints {
            switch startNonBlockingIPv6Connect(host: endpoint.host, port: endpoint.port) {
            case .connected:
                return true
            case let .inProgress(descriptor):
                activeSockets.append(descriptor)
            case .failed:
                continue
            }
        }

        return awaitAnyReachableSocket(&activeSockets, timeoutMilliseconds: timeoutMilliseconds)
    }

    /// Returns the cached IPv6 blackhole result for the current network stack
    /// without performing network I/O, or `nil` when no fresh cache entry exists.
    public static func cachedIsIPv6Blackholed() -> Bool? {
        let stack = inspectNetworkStack()
        return cache.value(for: stack.fingerprint, maxAge: cacheTTL)
    }

    /// Returns whether the current host network is dual-stack with blackholed external IPv6.
    public static func isIPv6Blackholed() -> Bool {
        let stack = inspectNetworkStack()
        if let cached = cache.value(for: stack.fingerprint, maxAge: cacheTTL) {
            return cached
        }
        let result = shouldDisableIPv6(stack: stack) {
            probeIPv6Connectivity()
        }
        cache.store(result, for: stack.fingerprint)
        return result
    }

    /// Asynchronously probes whether the current host network has blackholed IPv6
    /// without blocking the caller's actor.
    public static func isIPv6BlackholedAsync() async -> Bool {
        await Task.detached(priority: .userInitiated) {
            isIPv6Blackholed()
        }.value
    }

    static func resetCacheForTesting() {
        cache.clear()
    }

    private enum ConnectStartResult {
        case connected
        case inProgress(Int32)
        case failed
    }

    private static func startNonBlockingIPv6Connect(host: String, port: UInt16) -> ConnectStartResult {
        var addr = sockaddr_in6()
        addr.sin6_len = UInt8(MemoryLayout<sockaddr_in6>.size)
        addr.sin6_family = sa_family_t(AF_INET6)
        addr.sin6_port = port.bigEndian
        guard inet_pton(AF_INET6, host, &addr.sin6_addr) == 1 else {
            return .failed
        }

        let socketFD = socket(AF_INET6, SOCK_STREAM, 0)
        guard socketFD >= 0 else {
            return .failed
        }

        let flags = fcntl(socketFD, F_GETFL, 0)
        guard flags >= 0, fcntl(socketFD, F_SETFL, flags | O_NONBLOCK) == 0 else {
            close(socketFD)
            return .failed
        }

        let connectResult = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockAddrPtr in
                Darwin.connect(socketFD, sockAddrPtr, socklen_t(MemoryLayout<sockaddr_in6>.size))
            }
        }

        if connectResult == 0 {
            close(socketFD)
            return .connected
        }
        if errno == EINPROGRESS {
            return .inProgress(socketFD)
        }
        close(socketFD)
        return .failed
    }

    private static func awaitAnyReachableSocket(
        _ activeSockets: inout [Int32],
        timeoutMilliseconds: Int32
    ) -> Bool {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .milliseconds(Int(max(timeoutMilliseconds, 0))))

        while !activeSockets.isEmpty {
            let remaining = clock.now.duration(to: deadline)
            let remainingMs = Int32(max(
                0,
                remaining.components.seconds * 1_000 + remaining.components.attoseconds / 1_000_000_000_000_000
            ))
            guard remainingMs > 0 else {
                return false
            }

            var pollFds = activeSockets.map { pollfd(fd: $0, events: Int16(POLLOUT), revents: 0) }
            let ready = pollFds.withUnsafeMutableBufferPointer { buffer -> Int32 in
                guard let base = buffer.baseAddress else { return -1 }
                return poll(base, nfds_t(buffer.count), remainingMs)
            }
            if ready < 0 {
                if errno == EINTR {
                    continue
                }
                return false
            }
            if ready == 0 {
                return false
            }

            var nextSockets: [Int32] = []
            for pfd in pollFds {
                if pfd.revents == 0 {
                    nextSockets.append(pfd.fd)
                    continue
                }
                var soError: Int32 = 0
                var len = socklen_t(MemoryLayout<Int32>.size)
                let optStatus = getsockopt(pfd.fd, SOL_SOCKET, SO_ERROR, &soError, &len)
                if optStatus == 0, soError == 0 || soError == ECONNREFUSED {
                    return true
                }
                close(pfd.fd)
            }
            activeSockets = nextSockets
        }
        return false
    }

    private static func isActiveNonLoopback(flags: UInt32) -> Bool {
        let isUp = (flags & UInt32(IFF_UP)) != 0
        let isRunning = (flags & UInt32(IFF_RUNNING)) != 0
        let isLoopback = (flags & UInt32(IFF_LOOPBACK)) != 0
        return isUp && isRunning && !isLoopback
    }

    private static func ipv4String(from addr: UnsafePointer<sockaddr>) -> String? {
        addr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { ptr in
            var sinAddr = ptr.pointee.sin_addr
            var buffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
            guard inet_ntop(AF_INET, &sinAddr, &buffer, socklen_t(buffer.count)) != nil else {
                return nil
            }
            return decodeNullTerminatedUTF8(buffer)
        }
    }

    private static func isExcludedIPv4(addr: UnsafePointer<sockaddr>) -> Bool {
        addr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { ptr in
            let hostOrder = UInt32(bigEndian: ptr.pointee.sin_addr.s_addr)
            let firstOctet = (hostOrder >> 24) & 0xFF
            let secondOctet = (hostOrder >> 16) & 0xFF
            // Exclude 127.0.0.0/8 (loopback) and 169.254.0.0/16 (link-local).
            return firstOctet == 127 || (firstOctet == 169 && secondOctet == 254)
        }
    }

    private static func ipv6String(from addr: UnsafePointer<sockaddr>) -> String? {
        addr.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { ptr in
            var sin6Addr = ptr.pointee.sin6_addr
            var buffer = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
            guard inet_ntop(AF_INET6, &sin6Addr, &buffer, socklen_t(buffer.count)) != nil else {
                return nil
            }
            return decodeNullTerminatedUTF8(buffer)
        }
    }

    private static func decodeNullTerminatedUTF8(_ buffer: [CChar]) -> String? {
        let prefix = buffer.prefix { $0 != 0 }
        return String(bytes: prefix.map { UInt8(bitPattern: $0) }, encoding: .utf8)
    }

    private static func isGlobalUnicastIPv6(addr: UnsafePointer<sockaddr>) -> Bool {
        addr.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { ptr in
            let firstByte = withUnsafeBytes(of: ptr.pointee.sin6_addr) { raw in
                raw[0]
            }
            return (firstByte & 0xE0) == 0x20
        }
    }
}

private final class ProbeCache: @unchecked Sendable {
    private let lock = NSLock()
    private var storedFingerprint: String?
    private var storedValue = false
    private var storedAt = Date.distantPast

    func value(for fingerprint: String, maxAge: TimeInterval) -> Bool? {
        lock.lock()
        defer { lock.unlock() }
        guard storedFingerprint == fingerprint,
              Date().timeIntervalSince(storedAt) < maxAge
        else {
            return nil
        }
        return storedValue
    }

    func store(_ value: Bool, for fingerprint: String) {
        lock.lock()
        defer { lock.unlock() }
        storedFingerprint = fingerprint
        storedValue = value
        storedAt = Date()
    }

    func clear() {
        lock.lock()
        defer { lock.unlock() }
        storedFingerprint = nil
        storedValue = false
        storedAt = Date.distantPast
    }
}
