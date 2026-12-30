// trial <out.png> [seconds] [dark]      See rehearse() in Ride.swift for the settings it takes from the environment.
import AppKit
import PagdandiApp
import SwiftUI

let a = CommandLine.arguments, app = NSApplication.shared
app.setActivationPolicy(.accessory)
let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 402, height: 820), styleMask: [.borderless], backing: .buffered, defer: false)
w.appearance = NSAppearance(named: a.contains("dark") ? .darkAqua : .aqua)
let v = NSHostingView(rootView: PagdandiView().frame(width: 402, height: 820)); w.contentView = v; w.orderBack(nil)
DispatchQueue.main.asyncAfter(deadline: .now() + (a.count > 2 ? Double(a[2]) ?? 4 : 4)) {
    let r = v.bitmapImageRepForCachingDisplay(in: v.bounds)!; v.cacheDisplay(in: v.bounds, to: r)
    try! r.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: a[1])); exit(0)
}
app.run()
