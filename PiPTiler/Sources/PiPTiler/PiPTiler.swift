// The Swift Programming Language
// https://docs.swift.org/swift-book

@preconcurrency import AppKit
import ApplicationServices
import ApplicationServices.HIServices.AXActionConstants
import ApplicationServices.HIServices.AXAttributeConstants
import ApplicationServices.HIServices.AXError
import ApplicationServices.HIServices.AXRoleConstants
import ApplicationServices.HIServices.AXUIElement
import ApplicationServices.HIServices.AXValue
import Cocoa
import CoreGraphics
import Foundation

public struct PiPTiler {
    public static func move() {
        // 1. Find the Browser (Arc, Chrome, or Safari)
        let apps = NSWorkspace.shared.runningApplications
        guard let browser = apps.first(where: { $0.localizedName == "Dia" }) else {
            print("Browser not running")
            return
        }
        
        print("Found Browser: \(browser.localizedName ?? "?") (PID: \(browser.processIdentifier))")
        
        // new robust detection
        if let (pipWindow, ownerPid) = AXUtils.findPipWindow(
            forBrowserPID: browser.processIdentifier)
        {
            print("Successfully found PiP window! Owner PID: \(ownerPid)")
            AXUtils.moveWindow(pipWindow, to: CGRect(x: 10, y: 10, width: 200, height: 200))
        } else {
            print("Failed to find PiP window. Trying legacy method...")
            AXUtils.tilePipWindow(
                ownerPID: browser.processIdentifier,
                targetFrame: CGRect(x: 10, y: 10, width: 200, height: 200))
        }
    }
}

struct AXUtils {
    public static func findPipWindow(forBrowserPID browserPID: pid_t) -> (AXUIElement, pid_t)? {
        print("Starting robust PiP search for browser PID: \(browserPID)...")
        
        let options = CGWindowListOption(arrayLiteral: .optionOnScreenOnly, .excludeDesktopElements)
        guard
            let windowList = CGWindowListCopyWindowInfo(options, kCGNullWindowID)
                as? [[String: Any]]
        else {
            print("Failed to get window list")
            return nil
        }
        
        for window in windowList {
            let ownerPID = window[kCGWindowOwnerPID as String] as? Int32 ?? 0
            let name = window[kCGWindowName as String] as? String ?? ""
            let boundsDict = window[kCGWindowBounds as String] as? [String: Any]
            let width = boundsDict?["Width"] as? CGFloat ?? 0
            let height = boundsDict?["Height"] as? CGFloat ?? 0
            let x = boundsDict?["X"] as? CGFloat ?? 0
            let y = boundsDict?["Y"] as? CGFloat ?? 0
            
            let isPipTitle = name == "Picture in Picture"
            
            if isPipTitle || (width > 50 && width < 800 && height > 50 && height < 600) {
                if isPipTitle || ownerPID == browserPID {
                    print("Potential PiP Candidate: '\(name)' (PID: \(ownerPID)) at (\(x), \(y))")
                    
                    // HIT TEST STRATEGY
                    // Instead of trying to match IDs, we ask: "What is at this position?"
                    let centerX = x + (width / 2.0)
                    let centerY = y + (height / 2.0)
                    
                    // Try asking the Application first (more reliable if we know the PID)
                    let appElement = AXUIElementCreateApplication(ownerPID)
                    var elementRef: AXUIElement?
                    let result = AXUIElementCopyElementAtPosition(
                        appElement, Float(centerX), Float(centerY), &elementRef)
                    
                    if result == .success {
                        let element = elementRef!
                        // We found an element! Now walk up to find the Window.
                        if let window = windowFromElement(element) {
                            print(
                                "Hit Test Success! Found window via element at (\(centerX), \(centerY))"
                            )
                            return (window, ownerPID)
                        } else {
                            print("Hit element but couldn't find parent window.")
                        }
                    } else {
                        print("Hit Test failed with error: \(result.rawValue)")
                    }
                }
            }
        }
        return nil
    }
    
    public static func tilePipWindow(ownerPID: pid_t, targetFrame: CGRect) {

        // STRATEGY 1: The Polite Way (Standard API)
        // Much faster and less likely to crash or trigger sys-diagnostics
        let appElement = AXUIElementCreateApplication(ownerPID)
        var windowsRef: CFTypeRef?
        AXUIElementCopyAttributeValue(appElement, kAXWindowsAttribute as CFString, &windowsRef)

        var foundWindow: AXUIElement?

        if let windowList = windowsRef as? [AXUIElement] {
            print("Checking \(windowList.count) standard windows...")
            for window in windowList {
                // Check Title
                var titleRef: CFTypeRef?
                AXUIElementCopyAttributeValue(window, kAXTitleAttribute as CFString, &titleRef)
                let title = titleRef as? String ?? ""

                // Check Size/Pos to confirm it's likely a PiP
                if let rect = getAXWindowRect(window) {
                    // If it looks like a PiP (Small title, or small size)
                    if (title == "Picture in Picture" || title == "") && rect.width > 0 {
                        foundWindow = window
                        break
                    }
                }
            }
        }

        // STRATEGY 2: The Brute Force Way (If Strategy 1 failed)
        // PiP windows are sometimes "detached" and don't show up in kAXWindowsAttribute
        if foundWindow == nil {
            print("Standard API failed. Engaging Brute Force...")
            for ax in AXUIElement.windowsByBruteForce(ownerPID) {
                // Check valid rect
                if let axRect = getAXWindowRect(ax) {
                    // Heuristic: PiP is usually smaller than the screen but not tiny
                    if axRect.width > 50 && axRect.width < 800 {
                        foundWindow = ax
                        print("Brute force found candidate with rect: \(axRect)")
                        break
                    }
                }
            }
        }

        // EXECUTE MOVE
        guard let target = foundWindow else {
            print("Could not find PiP window.")
            return
        }

        print("Moving Window...")
        var posValue = CGPoint(x: targetFrame.origin.x, y: targetFrame.origin.y)
        var sizeValue = CGSize(width: targetFrame.width, height: targetFrame.height)

        if let axPos = AXValueCreate(.cgPoint, &posValue),
            let axSize = AXValueCreate(.cgSize, &sizeValue)
        {

            let posResult = AXUIElementSetAttributeValue(
                target, kAXPositionAttribute as CFString, axPos)
            let sizeResult = AXUIElementSetAttributeValue(
                target, kAXSizeAttribute as CFString, axSize)

            print("Move Result: \(posResult.rawValue), Resize Result: \(sizeResult.rawValue)")
        }
    }
    private static func findMatchingAXWindow(
        pid: pid_t,
        targetCGSWindowID: CGWindowID,
        targetCGSFrame: CGRect,
        targetCGSTitle: String?
    ) -> AXUIElement? {

        let appAX = AXUIElementCreateApplication(pid)

        var windowsRef: AnyObject?
        guard
            AXUIElementCopyAttributeValue(appAX, kAXWindowsAttribute as CFString, &windowsRef)
                == .success,
            windowsRef as? [AXUIElement] != nil
        else { return nil }

        let axTargetRect = AXUtils().cgToAXRect(targetCGSFrame)
        let tol: CGFloat = 12.0  // be generous; titles/shadows/scale can skew a bit

        for ax in AXUIElement.windowsByBruteForce(pid) {
            if let axRect = getAXWindowRect(ax),
                axRect.width >= 5, axRect.height >= 5,
                AXUtils().rectRoughMatch(axRect, axTargetRect, tol: tol)
            {
                return ax
            }
        }

        return nil
    }

    private func cgToAXRect(_ cg: CGRect) -> CGRect {
        // Pick the screen that contains the CG rect
        let screen = NSScreen.screens.first { $0.frame.intersects(cg) } ?? NSScreen.main!
        // Flip Y: CG uses a different origin than AX
        let flippedY = screen.frame.maxY - (cg.origin.y + cg.size.height)
        return CGRect(x: cg.origin.x, y: flippedY, width: cg.size.width, height: cg.size.height)
    }

    private func nearlyEqual(_ a: CGFloat, _ b: CGFloat, tol: CGFloat) -> Bool {
        abs(a - b) <= tol
    }

    private func rectRoughMatch(_ a: CGRect, _ b: CGRect, tol: CGFloat) -> Bool {
        nearlyEqual(a.origin.x, b.origin.x, tol: tol)
            && nearlyEqual(a.origin.y, b.origin.y, tol: tol)
            && nearlyEqual(a.size.width, b.size.width, tol: tol)
            && nearlyEqual(a.size.height, b.size.height, tol: tol)
    }

    private static func isValidAXWindowCandidate(_ axWindow: AXUIElement) -> Bool {
        var roleRef: AnyObject?
        guard
            AXUIElementCopyAttributeValue(axWindow, kAXRoleAttribute as CFString, &roleRef)
                == .success,
            let role = roleRef as? String, role == kAXWindowRole as String
        else {
            return false
        }

        var subroleRef: AnyObject?
        if AXUIElementCopyAttributeValue(axWindow, kAXSubroleAttribute as CFString, &subroleRef)
            == .success
        {
            if let subrole = subroleRef as? String,
                ![kAXStandardWindowSubrole as String, kAXDialogSubrole as String].contains(subrole)
            {
                return false
            }
        }

        guard let rect = getAXWindowRect(axWindow),
            rect.width >= 100, rect.height >= 100,
            rect.origin.x.isFinite, rect.origin.y.isFinite
        else {
            return false
        }

        return true
    }

    private static func getAXWindowRect(_ axWindow: AXUIElement) -> CGRect? {
        var positionRef: AnyObject?
        var sizeRef: AnyObject?
        guard
            AXUIElementCopyAttributeValue(axWindow, kAXPositionAttribute as CFString, &positionRef)
                == .success,
            AXUIElementCopyAttributeValue(axWindow, kAXSizeAttribute as CFString, &sizeRef)
                == .success
        else { return nil }

        var cgPoint: CGPoint = .zero
        var cgSize: CGSize = .zero
        AXValueGetValue(positionRef as! AXValue, .cgPoint, &cgPoint)
        AXValueGetValue(sizeRef as! AXValue, .cgSize, &cgSize)

        guard cgSize.width > 50 && cgSize.height > 50 else { return nil }
        return CGRect(origin: cgPoint, size: cgSize)
    }

    private static func windowFromElement(_ element: AXUIElement) -> AXUIElement? {
        // Check if the element itself is a window
        var roleRef: AnyObject?
        if AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &roleRef)
            == .success,
            let role = roleRef as? String,
            role == kAXWindowRole as String
        {
            return element
        }

        // Otherwise, check parent
        var parentRef: AnyObject?
        if AXUIElementCopyAttributeValue(element, kAXParentAttribute as CFString, &parentRef)
            == .success
        {
            let parent = parentRef as! AXUIElement
            // Recursively check parent (up to a limit to prevent infinite loops, though AX usually terminates)
            // Ideally we iterate to avoid stack depth issues, but depth is usually shallow.
            return windowFromElement(parent)
        }

        // No parent and not a window? Dead end.
        return nil
    }

    static func moveWindow(_ window: AXUIElement, to rect: CGRect) {
        var pos = rect.origin
        var size = rect.size

        if let axPos = AXValueCreate(.cgPoint, &pos),
            let axSize = AXValueCreate(.cgSize, &size)
        {
            AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, axPos)
            AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, axSize)
        }
    }
}

// MARK: - AX Private APIs

@_silgen_name("_AXUIElementGetWindow")
func _AXUIElementGetWindow(_ element: AXUIElement, _ outWindowID: UnsafeMutablePointer<CGWindowID>)
    -> AXError

// MARK: - CoreGraphics Private APIs

typealias CGSConnectionID = UInt32
typealias CGSWindowCount = UInt32
typealias CGSSpaceID = UInt64
typealias CGSSpaceMask = UInt64

@_silgen_name("CGSMainConnectionID")
func CGSMainConnectionID() -> CGSConnectionID

@_silgen_name("CGSHWCaptureWindowList")
func CGSHWCaptureWindowList(
    _ cid: CGSConnectionID,
    _ windowList: UnsafePointer<UInt32>?,
    _ count: CGSWindowCount,
    _ options: UInt32
) -> CFArray?

@_silgen_name("CGSCopySpacesForWindows")
func CGSCopySpacesForWindows(
    _ cid: CGSConnectionID,
    _ mask: CGSSpaceMask,
    _ windowIDs: CFArray
) -> CFArray?

@_silgen_name("CGSGetWindowLevel")
func CGSGetWindowLevel(
    _ cid: CGSConnectionID,
    _ wid: UInt32,
    _ outLevel: UnsafeMutablePointer<Int32>
) -> Int32

@_silgen_name("CGSCopyWindowProperty")
func CGSCopyWindowProperty(
    _ cid: CGSConnectionID,
    _ wid: UInt32,
    _ key: CFString,
    _ outValue: UnsafeMutablePointer<CFTypeRef?>
) -> Int32

@_silgen_name("_AXUIElementCreateWithRemoteToken")
func _AXUIElementCreateWithRemoteToken(_ token: CFData) -> Unmanaged<AXUIElement>?

struct CGSWindowCaptureOptions: OptionSet {
    let rawValue: UInt32

    static let ignoreGlobalClipShape = CGSWindowCaptureOptions(rawValue: 1 << 11)
    static let nominalResolution = CGSWindowCaptureOptions(rawValue: 1 << 9)
    static let bestResolution = CGSWindowCaptureOptions(rawValue: 1 << 8)
    static let fullSize = CGSWindowCaptureOptions(rawValue: 1 << 19)
}

let kCGSAllSpacesMask: CGSSpaceMask = 0xFFFF_FFFF_FFFF_FFFF
let kAXFullscreenAttribute = "AXFullScreen"
let kAXWindowNumberAttribute = "AXWindowNumber" as CFString

extension AXUIElement {
    func axCallWhichCanThrow<T>(_ result: AXError, _ successValue: inout T) throws -> T? {
        switch result {
        case .success: return successValue
        // .cannotComplete can happen if the app is unresponsive; we throw in that case to retry until the call succeeds
        case .cannotComplete: throw AxError.runtimeError
        // for other errors it's pointless to retry
        default: return nil
        }
    }

    func attribute<T>(_ key: String, _ _: T.Type) throws -> T? {
        var value: AnyObject?
        return try axCallWhichCanThrow(
            AXUIElementCopyAttributeValue(self, key as CFString, &value), &value) as? T
    }

    static func windowsByBruteForce(_ pid: pid_t) -> [AXUIElement] {
        var token = Data(count: 20)
        token.replaceSubrange(0..<4, with: withUnsafeBytes(of: pid) { Data($0) })
        token.replaceSubrange(4..<8, with: withUnsafeBytes(of: Int32(0)) { Data($0) })
        token.replaceSubrange(8..<12, with: withUnsafeBytes(of: Int32(0x636F_636F)) { Data($0) })

        var results: [AXUIElement] = []
        for axId: AXUIElementID in 0..<5000 {
            token.replaceSubrange(12..<20, with: withUnsafeBytes(of: axId) { Data($0) })
            if let el = _AXUIElementCreateWithRemoteToken(token as CFData)?.takeRetainedValue(),
                let subrole = try? el.subrole(),
                [kAXStandardWindowSubrole, kAXDialogSubrole].contains(subrole)
            {
                results.append(el)
            }
        }
        return results
    }

    func title() throws -> String? {
        try attribute(kAXTitleAttribute, String.self)
    }

    func isMinimized() throws -> Bool {
        let result = try attribute(kAXMinimizedAttribute, Bool.self) == true
        return result
    }

    func subrole() throws -> String? {
        try attribute(kAXSubroleAttribute, String.self)
    }
}

enum AxError: Error {
    case runtimeError
}

typealias AXUIElementID = UInt64
