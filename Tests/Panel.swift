import SwiftUI
@main struct PanelCheck {
    @MainActor static func main() async throws {
        let app=NSApplication.shared
        app.setActivationPolicy(.prohibited)
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:root)}
        try privateFolder(root)
        let m=Model(root:root)
        m.page = .inspector
        let model=m.inspector
        defer{model.stop()}
        model.options.localPort=try temporaryPort()
        let view=NSHostingView(rootView:Dashboard().environmentObject(m).frame(width:920,height:645))
        view.frame=NSRect(x:0,y:0,width:920,height:645)
        let window=NSWindow(contentRect:view.frame,styleMask:[.borderless],backing:.buffered,defer:false)
        window.contentView=view
        window.layoutIfNeeded()
        view.layoutSubtreeIfNeeded()
        model.begin()
        for _ in 0..<200 {
            if model.current != nil || !model.message.isEmpty {break}
            try await Task.sleep(nanoseconds:60_000_000)
        }
        print("Inspector",model.message,model.current?.status ?? -1)
        guard let record=model.current,record.status==200,record.details.contains("changed"),record.details.contains("/v2/hello"),record.details.contains("preview") else {model.stop();exit(1)}
        try await Task.sleep(nanoseconds:350_000_000)
        window.layoutIfNeeded()
        view.layoutSubtreeIfNeeded()
        let rep=view.bitmapImageRepForCachingDisplay(in:view.bounds)!
        view.cacheDisplay(in:view.bounds,to:rep)
        try rep.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:".build/Inspector.png"))
        model.stop()
        let listeningAfterStop=try listening(model.options.localPort)
        precondition(!listeningAfterStop)
        print("PASS built-in probe, UI data bridge, close")
    }
}
