import SwiftUI

enum ProtectedEdge {
    static func launch(root:URL, port:Int) throws {
        guard (1024...65535).contains(port),try listening(port) else {throw Issue("该端口没有本机代理监听，请检查 FlClash 或 JieFlow。")}
        let edge=URL(fileURLWithPath:"/Applications/Microsoft Edge.app/Contents/MacOS/Microsoft Edge")
        guard FileManager.default.isExecutableFile(atPath:edge.path) else{throw Issue("未找到 Microsoft Edge")}
        let profile=root.appendingPathComponent("Edge-"+String(port))
        try privateFolder(profile)
        let ext=Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/EdgePrivacy")
        guard FileManager.default.fileExists(atPath:ext.appendingPathComponent("manifest.json").path) else {throw Issue("缺少 Edge 隐私扩展")}
        let p=Process()
        p.executableURL=edge
        p.arguments=["--user-data-dir="+profile.path,"--no-default-browser-check","--no-first-run","--disable-sync",
                     "--disable-background-networking","--disable-quic","--load-extension="+ext.path,
                     "--proxy-server=socks5://127.0.0.1:"+String(port),
                     "--host-resolver-rules=MAP * ~NOTFOUND, EXCLUDE 127.0.0.1",
                     "--new-window","about:blank"]
        p.standardOutput=FileHandle.nullDevice;p.standardError=FileHandle.nullDevice
        try p.run()
    }
}

struct PrivacyView:View {
    @EnvironmentObject var m:Model
    @State private var port="7890"
    @State private var launched=false
    var body:some View {
        ScrollView{
            VStack(alignment:.leading,spacing:16){
                VStack(alignment:.leading,spacing:15) {
                    HStack{
                        Image(systemName:"shield.lefthalf.filled").font(.title).foregroundStyle(tide)
                        Text("Edge 独立窗口").font(.title2.bold())
                        Spacer()
                    }
                    Text("仅在从这里打开的专用 Edge 配置中生效，登录状态与常用浏览器分开。请确认扩展图标显示 ON 后再访问网站。").fixedSize(horizontal:false,vertical:true)
                    HStack{
                        Text("本机 SOCKS5").foregroundStyle(.secondary)
                        Text("127.0.0.1:").monospaced()
                        TextField("端口",text:$port).frame(width:68).textFieldStyle(.roundedBorder)
                        Button("FlClash"){port="7890"}
                        Button("JieFlow"){port=String(m.db.port)}.disabled(!m.online)
                        Spacer()
                        Button("打开 Edge"){
                            do{
                                launched=false
                                try ProtectedEdge.launch(root:m.root,port:Int(port) ?? 0)
                                launched=true;m.message=nil
                            }catch{m.report(error)}
                        }.buttonStyle(.borderedProminent).controlSize(.large)
                    }
                    if launched{Text("已请求启动。请在专用窗口检查扩展状态，启动成功不代表已验证外部 DNS 出口。").font(.callout).foregroundStyle(.secondary)}
                }.panel()
                VStack(alignment:.leading,spacing:12){
                    Label("WebRTC",systemImage:"video").font(.headline)
                    Text("本地扩展通过 Edge 的隐私接口限制非代理 UDP。音视频通话可能受影响。没有申请读取网站或浏览历史的权限。").fixedSize(horizontal:false,vertical:true)
                    Divider()
                    Label("DNS",systemImage:"network").font(.headline)
                    Text("指定 SOCKS5 转交目标域名，限制浏览器本地解析，不设置直连备用。代理本身是否在本机解析、是否按规则直连，仍由代理配置决定。").fixedSize(horizontal:false,vertical:true)
                    Divider()
                    Label("作用范围",systemImage:"info.circle").font(.headline)
                    Text("此窗口使用按端口独立保存的浏览器资料。打开专用窗口不会改动默认 Edge 或 FlClash。增强模式会单独接管系统 DNS。请勿把此功能视为匿名保证。").fixedSize(horizontal:false,vertical:true)
                }.panel()
            }
        }
    }
}
