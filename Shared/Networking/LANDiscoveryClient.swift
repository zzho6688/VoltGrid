import Foundation
import Darwin

public struct DiscoveredLANEndpoint: Identifiable, Equatable, Hashable {
    public let id: String
    public let name: String
    public let serviceType: String
    public let baseURL: String
}

/// Discovers VoltGrid Mac Hubs (`_voltgrid._tcp.`) on local Wi-Fi.
public final class LANDiscoveryClient: NSObject, NetServiceBrowserDelegate, NetServiceDelegate {
    public static let shared = LANDiscoveryClient()

    private let voltGridBrowser = NetServiceBrowser()
    private var resolvingServices: [NetService] = []
    private var endpoints: [String: DiscoveredLANEndpoint] = [:]

    public var onEndpointsChanged: (([DiscoveredLANEndpoint]) -> Void)?

    private override init() {
        super.init()
        voltGridBrowser.delegate = self
    }

    public func startBrowsing() {
        DispatchQueue.main.async {
            self.voltGridBrowser.stop()
            self.voltGridBrowser.searchForServices(ofType: "_voltgrid._tcp.", inDomain: "local.")
        }
    }

    public func stopBrowsing() {
        DispatchQueue.main.async {
            self.voltGridBrowser.stop()
        }
    }

    public var currentEndpoints: [DiscoveredLANEndpoint] {
        Array(endpoints.values).sorted { $0.name < $1.name }
    }

    public var primaryVoltGridHubURL: String? {
        endpoints.values.first?.baseURL
    }

    // MARK: - NetServiceBrowserDelegate

    public func netServiceBrowser(_ browser: NetServiceBrowser, didFind service: NetService, moreComing: Bool) {
        service.delegate = self
        resolvingServices.append(service)
        service.resolve(withTimeout: 5.0)
    }

    public func netServiceBrowser(_ browser: NetServiceBrowser, didRemove service: NetService, moreComing: Bool) {
        let key = "\(service.type)|\(service.name)"
        endpoints.removeValue(forKey: key)
        onEndpointsChanged?(currentEndpoints)
    }

    // MARK: - NetServiceDelegate

    public func netServiceDidResolveAddress(_ sender: NetService) {
        guard sender.port > 0 else { return }
        let ipv4 = Self.extractIPv4Address(from: sender.addresses)
        guard let rawHost = ipv4 ?? sender.hostName else { return }
        let cleanHost = rawHost.hasSuffix(".") ? String(rawHost.dropLast()) : rawHost
        let baseURL = "http://\(cleanHost):\(sender.port)"
        let key = "\(sender.type)|\(sender.name)"

        let ep = DiscoveredLANEndpoint(
            id: key,
            name: sender.name,
            serviceType: sender.type,
            baseURL: baseURL
        )
        endpoints[key] = ep
        resolvingServices.removeAll { $0 === sender }
        SharedKeychainStore.shared.saveDiscoveredHubURL(baseURL)
        onEndpointsChanged?(currentEndpoints)
    }

    private static func extractIPv4Address(from addresses: [Data]?) -> String? {
        guard let addresses else { return nil }
        for data in addresses {
            let ip: String? = data.withUnsafeBytes { rawBuf in
                guard let base = rawBuf.baseAddress, rawBuf.count >= MemoryLayout<sockaddr_in>.size else { return nil }
                let family = base.assumingMemoryBound(to: sockaddr.self).pointee.sa_family
                guard family == sa_family_t(AF_INET) else { return nil }
                var addr = base.assumingMemoryBound(to: sockaddr_in.self).pointee.sin_addr
                var buf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
                guard inet_ntop(AF_INET, &addr, &buf, socklen_t(INET_ADDRSTRLEN)) != nil else { return nil }
                let str = String(cString: buf)
                return (str.hasPrefix("127.") || str.hasPrefix("169.254.")) ? nil : str
            }
            if let ip { return ip }
        }
        return nil
    }

    public func netService(_ sender: NetService, didNotResolve errorDict: [String: NSNumber]) {
        resolvingServices.removeAll { $0 === sender }
    }
}
