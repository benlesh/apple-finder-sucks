// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import AppKit
import UniformTypeIdentifiers
let w=NSWorkspace.shared
for t in [UTType.folder,.directory,.volume,.package]{print(t.identifier,w.urlForApplication(toOpen:t)?.path ?? "nil", w.urlsForApplications(toOpen:t).map{$0.lastPathComponent})}
print("file~", w.urlForApplication(toOpen:URL(fileURLWithPath:NSHomeDirectory()))?.path ?? "nil")
