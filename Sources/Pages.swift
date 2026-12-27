import SwiftUI

struct EmptyState:View {
    @EnvironmentObject var m:Model
    var body:some View{
        VStack(spacing:14){
            Image(systemName:"tray.and.arrow.down").font(.system(size:36,weight:.light)).foregroundStyle(tide)
            Text("还没有订阅").font(.title2.bold())
            Text("导入配置后，可以在这里选择节点。").foregroundStyle(.secondary)
            Button("添加订阅"){m.showImport=true}.buttonStyle(.borderedProminent).controlSize(.large).disabled(m.locked)
        }.frame(maxWidth:.infinity,maxHeight:.infinity)
    }
}
struct ImportSheet:View {
    @EnvironmentObject var m:Model
    @State private var label=""
    @State private var address=""
    @State private var file:URL?
    @State private var fromFile=false
    @State private var keepRoutes=true
    var body:some View {
        VStack(alignment:.leading,spacing:16){
            Text("添加订阅").font(.title2.bold())
            Picker("",selection:$fromFile){Text("订阅链接").tag(false);Text("本地文件").tag(true)}.pickerStyle(.segmented).labelsHidden()
            TextField("名称（选填）",text:$label)
            if fromFile {
                HStack{Text(file?.lastPathComponent ?? "尚未选择文件").lineLimit(1);Spacer()
                    Button("选择文件…"){let panel=NSOpenPanel();panel.canChooseDirectories=false;panel.allowsMultipleSelection=false;if panel.runModal() == .OK {file=panel.url}}
                }
            }else{
                SecureField("https://…   请粘贴订阅地址",text:$address)
            }
            Toggle("同时导入 Surge 策略组、规则和 Hosts",isOn:$keepRoutes)
            Text("Clash / Mihomo 与 SS 仅导入节点。Surge 分流配置只支持部分语法。不会执行外部脚本或安装证书。").fixedSize(horizontal:false,vertical:true).foregroundStyle(.secondary)
            Text("订阅地址和节点信息以文件形式保存在本机当前用户目录，未额外加密。仅导入可信来源。").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            if let msg=m.message {Notice(text:msg)}
            HStack{
                if m.working {ProgressView().controlSize(.small);Text("正在验证节点…")}
                Spacer()
                Button("取消"){m.showImport=false;m.message=nil}.keyboardShortcut(.cancelAction)
                Button("导入"){
                    let link=address.trimmingCharacters(in:.whitespacesAndNewlines)
                    var raw:Data?
                    if fromFile {
                        guard let file, let size=try? file.resourceValues(forKeys:[.fileSizeKey]).fileSize,size<=Input.limit,
                              let data=try? Data(contentsOf:file) else {m.message="无法读取文件或文件大于 8 MB";return}
                        raw=data
                    }
                    m.message=nil
                    Task{await m.load(label:label,address:fromFile ? nil:link,raw:raw,keepRoutes:keepRoutes)}
                }.keyboardShortcut(.defaultAction).disabled(fromFile ? file==nil:address.isEmpty)
            }
        }.disabled(m.working).textFieldStyle(.roundedBorder).controlSize(.large).padding(26).frame(width:475).interactiveDismissDisabled(m.working)
    }
}
struct Nodes:View {
    @EnvironmentObject var m:Model
    @State private var search=""
    @State private var sort=false
    var body:some View{
        if let profile=m.selected {
            if profile.directOnly==true {Text("当前是本机直连配置，没有远程节点。").foregroundStyle(.secondary)}
            let filtered=profile.nodes.filter{search.isEmpty || $0.name.localizedCaseInsensitiveContains(search)}
            let rows=sort ? filtered.sorted{score($0)<score($1)}:filtered
            HStack{
                TextField("搜索节点",text:$search).textFieldStyle(.roundedBorder)
                Toggle("延迟排序",isOn:$sort).toggleStyle(.checkbox)
                Button("批量测速"){ Task{await m.test(rows.map(\.name))} }.disabled(m.working || m.checking || rows.isEmpty)
            }
            HStack{Text(profile.label).fontWeight(.semibold); Text("·  \(rows.count) 个节点").foregroundStyle(.secondary);Spacer();Text("测速目标  www.gstatic.com").font(.caption).foregroundStyle(.secondary)}
            ScrollView{
                LazyVStack(spacing:7){
                    ForEach(rows){node in
                        HStack{
                            Button{Task{await m.choose(node.name)}}label:{
                                HStack(spacing:11){
                                    Image(systemName:node.name==profile.selected ? "checkmark.circle.fill":"circle").font(.title3).foregroundStyle(node.name==profile.selected ? tide:.secondary)
                                    Text(node.name).lineLimit(1)
                                    Spacer()
                                    Text(node.kind).foregroundStyle(.secondary).font(.caption)
                                }.padding(.vertical,12).contentShape(Rectangle())
                            }.buttonStyle(.plain).disabled(m.working)
                            Divider().frame(height:18).padding(.horizontal,6)
                            Button{Task{await m.test([node.name])}}label:{
                                if let n=m.latency[node.name] {Text(n>0 ? "\(n) ms":"超时").foregroundStyle(n>0 ? mint:.orange)}
                                else {Text("测速").foregroundStyle(tide)}
                            }.buttonStyle(.plain).frame(width:70).disabled(m.working || m.checking)
                        }.padding(.horizontal,15).background(node.name==profile.selected ? tide.opacity(0.11) : Color(nsColor:.controlBackgroundColor),in:RoundedRectangle(cornerRadius:10))
                    }
                    if rows.isEmpty {Text("没有匹配的节点").foregroundStyle(.secondary).padding()}
                }
            }
        }else{EmptyState()}
    }
    func score(_ node:Node)->Int{let d=m.latency[node.name] ?? -1;return d>0 ? d:Int.max}
}
struct Subscriptions:View {
    @EnvironmentObject var m:Model
    @State private var removing:Profile?
    var body:some View{
        if m.db.items.isEmpty {EmptyState()}
        else {
            ScrollView{
                VStack(spacing:12){
                    ForEach(m.db.items){p in
                        HStack(spacing:14){
                            Image(systemName:p.source==nil ? "doc.text":"link").font(.title2).foregroundStyle(tide)
                            VStack(alignment:.leading,spacing:6){
                                Text(p.label).font(.headline)
                                Text("\(p.nodes.count) 个节点  ·  \(p.updated.formatted(date:.abbreviated,time:.shortened))").foregroundStyle(.secondary).font(.caption)
                            }
                            Spacer()
                            if p.id==m.db.current{Label("使用中",systemImage:"checkmark").foregroundStyle(tide)}
                            else {Button("使用"){m.use(p.id)}}
                            if let address=p.source{Button("更新"){Task{await m.load(label:p.label,address:address,raw:nil,replace:p)}}}
                            Button{removing=p}label:{Image(systemName:"trash")}.help("删除订阅")
                        }.panel().disabled(m.locked)
                    }
                    if m.locked{Text("请先停止代理并等待测速完成，再修改订阅。").foregroundStyle(.secondary)}
                }
            }.alert("删除这份本地订阅？",isPresented:Binding(get:{removing != nil},set:{if !$0{removing=nil}}),presenting:removing){p in
                Button("删除",role:.destructive){m.delete(p.id)}
                Button("取消",role:.cancel){}
            }
        }
    }
}
struct Rules:View {
    @EnvironmentObject var m:Model
    @State private var draft=Policy()
    @State private var port=""
    @State private var saved=false
    var body:some View{
        ScrollView{VStack(alignment:.leading,spacing:15){
            if m.locked{Text("停止代理并等待测速结束后可编辑。").foregroundStyle(.secondary)}
            VStack(alignment:.leading,spacing:14){
                Picker("分流模式",selection:$draft.mode){
                    ForEach(Mode.allCases,id:\.self){Text($0.rawValue).tag($0)}
                }.pickerStyle(.segmented)
                Toggle("直连 .cn 及常用国内域名",isOn:$draft.localCN).disabled(draft.mode != .rule)
                Picker("默认策略",selection:Binding(get:{draft.selectedStrategy},set:{draft.strategy=$0})){
                    ForEach(Strategy.allCases,id:\.self){Text($0.rawValue).tag($0)}
                }.disabled(draft.mode == .direct)
                Text("局域网优先直连，规则模式依次匹配自定义规则、内置域名和默认策略。自动策略使用 www.gstatic.com 测试可用性。").foregroundStyle(.secondary).font(.callout)
                Divider()
                HStack{
                    Text("本地 HTTP / SOCKS5 端口");Spacer()
                    TextField("17891",text:$port).frame(width:94).textFieldStyle(.roundedBorder)
                }
            }.panel()
            DisclosureGroup("DNS 与本地域名映射"){
                VStack(alignment:.leading,spacing:10){
                    TextField(m.db.enhanced==true ? "代理内核的 HTTPS DNS 地址" : "DNS over HTTPS 地址（留空跟随系统）",text:Binding(get:{draft.dns ?? ""},set:{draft.dns=$0})).textFieldStyle(.roundedBorder)
                    if m.db.enhanced==true {
                        Text("增强模式使用阿里公共 DNS 加密解析节点及默认直连域名。系统 DNS 经隧道发送至 Cloudflare 和 Google。此处仅调整代理内核的目标域名解析。").font(.callout).foregroundStyle(.secondary)
                    }
                    Text("Hosts 每行一条，例如 dev.example.com 127.0.0.1。仅作用于代理内核本地解析。").foregroundStyle(.secondary)
                    TextEditor(text:Binding(get:{draft.hosts ?? ""},set:{draft.hosts=$0})).font(.body.monospaced()).frame(height:80)
                }.padding(.top,10)
            }.panel()
            VStack(alignment:.leading,spacing:10){
                HStack{Text("自定义规则").font(.headline);Spacer()
                    Button("插入示例"){draft.custom+=(draft.custom.isEmpty ? "":"\n")+"DOMAIN-SUFFIX,example.org,DIRECT\nDOMAIN,example.com,PROXY\nDOMAIN,ads.example.net,REJECT"}
                }
                Text("支持 DOMAIN、DOMAIN-SUFFIX、DOMAIN-KEYWORD、IP-CIDR、IP-CIDR6、PROCESS-NAME、DST-PORT、NETWORK。").font(.callout).foregroundStyle(.secondary)
                Text("AUTO 最低延迟    FALLBACK 故障转移    BALANCE 负载均衡").font(.caption).foregroundStyle(.secondary)
                TextEditor(text:$draft.custom).font(.system(size:13,design:.monospaced)).autocorrectionDisabled().frame(minHeight:134).padding(7).overlay(RoundedRectangle(cornerRadius:8).stroke(.quaternary))
                HStack{
                    Text("DIRECT 直连   ·   PROXY 手动节点   ·   REJECT 拒绝").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    if saved {Image(systemName:"checkmark").foregroundStyle(mint)}
                    Button("保存设置"){
                        guard let n=Int(port),(1024...65535).contains(n) else {m.message="端口范围为 1024 至 65535";return}
                        m.message=nil
                        m.update{$0.policy=draft;$0.port=n}
                        saved=m.message==nil
                    }.buttonStyle(.borderedProminent)
                }
            }.panel()
        }.disabled(m.locked)}
        .onAppear{draft=m.db.policy;port=String(m.db.port)}
        .onChange(of:draft.custom){_,_ in saved=false}
        .onChange(of:draft.mode){_,_ in saved=false}
        .onChange(of:draft.localCN){_,_ in saved=false}
        .onChange(of:draft.strategy){_,_ in saved=false}
        .onChange(of:draft.dns){_,_ in saved=false}
        .onChange(of:draft.hosts){_,_ in saved=false}
        .onChange(of:port){_,_ in saved=false}
    }
}
struct Connections:View {
    @EnvironmentObject var m:Model
    @State private var filter=""
    @State private var history=false
    var body:some View{
        let items=history ? m.recent:m.links
        HStack{
            Picker("",selection:$history){Text("活跃连接").tag(false);Text("最近结束").tag(true)}.labelsHidden().pickerStyle(.segmented).frame(width:195)
            Spacer()
            if history {Text("每秒采样，最多 300 条，仅保留在内存").font(.caption).foregroundStyle(.secondary);Button("清空"){m.recent=[]}}
        }
        HStack{TextField("过滤域名或节点",text:$filter).textFieldStyle(.roundedBorder);Text("\(items.count) 条连接").foregroundStyle(.secondary)}
        if items.isEmpty{
            ContentUnavailableView(history ? "没有已结束的记录":m.online ? "暂无活跃连接":"代理尚未启动",systemImage:"waveform.path.ecg",description:Text("仅显示经过 JieFlow 的连接。"))
        }else{
            Table(items.filter{filter.isEmpty || $0.host.localizedCaseInsensitiveContains(filter) || $0.chain.localizedCaseInsensitiveContains(filter)}) {
                TableColumn("目标",value:\.host)
                TableColumn("节点",value:\.chain)
                TableColumn("规则",value:\.rule).width(85)
                TableColumn("流量"){link in Text(countBytes(link.bytes))}.width(84)
                TableColumn(""){link in if !history {Button{Task{await m.close(link.id)}}label:{Image(systemName:"xmark.circle")}.buttonStyle(.plain).help("断开连接")}}.width(25)
            }
        }
    }
}
