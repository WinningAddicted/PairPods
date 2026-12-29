// Makes the same private call from inside the app sandbox.
import AppKit
typealias Show = @convention(c) (AnyObject, Selector, Int64, UInt32, UInt32, UInt32, UInt32, UInt32, Bool) -> Void
let selector = NSSelectorFromString("showImage:onDisplayID:priority:msecUntilFade:filledChiclets:totalChiclets:locked:")
_ = dlopen("/System/Library/PrivateFrameworks/OSD.framework/OSD", RTLD_NOW)
if let manager = (NSClassFromString("OSDManager") as? NSObject.Type)?.perform(NSSelectorFromString("sharedManager"))?.takeUnretainedValue() as? NSObject,
   let imp = class_getMethodImplementation(object_getClass(manager), selector) {
    unsafeBitCast(imp, to: Show.self)(manager, selector, 4, CGMainDisplayID(), 0x1F4, 1500, 12, 16, false)
}
RunLoop.main.run(until: Date(timeIntervalSinceNow: 2))
