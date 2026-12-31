import Darwin

struct NetworkSample {
    let downBytesPerSecond: Double
    let upBytesPerSecond: Double
}

/// Read on one serial queue. The first successful poll establishes a baseline.
final class NetworkReader {
    typealias Counters = [String: (index: UInt16, received: UInt64, sent: UInt64)]

    private var previous: (time: Double, counters: Counters)?
    private var buffer = [UInt8](repeating: 0, count: 16 * 1024)

    func sample() -> NetworkSample? {
        guard let current = readCounters() else {
            previous = nil
            return nil
        }
        // This clock includes sleep and ignores wall-clock changes.
        let now = Double(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1e9
        defer { previous = (now, current) }
        guard let previous else { return nil }
        return Self.rate(from: previous.counters, to: current, seconds: now - previous.time)
    }

    static func rate(from old: Counters, to new: Counters, seconds: Double) -> NetworkSample? {
        // Discard stale samples after sleep or a long suspension.
        guard seconds > 0, seconds <= 15 else { return nil }
        var down = 0.0
        var up = 0.0
        for (name, current) in new {
            // New interfaces and reset counters must not contribute their lifetime traffic.
            guard let last = old[name], last.index == current.index else { continue }
            if current.received >= last.received { down += Double(current.received - last.received) }
            if current.sent >= last.sent { up += Double(current.sent - last.sent) }
        }
        return NetworkSample(downBytesPerSecond: down / seconds, upBytesPerSecond: up / seconds)
    }

    private func readCounters() -> Counters? {
        // NET_RT_IFLIST2 supplies 64-bit byte counts, unlike getifaddrs on macOS.
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
        var size = buffer.count
        if sysctl(&mib, 6, &buffer, &size, nil, 0) != 0 {
            guard errno == ENOMEM, sysctl(&mib, 6, nil, &size, nil, 0) == 0 else { return nil }
            buffer = [UInt8](repeating: 0, count: size)
            guard sysctl(&mib, 6, &buffer, &size, nil, 0) == 0 else { return nil }
        }
        return buffer.withUnsafeBytes { Self.parse(UnsafeRawBufferPointer(rebasing: $0.prefix(size))) }
    }

    static func parse(_ bytes: UnsafeRawBufferPointer) -> Counters? {
        let headerSize = MemoryLayout<if_msghdr2>.size
        var counters: Counters = [:]
        var offset = 0
        while offset < bytes.count {
            // Each routing message starts with a UInt16 length, UInt8 version and UInt8 type.
            guard bytes.count - offset >= 4 else { return nil }
            let length = Int(bytes.loadUnaligned(fromByteOffset: offset, as: UInt16.self))
            guard length >= 4, length <= bytes.count - offset else { return nil }
            defer { offset += length }
            guard bytes[offset + 3] == RTM_IFINFO2,
                  length >= headerSize + MemoryLayout<sockaddr_dl>.size else { continue }
            let header = bytes.loadUnaligned(fromByteOffset: offset, as: if_msghdr2.self)
            guard header.ifm_flags & IFF_UP != 0, header.ifm_addrs & RTA_IFP != 0 else { continue }
            let link = bytes.loadUnaligned(fromByteOffset: offset + headerSize, as: sockaddr_dl.self)
            guard link.sdl_family == AF_LINK else { continue }
            let name = withUnsafeBytes(of: link.sdl_data) {
                String(decoding: $0.prefix(Int(link.sdl_nlen)), as: UTF8.self)
            }
            // Wi-Fi, wired, USB and cellular links. VPN tunnels and bridges duplicate traffic.
            let data = header.ifm_data
            guard (data.ifi_type == IFT_ETHER && name.hasPrefix("en")) ||
                  data.ifi_type == IFT_CELLULAR else { continue }
            counters[name] = (header.ifm_index, data.ifi_ibytes, data.ifi_obytes)
        }
        return counters
    }
}
