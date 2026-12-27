import SwiftUI
@main struct Preview {
    @MainActor static func main() throws {
        let app=NSApplication.shared
        app.setActivationPolicy(.prohibited)
        let target=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {try? FileManager.default.removeItem(at:target)}
        let model=Model(root:target)
        for page in Page.allCases {
            model.page=page
            let view=NSHostingView(rootView:Dashboard().environmentObject(model).frame(width:920,height:645))
            view.frame=NSRect(x:0,y:0,width:920,height:645)
            let window=NSWindow(contentRect:view.frame,styleMask:[.borderless],backing:.buffered,defer:false)
            window.contentView=view
            window.layoutIfNeeded()
            view.layoutSubtreeIfNeeded()
            let rep=view.bitmapImageRepForCachingDisplay(in:view.bounds)!
            view.cacheDisplay(in:view.bounds,to:rep)
            let url=URL(fileURLWithPath:".build/preview-"+page.rawValue+".png")
            try rep.representation(using:.png,properties:[:])!.write(to:url)
            print("Rendered",page.rawValue)
        }
    }
}
