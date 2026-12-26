//
//  DropletMainRunLoop.swift
//  DroppyKit
//

import CoreFoundation
import Foundation

/// A main-thread hop that runs only in the main run loop's default mode.
///
/// DroppyKit's twin of the host's `MainThreadDispatch.asyncInDefaultRunLoopMode`,
/// which this module cannot import. Use it to open anything that runs a
/// nested run loop of its own (an `NSMenu`, a modal session) a turn after the
/// press that asked for it.
///
/// `DispatchQueue.main.async` is the wrong hop for that. A menu that starts
/// tracking inside a main-queue block holds the main queue until it closes,
/// because GCD does not drain the main queue re-entrantly, so every other
/// main-queue block, every main-actor task job and the host's hang watchdog
/// wait behind it for as long as the menu is open. A block registered in the
/// default mode alone is not eligible inside a tracking or modal loop, and
/// running it holds nothing else back.
enum DropletMainRunLoop {
    /// Runs `body` on the main thread, on the next default-mode pass of the
    /// main run loop. Callable from any thread.
    ///
    /// The block is a raw run-loop callout with no Swift task context, so it
    /// enters the main actor the way the host's `MainThreadDispatch.handler`
    /// does: it checks the thread, then erases the isolation annotation.
    /// `MainActor.assumeIsolated` would ask the runtime instead, and that
    /// executor check faults in raw callouts on macOS 27. On the main thread
    /// a main-actor closure and a plain one are the same function value, so
    /// the cast changes nothing about the call.
    static func performInDefaultMode(_ body: @escaping @MainActor () -> Void) {
        let mainRunLoop = CFRunLoopGetMain()
        CFRunLoopPerformBlock(mainRunLoop, CFRunLoopMode.defaultMode.rawValue) {
            precondition(Thread.isMainThread, "A main run loop block must run on the main thread")
            unsafeBitCast(body, to: (() -> Void).self)()
        }
        // Scheduling a block does not by itself wake an idle run loop.
        CFRunLoopWakeUp(mainRunLoop)
    }
}
