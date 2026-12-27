import Foundation
import Darwin

typealias Object = [String:Any]
struct Issue: LocalizedError {
    let errorDescription: String?
    init(_ text: String) { errorDescription = text }
}
func privateFolder(_ url: URL) throws {
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
}
func save(_ data: Data, _ file: URL) throws {
    try data.write(to: file, options: .atomic)
    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
}
func temporaryPort() throws -> Int {
    let fd = socket(AF_INET, SOCK_STREAM, 0)
    guard fd >= 0 else { throw Issue("无法创建本地端口") }
    defer { close(fd) }
    var a = sockaddr_in()
    a.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    a.sin_family = sa_family_t(AF_INET)
    a.sin_addr.s_addr = inet_addr("127.0.0.1")
    var length = socklen_t(a.sin_len)
    let ok = withUnsafeMutablePointer(to:&a) { p in
        p.withMemoryRebound(to: sockaddr.self, capacity:1) {
            bind(fd,$0,length) == 0 && getsockname(fd,$0,&length) == 0
        }
    }
    guard ok else { throw Issue("找不到空闲端口") }
    return Int(UInt16(bigEndian:a.sin_port))
}

struct Node: Identifiable, Codable, Hashable {
    var id: String { name }
    var name: String
    var kind: String
}
enum Mode: String, CaseIterable, Codable {
    case rule = "规则", proxy = "全局代理", direct = "全部直连"
}
enum Strategy:String,Codable,CaseIterable {
    case manual="手动选择", fast="最低延迟", backup="故障转移", balance="负载均衡"
    var code:String {switch self {
    case .manual:return "JIEFLOW-OUT"
    case .fast:return "AUTO"
    case .backup:return "FALLBACK"
    case .balance:return "BALANCE"
    }}
    var type:String {switch self {
    case .manual:return "select"
    case .fast:return "url-test"
    case .backup:return "fallback"
    case .balance:return "load-balance"
    }}
}
struct Policy: Codable {
    var strategy:Strategy?
    var hosts:String?
    var dns:String?
    var selectedStrategy:Strategy {strategy ?? .manual}
    func hostMap()throws ->[String:String] {
        var map=[String:String]()
        for raw in (hosts ?? "").split(separator:"\n") {
            let arr=raw.split(whereSeparator:{$0.isWhitespace}).map(String.init)
            if arr.isEmpty || arr[0].hasPrefix("#") {continue}
            var v4=in_addr(),v6=in6_addr()
            guard arr.count==2,arr[0].range(of:"^[a-zA-Z0-9.-]+$",options:.regularExpression) != nil,
                  inet_pton(AF_INET,arr[1],&v4)==1 || inet_pton(AF_INET6,arr[1],&v6)==1 else {throw Issue("Hosts 每行应为域名、空格和 IP 地址。")}
            map[arr[0]]=arr[1]
        }
        return map
    }
    func groups(rules:[String])->[Object] {
        let used=Set(rules.flatMap{$0.split(separator:",").map(String.init)})
        return Strategy.allCases.filter{$0 == .manual || used.contains($0.code)}.map { s in
            var group:Object=["name":s.code,"type":s.type,"use":["pool"]]
            if s != .manual {
                group["url"]="https://www.gstatic.com/generate_204"
                group["interval"]=300;group["lazy"]=true;group["timeout"]=4500
                if s == .fast {group["tolerance"]=50}
                if s == .balance {group["strategy"]="consistent-hashing"}
            }
            return group
        }
    }
    var mode = Mode.rule
    var localCN = true
    var custom = ""
    static let outbound = "JIEFLOW-OUT"
    func rules() throws -> [String] {
        _=try hostMap()
        if let dns,!dns.isEmpty {
            guard let u=URL(string:dns),u.scheme=="https",u.host != nil,u.user==nil,u.password==nil,u.fragment==nil else {throw Issue("请填写有效的 HTTPS DNS 地址，或留空使用系统解析。")}
        }
        var r = ["DOMAIN,localhost,DIRECT", "DOMAIN-SUFFIX,local,DIRECT"]
        for cidr in ["127.0.0.0/8","10.0.0.0/8","172.16.0.0/12","192.168.0.0/16","169.254.0.0/16","::1/128","fc00::/7","fe80::/10"] {
            r.append("IP-CIDR,\(cidr),DIRECT,no-resolve")
        }
        for (i, line) in custom.components(separatedBy:.newlines).enumerated() {
            let text = line.trimmingCharacters(in:.whitespaces)
            if text.isEmpty || text.hasPrefix("#") { continue }
            let parts = text.components(separatedBy:",").map{$0.trimmingCharacters(in:.whitespaces)}
            guard parts.count == 3, ["DOMAIN","DOMAIN-SUFFIX","DOMAIN-KEYWORD","IP-CIDR","IP-CIDR6","PROCESS-NAME","DST-PORT","NETWORK"].contains(parts[0]),
                  !parts[1].isEmpty, (parts[0]=="PROCESS-NAME" || !parts[1].contains(" ")), ["DIRECT","PROXY","REJECT","AUTO","FALLBACK","BALANCE"].contains(parts[2]) else {
                throw Issue("第 \(i+1) 行规则格式不正确")
            }
            if mode == .rule {
                r.append(parts[0]+","+parts[1]+","+(parts[2]=="PROXY" ? Self.outbound : parts[2])+(parts[0].hasPrefix("IP-CIDR") ? ",no-resolve":""))
            }
        }
        if mode == .rule && localCN {
            for domain in ["cn","baidu.com","qq.com","weixin.com","taobao.com","bilibili.com","jd.com","alicdn.com","alipay.com","163.com","douyin.com","zhihu.com","xiaohongshu.com","bytedance.com","meituan.com","iqiyi.com","sina.com","weibo.com","mi.com"] {
                r.append("DOMAIN-SUFFIX,"+domain+",DIRECT")
            }
        }
        r.append("MATCH,"+(mode == .direct ? "DIRECT" : selectedStrategy.code))
        return r
    }
}
enum Input {
    static let limit = 8 * 1024 * 1024
    static func parse(_ data: Data) throws -> Data {
        guard data.count > 0, data.count <= limit, let text = String(data:data,encoding:.utf8)?.trimmingCharacters(in:.whitespacesAndNewlines),
              !text.isEmpty, !text.hasPrefix("<") else { throw Issue("内容无效。请选择小于 8 MB 的节点文件或订阅，不能使用网页登录地址。") }
        guard text.localizedCaseInsensitiveContains("[Proxy]") else { return data }
        // Only convert explicit nodes. Never execute scripts or fetch linked resources.
        var inProxy = false, nodes = [Object]()
        for line in text.components(separatedBy:.newlines) {
            let s = line.trimmingCharacters(in:.whitespacesAndNewlines)
            if s.hasPrefix("[") { inProxy = s.lowercased() == "[proxy]"; continue }
            if !inProxy || s.hasPrefix("#") || s.hasPrefix("//") { continue }
            let pair = s.split(separator:"=",maxSplits:1).map{$0.trimmingCharacters(in:.whitespaces)}
            guard pair.count == 2 else { continue }
            let fields = pair[1].components(separatedBy:",").map{$0.trimmingCharacters(in:.whitespaces)}
            guard fields.count >= 3, let port = Int(fields[2]), (1...65535).contains(port) else { continue }
            let kind = fields[0].lowercased()
            guard ["ss","http","https","socks5","trojan"].contains(kind) else { continue }
            var node: Object = ["name":pair[0],"type":kind=="https" ? "http":kind,"server":fields[1],"port":port]
            if kind=="https" { node["tls"]=true }
            var unsupported = false
            for v in fields.dropFirst(3) {
                let kv = v.split(separator:"=",maxSplits:1).map{$0.trimmingCharacters(in:.whitespaces)}
                guard kv.count == 2 else { unsupported=true; break }
                switch kv[0] {
                case "encrypt-method": node["cipher"]=kv[1]
                case "password","username","sni": node[kv[0]]=kv[1]
                case "udp-relay": node["udp"]=kv[1].lowercased()=="true"
                case "obfs","ws","underlying-proxy","shadow-tls-password": unsupported=true
                default: break
                }
            }
            if !unsupported { nodes.append(node) }
        }
        guard !nodes.isEmpty else {throw Issue("未找到兼容的 Surge 节点，请向服务商获取 Clash / Mihomo 订阅。")}
        return try JSONSerialization.data(withJSONObject:["proxies":nodes],options:.withoutEscapingSlashes)
    }
    static func download(_ address:String) async throws -> Data {
        guard let url = URL(string:address), url.scheme?.lowercased()=="https",url.host != nil, url.user == nil, url.password == nil else { throw Issue("请填写有效的 HTTPS 订阅地址") }
        let cfg = URLSessionConfiguration.ephemeral
        cfg.httpShouldSetCookies=false
        cfg.timeoutIntervalForResource=32
        let session = URLSession(configuration:cfg, delegate:HTTPSOnly(),delegateQueue:nil)
        defer {session.invalidateAndCancel()}
        var req=URLRequest(url:url)
        req.setValue("mihomo/1.19.36 JieFlow/1",forHTTPHeaderField:"User-Agent")
        let (bytes,res) = try await session.bytes(for:req)
        guard let http = res as? HTTPURLResponse, http.statusCode==200, res.expectedContentLength <= limit else { throw Issue("订阅服务器未返回可用文件，请检查链接和有效期。") }
        var data=Data()
        for try await byte in bytes {
            guard data.count < limit else {throw Issue("订阅文件超过 8 MB")}
            data.append(byte)
        }
        return data
    }
}
private final class HTTPSOnly:NSObject,URLSessionTaskDelegate {
    func urlSession(_ session:URLSession, task:URLSessionTask, willPerformHTTPRedirection response:HTTPURLResponse, newRequest request:URLRequest, completionHandler:@escaping (URLRequest?)->Void) {
        completionHandler(request.url?.scheme=="https" ? request:nil)
    }
}

final class Engine {
    let process = Process()
    let port:Int, control:Int
    let token=UUID().uuidString
    let folder:URL
    private let session:URLSession
    let directOnly:Bool
    var alive:Bool { process.isRunning }
    init(root:URL, executable:URL, data:Data, policy:Policy, port fixed:Int? = nil, uplink:String? = nil,plan:CompiledRoutes? = nil,directOnly:Bool=false) throws {
        self.directOnly=directOnly
        port = try fixed ?? temporaryPort()
        control = try temporaryPort()
        guard control != port else {throw Issue("端口冲突，请重试")}
        folder=root.appendingPathComponent("session-"+UUID().uuidString)
        let cfg=URLSessionConfiguration.ephemeral
        cfg.connectionProxyDictionary=[:]
        cfg.timeoutIntervalForRequest=8
        cfg.httpShouldSetCookies=false
        session=URLSession(configuration:cfg)
        let compiled=try plan?.rules ?? policy.rules()
        var conf:Object = [
            "mixed-port":port, "bind-address":"127.0.0.1","allow-lan":false, "mode":"rule",
            "external-controller":"127.0.0.1:\(control)", "secret":token,
            "log-level":"error","ipv6":true,"profile":["store-selected":false],
            "proxy-providers":["pool":["type":"file","path":"./nodes.yaml","health-check":["enable":false]]],
            "proxy-groups":plan?.groups ?? policy.groups(rules:compiled),
            "rules":compiled
        ]
        let hosts=try plan?.hosts ?? policy.hostMap()
        if !hosts.isEmpty {conf["hosts"]=hosts}
        if uplink != nil {
            // Resolve the proxy hostname before connecting to it. Never ask the
            // system resolver that points back at our own tunnel.
            let bootstrap=["https://223.5.5.5/dns-query"]
            let configured=(plan?.dns ?? policy.dns).flatMap{$0.isEmpty ? nil:$0}
            let remote=configured.map{[$0]} ?? ["https://1.1.1.1/dns-query","https://8.8.8.8/dns-query"]
            let servers=directOnly || policy.mode == .direct ? (configured.map{[$0]} ?? bootstrap) : remote.map{$0+"#"+(policy.mode == .proxy ? policy.selectedStrategy.code : Policy.outbound)}
            conf["dns"]=["enable":true,"ipv6":true,"use-hosts":true,"nameserver":servers,
                         "default-nameserver":bootstrap,"proxy-server-nameserver":bootstrap,
                         "direct-nameserver":configured.map{[$0]} ?? bootstrap] as Object
        } else if let server=plan?.dns ?? policy.dns,!server.isEmpty {
            let options:Object=["enable":true,"ipv6":true,"use-hosts":true,"nameserver":[server],"default-nameserver":["system"]]
            conf["dns"]=options
        }
        if directOnly {
            conf.removeValue(forKey:"proxy-providers")
            conf["proxy-groups"]=(plan?.groups ?? []).filter{$0["use"]==nil}
        }
        if let uplink {conf["interface-name"]=uplink}
        try privateFolder(folder)
        do {
            try save(data,folder.appendingPathComponent("nodes.yaml"))
            try save(JSONSerialization.data(withJSONObject:conf,options:.withoutEscapingSlashes),folder.appendingPathComponent("config.yaml"))
            process.executableURL=executable
            process.arguments=["-d",folder.path]
            process.standardOutput=FileHandle.nullDevice
            process.standardError=FileHandle.nullDevice
            process.standardInput=FileHandle.nullDevice
            try process.run()
        } catch {try? FileManager.default.removeItem(at:folder); throw error}
    }
    func stop(){
        session.invalidateAndCancel()
        if alive {
            process.terminate()
            for _ in 0..<95 where alive { usleep(10000) }
            if alive { kill(process.processIdentifier,SIGKILL) }
        }
        try? FileManager.default.removeItem(at:folder)
    }
    deinit { if alive {stop()} }
    func request(_ path:String, _ method:String="GET", _ body:Object?=nil) async throws -> Object {
        guard alive, let url=URL(string:"http://127.0.0.1:\(control)/"+path) else {throw Issue("内核已停止")}
        var req=URLRequest(url:url)
        req.httpMethod=method
        req.setValue("Bearer "+token,forHTTPHeaderField:"Authorization")
        if let body {req.httpBody=try JSONSerialization.data(withJSONObject:body);req.setValue("application/json",forHTTPHeaderField:"Content-Type")}
        let (data,res)=try await session.data(for:req)
        guard let http=res as? HTTPURLResponse, 200..<300 ~= http.statusCode else {throw Issue("内核未接受请求")}
        if data.isEmpty || http.statusCode==204 {return [:]}
        return try JSONSerialization.jsonObject(with:data) as? Object ?? [:]
    }
    func ready() async throws -> [Node] {
        for attempt in 0..<65 {
            guard alive else {throw Issue("内核启动失败，请检查配置、分流规则和本地端口。")}
            if directOnly {
                if (try? await request("configs")) != nil {return []}
                try await Task.sleep(nanoseconds:80_000_000);continue
            }
            if let info=try? await request("providers/proxies/pool"), let rows=info["proxies"] as? [Object] {
                var seen=Set<String>()
                let result = rows.compactMap { row -> Node? in
                    guard let name=row["name"] as? String, let kind=row["type"] as? String,
                          !["COMPATIBLE","DIRECT","REJECT",Policy.outbound,"GLOBAL"].contains(name),
                          !["direct","reject","compatible","pass"].contains(kind.lowercased()), seen.insert(name).inserted else {return nil}
                    return Node(name:name,kind:kind)
                }
                if !result.isEmpty {return result}
                if attempt < 64 {try await Task.sleep(nanoseconds:80_000_000);continue}
                throw Issue("没有识别到节点。请选择含 proxies 的 Clash 配置或 SS 节点订阅。")
            }
            try await Task.sleep(nanoseconds:80_000_000)
        }
        throw Issue("未读到节点。请确认链接有效，且包含节点列表。")
    }
    func select(_ name:String) async throws {
        _=try await request("proxies/"+Policy.outbound,"PUT",["name":name])
    }
    func delay(_ name:String) async ->Int {
        let encoded=name.addingPercentEncoding(withAllowedCharacters:.alphanumerics) ?? ""
        let url="providers/proxies/pool/\(encoded)/healthcheck?url=https%3A%2F%2Fwww.gstatic.com%2Fgenerate_204&timeout=4500"
        return (try? await request(url)["delay"] as? Int) ?? -1
    }
}
