import SwiftUI

struct Profile: Identifiable,Codable {
    var id=UUID()
    var label:String
    var source:String?
    var content:Data
    var nodes:[Node]
    var selected:String
    var updated=Date()
    var routing:String?
    var modules:[Overlay]?
    var choices:[String:String]?
    var keepRoutes:Bool?
    var directOnly:Bool?

    func compile(_ policy:Policy)throws->CompiledRoutes {
        var config=policy
        if directOnly==true {config.strategy = .manual}
        return try CompiledRoutes(policy:config,profile:self,modules:modules ?? [])
    }
}
struct Library:Codable {
    var items=[Profile]()
    var current:UUID?
    var policy=Policy()
    var enhanced:Bool?
    var system=true
    var port=17891
}
struct Link:Identifiable {
    var id:String,host:String,chain:String,rule:String
    var bytes:Int64
    init?(_ row:Object){
        guard let meta=row["metadata"] as? Object, let key=row["id"] as? String else {return nil}
        id=key
        let domain=meta["host"] as? String ?? ""
        host=domain.isEmpty ? (meta["destinationIP"] as? String ?? "未知地址"):domain
        chain=(row["chains"] as? [String])?.first ?? "—"
        rule=row["rule"] as? String ?? "—"
        bytes=(row["download"] as? Int64 ?? 0)+(row["upload"] as? Int64 ?? 0)
    }
}
enum Page:String,CaseIterable,Identifiable {
    case home="概览", privacy="Edge 隐私", proxies="节点", sources="订阅", rules="分流", routing="策略组与模块", connections="连接", inspector="HTTP 调试"
    var id:String {rawValue}
    var icon:String {switch self {
    case .privacy:return "shield.lefthalf.filled"
    case .home:return "square.grid.2x2"
    case .proxies:return "point.3.connected.trianglepath.dotted"
    case .sources:return "tray.full"
    case .routing:return "square.stack.3d.up"
    case .rules:return "arrow.triangle.branch"
    case .inspector:return "ladybug"
    case .connections:return "waveform.path.ecg"
    }}
}
@MainActor final class Model:ObservableObject {
    @Published var db=Library()
    @Published var page=Page.home
    @Published var showImport=false
    @Published var online=false
    @Published private(set) var blocking=false
    @Published private(set) var dnsHealthy:Bool?
    var sessionActive:Bool { online || blocking }
    var status:String {
        if blocking {return dnsHealthy==false ? "内核中断 · DNS异常":"隧道内流量阻断"}
        if online && dnsHealthy==false {return "运行中 · DNS接管异常"}
        return online ? "运行中" : "未启动"
    }
    @Published var working=false
    @Published var checking=false
    @Published var needsRestore=false
    @Published var message:String?
    @Published var groupStatus=[String:String]()
    @Published var recent=[Link]()
    @Published var ruleStats=[RuleStat]()
    var livePlan:CompiledRoutes?
    private var samples=0
    @Published var latency=[String:Int]()
    @Published var links=[Link]()
    @Published var rx:Int64=0
    @Published var tx:Int64=0
    @Published var history=Array(repeating:(Double(0),Double(0)),count:60)
    @Published var since=Date()
    let inspector:Inspector
    let tunnel=Tunnel()
    @Published var confirmTunnel=false
    private var previous=Date()
    var engine:Engine?
    private var temp:Engine?
    private var poll:Task<Void,Never>?
    let root:URL, executable:URL, proxy:SystemProxy
    var selected:Profile? {db.items.first{$0.id==db.current}}
    var locked:Bool {sessionActive || working || checking || needsRestore}
    var file:URL {root.appendingPathComponent("library.json")}
    init(root:URL = FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("JieFlow"),executable:URL = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/JieFlowRunner")) {
        self.inspector=Inspector(root:root)
        self.root=root;self.executable=executable;proxy=SystemProxy(root:root)
        do {
            try privateFolder(root)
            if FileManager.default.fileExists(atPath:file.path) {db=try JSONDecoder().decode(Library.self,from:Data(contentsOf:file))}
            needsRestore=proxy.pending
        }catch{message="未能读取本地订阅库，请检查目录权限和文件格式。"}
    }
    func report(_ e:Error){message=(e as? Issue)?.errorDescription ?? (e as? URLError).map{ "请求失败（\($0.errorCode)），请检查网络或订阅有效期。" } ?? "操作未完成，请检查文件权限或配置格式。"}
    func persist(_ next:Library)throws {
        try save(JSONEncoder().encode(next),file)
        db=next
    }
    func update(_ action:(inout Library)->Void) {
        guard !locked else {return}
        var next=db
        action(&next)
        do { _=try next.policy.rules();_=try next.items.first{$0.id==next.current}?.compile(next.policy);try persist(next);message=nil } catch {report(error)}
    }
    func use(_ id:UUID){
        update{$0.current=id}
        latency.removeAll()
    }
    func delete(_ id:UUID){
        update{ lib in
            lib.items.removeAll{$0.id==id}
            if lib.current==id {lib.current=lib.items.first?.id}
        }
        latency.removeAll()
    }
    func load(label:String, address:String?, raw:Data?, replace:Profile?=nil, keepRoutes:Bool=true) async {
        guard !locked else{return}
        working=true
        defer{working=false}
        do{
            let data:Data
            if let raw {data=raw}
            else if let address {data=try await Input.download(address)}
            else {throw Issue("请添加配置文件或订阅链接")}
            let content=try Input.parse(data)
            let core=try Engine(root:root,executable:executable,data:content,policy:db.policy)
            temp=core
            defer{core.stop();temp=nil}
            let nodes=try await core.ready()
            let active=nodes.first{$0.name==replace?.selected} ?? nodes[0]
            try await core.select(active.name)
            let title=label.trimmingCharacters(in:.whitespaces)
            var p=Profile(id:replace?.id ?? UUID(),label:title.isEmpty ? "订阅 \(db.items.count+1)" : title,source:address,content:content,nodes:nodes,selected:active.name)
            p.keepRoutes=replace?.keepRoutes ?? keepRoutes
            p.routing=p.keepRoutes==true ? RouteFile.profile(data):nil
            p.choices=replace?.choices
            p.modules=replace?.modules

            let plan=try p.compile(db.policy)
            var next=db
            if let i=next.items.firstIndex(where:{$0.id==p.id}) {next.items[i]=p}
            else {next.items.append(p);next.current=p.id}
            try persist(next)
            latency.removeAll()
            showImport=false
            message=nil
            if replace==nil {page = p.routing != nil ? .routing:.proxies}
            if !plan.notices.isEmpty {message="已跳过 "+plan.notices.prefix(4).joined(separator:"、")+"，请在策略组与模块中核对。"}
        } catch {report(error)}
    }
    func choose(_ name:String) async {
        guard !working,!blocking,let index=db.items.firstIndex(where:{$0.id==db.current}) else {return}
        working=true
        defer{working=false}
        do{
            try await engine?.select(name)
            var next=db;next.items[index].selected=name;try persist(next)
        }catch{report(error)}
    }
    func start(confirmed:Bool=false) async{
        guard !locked else{return}
        guard let item=selected else {showImport=true;return}
        message=nil
        if db.enhanced==true && !confirmed {confirmTunnel=true;return}
        working=true
        defer{working=false}
        do {
            guard try !listening(db.port) else {throw Issue("端口已被占用，请在分流页更换端口。")}
            let plan=try item.compile(db.policy)
            let core=try Engine(root:root,executable:executable,data:item.content,policy:db.policy,port:db.port,uplink:db.enhanced==true ? try Tunnel.uplink():nil,plan:plan,directOnly:item.directOnly==true)
            engine=core
            _=try await core.ready()
            if item.directOnly != true {try await core.select(item.selected)}
            for spec in plan.specs where spec.kind=="select" {
                if let choice=item.choices?[spec.name],spec.members.contains(choice) {
                    try await core.assign(spec.name,member:choice,plan:plan)
                }
            }
            livePlan=plan; samples=0; recent=[];ruleStats=[]
            guard try await core.request("configs")["mixed-port"] as? Int==db.port, try listening(db.port) else {
                throw Issue("本地端口不可用，请在分流页更换端口")
            }
            if db.enhanced==true {try await tunnel.start(core:core,executable:executable);dnsHealthy=true}
            else if db.system {try proxy.activate(port:db.port)}
            online=true;since=Date();previous=since
            poll=Task{ [weak self] in
                while !Task.isCancelled {
                    await self?.sample()
                    try? await Task.sleep(nanoseconds:1_000_000_000)
                }
            }
        } catch {
            tunnel.stop();dnsHealthy=nil
            if proxy.pending {try? proxy.restore()}
            needsRestore=proxy.pending
            engine?.stop();engine=nil;livePlan=nil;report(error)
        }
    }
    private func sample() async {
        guard let core=engine else{return}
        if db.enhanced==true {
            guard tunnel.active else {
                disconnect();message="虚拟网卡已退出，断线保护已失效，请检查网络后重新连接。";return
            }
            let healthy=await Task.detached{Tunnel.hasSessionDNS()}.value
            guard engine===core, tunnel.active else{return}
            let warning="系统默认 DNS 已失去接管，隐私保护降级；请停止后重新连接。"
            if dnsHealthy != healthy {
                dnsHealthy=healthy
                if !healthy && !blocking {message=warning}
                if healthy && message==warning {message=nil}
            }
            if !core.alive {
                if !blocking {
                    blocking=true;online=false;links=[]
                    message="代理内核已退出。仍被隧道接管的流量受阻；其他出口未验证。点「停止」恢复原网络，再重新启动。"
                }
                return
            }
        }
        if !core.alive { _=disconnect();message=needsRestore ? "内核已退出，请还原网络设置。" : "内核意外退出，代理已停止。";return }
        guard let info=try? await core.request("connections"), engine===core else{return}
        let down=info["downloadTotal"] as? Int64 ?? 0
        let up=info["uploadTotal"] as? Int64 ?? 0
        let now=Date(), t=max(now.timeIntervalSince(previous),0.25)
        previous=now
        history.removeFirst()
        history.append((max(0,Double(down-rx)/t),max(0,Double(up-tx)/t)))
        rx=down;tx=up
        let current=(info["connections"] as? [Object] ?? []).compactMap(Link.init).sorted{$0.bytes>$1.bytes}
        let ids=Set(current.map(\.id))
        let ended=links.filter{!ids.contains($0.id)}
        if !ended.isEmpty {recent=Array((ended+recent).prefix(300))}
        links=current
        samples+=1
        if samples%4==1 {await refreshInfo(core)}
    }
    func close(_ id:String) async {
        guard UUID(uuidString:id) != nil else{return}
        do{_=try await engine?.request("connections/"+id,"DELETE")}catch{report(error)}
    }
    @discardableResult func disconnect()->Bool {
        do{try proxy.restore()}catch{needsRestore=true;report(error);return false}
        tunnel.stop()
        poll?.cancel();poll=nil
        engine?.stop();engine=nil
        needsRestore=false;blocking=false;online=false;dnsHealthy=nil;rx=0;tx=0;links=[];groupStatus=[:];livePlan=nil
        history=Array(repeating:(0,0),count:60)
        return true
    }
    func quit()->Bool {
        inspector.stop()
        temp?.stop()
        if needsRestore && !online {return true}
        return disconnect()
    }
    func test(_ names:[String]) async {
        guard !checking,!working,let p=selected else{return}
        checking=true
        defer{checking=false;temp?.stop();temp=nil}
        do {
            let core:Engine
            if let engine {core=engine}
            else {
                core=try Engine(root:root,executable:executable,data:p.content,policy:db.policy)
                temp=core
                _=try await core.ready()
            }
            for name in names {latency[name]=nil}
            await withTaskGroup(of:(String,Int).self){group in
                var queue=names.makeIterator()
                for _ in 0..<8 {if let n=queue.next(){group.addTask{(n,await core.delay(n))}}}
                for await (n,d) in group {
                    latency[n]=d
                    if core.alive,let name=queue.next() {group.addTask{(name,await core.delay(name))}}
                }
            }
        }catch{report(error)}
    }
}
func listening(_ port:Int)throws ->Bool {
    guard let p=UInt16(exactly:port) else {return false}
    let fd=socket(AF_INET,SOCK_STREAM,0)
    guard fd>=0 else {return false}
    defer{close(fd)}
    var addr=sockaddr_in()
    addr.sin_family=sa_family_t(AF_INET)
    addr.sin_len=UInt8(MemoryLayout<sockaddr_in>.size)
    addr.sin_addr.s_addr=inet_addr("127.0.0.1")
    addr.sin_port=p.bigEndian
    return withUnsafePointer(to:&addr){ptr in
        ptr.withMemoryRebound(to:sockaddr.self,capacity:1){connect(fd,$0,socklen_t(MemoryLayout<sockaddr_in>.size))==0}
    }
}
