import Foundation
import Security
import SystemConfiguration

struct ProxySnapshot: Codable {
    let service:String
    let port:Int
    let previous:Data
    static let protocols=["HTTP","HTTPS","SOCKS"]
    static func applying(_ current:Object,port:Int)throws ->Object {
        let switches=protocols.map{$0+"Enable"}+["ProxyAutoConfigEnable","ProxyAutoDiscoveryEnable"]
        guard !switches.contains(where:{(current[$0] as? NSNumber)?.boolValue == true}) else {
            throw Issue("系统中已有代理或自动配置。请先关闭其他代理，或切换到「仅本地端口」。")
        }
        var result=current
        for tag in protocols {
            result[tag+"Enable"]=1
            result[tag+"Proxy"]="127.0.0.1"
            result[tag+"Port"]=port
        }
        return result
    }
    func restored(_ current:Object)throws ->Object {
        var result=current
        let old=try PropertyListSerialization.propertyList(from:previous,format:nil) as? Object ?? [:]
        // Leave settings changed by the user or by another client alone.
        for tag in Self.protocols where current[tag+"Proxy"] as? String == "127.0.0.1" && current[tag+"Port"] as? Int == port {
            for suffix in ["Enable","Proxy","Port"] { result[tag+suffix]=old[tag+suffix] }
        }
        return result
    }
}

final class SystemProxy {
    private let journal:URL
    private var auth:AuthorizationRef?
    var pending:Bool { FileManager.default.fileExists(atPath:journal.path) }
    init(root:URL) { journal=root.appendingPathComponent("restore.json") }
    deinit {if let auth {AuthorizationFree(auth,[]) } }
    private func settings(_ id:String, edit:(Object)throws->Object) throws {
        if auth==nil && AuthorizationCreate(nil,nil,[],&auth) != errAuthorizationSuccess {throw Issue("无法请求系统授权")}
        guard let p=SCPreferencesCreateWithAuthorization(nil,"JieFlow" as CFString,nil,auth),
              SCPreferencesLock(p,false) else {throw Issue("无法修改网络设置。请允许系统授权，或使用仅本地端口模式。")}
        defer {SCPreferencesUnlock(p)}
        guard let svc=SCNetworkServiceCopy(p,id as CFString),
              let proto=SCNetworkServiceCopyProtocol(svc,kSCNetworkProtocolTypeProxies) else {throw Issue("未找到对应的网络服务，请检查网络设置。")}
        let current=SCNetworkProtocolGetConfiguration(proto) as? Object ?? [:]
        let next=try edit(current)
        if NSDictionary(dictionary:next).isEqual(to:current) {return}
        guard SCNetworkProtocolSetConfiguration(proto,next as CFDictionary),SCPreferencesCommitChanges(p),SCPreferencesApplyChanges(p) else {
            throw Issue("系统未应用代理设置，请检查系统授权。")
        }
    }
    func activate(port:Int)throws {
        guard !pending else {throw Issue("请先还原上次的网络设置")}
        guard let store=SCDynamicStoreCreate(nil,"JieFlow" as CFString,nil,nil),
              let id=["IPv4","IPv6"].compactMap({(SCDynamicStoreCopyValue(store, "State:/Network/Global/\($0)" as CFString) as? Object)?["PrimaryService"] as? String}).first else {throw Issue("找不到当前网络，请检查 Wi-Fi 或以太网。")}
        try settings(id) { current in
            let next=try ProxySnapshot.applying(current,port:port)
            let state=ProxySnapshot(service:id,port:port,previous:try PropertyListSerialization.data(fromPropertyList:current,format:.binary,options:0))
            try save(JSONEncoder().encode(state),journal)
            return next
        }
    }
    func restore()throws {
        guard pending else {return}
        let state=try JSONDecoder().decode(ProxySnapshot.self,from:Data(contentsOf:journal))
        try settings(state.service,edit:state.restored)
        try FileManager.default.removeItem(at:journal)
    }
}
