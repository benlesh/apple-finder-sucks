// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
// usage: legacy-set <bundle id>   Older Launch Services call for public.folder (the one duti uses).
import AppKit
import UniformTypeIdentifiers
let id=CommandLine.arguments[1]
func cur()->String{NSWorkspace.shared.urlForApplication(toOpen:UTType.folder).flatMap{Bundle(url:$0)?.bundleIdentifier} ?? "nil"}
for (n,r) in [("all",LSRolesMask.all),("viewer",LSRolesMask.viewer)] where cur() != id {
  print("  role \(n): status",LSSetDefaultRoleHandlerForContentType("public.folder" as CFString,r,id as CFString)); sleep(6) }
print("  public.folder ->",cur()); exit(cur()==id ? 0:1)
