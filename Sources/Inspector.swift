import SwiftUI

struct DebugSettings:Codable,Equatable {
    var demo=true
    var host="localhost"
    var port=443
    var https=true
    var localPort=17901
    var rewrite="/v1/ /v2/\n/blocked REJECT"
    var request="""
    // 本次请求会在调试记录中显示这个标记
    $done({ headers: { "X-JieFlow": "preview" } });
    """
    var response="""
    if ($response.body) {
      $done({ body: $response.body.replace("original", "changed") });
    } else {
      $done({});
    }
    """
}
struct Transaction:Decodable,Identifiable {
    let id:String,method:String,url:String,status:Int,details:String,duration:Int
}
@MainActor final class Inspector:ObservableObject {
    @Published var options=DebugSettings()
    @Published var running=false
    @Published var busy=false
    @Published var origin=""
    @Published var message=""
    @Published var records=[Transaction]()
    @Published var selected:String?
    @Published var confirmed=false
    var session:URL?
    var proc:Process?
    private let root:URL
    private var writer:FileHandle?
    private var reader:Task<Void,Never>?
    private var settings:URL {root.appendingPathComponent("inspector.json")}
    var certificate:URL? {session?.appendingPathComponent("JieFlow.pem")}
    var current:Transaction? {records.first{$0.id==selected} ?? records.first}
    var locked:Bool {running || busy}
    init(root:URL){
        self.root=root
        if let data=try? Data(contentsOf:settings),let saved=try? JSONDecoder().decode(DebugSettings.self,from:data){options=saved}
    }
    func saveSettings() throws {
        guard (1024...65535).contains(options.localPort),(1...65535).contains(options.port),
              options.demo || !options.host.isEmpty && options.host.range(of:"^[a-zA-Z0-9.-]+$",options:.regularExpression) != nil else {throw Issue("请填写主机名和有效端口。本地端口须在 1024 至 65535 之间。")}
        let data=try JSONEncoder().encode(options)
        guard data.count<131072 else {throw Issue("调试配置过长，限 128 KiB。")}
        try save(data,settings)
    }
    func begin(){
        guard !locked else{return}
        guard options.demo || confirmed else {message="请先确认调试授权。";return}
        message="";clear()
        do {
            try saveSettings()
            let dir=root.appendingPathComponent("debug-"+UUID().uuidString)
            try privateFolder(dir);session=dir
            let p=Process(),stdin=Pipe(),stdout=Pipe()
            let content=Bundle.main.bundleURL.appendingPathComponent("Contents")
            p.executableURL=content.appendingPathComponent("Helpers/node")
            p.arguments=[content.appendingPathComponent("Resources/Inspector.cjs").path,content.appendingPathComponent("Helpers/Script").path]
            p.environment=["PATH":"/usr/bin:/bin","HOME":dir.path]
            p.currentDirectoryURL=dir
            p.standardInput=stdin;p.standardOutput=stdout;p.standardError=FileHandle.nullDevice
            writer=stdin.fileHandleForWriting
            busy=true
            try p.run()
            proc=p
            reader=Task { [weak self] in
                do {
                    for try await line in stdout.fileHandleForReading.bytes.lines {
                        guard let self,self.proc===p,!Task.isCancelled else {break}
                        self.receive(Data(line.utf8))
                    }
                }catch{}
                if let self,self.proc===p {
                    self.stop()
                    if self.message.isEmpty {self.message="调试服务已退出，请检查端口、目标和证书。"}
                }
            }
            try writer?.write(contentsOf:JSONEncoder().encode(options)+Data([10]))
        }catch{stop();message=(error as? Issue)?.errorDescription ?? "调试服务无法启动，请检查目录权限。"}
    }
    private func receive(_ data:Data){
        guard let event=try? JSONSerialization.jsonObject(with:data) as? Object else{return}
        switch event["kind"] as? String {
        case "ready":
            origin=event["origin"] as? String ?? ""
            busy=false;running=true
            if options.demo {probe()}
        case "error":
            message=["port":"本地调试端口已被占用。","rewrite":"改写规则无效，请检查正则及替换内容。","probe":"内置测试连接失败。"][event["error"] as? String ?? ""] ?? "启动失败，请检查目标地址和端口。"
        case "flow":
            if let item=try? JSONDecoder().decode(Transaction.self,from:data) {
                records.insert(item,at:0)
                if records.count>150 {records.removeLast()}
                if options.demo {selected=item.id}
            }
        default: break
        }
    }
    func clear(){records=[];selected=nil}
    func probe(){try? writer?.write(contentsOf:Data("{\"probe\":true}\n".utf8))}
    func stop(){
        reader?.cancel();reader=nil
        try? writer?.close();writer=nil
        if let p=proc,p.isRunning {p.terminate();p.waitUntilExit()}
        proc=nil
        if let session {try? FileManager.default.removeItem(at:session)}
        session=nil;running=false;busy=false;confirmed=false;origin=""
    }
}
