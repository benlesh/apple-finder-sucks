// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
// Prototype: catch a Finder window as it opens, read its folder, close it.
// Safety: only ever closes a window that is new AND shows the one folder given as the argument.
// usage: redirect <throwaway folder>
import AppKit
let target=URL(fileURLWithPath:CommandLine.arguments[1]).resolvingSymlinksInPath().path
func run(_ s:String)->NSAppleEventDescriptor?{ var e:NSDictionary?; let r=NSAppleScript(source:s)!.executeAndReturnError(&e)
  if let e{print("AppleScript error:",e[NSAppleScript.errorNumber] ?? "",e[NSAppleScript.errorMessage] ?? "");return nil}; return r }
let list="""
tell application "Finder"
 set o to {}
 repeat with w in Finder windows
  try
   set end of o to ((id of w) as text) & "|" & POSIX path of (target of w as alias)
  end try
 end repeat
 return o
end tell
"""
func windows()->[(String,String)]?{ guard let d=run(list) else{return nil}; if d.numberOfItems==0{return []}
  return (1...d.numberOfItems).compactMap{i in let p=(d.atIndex(i)?.stringValue ?? "").split(separator:"|",maxSplits:1).map(String.init); return p.count==2 ? (p[0],p[1]):nil} }
guard let base=windows() else{exit(2)}
let known=Set(base.map{$0.0}); print("Finder windows already open (left alone):",known.count)
var activated:Date?
NSWorkspace.shared.notificationCenter.addObserver(forName:NSWorkspace.didActivateApplicationNotification,object:nil,queue:nil){n in
  if (n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier=="com.apple.finder"{activated=activated ?? Date()} }
let t0=Date(); NSWorkspace.shared.open(URL(fileURLWithPath:target))
func ms(_ d:Date)->Int{Int(d.timeIntervalSince(t0)*1000)}
while Date().timeIntervalSince(t0)<8 {
  RunLoop.current.run(until:Date().addingTimeInterval(0.02))
  guard let ws=windows() else{exit(2)}
  if let w=ws.first(where:{!known.contains($0.0) && URL(fileURLWithPath:$0.1).resolvingSymlinksInPath().path==target}){
    let seen=Date(); print("Finder activation noticed at: \(activated.map{"\(ms($0)) ms"} ?? "not seen")"); print("new window found at: \(ms(seen)) ms, folder read correctly")
    _=run("tell application \"Finder\" to close Finder window id \(w.0)"); print("closed at: \(ms(Date())) ms  (visible for roughly \(Int(Date().timeIntervalSince(seen)*1000)) ms after we saw it)")
    let left=windows() ?? []; print("our window gone:",!left.contains{$0.0==w.0}," others untouched:",known.isSubset(of:Set(left.map{$0.0}))); exit(0) } }
print("no new window seen in 8 s"); exit(1)
