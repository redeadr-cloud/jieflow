// A disposable JavaScriptCore context. No native file, process or network bridge.
import Foundation
import JavaScriptCore
import Darwin
alarm(2)
let data=FileHandle.standardInput.readDataToEndOfFile()
guard data.count<=4_194_304,let args=try JSONSerialization.jsonObject(with:data) as? [String:Any],
      let script=args["source"] as? String,let context=JSContext() else {exit(2)}
context.exceptionHandler={_,_ in exit(3)}
context.setObject(args["request"],forKeyedSubscript:"$request" as NSString)
context.setObject(args["response"],forKeyedSubscript:"$response" as NSString)
context.setObject(args["event"],forKeyedSubscript:"$event" as NSString)
context.evaluateScript("var output = {}; function $done(value) { output = value || {}; }")
context.evaluateScript("(function(){\n"+script+"\n})();")
guard let s=context.evaluateScript("JSON.stringify(output)")?.toString(),s.utf8.count<=2_097_152 else {exit(4)}
FileHandle.standardOutput.write(Data(s.utf8))
