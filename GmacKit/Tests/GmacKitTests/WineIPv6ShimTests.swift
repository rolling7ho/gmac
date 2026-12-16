//
//  WineIPv6ShimTests.swift
//  GmacKitTests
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

import Foundation
@testable import GmacKit
import Testing

private let shimHarnessCode = #"""
#include <arpa/inet.h>
#include <arpa/nameser.h>
#include <assert.h>
#include <errno.h>
#include <ifaddrs.h>
#include <netdb.h>
#include <netinet/in.h>
#include <resolv.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <unistd.h>

static void fill_v6(const char *ip, uint16_t port, struct sockaddr_in6 *out) {
    memset(out, 0, sizeof(*out));
    out->sin6_len = sizeof(*out);
    out->sin6_family = AF_INET6;
    out->sin6_port = htons(port);
    assert(inet_pton(AF_INET6, ip, &out->sin6_addr) == 1);
}

static void verify_active_mode(void) {
    struct sockaddr_in6 ext_addr;
    fill_v6("2606:4700:4700::1111", 443, &ext_addr);

    int tcp_fd = socket(AF_INET6, SOCK_STREAM, 0);
    assert(tcp_fd >= 0);
    errno = 0;
    int rc = connect(tcp_fd, (struct sockaddr *)&ext_addr, sizeof(ext_addr));
    assert(rc == -1 && errno == ENETUNREACH);
    close(tcp_fd);

    int udp_fd = socket(AF_INET6, SOCK_DGRAM, 0);
    assert(udp_fd >= 0);
    errno = 0;
    ssize_t sent = sendto(udp_fd, "x", 1, 0, (struct sockaddr *)&ext_addr, sizeof(ext_addr));
    assert(sent == -1 && errno == ENETUNREACH);

    struct iovec iov = { .iov_base = "x", .iov_len = 1 };
    struct msghdr msg;
    memset(&msg, 0, sizeof(msg));
    msg.msg_name = &ext_addr;
    msg.msg_namelen = sizeof(ext_addr);
    msg.msg_iov = &iov;
    msg.msg_iovlen = 1;
    errno = 0;
    sent = sendmsg(udp_fd, &msg, 0);
    assert(sent == -1 && errno == ENETUNREACH);
    close(udp_fd);

    struct sockaddr_in6 lo_addr;
    fill_v6("::1", 1, &lo_addr);
    int lo_fd = socket(AF_INET6, SOCK_STREAM, 0);
    assert(lo_fd >= 0);
    errno = 0;
    rc = connect(lo_fd, (struct sockaddr *)&lo_addr, sizeof(lo_addr));
    assert(rc == 0 || errno != ENETUNREACH);
    close(lo_fd);

    struct addrinfo hints;
    memset(&hints, 0, sizeof(hints));
    hints.ai_family = AF_INET6;
    hints.ai_socktype = SOCK_STREAM;
    struct addrinfo *res = NULL;
    int gai = getaddrinfo("example.com", "443", &hints, &res);
    assert(gai == EAI_NONAME && res == NULL);

    memset(&hints, 0, sizeof(hints));
    hints.ai_family = AF_INET6;
    hints.ai_socktype = SOCK_STREAM;
    hints.ai_flags = AI_V4MAPPED;
    res = NULL;
    gai = getaddrinfo("127.0.0.1", "443", &hints, &res);
    assert(gai == 0 && res != NULL);
    for (struct addrinfo *cur = res; cur != NULL; cur = cur->ai_next) {
        assert(cur->ai_family == AF_INET6);
        assert(cur->ai_addr != NULL);
        const struct sockaddr_in6 *s6 = (const struct sockaddr_in6 *)cur->ai_addr;
        assert(IN6_IS_ADDR_V4MAPPED(&s6->sin6_addr));
    }
    freeaddrinfo(res);

    memset(&hints, 0, sizeof(hints));
    hints.ai_family = AF_UNSPEC;
    gai = getaddrinfo("localhost", "80", &hints, &res);
    assert(gai == 0 && res != NULL);
    freeaddrinfo(res);

    res = NULL;
    gai = getaddrinfo("::1", "80", &hints, &res);
    assert(gai == 0 && res != NULL);
    freeaddrinfo(res);

    unsigned char dns_buf[512];
    h_errno = 0;
    int rlen = res_9_query("example.com", ns_c_in, ns_t_aaaa, dns_buf, sizeof(dns_buf));
    assert(rlen == -1 && h_errno == NO_DATA);

    rlen = res_9_query("localhost", ns_c_in, ns_t_a, dns_buf, sizeof(dns_buf));
    assert(rlen > 12);
    ns_msg parsed_msg;
    assert(ns_initparse(dns_buf, rlen, &parsed_msg) == 0);
    assert(ns_msg_count(parsed_msg, ns_s_an) >= 1);
    ns_rr rr;
    assert(ns_parserr(&parsed_msg, ns_s_an, 0, &rr) == 0);
    assert(ns_rr_type(rr) == ns_t_a);
    assert(ns_rr_rdlen(rr) == 4);
    uint32_t expected_loopback = htonl(INADDR_LOOPBACK);
    assert(memcmp(ns_rr_rdata(rr), &expected_loopback, 4) == 0);

    struct ifaddrs *ifap = NULL;
    assert(getifaddrs(&ifap) == 0);
    for (struct ifaddrs *cur = ifap; cur != NULL; cur = cur->ifa_next) {
        if (cur->ifa_addr != NULL && cur->ifa_addr->sa_family == AF_INET6) {
            const struct sockaddr_in6 *s6 = (const struct sockaddr_in6 *)cur->ifa_addr;
            assert((s6->sin6_addr.s6_addr[0] & 0xE0) != 0x20);
        }
    }
    freeifaddrs(ifap);
}

int main(int argc, char **argv) {
    if (argc > 1 && strcmp(argv[1], "bypass") == 0) {
        struct addrinfo hints;
        memset(&hints, 0, sizeof(hints));
        hints.ai_family = AF_UNSPEC;
        struct addrinfo *res = NULL;
        int gai = getaddrinfo("localhost", "80", &hints, &res);
        assert(gai == 0 && res != NULL);
        freeaddrinfo(res);
        return 0;
    }
    verify_active_mode();
    return 0;
}
"""#

@Suite("WineIPv6Shim and Interposition Tests")
@MainActor
final class WineIPv6ShimTests {
    private let tempRoot: URL

    init() throws {
        tempRoot = FileManager.default.temporaryDirectory
            .appending(path: "wine_ipv6_shim_tests_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: tempRoot)
    }

    private func makeDummyShim() throws -> URL {
        let shimURL = tempRoot.appending(path: "libgmac-noipv6.dylib")
        try Data("stub".utf8).write(to: shimURL)
        return shimURL
    }

    private func makeBottle() throws -> Bottle {
        let bottleURL = tempRoot.appending(path: "Bottle")
        try FileManager.default.createDirectory(
            at: bottleURL.appending(path: "drive_c/windows/system32"),
            withIntermediateDirectories: true
        )
        return Bottle(bottleUrl: bottleURL)
    }

    private func makeExecutable(_ relativePath: String, in bottle: Bottle) throws -> URL {
        let url = bottle.url.appending(path: "drive_c").appending(path: relativePath)
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try Data("MZ".utf8).write(to: url)
        return url
    }

    @Test("WineIPv6Shim.apply injects, preserves existing entries, and deduplicates")
    func applyInjectsPreservesAndDeduplicates() throws {
        let shimURL = try makeDummyShim()
        let shimPath = shimURL.path(percentEncoded: false)

        var emptyEnv: [String: String] = [:]
        WineIPv6Shim.apply(to: &emptyEnv, shimURL: shimURL)
        #expect(emptyEnv["DYLD_INSERT_LIBRARIES"] == shimPath)

        WineIPv6Shim.apply(to: &emptyEnv, shimURL: shimURL)
        #expect(emptyEnv["DYLD_INSERT_LIBRARIES"] == shimPath)

        var existingEnv = ["DYLD_INSERT_LIBRARIES": "/tmp/first.dylib:/tmp/second.dylib"]
        WineIPv6Shim.apply(to: &existingEnv, shimURL: shimURL)
        #expect(existingEnv["DYLD_INSERT_LIBRARIES"] == "/tmp/first.dylib:/tmp/second.dylib:\(shimPath)")

        var missingEnv: [String: String] = [:]
        WineIPv6Shim.apply(
            to: &missingEnv,
            shimURL: tempRoot.appending(path: "missing.dylib")
        )
        #expect(missingEnv["DYLD_INSERT_LIBRARIES"] == nil)
    }

    @Test("constructWineEnvironment applies DYLD_INSERT_LIBRARIES only when disableIPv6 is true")
    func constructWineEnvironmentAppliesShimConditionally() throws {
        let bottle = try makeBottle()
        let shimURL = try makeDummyShim()
        let shimPath = shimURL.path(percentEncoded: false)

        let enabledEnv = Wine.constructWineEnvironment(
            for: bottle,
            disableIPv6: true,
            ipv6ShimURL: shimURL
        )
        #expect(enabledEnv["DYLD_INSERT_LIBRARIES"] == shimPath)

        let disabledEnv = Wine.constructWineEnvironment(
            for: bottle,
            disableIPv6: false,
            ipv6ShimURL: shimURL
        )
        #expect(disabledEnv["DYLD_INSERT_LIBRARIES"] == nil)
    }

    @Test("prepareProgramLaunch injects IPv6 shim for both Steam and non-Steam launches")
    func prepareProgramLaunchAppliesShimToAllLaunchersAndGames() async throws {
        let bottle = try makeBottle()
        let shimURL = try makeDummyShim()
        let shimPath = shimURL.path(percentEncoded: false)
        let steamExe = try makeExecutable("Program Files (x86)/Steam/steam.exe", in: bottle)
        let rockstarExe = try makeExecutable("Program Files/Rockstar Games/Launcher/Launcher.exe", in: bottle)
        let gameExe = try makeExecutable("Games/CustomTitle/Game.exe", in: bottle)

        let writer: Wine.DLLOverrideWriter = { _, _ in }
        let importer: Wine.RegistryImporter = { _, _ in }

        for exe in [steamExe, rockstarExe, gameExe] {
            let enabledLaunch = try await Wine.prepareProgramLaunch(
                at: exe,
                bottle: bottle,
                disableIPv6: true,
                ipv6ShimURL: shimURL,
                overrideWriter: writer,
                importer: importer
            )
            #expect(enabledLaunch.environment["DYLD_INSERT_LIBRARIES"] == shimPath)

            let disabledLaunch = try await Wine.prepareProgramLaunch(
                at: exe,
                bottle: bottle,
                disableIPv6: false,
                ipv6ShimURL: shimURL,
                overrideWriter: writer,
                importer: importer
            )
            #expect(disabledLaunch.environment["DYLD_INSERT_LIBRARIES"] == nil)
        }
    }

    @Test("Compiled gmac_noipv6.c interposes non-local IPv6 while preserving loopback and opt-out")
    func compiledShimInterposesNonLocalIPv6() throws {
        let repoRoot = URL(filePath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let shimSource = repoRoot.appending(path: "scripts").appending(path: "gmac_noipv6.c")
        #expect(FileManager.default.fileExists(atPath: shimSource.path(percentEncoded: false)))

        let dylibURL = tempRoot.appending(path: "libgmac-noipv6-test.dylib")
        let harnessSourceURL = tempRoot.appending(path: "harness.c")
        let harnessBinaryURL = tempRoot.appending(path: "harness")
        try Data(shimHarnessCode.utf8).write(to: harnessSourceURL)

        let compileShim = try runTool(
            URL(filePath: "/usr/bin/clang"),
            arguments: [
                "-shared", "-O2", "-Wall", "-Wextra", "-Werror",
                "-mmacosx-version-min=12.0", "-lresolv",
                shimSource.path(percentEncoded: false),
                "-o", dylibURL.path(percentEncoded: false)
            ]
        )
        #expect(compileShim.status == 0, "Shim compile failed: \(compileShim.stderr)")

        let compileHarness = try runTool(
            URL(filePath: "/usr/bin/clang"),
            arguments: [
                "-O2", "-Wall", "-Wextra", "-Werror",
                "-mmacosx-version-min=12.0", "-lresolv",
                harnessSourceURL.path(percentEncoded: false),
                "-o", harnessBinaryURL.path(percentEncoded: false)
            ]
        )
        #expect(compileHarness.status == 0, "Harness compile failed: \(compileHarness.stderr)")

        let activeRun = try runTool(
            harnessBinaryURL,
            arguments: [],
            environment: ["DYLD_INSERT_LIBRARIES": dylibURL.path(percentEncoded: false)]
        )
        #expect(activeRun.status == 0, "Active shim harness failed: \(activeRun.stderr)")

        let bypassRun = try runTool(
            harnessBinaryURL,
            arguments: ["bypass"],
            environment: [
                "DYLD_INSERT_LIBRARIES": dylibURL.path(percentEncoded: false),
                "GMAC_NOIPV6": "0",
                "GMAC_NOIPV6_DEBUG": "1"
            ]
        )
        #expect(bypassRun.status == 0, "Bypass harness failed: \(bypassRun.stderr)")
        #expect(bypassRun.stderr.contains("active=0"))
    }

    private func runTool(
        _ executableURL: URL,
        arguments: [String],
        environment: [String: String]? = nil
    ) throws -> (status: Int32, stderr: String) {
        let process = Process()
        process.executableURL = executableURL
        process.arguments = arguments
        if let environment {
            process.environment = environment
        }
        let errPipe = Pipe()
        process.standardOutput = FileHandle.nullDevice
        process.standardError = errPipe
        try process.run()
        process.waitUntilExit()
        let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
        return (process.terminationStatus, String(data: errData, encoding: .utf8) ?? "")
    }
}
