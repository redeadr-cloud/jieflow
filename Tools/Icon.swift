import AppKit
let folder=URL(fileURLWithPath:".build/JieFlow.iconset")
try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
for logical in [16,32,128,256,512] {
    for scale in [1,2] {
        let pixels=logical*scale
        let rep=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:pixels,pixelsHigh:pixels,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current=NSGraphicsContext(bitmapImageRep:rep)
        let c=NSGraphicsContext.current!.cgContext
        c.scaleBy(x:CGFloat(pixels)/1024,y:CGFloat(pixels)/1024)
        let box=NSBezierPath(roundedRect:NSRect(x:92,y:92,width:840,height:840),xRadius:196,yRadius:196)
        NSGradient(starting:NSColor(srgbRed:0.1,green:0.67,blue:0.99,alpha:1),ending:NSColor(srgbRed:0.085,green:0.20,blue:0.76,alpha:1))!.draw(in:box,angle:-75)
        for (i,height) in [130,310,510,330,160].enumerated() {
            let x=CGFloat(244+114*i)
            let y=CGFloat(512-height/2)
            let path=NSBezierPath(roundedRect:NSRect(x:x,y:y,width:80,height:CGFloat(height)),xRadius:40,yRadius:40)
            NSColor.white.withAlphaComponent(i==4 ? 0.72:1).setFill()
            path.fill()
        }
        NSGraphicsContext.restoreGraphicsState()
        let file="icon_\(logical)x\(logical)"+(scale==1 ? "":"@2x")+".png"
        try rep.representation(using:.png,properties:[:])!.write(to:folder.appendingPathComponent(file))
    }
}
func chunk(_ tag:String,_ body:Data)->Data {
    var size=UInt32(body.count+8).bigEndian
    return Data(tag.utf8)+Data(bytes:&size,count:4)+body
}
var body=Data()
for (key,name) in [("icp4","16x16"),("ic11","16x16@2x"),("icp5","32x32"),("ic12","32x32@2x"),("ic07","128x128"),("ic13","128x128@2x"),("ic08","256x256"),("ic14","256x256@2x"),("ic09","512x512"),("ic10","512x512@2x")] {
    body+=chunk(key,try Data(contentsOf:folder.appendingPathComponent("icon_"+name+".png")))
}
try chunk("icns",body).write(to:URL(fileURLWithPath:".build/JieFlow.icns"))
