import SwiftUI

struct DebugPanel:View {
    @ObservedObject var debug:Inspector
    @State private var section=0
    @State private var saved=false
    @State private var search=""
    var body:some View {
        VStack(alignment:.leading,spacing:14){
            HStack{
                Circle().fill(debug.running ? mint:Color.secondary).frame(width:8,height:8)
                Text(debug.busy ? "正在启动…" : debug.running ? debug.origin:"独立调试代理").font(.headline).lineLimit(1)
                Spacer()
                Text("127.0.0.1:"+String(debug.options.localPort)).font(.callout.monospaced()).textSelection(.enabled)
                if debug.running && debug.options.demo {Button("再次发送"){debug.probe()}}
                Button(debug.locked ? "停止调试":(debug.options.demo ? "运行示例":"开始调试")){
                    if debug.locked{debug.stop();section=0}
                    else {debug.begin()}
                }.buttonStyle(.borderedProminent)
            }
            if !debug.message.isEmpty {Text(debug.message).foregroundStyle(.orange)}
            Picker("",selection:$section){
                Text("目标与证书").tag(0)
                Text("URL 改写").tag(1)
                Text("请求脚本").tag(2)
                Text("响应脚本").tag(3)
                Text("记录 (\(debug.records.count))").tag(4)
            }.pickerStyle(.segmented).labelsHidden()
            switch section {
            case 0: target
            case 1: editor($debug.options.rewrite,"正则表达式    替换内容","按顺序匹配完整 URL，首条生效。用 $1 引用捕获组，用 REJECT 拒绝请求。仅允许同源改写。")
            case 2: editor($debug.options.request,"请求阶段","同步 JavaScript。可读取 $request.url、method、headers 和 body。使用 $done({ url, method, headers, body }) 返回修改，或 $done({ reject: true }) 拒绝。")
            case 3: editor($debug.options.response,"响应阶段","可读取 $request 和 $response。用 $done({ status, headers, body }) 返回修改。只处理文本正文，超时会中止请求。")
            default: transactions
            }
        }.frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
        .onChange(of:debug.records.first?.id){_,id in if id != nil && debug.options.demo {section=4}}
        .onChange(of:debug.options){old,new in
            saved=false
            if old.host != new.host || old.port != new.port || old.demo != new.demo || old.https != new.https {debug.confirmed=false}
        }
    }
    var target:some View {
        ScrollView{VStack(alignment:.leading,spacing:14){
            VStack(alignment:.leading,spacing:14){
                Picker("调试目标",selection:$debug.options.demo) {
                    Text("内置 HTTPS 示例").tag(true)
                    Text("自定义服务").tag(false)
                }.pickerStyle(.segmented).disabled(debug.locked)
                if debug.options.demo {
                    Text("本机测试站").font(.title3.bold())
                    Text("点击「运行示例」会向本机测试站发送 HTTPS 请求。默认示例把 /v1/ 改成 /v2/，再用两个脚本修改请求头和响应内容。无需订阅。").fixedSize(horizontal:false,vertical:true)
                }else{
                    HStack{
                        Picker("",selection:$debug.options.https){Text("HTTPS").tag(true);Text("HTTP").tag(false)}.labelsHidden().frame(width:102)
                        TextField("主机名，不含路径",text:$debug.options.host)
                        TextField("目标端口",value:$debug.options.port,format:.number.grouping(.never)).frame(width:74)
                    }.disabled(debug.locked).textFieldStyle(.roundedBorder)
                    Toggle("我有权调试这项服务，并已检查改写规则和脚本",isOn:$debug.confirmed).disabled(debug.locked)
                    Text("将测试客户端的 HTTP 和 HTTPS 代理指向上方本地端口，仅允许当前主机及端口。关闭调试后请移除客户端代理。").foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                }
                HStack{
                    Text("本地端口")
                    TextField("17901",value:$debug.options.localPort,format:.number.grouping(.never)).frame(width:84).textFieldStyle(.roundedBorder).disabled(debug.locked)
                    Spacer()
                    if !debug.locked {saveButton}
                }
            }.panel()
            VStack(alignment:.leading,spacing:10){
                Label("会话证书与隐私",systemImage:"lock.shield").font(.headline)
                Text("HTTPS 会为本次会话签发单独证书，仅在测试客户端中指定。不会改系统钥匙串。使用独立的 HTTP/1.1 连接，不继承概览的代理节点。").fixedSize(horizontal:false,vertical:true)
                if debug.running && (debug.options.https || debug.options.demo),let cert=debug.certificate {
                    Button("在访达显示本次证书"){NSWorkspace.shared.activateFileViewerSelecting([cert])}
                    let pem=cert.path.replacingOccurrences(of:"'",with:"'\\''")
                    let local=String(debug.options.localPort)
                    let command="curl --noproxy '' -x http://127.0.0.1:\(local) --cacert '\(pem)' \(debug.origin)/v1/hello"
                    Text(command).font(.caption.monospaced()).textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
                }
                Text("最多保留 150 条内存记录。请使用测试数据，避免传入真实密钥。单个请求或响应正文上限 1 MiB。").font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            }.panel()
        }}
    }
    var saveButton:some View {Button(saved ? "已保存":"保存配置"){do{try debug.saveSettings();saved=true;debug.message=""}catch{debug.message=error.localizedDescription}}}
    func editor(_ text:Binding<String>,_ title:String,_ subtitle:String)->some View {
        VStack(alignment:.leading,spacing:12){
            Text(title).font(.headline)
            Text(subtitle).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            TextEditor(text:text).font(.system(size:13,design:.monospaced)).autocorrectionDisabled().disabled(debug.locked).padding(7).overlay(RoundedRectangle(cornerRadius:8).stroke(.quaternary))
            HStack{
                if debug.locked {Text("停止调试后可编辑。")}
                else {
                    Button("恢复本页示例"){
                        let d=DebugSettings()
                        text.wrappedValue=section==1 ? d.rewrite : section==2 ? d.request:d.response
                    }
                    Spacer()
                    saveButton
                }
            }
        }.panel()
    }
    var transactions:some View {
        VStack(spacing:10){
            HStack{TextField("搜索 URL 或状态码",text:$search).textFieldStyle(.roundedBorder);Button("清空"){debug.clear()}}
            if debug.records.isEmpty {
                ContentUnavailableView("还没有调试请求",systemImage:"network",description:Text("运行内置示例，或将测试客户端指向本地调试端口。"))
            }else{
                VSplitView{
                    List(debug.records.filter{search.isEmpty || $0.url.localizedCaseInsensitiveContains(search) || String($0.status).contains(search)},selection:$debug.selected){r in
                        HStack{
                            Text(String(r.status)).foregroundStyle(r.status<400 ? mint:Color.orange).bold()
                            Text(r.method).font(.caption.monospaced())
                            Text(r.url).lineLimit(1)
                            Spacer()
                            Text("\(r.duration) ms").foregroundStyle(.secondary)
                        }
                    }.frame(minHeight:75,idealHeight:120,maxHeight:225)
                    ScrollView{
                        Text(debug.current?.details ?? "").font(.system(size:12,design:.monospaced)).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading).padding(12)
                    }.frame(minHeight:150).background(Color(nsColor:.controlBackgroundColor))
                }
            }
        }
    }
}
