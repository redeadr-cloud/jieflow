import Foundation
@main struct PrivacyChecks {
    static func main() throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {try? FileManager.default.removeItem(at:root)}
        try privateFolder(root)
        var policy=Policy()
        policy.mode = .proxy
        policy.strategy = .fast
        let engine=try Engine(root:root,executable:URL(fileURLWithPath:"/usr/bin/true"),data:Data("proxies: []".utf8),policy:policy,uplink:"en0")
        defer {engine.stop()}
        let conf=try JSONSerialization.jsonObject(with:Data(contentsOf:engine.folder.appendingPathComponent("config.yaml"))) as! Object
        let dns=conf["dns"] as! Object
        let upstream=dns["nameserver"] as! [String]
        guard upstream.allSatisfy({$0.hasSuffix("#AUTO")}) else {throw Issue("DNS detour does not follow the chosen global proxy strategy")}
        print("PASS global DNS detour tracks proxy strategy")
        let primary="DNS configuration\nresolver #1\n  nameserver[0] : 127.0.0.1\nresolver #2\n  nameserver[0] : 10.0.0.1"
        precondition(Tunnel.preferredResolverIsLoopback(primary))
        precondition(!Tunnel.preferredResolverIsLoopback("DNS configuration\nresolver #1\n nameserver[0] : 10.0.0.1\nresolver #2\n nameserver[0] : 127.0.0.1"))
        precondition(!Tunnel.preferredResolverIsLoopback("resolver #1\n nameserver[0] : 127.0.0.1\n nameserver[1] : 8.8.8.8"))
        precondition(!Tunnel.preferredResolverIsLoopback("resolver #10\n nameserver[0] : 127.0.0.1"))
        precondition(!Tunnel.preferredResolverIsLoopback(""))
        print("PASS default DNS resolver checks distinguish secondary and mixed resolvers")
    }
}
