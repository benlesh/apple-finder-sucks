// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
// usage: set-default <app path>   Sets the system-wide handler for folders and volumes.
// Retries, because macOS sometimes refuses a change and accepts the same call seconds later.
// Exits 0 only if both types really point at the app afterwards.
import AppKit
import UniformTypeIdentifiers
let app=URL(fileURLWithPath:CommandLine.arguments[1]); let want=Bundle(url:app)!.bundleIdentifier!
func current(_ t:UTType)->String{ NSWorkspace.shared.urlForApplication(toOpen:t).flatMap{Bundle(url:$0)?.bundleIdentifier} ?? "nil" }
var ok=true
for t in [UTType.folder,.volume]{
  for n in 1...5 where current(t) != want {
    let s=DispatchSemaphore(value:0)
    NSWorkspace.shared.setDefaultApplication(at:app,toOpen:t){e in
      if let e=e as NSError?{print("  \(t.identifier) try \(n): \(e.domain) \(e.code), underlying: \((e.userInfo[NSUnderlyingErrorKey] as? NSError)?.description ?? "none")")};s.signal()}
    s.wait(); Thread.sleep(forTimeInterval:3)
  }
  print("  \(t.identifier) -> \(current(t))"); if current(t) != want {ok=false}
}
exit(ok ? 0:1)
