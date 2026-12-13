import AppKit
import ApplicationServices

func fail(_ s: String) -> Never {
	FileHandle.standardError.write((s + "\n").data(using: .utf8)!)
	exit(1)
}

func get(_ e: AXUIElement, _ a: String) -> AnyObject? {
	var v: AnyObject?
	return AXUIElementCopyAttributeValue(e, a as CFString, &v) == .success ? v : nil
}

func str(_ e: AXUIElement, _ a: String) -> String {
	guard let v = get(e, a) else { return "" }
	if let s = v as? String { return s }
	if let n = v as? NSNumber { return n.stringValue }
	return ""
}

func kids(_ e: AXUIElement) -> [AXUIElement] { (get(e, kAXChildrenAttribute) as? [AXUIElement]) ?? [] }

func names(_ e: AXUIElement) -> (role: String, title: String, desc: String, value: String) {
	(str(e, kAXRoleAttribute), str(e, kAXTitleAttribute), str(e, kAXDescriptionAttribute), str(e, kAXValueAttribute))
}

let args = CommandLine.arguments
guard args.count >= 3, let pid = pid_t(args[1]) else { fail("usage: ax <pid> tree|press|frame|tray|front ...") }
guard AXIsProcessTrusted() else { fail("this terminal lacks Accessibility permission (System Settings > Privacy & Security > Accessibility)") }
let app = AXUIElementCreateApplication(pid)
AXUIElementSetMessagingTimeout(app, 5)

func windows() -> [AXUIElement] {
	var seen = Set<String>(), out: [AXUIElement] = []
	for w in (get(app, kAXWindowsAttribute) as? [AXUIElement]) ?? [] where str(w, kAXRoleAttribute) == kAXWindowRole {
		var p = CGPoint.zero, s = CGSize.zero
		if let v = get(w, kAXPositionAttribute) { AXValueGetValue(v as! AXValue, .cgPoint, &p) }
		if let v = get(w, kAXSizeAttribute) { AXValueGetValue(v as! AXValue, .cgSize, &s) }
		let key = "\(str(w, kAXTitleAttribute))|\(p)|\(s)"
		if seen.insert(key).inserted { out.append(w) }
	}
	return out
}

func window(_ part: String?) -> AXUIElement {
	let ws = windows()
	if let part, !part.isEmpty {
		if let w = ws.first(where: { str($0, kAXTitleAttribute).contains(part) }) { return w }
		fail("no window titled like \"\(part)\"; have: \(ws.map { str($0, kAXTitleAttribute) }.joined(separator: ", "))")
	}
	if let w = ws.first(where: { !kids($0).isEmpty }) ?? ws.first { return w }
	fail("no windows")
}

func arg(_ i: Int) -> String? { args.count > i ? args[i] : nil }

switch args[2] {
case "tree":
	var seen = Set<AXUIElement>()
	func walk(_ e: AXUIElement, _ depth: Int) {
		guard seen.insert(e).inserted else { return }
		let n = names(e)
		var line = String(repeating: "  ", count: depth) + n.role
		if !n.title.isEmpty { line += " name=\"\(n.title)\"" }
		if !n.desc.isEmpty && n.desc != n.title { line += " desc=\"\(n.desc)\"" }
		if !n.value.isEmpty && n.value != n.title { line += " value=\"\(n.value)\"" }
		print(line)
		for k in kids(e) { walk(k, depth + 1) }
	}
	if let part = arg(3) { walk(window(part), 0) } else { for w in windows() { walk(w, 0) } }
case "press", "focus":
	guard let name = arg(3) else { fail("\(args[2]) <name> [window] [role]") }
	let roots = arg(4).map { $0.isEmpty ? windows() : [window($0)] } ?? windows()
	let root = roots.first ?? window(nil)
	let role = arg(5)
	var queue = roots.flatMap(kids), seen = Set(roots)
	while !queue.isEmpty {
		let e = queue.removeFirst()
		guard seen.insert(e).inserted else { continue }
		let n = names(e)
		if (role == nil || n.role == role) && [n.title, n.desc, n.value].contains(name) {
			let err = args[2] == "press"
				? AXUIElementPerformAction(e, kAXPressAction as CFString)
				: AXUIElementSetAttributeValue(e, kAXFocusedAttribute as CFString, kCFBooleanTrue)
			guard err == .success else { fail("\(args[2]) on \(n.role) \"\(name)\" failed: \(err.rawValue)") }
			print("\(args[2] == "press" ? "pressed" : "focused") \(n.role) \"\(name)\"")
			exit(0)
		}
		queue.append(contentsOf: kids(e))
	}
	fail("no element named \"\(name)\" in window \"\(str(root, kAXTitleAttribute))\"")
case "frame":
	let w = window(arg(3))
	var p = CGPoint.zero, s = CGSize.zero
	if let v = get(w, kAXPositionAttribute) { AXValueGetValue(v as! AXValue, .cgPoint, &p) }
	if let v = get(w, kAXSizeAttribute) { AXValueGetValue(v as! AXValue, .cgSize, &s) }
	print("\(Int(p.x)),\(Int(p.y)),\(Int(s.width)),\(Int(s.height))")
case "tray":
	guard let bar = get(app, kAXExtrasMenuBarAttribute), let item = kids(bar as! AXUIElement).first else { fail("no menu bar icon") }
	let err = AXUIElementPerformAction(item, kAXPressAction as CFString)
	guard err == .success else { fail("pressing the menu bar icon failed: \(err.rawValue)") }
	print("pressed the menu bar icon")
case "front":
	exit(NSRunningApplication(processIdentifier: pid)?.isActive == true ? 0 : 1)
case "activate":
	guard let running = NSRunningApplication(processIdentifier: pid) else { fail("no process \(pid)") }
	running.activate()
	for _ in 0..<20 where !running.isActive { RunLoop.current.run(until: Date().addingTimeInterval(0.1)) }
	exit(running.isActive ? 0 : 1)
default:
	fail("unknown command \(args[2])")
}
