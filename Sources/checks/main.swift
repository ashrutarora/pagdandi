import CoreGraphics
import CoreVideo
import DashCore
import DashLink
import Foundation
import Security
import VideoToolbox

var failed = 0, passed = 0
func check(_ ok: Bool, _ what: String, _ more: @autoclosure () -> String = "") { if ok { passed += 1 } else { failed += 1; print("FAIL", what, more()) } }
func hex(_ b: Bytes) -> String { b.map { String(format: "%02x", $0) }.joined() }
func same(_ got: Bytes, _ want: String, _ what: String) { check(hex(got) == want.lowercased(), what, "\n  got  \(hex(got))\n  want \(want.lowercased())") }

wire(); lines(); talking(); video()
print("\(passed) passed, \(failed) failed")
exit(failed == 0 ? 0 : 1)
