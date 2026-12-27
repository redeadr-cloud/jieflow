import Foundation
import SystemConfiguration

// Elevated instance receives only a fixed TUN -> local SOCKS bridge.
// Subscription data, node secrets, API and scripts stay in the user process.
final class Tunnel {
    private var lease:URL?
    private(set) var device=""
    static func uplink() throws ->String {
        guard let store=SCDynamicStoreCreate(nil,"JieFlow" as CFString,nil,nil),
              let net=SCDynamicStoreCopyValue(store,"State:/Network/Global/IPv4" as CFString) as? Object,
              let nic=net["PrimaryInterface"] as? String,
              nic.range(of:"^(en|bridge)[0-9]+$",options:.regularExpression) != nil else {
            throw Issue("增强模式需要 Wi-Fi 或以太网作为默认出口，请先断开其他 VPN。")
        }
        return nic
    }
    static func config(port:Int,device:String)throws ->Data {
        guard (1024...65535).contains(port), device.range(of:"^utun[0-9]{1,3}$",options:.regularExpression) != nil else {throw Issue("虚拟网卡参数无效")}
        let tun:Object=["enable":true,"device":device,"stack":"gvisor","auto-route":true,
                        "auto-detect-interface":true,"mtu":1500,"dns-hijack":["any:53","tcp://any:53"],
                        "route-exclude-address":["127.0.0.0/8","10.0.0.0/8","172.16.0.0/12","192.168.0.0/16","169.254.0.0/16","fc00::/7","fe80::/10"]]
        // Keep DNS in the same session as the virtual interface, even if the
        // unprivileged proxy stops. Use literal IPs to avoid bootstrap recursion.
        let dns:Object=["enable":true,"listen":"127.0.0.1:53","ipv6":true,
                        "enhanced-mode":"fake-ip","fake-ip-range":"198.18.0.1/16",
                        "fake-ip-filter":["*.local","localhost"],
                        "default-nameserver":["https://1.1.1.1/dns-query"],
                        "nameserver":["https://1.1.1.1/dns-query#USERCORE","https://8.8.8.8/dns-query#USERCORE"]]
        let local:Object=["name":"USERCORE","type":"socks5","server":"127.0.0.1","port":port,"udp":true]
        let conf:Object=["tun":tun,"mode":"rule","allow-lan":false,"ipv6":true,"log-level":"warning","dns":dns,
                         "sniffer":["enable":true,"sniff":["TLS":["ports":[443,8443]],"HTTP":["ports":[80,8080]],"QUIC":["ports":[443]]]],
                         "proxies":[local],"rules":["MATCH,USERCORE"]]
        return try JSONSerialization.data(withJSONObject:conf,options:[.sortedKeys,.withoutEscapingSlashes])
    }
    private static func quote(_ value:String)->String { "'" + value.replacingOccurrences(of:"'",with:"'\\''") + "'" }
    static func command(core:URL,marker:URL,owner:Int32,port:Int,device:String,hash:String)throws ->String {
        let payload=try config(port:port,device:device).base64EncodedString()
        guard hash.count==64,hash.allSatisfy(\.isHexDigit),owner>1 else {throw Issue("内核校验信息缺失")}
        return """
        set -eu
        umask 077
        export PATH=/usr/bin:/bin:/usr/sbin:/sbin
        cd /private/var/run
        dest=$(/usr/bin/mktemp -d /private/var/run/jieflow.XXXXXXXX)
        clean(){ /bin/rm -f "$dest/mihomo" "$dest/config.yaml" "$dest/cache.db"; /bin/rmdir "$dest" 2>/dev/null || true; }
        trap clean EXIT
        /bin/cat \(quote(core.path)) > "$dest/mihomo"
        test "$(/usr/bin/shasum -a 256 "$dest/mihomo" | /usr/bin/cut -d ' ' -f 1)" = \(quote(hash))
        /bin/chmod 700 "$dest/mihomo"
        printf %s '\(payload)' | /usr/bin/base64 -D > "$dest/config.yaml"
        test -f \(quote(marker.path))
        /sbin/ifconfig \(device) >/dev/null 2>&1 && exit 1
        if /usr/sbin/lsof -nP -iTCP:53 -sTCP:LISTEN -t >/dev/null 2>&1 || /usr/sbin/lsof -nP -iUDP@127.0.0.1:53 -t >/dev/null 2>&1; then exit 1; fi
        (
          trap '' HUP
          trap clean EXIT
          /usr/bin/env -i HOME="$dest" PATH="$PATH" "$dest/mihomo" -d "$dest" &
          pid=$!
          live() { kill -0 "$pid" 2>/dev/null && kill -0 \(owner) 2>/dev/null && test -f \(quote(marker.path)); }
          tries=0
          while live && test "$tries" -lt 40; do
            if /sbin/ifconfig \(device) >/dev/null 2>&1 && /usr/sbin/lsof -nP -a -p "$pid" -iUDP@127.0.0.1:53 -t >/dev/null && /usr/sbin/lsof -nP -a -p "$pid" -iTCP@127.0.0.1:53 -sTCP:LISTEN -t >/dev/null; then
              # Temporary keys disappear with this scutil connection. Never replace a system service.
              (
                printf '%s\\n' 'd.init' 'd.add ServerAddresses * 127.0.0.1' 'd.add SearchOrder # 1' 'd.add SupplementalMatchDomains * ""' "add State:/Network/Service/${dest##*/}/DNS temporary"
                while live; do /bin/sleep 0.25; done
                echo quit
              ) | /usr/sbin/scutil || true
              break
            fi
            tries=$((tries+1))
            /bin/sleep 0.1
          done
          kill -TERM "$pid" 2>/dev/null || true
          wait "$pid" || true
        ) </dev/null >/dev/null 2>&1 &
        trap - EXIT
        """
    }
    func start(core:Engine, executable:URL) async throws {
        guard let hash=Bundle.main.object(forInfoDictionaryKey:"JieFlowCoreSHA256") as? String else {throw Issue("缺少内核校验信息，请重新构建。")}
        guard let index=(20...199).first(where:{if_nametoindex("utun"+String($0))==0}) else {throw Issue("没有可用的虚拟网卡")}
        device="utun"+String(index)
        // The lease must outlive the disposable proxy directory during an outage.
        let file=core.folder.deletingLastPathComponent().appendingPathComponent("tunnel-"+UUID().uuidString+".lease")
        try save(Data(),file);lease=file
        let cmd=try Self.command(core:executable.deletingLastPathComponent().appendingPathComponent("mihomo"),marker:file,owner:getpid(),port:core.port,device:device,hash:hash)
        let result=try await Task.detached {()throws ->Int32 in
            let p=Process()
            p.executableURL=URL(fileURLWithPath:"/usr/bin/osascript")
            p.arguments=["-e","on run args","-e","do shell script (item 1 of args) with administrator privileges","-e","end run",cmd]
            p.standardError=FileHandle.nullDevice;p.standardOutput=FileHandle.nullDevice
            try p.run();p.waitUntilExit();return p.terminationStatus
        }.value
        guard result==0 else {stop();throw Issue("增强模式未启动。请检查管理员授权、内核校验及本机 DNS 端口 53 是否可用。")}
        var observed=false
        for _ in 0..<65 {
            if active {
                observed=true
                if await Task.detached(operation: { Self.hasSessionDNS() }).value, active {return}
            }
            try await Task.sleep(nanoseconds:120_000_000)
        }
        stop()
        throw Issue(observed ? "未能接管系统 DNS，已取消增强模式。" : "未检测到虚拟网卡，增强模式已取消。")
    }
    static func hasSessionDNS() -> Bool {
        let proc=Process(),pipe=Pipe()
        proc.executableURL=URL(fileURLWithPath:"/usr/sbin/scutil")
        proc.arguments=["--dns"];proc.standardOutput=pipe;proc.standardError=FileHandle.nullDevice
        do {try proc.run()} catch {return false}
        let raw=pipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        guard proc.terminationStatus==0 else{return false}
        return preferredResolverIsLoopback(String(decoding:raw,as:UTF8.self))
    }
    // This is evidence about the default macOS resolver, not all app-specific DNS.
    static func preferredResolverIsLoopback(_ raw:String)->Bool {
        let sections=raw.components(separatedBy:"resolver #")
        guard sections.count>1,
            sections[1].split(separator:"\n",omittingEmptySubsequences:false).first?.trimmingCharacters(in:.whitespaces) == "1" else{return false}
        let servers=sections[1].split(separator:"\n").filter{$0.contains("nameserver[")}
        return servers.count==1 && servers[0].trimmingCharacters(in:.whitespaces).hasSuffix(": 127.0.0.1")
    }
    var active:Bool {lease != nil && if_nametoindex(device)>0}
    func stop(){
        if let file=lease {
            try? FileManager.default.removeItem(at:file)
            for _ in 0..<30 where active {usleep(50_000)}
        }
        lease=nil
    }
    deinit {stop()}
}
