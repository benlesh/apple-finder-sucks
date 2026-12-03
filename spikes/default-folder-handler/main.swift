// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
// FolderProbe: logs every folder/reveal request macOS routes to it, hands it on to Finder, then quits.
import AppKit
let logPath = Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("log.txt").path
func log(_ s:String){ let d=(s+"\n").data(using:.utf8)!
  if let h=FileHandle(forWritingAtPath:logPath){h.seekToEndOfFile();h.write(d)} else {FileManager.default.createFile(atPath:logPath,contents:d)} }
class D:NSObject,NSApplicationDelegate{
  var quit:DispatchWorkItem?
  func quitSoon(){ quit?.cancel(); let w=DispatchWorkItem{NSApp.terminate(nil)}; quit=w; DispatchQueue.main.asyncAfter(deadline:.now()+5,execute:w) }
  func application(_ a:NSApplication, open urls:[URL]){
    let pid=NSAppleEventManager.shared().currentAppleEvent?.attributeDescriptor(forKeyword:0x73706964 /*spid*/)?.int32Value ?? 0
    let from=NSRunningApplication(processIdentifier:pid)?.localizedName ?? "pid \(pid)"
    let finder=URL(fileURLWithPath:"/System/Library/CoreServices/Finder.app")
    for u in urls { log("\(Date().formatted(date:.omitted,time:.standard)) OPEN \(u.path) (from \(from))")
      var dir:ObjCBool=false; FileManager.default.fileExists(atPath:u.path,isDirectory:&dir)
      let target = dir.boolValue ? u : u.deletingLastPathComponent()
      NSWorkspace.shared.open([target],withApplicationAt:finder,configuration:.init()){_,e in if let e{log("  handoff to Finder failed: \(e.localizedDescription)")}} }
    quitSoon()
  }
  func applicationDidFinishLaunching(_ n:Notification){quitSoon()}
}
let d=D();NSApplication.shared.delegate=d;NSApp.setActivationPolicy(.accessory);NSApp.run()
