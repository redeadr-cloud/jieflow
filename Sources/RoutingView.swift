import SwiftUI

struct RoutingView:View {
    @EnvironmentObject var m:Model
    @State private var tab=0
    @State private var editor=false
    @State private var current:Overlay?
    @State private var isModule=false
    @State private var draft=""
    @State private var url=""
    @State private var fetching=false
    @State private var remove:Overlay?
    @State private var filter=""
    var body:some View{
        if let profile=m.selected {
            Picker("",selection:$tab){
                Text("策略组").tag(0);Text("模块").tag(1);Text("生效规则").tag(2)
            }.pickerStyle(.segmented).labelsHidden()
            ScrollView{
                VStack(alignment:.leading,spacing:12){
                    if let plan=try? profile.compile(m.db.policy){
                        HStack{
                            Text(profile.label).font(.headline)
                            Spacer()
                            Text("默认 · "+plan.final).foregroundStyle(.secondary)
                            Button("编辑配置"){edit(profile,nil,false)}.disabled(m.locked)
                        }
                        if !plan.notices.isEmpty {Text("跳过的配置项："+plan.notices.prefix(6).joined(separator:"、")).foregroundStyle(.orange).font(.caption)}
                        if tab==0 {groupList(profile,plan)}
                        else if tab==1 {modules(profile)}
                        else {rules(plan)}
                    } else {
                        Text("配置存在冲突，请关闭模块或检查策略名称。")
                        Button("编辑配置"){edit(profile,nil,false)}
                        modules(profile)
                    }
                }
            }
            .sheet(isPresented:$editor){editSheet}
            .alert("移除模块？",isPresented:Binding(get:{remove != nil},set:{if !$0{remove=nil}}),presenting:remove){module in
                Button("移除",role:.destructive){m.changeProfile{$0.modules?.removeAll{$0.id==module.id}}}
                Button("取消",role:.cancel){}
            }
        }else{
            VStack(spacing:15){
                Image(systemName:"square.stack.3d.up").font(.largeTitle).foregroundStyle(tide)
                Text("选择一份配置").font(.title2.bold())
                Text("导入含策略组的 .conf 文件，或创建仅使用 DIRECT 和 REJECT 的本地配置。").foregroundStyle(.secondary)
                HStack {
                    Button("本机直连"){m.createLocal()}
                    Button("导入配置"){m.showImport=true}.buttonStyle(.borderedProminent)
                }.disabled(m.locked)
            }.frame(maxWidth:.infinity,maxHeight:.infinity)
        }
    }
    @ViewBuilder func groupList(_ profile:Profile,_ plan:CompiledRoutes)->some View {
        if plan.specs.isEmpty {
            VStack(alignment:.leading,spacing:12) {
                Text("尚无自定义策略组").font(.headline)
                Text("在「编辑配置」中添加 [Proxy Group]。支持 select、url-test、fallback、load-balance 和组间嵌套。").fixedSize(horizontal:false,vertical:true)
                if profile.directOnly != true {
                    Button("创建手动选择组"){
                        m.changeProfile{p in p.routing="[Proxy Group]\n手动选择 = select, include-all-proxies=true\n"+(p.routing ?? "[Rule]\nFINAL,手动选择")}
                    }.disabled(m.locked)
                }
            }.panel()
        }
        ForEach(plan.specs){group in
            VStack(alignment:.leading,spacing:10) {
                HStack{Text(group.name).font(.headline);Spacer();Text(group.kind).font(.caption.monospaced()).foregroundStyle(.secondary)}
                if group.kind=="select" {
                    let member=m.groupStatus[group.name] ?? profile.choices?[group.name] ?? ""
                    Picker("当前选择",selection:Binding(get:{group.members.contains(member) ? member:group.members[0]},set:{new in Task{await m.chooseGroup(group.name,new)}})){
                        ForEach(group.members,id:\.self){Text($0).tag($0)}
                    }.disabled(m.working)
                }else{
                    Text(m.groupStatus[group.name] ?? "启动后按策略选择").foregroundStyle(.secondary)
                }
                Text(group.members.joined(separator:"  ·  ")).lineLimit(3).font(.callout).foregroundStyle(.secondary)
            }.panel()
        }
        Text("切换只影响新连接。策略组需要在规则或 FINAL 中引用才能生效。").foregroundStyle(.secondary)
    }
    @ViewBuilder func modules(_ p:Profile)->some View{
        HStack{
            Text("靠前的模块优先，覆盖当前订阅的规则和 Hosts。").foregroundStyle(.secondary)
            Spacer()
            Button("添加模块"){edit(p,nil,true)}.buttonStyle(.borderedProminent).disabled(m.locked)
        }
        ForEach(Array((p.modules ?? []).enumerated()),id:\.element.id){i,mod in
            HStack{
                Toggle("",isOn:Binding(get:{mod.enabled},set:{v in m.changeProfile{$0.modules?[i].enabled=v}})).labelsHidden().toggleStyle(.switch)
                Text(mod.name).fontWeight(.medium)
                Spacer()
                Button{m.changeProfile{$0.modules?.swapAt(i,i-1)}}label:{Image(systemName:"arrow.up")}.disabled(i==0)
                Button("编辑"){edit(p,mod,true)}
                Button{remove=mod}label:{Image(systemName:"trash")}
            }.panel().disabled(m.locked)
        }
        Text("支持本地 .sgmodule 与 HTTPS 导入。新模块默认关闭，下载后请核对内容。远程脚本、证书和其他不支持的配置不会执行。").font(.callout).foregroundStyle(.secondary)
    }
    @ViewBuilder func rules(_ plan:CompiledRoutes)->some View{
        TextField("搜索规则或策略",text:$filter).textFieldStyle(.roundedBorder)
        Text("从上至下匹配 · "+String(plan.rules.count)+" 条。运行时每 4 秒刷新命中次数。").font(.callout).foregroundStyle(.secondary)
        let labels=plan.labels
        LazyVStack(spacing:0) {
            ForEach(Array(plan.rules.enumerated()),id:\.offset){idx,row in
                let fields=row.components(separatedBy:",")
                let summary=fields.map{labels[$0] ?? ($0==Policy.outbound ? "PROXY":$0)}.joined(separator:"  ")
                if filter.isEmpty || summary.localizedCaseInsensitiveContains(filter) {
                    HStack{
                        Text(String(idx+1)).foregroundStyle(.secondary).frame(width:38)
                        Text(summary).textSelection(.enabled)
                        Spacer()
                        if m.online && idx<m.ruleStats.count {Text("\(m.ruleStats[idx].count) 次").foregroundStyle(.secondary)}
                    }.font(.system(size:12,design:.monospaced)).padding(.vertical,8)
                    Divider()
                }
            }
        }
    }
    func edit(_ p:Profile,_ overlay:Overlay?,_ module:Bool) {
        m.message=nil;current=overlay;isModule=module;url=overlay?.url ?? ""
        draft=module ? (overlay?.text ?? "#!name=本地规则\n[Rule]\nDOMAIN,ads.example.org,REJECT") : (p.routing ?? "[Rule]\nFINAL,PROXY")
        editor=true
    }
    var editSheet:some View{
        VStack(alignment:.leading,spacing:12){
            Text(isModule ? "模块内容":"当前配置的分流部分").font(.title2.bold())
            if isModule {
                HStack{
                    SecureField("可选 · HTTPS 模块地址",text:$url)
                    Button("下载预览"){
                        fetching=true
                        Task {
                            defer{fetching=false}
                            do{
                                let data=try await Input.download(url.trim)
                                guard let text=String(data:data,encoding:.utf8) else {throw Issue("请输入 UTF-8 文本")}
                                _=try RouteFile(text,module:true)
                                draft=text;m.message=nil
                            }catch{m.report(error)}
                        }
                    }.disabled(url.isEmpty)
                    Button("选择文件"){
                        let panel=NSOpenPanel()
                        if panel.runModal() == .OK,let file=panel.url {
                            do{
                                guard let size=try file.resourceValues(forKeys:[.fileSizeKey]).fileSize,size<=2097152 else {throw Issue("模块大小上限 2 MiB")}
                                draft=try String(contentsOf:file,encoding:.utf8);url=""
                            }catch{m.report(error)}
                        }
                    }
                }
            }
            Text(isModule ? "支持 [Rule]、[Host]、[Ruleset 名称] 和 encrypted-dns-server。":"支持 [Proxy Group]、[Rule]、[Host]、内联规则集。节点请在订阅中导入。刷新远程订阅可能覆盖此处的改动，建议把个人覆盖项保存为模块。").foregroundStyle(.secondary)
            TextEditor(text:$draft).font(.body.monospaced()).autocorrectionDisabled().frame(minHeight:270)
            if let msg=m.message {Text(msg).foregroundStyle(.orange)}
            HStack{
                Spacer()
                Button("取消"){editor=false;m.message=nil}.keyboardShortcut(.cancelAction)
                Button("校验并保存"){
                    do{
                        m.message=nil
                        if isModule {try m.saveOverlay(text:draft,url:url.trim.isEmpty ? nil:url.trim,replacing:current)}
                        else {m.changeProfile{$0.routing=draft}}
                        if m.message==nil {editor=false}
                    }catch{m.report(error)}
                }.buttonStyle(.borderedProminent)
            }
        }.disabled(fetching).padding(24).frame(width:630).interactiveDismissDisabled(fetching)
    }
}
