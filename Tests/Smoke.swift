import Foundation
@main struct Smoke {
    @MainActor static func main() async {
        do {try await run()} catch {print(error);exit(1)}
    }
    @MainActor static func run() async throws {
        let work=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try privateFolder(work)
        defer{try? FileManager.default.removeItem(at:work)}
        let db=Model(root:work,executable:URL(fileURLWithPath:CommandLine.arguments[1]))
        defer{db.disconnect()}
        var policy=Policy()
        policy.custom="DOMAIN-SUFFIX,example.org,DIRECT\nDOMAIN,example.com,PROXY\nDOMAIN,ads.example.net,REJECT"
        let rules=try policy.rules()
        precondition(rules.last=="MATCH,JIEFLOW-OUT" && rules.contains("DOMAIN,example.com,JIEFLOW-OUT"))
        policy.custom="DOMAIN,test,x"
        do {_=try policy.rules();fatalError("accepted bad rule")}catch is Issue{}
        let initial:Object=["HTTPEnable":0,"HTTPPort":9191,"ExceptionsList":["*.local"]]
        let modified=try ProxySnapshot.applying(initial,port:8080)
        do {_=try ProxySnapshot.applying(modified,port:8080);fatalError("overwrote busy proxy")}catch is Issue{}
        let shot=ProxySnapshot(service:"mock",port:8080,previous:try PropertyListSerialization.data(fromPropertyList:initial,format:.binary,options:0))
        let restored=try shot.restored(modified)
        precondition(NSDictionary(dictionary:initial).isEqual(to:restored))
        var other=modified;other["HTTPPort"]=8999
        let preserved=try shot.restored(other)
        precondition(preserved["HTTPPort"] as? Int==8999)
        print("PASS rules, proxy conflict, restore and third-party change")
        let ss=try Input.parse(Data("[Proxy]\nLocal = ss, 127.0.0.1, 2345, encrypt-method=aes-128-gcm, password=test".utf8))
        precondition(String(decoding:ss,as:UTF8.self).contains("aes-128-gcm"))
        do{_=try Input.parse(Data("<html/>".utf8));fatalError("HTML accepted")}catch is Issue{}
        let p1=CommandLine.arguments[2],p2=CommandLine.arguments[3]
        let sample="""
        mixed-port: 9876
        allow-lan: true
        proxies:
          - {name: '节点 A',type: http,server: 127.0.0.1,port: \(p1)}
          - {name: '节点 B',type: http,server: 127.0.0.1,port: \(p2)}
        rules:
          - MATCH,REJECT
        """
        let raw=Data(sample.utf8)
        let port=try temporaryPort()
        db.update{$0.system=false;$0.port=port}
        await db.load(label:"Surge",address:nil,raw:ss)
        guard db.selected?.nodes.first?.name=="Local" else {throw Issue(db.message ?? "SS parse failure")}
        let firstID=db.selected!.id
        let ssURI=Data("ss://YWVzLTEyOC1nY206dGVzdA@127.0.0.1:2345#LocalSS".utf8)
        await db.load(label:"URI",address:nil,raw:ssURI.base64EncodedData())
        guard db.selected?.nodes.first?.name=="LocalSS" else {throw Issue(db.message ?? "SS URI parse failure")}
        db.delete(db.selected!.id)
        db.use(firstID)
        db.delete(firstID)
        print("PASS Surge SS and Base64 SS node import")
        await db.load(label:"测试",address:nil,raw:raw)
        guard db.selected?.nodes.count==2 else {throw Issue(db.message ?? "wrong number of nodes")}
        let saved=Model(root:work,executable:db.executable)
        precondition(saved.selected?.label=="测试")
        print("PASS isolated profile import and persistence")
        db.update{$0.policy.custom="DOMAIN,block.invalid,REJECT\nDOMAIN,direct.invalid,DIRECT"}
        await db.start()
        guard db.online else {throw Issue(db.message ?? "start failed")}
        func via(_ host:String, scheme:String="http")->String{
            let curl=Process(),pipe=Pipe()
            curl.executableURL=URL(fileURLWithPath:"/usr/bin/curl")
            curl.arguments=["--noproxy","","--max-time","3","--silent","--show-error","--proxy",scheme+"://127.0.0.1:\(port)","http://"+host+"/"]
            curl.standardOutput=pipe
            try! curl.run();curl.waitUntilExit()
            return String(decoding:pipe.fileHandleForReading.readDataToEndOfFile(),as:UTF8.self)
        }
        let first=via("jieflow.invalid")
        guard first=="A" else {throw Issue("Unexpected proxy A: "+first)}
        await db.choose("节点 B")
        precondition(via("jieflow.invalid")=="B")
        precondition(via("jieflow.invalid",scheme:"socks5h")=="B")
        precondition(via("block.invalid").isEmpty)
        precondition(via("127.0.0.1:"+p1)=="A")
        try await Task.sleep(nanoseconds:1_200_000_000)
        precondition(db.rx>0 && db.tx>0)
        print("PASS HTTP/SOCKS5 forwarding, live switch, REJECT, loopback DIRECT, counters")
        db.disconnect()
        let open=try listening(port)
        precondition(!open && !db.online && !db.proxy.pending)
        let probe=try Engine(root:work,executable:db.executable,data:raw,policy:Policy())
        defer{probe.stop()}
        let nodes=try await probe.ready()
        let key=nodes[0].name.addingPercentEncoding(withAllowedCharacters:.alphanumerics)!
        let health=try await probe.request("providers/proxies/pool/"+key+"/healthcheck?url=http%3A%2F%2Fjieflow.invalid%2F&timeout=3000")
        precondition(health["delay"] != nil)
        let config=try await probe.request("configs")
        precondition(config["allow-lan"] as? Bool==false)
        print("PASS latency API, loopback only, clean stop")
        var extra=Policy()
        extra.hosts="dev.example.com 127.0.0.1"
        extra.dns="https://127.0.0.1/dns-query"
        extra.custom="DOMAIN,one.invalid,AUTO\nDST-PORT,9099,FALLBACK\nNETWORK,UDP,BALANCE\nPROCESS-NAME,My Test Service,PROXY"
        let groups=try Engine(root:work,executable:db.executable,data:raw,policy:extra)
        defer {groups.stop()}
        _=try await groups.ready()
        let lookup=try await groups.request("proxies")
        guard let entries=lookup["proxies"] as? Object,["AUTO","FALLBACK","BALANCE"].allSatisfy({entries[$0] != nil}) else {throw Issue("missing strategy")}
        print("PASS configured advanced policy groups, process rules, DNS and Hosts")
        db.delete(db.selected!.id)
        precondition(db.selected==nil)
        let surge="""
        [Proxy]
        A.1 = http, 127.0.0.1, \(p1)
        节点 B = http, 127.0.0.1, \(p2)
        [Proxy Group]
        浏览 = select, A.1, 节点 B
        入口 = select, 浏览, DIRECT
        [Ruleset Example]
        DOMAIN,override.invalid
        [Rule]
        RULE-SET,Example,A.1
        DOMAIN,always-b.invalid,节点 B
        FINAL,入口
        [Host]
        test.internal = 127.0.0.1
        """
        db.update{$0.policy=Policy()}
        await db.load(label:"高级测试",address:nil,raw:Data(surge.utf8))
        guard let selected=db.selected,selected.label=="高级测试" else {throw Issue(db.message ?? "import error")}
        let plan=try selected.compile(db.db.policy)
        guard plan.final=="入口",plan.hosts["test.internal"]=="127.0.0.1" else {throw Issue("compile error")}
        do{
            var cycle=selected
            cycle.routing="[Proxy Group]\nA = select,B\nB = select,A"
            _=try cycle.compile(db.db.policy);fatalError("cycle accepted")
        }catch is Issue{}
        try db.saveOverlay(text:"#!name=覆盖\n[Rule]\nDOMAIN,override.invalid,节点 B\n[Host]\ntest.internal = 127.0.0.2")
        await db.start()
        guard db.online else {throw Issue(db.message ?? "start error")}
        guard via("jieflow.invalid")=="A",via("always-b.invalid")=="B",via("override.invalid")=="A" else {throw Issue("bad named route")}
        await db.chooseGroup("浏览","节点 B")
        guard via("jieflow.invalid")=="B" else {throw Issue("switch failed")}
        try await Task.sleep(nanoseconds:500_000_000)
        print("Rules:",db.ruleStats.count,"Group:",db.groupStatus["入口"] ?? "-")
        db.disconnect()
        guard db.changeProfile({$0.modules?[0].enabled=true}) else {throw Issue(db.message ?? "overlay")}
        let mapped=try db.selected!.compile(db.db.policy)
        guard mapped.hosts["test.internal"]=="127.0.0.2" else {throw Issue("host priority")}
        await db.start()
        guard db.online,via("override.invalid")=="B",via("jieflow.invalid")=="B" else {throw Issue(db.message ?? "module or restore failed")}
        db.disconnect()
        db.createLocal()
        await db.start()
        guard db.online,via("127.0.0.1:"+p1)=="A" else {throw Issue(db.message ?? "direct only")}
        db.disconnect()
        print("PASS nested select, named nodes, inline set, FINAL, live selection and restart, module precedence, loop prevention, direct-only")

    }
}
