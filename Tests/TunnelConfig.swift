import Foundation
@main struct TunnelTest {
    static func main() throws {
        let data=try Tunnel.config(port:17891,device:"utun20")
        let json=try JSONSerialization.jsonObject(with:data) as! Object
        precondition(json["external-controller"]==nil && json["proxy-providers"]==nil)
        let dns=json["dns"] as! Object
        precondition(dns["listen"] as? String == "127.0.0.1:53")
        let upstream=dns["nameserver"] as! [String]
        precondition(!upstream.isEmpty && upstream.allSatisfy{$0.hasPrefix("https://") && $0.hasSuffix("#USERCORE")})
        precondition(!String(decoding:data,as:UTF8.self).contains("system"))
        do {_=try Tunnel.config(port:0,device:"utun20");fatalError()}catch is Issue{}
        let cmd=try Tunnel.command(core:URL(fileURLWithPath:"/tmp/app ' test"),marker:URL(fileURLWithPath:"/tmp/marker"),owner:getpid(),port:17891,device:"utun20",hash:String(repeating:"0",count:64))
        precondition(cmd.contains("/DNS temporary") && !cmd.contains("networksetup"))
        try cmd.write(toFile:".build/tun-command.sh",atomically:true,encoding:.utf8)
        try data.write(to:URL(fileURLWithPath:".build/tun.json"))
    }
}
