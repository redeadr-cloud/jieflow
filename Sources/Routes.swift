import Foundation

struct Overlay: Codable, Identifiable, Equatable {
    var id=UUID()
    var name:String
    var text:String
    var enabled=false
    var url:String?
    var modified=Date()
}
struct GroupSpec:Identifiable {
    var id:String {name}
    let name:String
    let kind:String
    let members:[String]
    let interval:Int
    let tolerance:Int
}
struct RouteFile {
    struct Line {
        var section:String
        var text:String
        var number:Int
        var origin:String
        func error(_ note:String)->Issue {Issue("\(origin) 第 \(number) 行 · "+note)}
        func pair()throws->(String,String){
            let parts=text.split(separator:"=",maxSplits:1,omittingEmptySubsequences:false).map{String($0).trim}
            guard parts.count==2,!parts[0].isEmpty,!parts[1].isEmpty else {throw error("需要名称和值，用 = 分隔")}
            return (parts[0],parts[1])
        }
    }
    var name:String?
    var lines=[Line]()
    var notes=[String]()
    static func profile(_ data:Data)->String? {
        guard let s=String(data:data,encoding:.utf8),s.localizedCaseInsensitiveContains("[Proxy]") else{return nil}
        var keep=false
        var result=[String]()
        for raw in s.components(separatedBy:.newlines) {
            let t=raw.trim
            if t.hasPrefix("[") && t.hasSuffix("]") {
                let key=t.lowercased()
                keep=["[proxy group]","[rule]","[host]","[general]"].contains(key) || key.hasPrefix("[ruleset ")
                if !keep && key != "[proxy]" {result.append("#!ignored="+String(t.prefix(45)))}
            }
            result.append(keep ? raw:"")
        }
        return result.allSatisfy{$0.isEmpty} ? nil:result.joined(separator:"\n")
    }
    init(_ text:String,origin:String="配置",module:Bool=false)throws {
        guard text.utf8.count<=2_097_152 else {throw Issue("分流配置不能超过 2 MiB")}
        var section=""
        for (idx,raw) in text.components(separatedBy:.newlines).enumerated(){
            let t=raw.trim
            if t.hasPrefix("#!name="){name=String(t.dropFirst(7)).trim}
            if t.hasPrefix("#!ignored="){notes.append(String(t.dropFirst(10)))}
            if t.isEmpty || t.hasPrefix("#") || t.hasPrefix("//") || t.hasPrefix(";"){continue}
            if t.hasPrefix("[") && t.hasSuffix("]"){
                section=String(t.dropFirst().dropLast()).trim.lowercased()
                if module && ["proxy","proxy group"].contains(section){throw Issue("模块不能定义节点或策略组")}
                if !["proxy group","rule","host","general"].contains(section) && !section.hasPrefix("ruleset "){notes.append(String(t.prefix(45)))}
                continue
            }
            guard !section.isEmpty else {throw Issue("\(origin) 第 \(idx+1) 行缺少分节标题")}
            if section=="general" && t.lowercased().split(separator:"=",maxSplits:1).first.map({String($0).trim}) != "encrypted-dns-server" {
                if !notes.contains("其他 General 参数"){notes.append("其他 General 参数")}
                continue
            }
            if ["proxy group","rule","host","general"].contains(section) || section.hasPrefix("ruleset ") {
                lines.append(Line(section:section,text:t,number:idx+1,origin:origin))
            }
        }
        if module && lines.isEmpty {throw Issue("未找到可启用的规则、Host、Ruleset 或加密 DNS。不会执行外部脚本或证书配置。")}
    }
}
extension String {
    var trim:String {trimmingCharacters(in:.whitespacesAndNewlines)}
}
struct CompiledRoutes {
    var rules:[String]
    var groups=[Object]()
    var hosts=[String:String]()
    var dns:String?
    var specs=[GroupSpec]()
    var keys=[String:String]()
    var notices=[String]()
    var labels:[String:String] {Dictionary(uniqueKeysWithValues:keys.map{($1,$0)})}
    var final:String {let k=String(rules.last?.split(separator:",").last ?? "");return labels[k] ?? (k==Policy.outbound ? "PROXY":k)}
    init(policy:Policy,profile:Profile,modules:[Overlay])throws{
        let source=try RouteFile(profile.routing ?? "")
        let overlays=try modules.filter(\.enabled).map{try RouteFile($0.text,origin:$0.name,module:true)}
        let files=overlays+[source]
        notices=files.flatMap(\.notes)
        let base=try policy.rules()
        self.rules=base
        self.hosts=try policy.hostMap()
        self.dns=policy.dns
        let names=Set(profile.nodes.map(\.name))
        var declared=Set<String>()
        var sets=[String:[RouteFile.Line]]()
        for f in files.reversed() {
            for line in f.lines {
                switch line.section {
                case "host":
                    let (k,v)=try line.pair()
                    var p=Policy();p.hosts=k+" "+v
                    guard let map=try? p.hostMap(), !map.isEmpty else {throw line.error("Host 只支持精确域名和 IP 地址")}
                    hosts.merge(map){_,new in new}
                case "general":
                    let (_,v)=try line.pair()
                    guard v.hasPrefix("https://"),!v.contains(","),!v.contains(" "),let u=URL(string:v),u.host != nil,u.user==nil,u.password==nil,u.fragment==nil else {throw line.error("只支持单个 HTTPS DNS 地址")}
                    dns=v
                case "proxy group":
                    let (name,v)=try line.pair()
                    guard !names.contains(name),!["DIRECT","REJECT","GLOBAL","JIEFLOW-OUT"].contains(name),declared.insert(name).inserted else {throw line.error("策略组重名或使用了保留名称")}
                    let parts=v.components(separatedBy:",").map{$0.trim}
                    let kind=parts[0].lowercased()
                    guard ["select","url-test","fallback","load-balance"].contains(kind) else {throw line.error("暂不支持这种策略组类型")}
                    var members=[String](),interval=300,tolerance=50
                    for val in parts.dropFirst() {
                        let x=val.split(separator:"=",maxSplits:1).map{String($0).trim}
                        if x.count==2 {
                            switch x[0].lowercased(){
                            case "interval": interval=max(30,min(86400,Int(x[1]) ?? 300))
                            case "tolerance": tolerance=max(0,min(60000,Int(x[1]) ?? 50))
                            case "include-all-proxies" where x[1].lowercased()=="true": members+=profile.nodes.map(\.name)
                            case "url","timeout","hidden","icon-url","no-alert","evaluate-before-use":notices.append("策略组参数 "+x[0])
                            default: throw line.error("暂不支持这个策略组参数")
                            }
                        }else if !val.isEmpty {members.append(val)}
                    }
                    var unique=Set<String>()
                    members=members.filter{unique.insert($0).inserted}
                    guard !members.isEmpty,specs.count<128,members.count<=2048 else {throw line.error("组内没有成员或超过数量限制")}
                    keys[name]="FB-G"+String(specs.count)
                    specs.append(GroupSpec(name:name,kind:kind,members:members,interval:interval,tolerance:tolerance))
                default:
                    if line.section.hasPrefix("ruleset ") {sets[String(line.section.dropFirst(8)).trim,default:[]].append(line)}
                }
            }
        }
        var nodeAliases=[String:String]()
        var refs=keys
        var groupRows=[Object]()
        func target(_ name:String)throws->String {
            if let key=refs[name]{return key}
            if names.contains(name) {
                let alias="FB-N"+String(nodeAliases.count)
                nodeAliases[name]=alias;refs[name]=alias
                return alias
            }
            if ["DIRECT","REJECT","AUTO","FALLBACK","BALANCE"].contains(name){return name}
            if name=="PROXY"{return Policy.outbound}
            throw Issue("目标不存在，请检查节点或策略组名称。")
        }
        var links=[String:[String]]()
        for spec in specs {
            links[spec.name]=spec.members.filter{declared.contains($0)}
            let members:[String]
            do {members=try spec.members.map(target)} catch {throw Issue("策略组「\(spec.name)」引用了不存在的成员。")}
            var group:Object=["name":keys[spec.name]!,"type":spec.kind,"proxies":members]
            if spec.kind != "select" {
                group["url"]="https://www.gstatic.com/generate_204";group["interval"]=spec.interval;group["lazy"]=true
                if spec.kind=="url-test"{group["tolerance"]=spec.tolerance}
                if spec.kind=="load-balance"{group["strategy"]="consistent-hashing"}
            }
            groupRows.append(group)
        }
        var stack=Set<String>(),done=Set<String>()
        func check(_ name:String)throws{
            if done.contains(name){return}
            guard stack.insert(name).inserted else {throw Issue("策略组存在循环引用，请检查「\(name)」。")}
            for child in links[name] ?? [] {try check(child)}
            stack.remove(name);done.insert(name)
        }
        for name in declared {try check(name)}
        var imported=[String](),last:String?
        func resolve(_ name:String,_ line:RouteFile.Line)throws->String{
            do{return try target(name)}catch{throw line.error("目标策略或节点不存在")}
        }
        func rule(_ line:RouteFile.Line,_ raw:[String],_ action:String)throws->String {
            var type=raw.first?.uppercased() ?? ""
            let value=raw.count>1 ? raw[1]:""
            if type=="DEST-PORT" {type="DST-PORT"}
            if type=="PROTOCOL" && ["TCP","UDP"].contains(value.uppercased()){type="NETWORK"}
            guard ["DOMAIN","DOMAIN-SUFFIX","DOMAIN-KEYWORD","IP-CIDR","IP-CIDR6","PROCESS-NAME","PROCESS-PATH","DST-PORT","SRC-PORT","SRC-IP-CIDR","NETWORK"].contains(type), !value.isEmpty,!value.contains(",") else {throw line.error("不支持的规则或匹配条件")}
            let extra=raw.dropFirst(2)
            guard extra.isEmpty || (extra.count==1 && extra.first=="no-resolve" && type.contains("CIDR")) else {throw line.error("不支持的规则参数")}
            return ([type,type=="NETWORK" ? value.uppercased():value,action]+extra).joined(separator:",")
        }
        for (index,f) in files.enumerated() {
            for line in f.lines where line.section=="rule" {
                let p=line.text.components(separatedBy:",").map{$0.trim}
                if p[0].uppercased()=="FINAL" {
                    guard index==files.count-1,p.count==2,last==nil else {throw line.error("FINAL 只能在主配置末尾使用一次")}
                    last=try resolve(p[1],line);continue
                }
                guard p.count>=3,last==nil else {throw line.error("规则格式错误或位于 FINAL 后面")}
                let key=try resolve(p[2],line)
                if p[0].uppercased()=="RULE-SET" {
                    guard p.count==3,let items=sets[p[1].lowercased()],imported.count+items.count<50000 else {throw line.error("请提供对应的内联 Ruleset。远程列表不会自动加载。")}
                    for item in items {imported.append(try rule(item,item.text.components(separatedBy:",").map{$0.trim},key))}
                }else{imported.append(try rule(line,Array(p.prefix(2))+p.dropFirst(3),key))}
            }
        }
        if policy.mode == .rule {
            let prefixCount=base.prefix(while:{$0.hasSuffix(",DIRECT,no-resolve") || $0=="DOMAIN,localhost,DIRECT" || $0=="DOMAIN-SUFFIX,local,DIRECT"}).count
            rules.insert(contentsOf:imported,at:prefixCount)
            if let last {rules[rules.count-1]="MATCH,"+last}
        }
        if profile.directOnly==true {
            guard policy.mode != .proxy else {throw Issue("直连配置不能使用全局代理，请选择规则或全部直连。")}
            if last==nil && rules.last=="MATCH,JIEFLOW-OUT" {rules[rules.count-1]="MATCH,DIRECT"}
            if rules.contains(where:{r in r.split(separator:",").contains(where:{["JIEFLOW-OUT","AUTO","FALLBACK","BALANCE"].contains($0)})}) {
                throw Issue("直连配置没有代理节点，请移除代理策略。")
            }
        }
        let extra=groupRows.flatMap{($0["proxies"] as? [String]) ?? []}
        groups=policy.groups(rules:rules+extra)
        for (node,alias) in nodeAliases {
            // Escape provider names as literal Go regular expressions.
            let escaped=node.map{ "\\.+*?()|[]{}^$".contains($0) ? "\\"+String($0):String($0) }.joined()
            groups.append(["name":alias,"type":"select","use":["pool"],"filter":"^"+escaped+"$"])
        }
        groups+=groupRows; keys=refs
        notices=Array(Set(notices)).sorted()
    }
}

struct RuleStat:Identifiable {
    let id:Int, title:String, target:String, count:Int
    init(_ item:Object, index:Int,labels:[String:String]) {
        id=index
        title=[item["type"],item["payload"]].compactMap{$0 as? String}.joined(separator:"  ")
        let key=item["proxy"] as? String ?? ""
        target=labels[key] ?? (key==Policy.outbound ? "PROXY":key)
        count=(item["extra"] as? Object)?["hitCount"] as? Int ?? 0
    }
}
extension Engine {
    func assign(_ group:String,member:String,plan:CompiledRoutes)async throws {
        guard let key=plan.keys[group],let spec=plan.specs.first(where:{$0.name==group}),spec.kind=="select",spec.members.contains(member) else {throw Issue("没有可用的策略组成员")}
        let value=plan.keys[member] ?? (member=="PROXY" ? Policy.outbound:member)
        _=try await request("proxies/"+key,"PUT",["name":value])
    }
}

@MainActor extension Model {
    func createLocal(){
        guard !locked else{return}
        let p=Profile(label:"本机直连",content:Data(),nodes:[],selected:"DIRECT",routing:"[Rule]\nFINAL,DIRECT",directOnly:true)
        update{$0.items.append(p);$0.current=p.id}
        page = .routing
    }
    @discardableResult func changeProfile(_ edit:(inout Profile)->Void)->Bool {
        guard !locked,let idx=db.items.firstIndex(where:{$0.id==db.current}) else{return false}
        var next=db
        edit(&next.items[idx])
        do{
            _=try next.items[idx].compile(next.policy)
            try persist(next);message=nil;return true
        }catch{report(error);return false}
    }
    func chooseGroup(_ name:String,_ member:String)async {
        guard !working,let idx=db.items.firstIndex(where:{$0.id==db.current}) else{return}
        working=true;defer{working=false}
        do{
            var next=db
            let plan=try next.items[idx].compile(next.policy)
            try await engine?.assign(name,member:member,plan:plan)
            var choices=next.items[idx].choices ?? [:];choices[name]=member
            next.items[idx].choices=choices
            try persist(next)
            groupStatus[name]=member;message=nil
        }catch {report(error)}
    }
    func saveOverlay(text:String,url:String?=nil,replacing:Overlay?=nil)throws {
        let parsed=try RouteFile(text,origin:"模块",module:true)
        var module=Overlay(name:parsed.name ?? replacing?.name ?? "本地模块",text:text,url:url)
        if let old=replacing {module.id=old.id;module.enabled=old.enabled}
        _=changeProfile { p in
            var list=p.modules ?? []
            if let i=list.firstIndex(where:{$0.id==module.id}) {list[i]=module}
            else {list.append(module)}
            p.modules=list
        }
    }
    func refreshInfo(_ core:Engine)async{
        guard let plan=livePlan else{return}
        let labels=plan.labels
        if !plan.specs.isEmpty,let all=try? await core.request("proxies")["proxies"] as? Object,engine===core {
            var states=[String:String]()
            for spec in plan.specs {
                if let key=plan.keys[spec.name],let group=all[key] as? Object,let now=group["now"] as? String {
                    states[spec.name]=labels[now] ?? now
                }
            }
            groupStatus=states
        }
        if let rows=try? await core.request("rules")["rules"] as? [Object],engine===core {
            ruleStats=rows.enumerated().map{RuleStat($0.element,index:$0.offset,labels:labels)}
        }
    }
}
