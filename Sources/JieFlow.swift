import SwiftUI

let tide=Color(red:0.12,green:0.46,blue:0.93)
let mint=Color(red:0.03,green:0.66,blue:0.53)
func countBytes(_ n: Int64)->String {
    if n < 1024 {return "\(n) B"}
    return ByteCountFormatter.string(fromByteCount:n,countStyle:.binary)
}
@MainActor class Delegate:NSObject,NSApplicationDelegate {
    var model:Model?
    func applicationShouldTerminate(_ sender:NSApplication)->NSApplication.TerminateReply {
        if model?.quit()==false {
            let alert=NSAlert()
            alert.messageText="请先还原系统代理"
            alert.informativeText="网络设置未能还原，JieFlow 将继续运行。请在概览中重试。"
            alert.runModal()
            return .terminateCancel
        }
        return .terminateNow
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender:NSApplication)->Bool {false}
}
@main struct JieFlow:App {
    @NSApplicationDelegateAdaptor(Delegate.self) var delegate
    @StateObject var model=Model()
    @Environment(\.openWindow) var openWindow
    var body: some Scene {
        Window("界流 · JieFlow",id:"main") {
            Dashboard().environmentObject(model).onAppear{delegate.model=model}
        }
        .defaultSize(width:920,height:645)
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(replacing:.newItem){Button("添加订阅…"){bringBack();model.showImport=true}.keyboardShortcut("n").disabled(model.locked)}
        }
        MenuBarExtra("JieFlow",systemImage:model.online ? "waveform.circle.fill":"waveform.circle"){
            Text(model.online ? "已启动 · \(model.db.policy.mode.rawValue)" : model.status)
            if let p=model.selected {
                Text(p.selected)
                Button(model.sessionActive ? "停止代理":"启动代理"){
                    if model.sessionActive {model.disconnect()} else {Task{await model.start();if model.message != nil || model.confirmTunnel {bringBack()}}}
                }.disabled(model.working || model.checking)
                Menu("选择节点"){
                    ForEach(p.nodes){node in Button((node.name==p.selected ? "✓  ":"")+node.name){Task{await model.choose(node.name)}}}
                }
            }
            Divider()
            Button("Edge 隐私"){model.page = .privacy;bringBack()}
            Button("打开 JieFlow"){bringBack()}
            Button("退出 JieFlow"){NSApp.terminate(nil)}.keyboardShortcut("q")
        }
    }
    func bringBack(){openWindow(id:"main");NSApp.activate(ignoringOtherApps:true)}
}
extension View {
    func panel()->some View {
        padding(18).frame(maxWidth:.infinity,alignment:.leading)
            .background(Color(nsColor:.controlBackgroundColor),in:RoundedRectangle(cornerRadius:15))
            .overlay(RoundedRectangle(cornerRadius:15).stroke(.primary.opacity(0.075)))
    }
}
struct Dashboard:View {
    @EnvironmentObject var m:Model
    var body:some View {
        HStack(spacing:0){
            VStack(alignment:.leading,spacing:6){
                HStack(spacing:9){
                    Image(systemName:"waveform").font(.system(size:18,weight:.bold)).foregroundStyle(.white)
                        .frame(width:32,height:32).background(tide.gradient,in:RoundedRectangle(cornerRadius:10))
                    Text("界流 JieFlow").font(.system(size:20,weight:.bold,design:.rounded))
                }.padding(.bottom,26).padding(.leading,8)
                ForEach(Page.allCases){p in
                    Button{m.page=p}label:{
                        HStack(spacing:11){
                            Image(systemName:p.icon).frame(width:21)
                            Text(p.rawValue).fontWeight(.medium)
                            Spacer()
                            if p == .proxies,let item=m.selected{Text("\(item.nodes.count)").font(.caption.monospacedDigit())}
                        }.padding(.horizontal,13).frame(height:38).foregroundStyle(m.page==p ? tide:Color.primary.opacity(0.78))
                        .background(m.page==p ? tide.opacity(0.12):.clear,in:RoundedRectangle(cornerRadius:10))
                        .contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
                Spacer()
                if m.working || m.checking {HStack{ProgressView().controlSize(.small);Text(m.checking ? "正在测速":"正在处理").font(.caption)}.padding(8)}
                Divider()
                HStack{Circle().fill(m.online ? mint:.secondary).frame(width:7,height:7);Text(m.status).font(.callout.weight(.medium))}.padding(.top,10)
                Text("127.0.0.1 · \(String(m.db.port))").font(.system(size:11,design:.monospaced)).foregroundStyle(.secondary).textSelection(.enabled)
            }.padding(.horizontal,16).padding(.top,49).padding(.bottom,24).frame(width:180).background(.regularMaterial)
            Divider()
            VStack(spacing:18){
                HStack{
                    Text(m.page.rawValue).font(.system(size:24,weight:.bold))
                    Spacer()
                    if m.page != .privacy && m.page != .inspector && (m.page != .home || m.selected != nil) {
                        Button{m.showImport=true}label:{Label("添加订阅",systemImage:"plus")}.disabled(m.locked)
                    }
                }
                if m.needsRestore {
                    HStack {Text("上次的代理设置尚未还原"); Spacer();Button("还原系统代理"){m.disconnect()}}.foregroundStyle(.orange)
                }
                if let msg=m.message, !m.showImport{Notice(text:msg)}
                switch m.page {
                case .privacy:PrivacyView()
                case .routing:RoutingView()
                case .inspector:DebugPanel(debug:m.inspector)
                case .home:Overview()
                case .proxies:Nodes()
                case .sources:Subscriptions()
                case .rules:Rules()
                case .connections:Connections()
                }
            }.padding(.horizontal,28).padding(.top,37).padding(.bottom,23).frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.top)
            .background(Color(nsColor:.windowBackgroundColor))
        }.frame(minWidth:824,minHeight:605)
        .tint(tide)
        .alert("启动增强模式？",isPresented:$m.confirmTunnel) {
            Button("取消",role:.cancel){}
            Button("继续"){Task{await m.start(confirmed:true)}}
        }message:{ Text("将临时接管路由和系统 DNS。代理内核中断时保留隧道，点击停止可恢复原网络。退出应用或虚拟网卡消失后保护结束。请先关闭其他 VPN。") }
        .sheet(isPresented:$m.showImport){ImportSheet().environmentObject(m)}
    }
}
struct Notice:View {
    @EnvironmentObject var m:Model
    let text:String
    var body:some View{ HStack{Image(systemName:"exclamationmark.circle");Text(text).fixedSize(horizontal:false,vertical:true);Spacer();Button{m.message=nil}label:{Image(systemName:"xmark")}.buttonStyle(.plain)}.foregroundStyle(.orange).font(.callout) }
}
struct Wave:View {
    var body:some View {
        Canvas{ctx,size in
            for i in 0..<23 {
                let f=Double(i)/22
                var path=Path()
                for x in stride(from:0.0,through:size.width,by:2.0){
                    let u=x/size.width
                    let v=0.55+0.25*cos(5.1*u+f*2.3)+0.12*sin(u*8-f)+0.28*(f-0.5)
                    let point=CGPoint(x:x,y:v*size.height)
                    if x==0 {path.move(to:point)}else{path.addLine(to:point)}
                }
                ctx.stroke(path,with:.linearGradient(Gradient(colors:[.clear,.cyan.opacity(0.65),.white.opacity(0.3)]),startPoint:.zero,endPoint:CGPoint(x:size.width,y:0)),lineWidth:1.1)
            }
        }.allowsHitTesting(false)
    }
}
struct Overview:View {
    @EnvironmentObject var m:Model
    var body:some View {
        ScrollView{
            VStack(spacing:16){
                ZStack(alignment:.leading){
                    LinearGradient(colors:[Color(red:0.055,green:0.16,blue:0.34),m.online ? Color(red:0.02,green:0.49,blue:0.5):Color(red:0.1,green:0.38,blue:0.77)],startPoint:.leading,endPoint:.trailing)
                    Wave().padding(.leading,170)
                    HStack{
                        VStack(alignment:.leading,spacing:10){
                            HStack(spacing:6){
                                Circle().fill(m.online ? .mint : .white.opacity(0.55)).frame(width:7,height:7)
                                Text(m.status)
                                if m.online {Text(m.since,style:.timer).monospacedDigit()}
                            }.foregroundStyle(.white.opacity(0.85)).font(.callout)
                            Text(m.selected == nil ? "添加第一份订阅" : (m.db.policy.mode == .direct ? "全部直连" : m.db.policy.selectedStrategy == .manual ? (m.selected?.selected ?? "未选节点") : m.db.policy.selectedStrategy.rawValue)).font(.system(size:23,weight:.semibold)).lineLimit(1)
                            Text(m.selected == nil ? "支持订阅链接和本地配置文件" : "\(m.selected?.label ?? "")  ·  \(m.db.policy.mode.rawValue)").lineLimit(1).foregroundStyle(.white.opacity(0.8))
                        }
                        Spacer()
                        Button{
                            if m.sessionActive {m.disconnect()} else {Task{await m.start()}}
                        }label:{
                            Label(m.selected==nil ? "添加订阅" : (m.sessionActive ? "停止":"启动"),systemImage:m.selected==nil ? "plus":"power")
                            .font(.headline).padding(.horizontal,19).frame(height:37).background(.white,in:Capsule()).foregroundStyle(Color(red:0.08,green:0.27,blue:0.55))
                        }.buttonStyle(.plain).disabled(m.working || (m.checking && !m.online) || m.needsRestore)
                    }.padding(24).foregroundStyle(.white)
                }.frame(height:144).clipShape(RoundedRectangle(cornerRadius:17))
                if m.selected==nil {
                    Button{m.page = .privacy}label:{HStack{Label("已有 FlClash？使用 Edge 隐私窗口",systemImage:"shield.lefthalf.filled");Spacer();Image(systemName:"chevron.right")}.contentShape(Rectangle())}.buttonStyle(.plain).foregroundStyle(tide).panel()
                }
                HStack{
                    Label("接管方式",systemImage:"network").fontWeight(.medium)
                    Spacer()
                    Picker("",selection:Binding(get:{m.db.enhanced==true ? 2:(m.db.system ? 1:0)},set:{v in m.update{$0.enhanced=v==2;$0.system=v==1}})){
                        Text("系统代理").tag(1);Text("增强模式").tag(2);Text("仅本地端口").tag(0)
                    }.pickerStyle(.segmented).labelsHidden().frame(width:300).disabled(m.locked)
                }.panel()
                if m.db.enhanced==true {
                    VStack(alignment:.leading,spacing:6) {
                        Label(m.dnsHealthy==false ? "DNS 接管异常 · 保护降级" : (m.dnsHealthy==true ? "系统默认 DNS 已接管 · 公网出口未验证" : "系统 DNS 未验证"),systemImage:m.dnsHealthy==false ? "exclamationmark.shield":"shield.lefthalf.filled")
                            .fontWeight(.medium)
                        Text(m.blocking ? "代理已中断。仅仍在隧道内的流量受阻，停止后将恢复原网络。" : "系统级防泄露仍为实验功能。直连规则、IPv6、应用自带 DNS 和系统异常退出需独立验证。")
                            .fixedSize(horizontal:false,vertical:true)
                    }.font(.callout).foregroundStyle(m.blocking || m.dnsHealthy==false ? Color.orange : Color.secondary).panel()
                }
                VStack(spacing:17){
                    HStack {
                        Text("实时流量").font(.headline)
                        Spacer()
                        Text("最近 60 秒").foregroundStyle(.secondary).font(.caption)
                    }
                    HStack {
                        metric("下载",color:tide,n:m.history.last?.0 ?? 0,total:m.rx)
                        Spacer()
                        metric("上传",color:mint,n:m.history.last?.1 ?? 0,total:m.tx)
                        Spacer()
                        Button{m.page = .connections}label:{
                            VStack(alignment:.leading,spacing:5){Label("活跃连接",systemImage:"link").foregroundStyle(.secondary);Text("\(m.links.count)  ›").font(.title2.weight(.medium))}
                        }.buttonStyle(.plain)
                    }
                    TrafficPlot(points:m.history).frame(height:88)
                }.panel()
                HStack {
                    Label("分流模式",systemImage:"arrow.triangle.branch").fontWeight(.medium)
                    Spacer()
                    Picker("",selection:Binding(get:{m.db.policy.mode},set:{value in m.update{$0.policy.mode=value}})){
                        ForEach(Mode.allCases,id:\.self){Text($0.rawValue).tag($0)}
                    }.labelsHidden().disabled(m.locked).frame(width:140)
                    Button("编辑规则"){m.page = .rules}
                }.panel()
            }
        }.scrollIndicators(.hidden)
    }
    func metric(_ title:String,color:Color,n:Double,total:Int64)->some View {
        VStack(alignment:.leading,spacing:5){
            HStack(spacing:5){Circle().fill(color).frame(width:7,height:7);Text(title);Text("· "+countBytes(total)).foregroundStyle(.secondary)}.font(.callout)
            Text(countBytes(Int64(n))+"/s").font(.system(size:21,weight:.semibold,design:.rounded)).monospacedDigit()
        }
    }
}
struct TrafficPlot:View {
    let points:[(Double,Double)]
    var body:some View {
        Canvas{ctx,s in
            for i in 0...4 {
                let y=(s.height-2)*CGFloat(i)/4
                var grid=Path();grid.move(to:CGPoint(x:0,y:y));grid.addLine(to:CGPoint(x:s.width,y:y))
                ctx.stroke(grid,with:.color(.secondary.opacity(0.2)),style:StrokeStyle(lineWidth:0.6,dash:[4,4]))
            }
            let peak=max(1024,points.reduce(0){max($0,$1.0,$1.1)})
            for up in [false,true] {
                var line=Path()
                let ink=up ? mint:tide
                for (i,item) in points.enumerated() {
                    let v=(up ? item.1:item.0)/peak
                    let p=CGPoint(x:Double(i)*s.width/Double(points.count-1),y:(1-0.94*v)*(s.height-2))
                    if i==0 {line.move(to:p)} else {line.addLine(to:p)}
                }
                ctx.stroke(line,with:.color(ink.opacity(0.85)),lineWidth:1.8)
                line.addLine(to:CGPoint(x:s.width,y:s.height));line.addLine(to:CGPoint(x:0,y:s.height));line.closeSubpath()
                ctx.fill(line,with:.linearGradient(Gradient(colors:[ink.opacity(0.24),ink.opacity(0.01)]),startPoint:.zero,endPoint:CGPoint(x:0,y:s.height)))
            }
        }
    }
}
