import AppKit;

let processCount = 5;
let refreshSeconds = 2.0;
// Matches the medium macOS desktop widget.
let widgetSize = NSSize(width: 350, height: 170);
let cornerRadius: CGFloat = 22;
let padding: CGFloat = 16;
let headerHeight: CGFloat = 20;
let rowHeight: CGFloat = 20;
let rowSpacing: CGFloat = 3;
let iconSize: CGFloat = 18;
let nameWidth: CGFloat = 140;
let percentWidth: CGFloat = 48;

struct ProcessUsage {
    let processIdentifier: pid_t;
    // Per core, so one process can exceed 100.
    let percent: Double;
    let name: String;
}

func readProcesses() -> [ProcessUsage] {
    let process = Process();
    process.executableURL = URL(fileURLWithPath: "/bin/ps");
    // -r sorts by CPU, -c shows the short command name.
    process.arguments = ["-Arco", "pid,%cpu,comm"];
    let pipe = Pipe();
    process.standardOutput = pipe;
    try? process.run();
    let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self);
    process.waitUntilExit();

    return output.split(separator: "\n").dropFirst().compactMap { line in
        let parts = line.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true);
        guard parts.count == 3, let processIdentifier = pid_t(parts[0]), let percent = Double(parts[1]) else { return nil; }
        return ProcessUsage(processIdentifier: processIdentifier, percent: percent, name: String(parts[2]));
    };
}

// Sums processes that share a name, so many node processes show as one row.
func groupByName(_ processes: [ProcessUsage]) -> [ProcessUsage] {
    var groups: [String: ProcessUsage] = [:];
    for usage in processes {
        let existing = groups[usage.name];
        // The input is sorted by CPU, so the busiest process keeps its pid for the icon and name.
        groups[usage.name] = ProcessUsage(
            processIdentifier: existing?.processIdentifier ?? usage.processIdentifier,
            percent: (existing?.percent ?? 0) + usage.percent,
            name: usage.name
        );
    }
    return groups.values.sorted { $0.percent > $1.percent };
}

func displayName(for usage: ProcessUsage) -> String {
    NSRunningApplication(processIdentifier: usage.processIdentifier)?.localizedName ?? usage.name;
}

// Helpers inside an app bundle (Chrome Helper, Code Helper) get their app's icon.
func icon(for processIdentifier: pid_t) -> NSImage {
    if let icon = NSRunningApplication(processIdentifier: processIdentifier)?.icon { return icon; }
    var buffer = [CChar](repeating: 0, count: 4096);
    if proc_pidpath(processIdentifier, &buffer, UInt32(buffer.count)) > 0 {
        let path = String(cString: buffer);
        if let range = path.range(of: ".app/") { return NSWorkspace.shared.icon(forFile: String(path[..<range.lowerBound]) + ".app"); }
        return NSImage(systemSymbolName: "terminal.fill", accessibilityDescription: nil)!;
    }
    return NSImage(systemSymbolName: "gearshape.fill", accessibilityDescription: nil)!;
}

func loadColor(_ percent: Double) -> NSColor {
    percent < 50 ? .systemGreen : percent < 100 ? .systemOrange : .systemRed;
}

func makeLabel(size: CGFloat, weight: NSFont.Weight, color: NSColor) -> NSTextField {
    let label = NSTextField(labelWithString: "");
    label.font = .systemFont(ofSize: size, weight: weight);
    label.textColor = color;
    label.lineBreakMode = .byTruncatingTail;
    return label;
}

final class ProcessRow {
    let iconView = NSImageView();
    let nameLabel = makeLabel(size: 12, weight: .medium, color: .labelColor);
    let percentLabel = makeLabel(size: 12, weight: .semibold, color: .labelColor);
    let track = CALayer();
    let fill = CAGradientLayer();
    let trackWidth: CGFloat;

    init(in parent: NSView, y: CGFloat) {
        let nameX = padding + iconSize + 8;
        let trackX = nameX + nameWidth + 8;
        trackWidth = parent.bounds.width - padding - percentWidth - 8 - trackX;

        iconView.frame = NSRect(x: padding, y: y + (rowHeight - iconSize) / 2, width: iconSize, height: iconSize);
        nameLabel.frame = NSRect(x: nameX, y: y + 2, width: nameWidth, height: 16);
        percentLabel.frame = NSRect(x: parent.bounds.width - padding - percentWidth, y: y + 2, width: percentWidth, height: 16);
        percentLabel.alignment = .right;
        percentLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .semibold);
        // Tints the symbol fallbacks; app icons keep their own colors.
        iconView.contentTintColor = .secondaryLabelColor;

        track.frame = CGRect(x: trackX, y: y + (rowHeight - 6) / 2, width: trackWidth, height: 6);
        track.cornerRadius = 3;
        track.backgroundColor = NSColor.white.withAlphaComponent(0.12).cgColor;
        fill.frame = CGRect(x: 0, y: 0, width: 0, height: 6);
        fill.cornerRadius = 3;
        fill.startPoint = CGPoint(x: 0, y: 0.5);
        fill.endPoint = CGPoint(x: 1, y: 0.5);
        track.addSublayer(fill);

        [iconView, nameLabel, percentLabel].forEach(parent.addSubview);
        parent.layer?.addSublayer(track);
    }

    func show(_ usage: ProcessUsage?, scale: Double) {
        guard let usage else {
            [iconView, nameLabel, percentLabel].forEach { $0.isHidden = true; };
            track.isHidden = true;
            return;
        }
        [iconView, nameLabel, percentLabel].forEach { $0.isHidden = false; };
        track.isHidden = false;
        iconView.image = icon(for: usage.processIdentifier);
        nameLabel.stringValue = displayName(for: usage);
        percentLabel.stringValue = "\(Int(usage.percent.rounded()))%";
        let color = loadColor(usage.percent);
        fill.colors = [color.withAlphaComponent(0.55).cgColor, color.cgColor];
        // Implicit layer animation slides the bar to its new length.
        fill.frame.size.width = max(6, trackWidth * CGFloat(min(usage.percent / scale, 1)));
    }
}

let gridPitch: CGFloat = 180;
// System widgets sit centered in their grid cells, 360 by 180 for the medium size.
let cellInset = NSPoint(x: (gridPitch * 2 - widgetSize.width) / 2, y: (gridPitch - widgetSize.height) / 2);

// Reads the grid offset from a system widget on the desktop, so this one lines up with them.
func gridOffset() -> NSPoint {
    let systemWidgetLevel = Int(CGWindowLevelForKey(.desktopIconWindow)) + 2;
    let windows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] ?? [];
    guard let widget = windows.first(where: { ($0[kCGWindowLayer as String] as? Int) == systemWidgetLevel }),
          let bounds = CGRect(dictionaryRepresentation: widget[kCGWindowBounds as String] as! CFDictionary),
          let screenHeight = NSScreen.screens.first?.frame.height else { return .zero; }
    // Window list bounds count from the top of the screen; AppKit counts from the bottom.
    let bottom = screenHeight - bounds.maxY;
    return NSPoint(x: bounds.minX.truncatingRemainder(dividingBy: gridPitch), y: bottom.truncatingRemainder(dividingBy: gridPitch));
}

func snapToGrid(_ origin: NSPoint) -> NSPoint {
    let offset = gridOffset();
    func snap(_ value: CGFloat, _ offset: CGFloat, _ inset: CGFloat) -> CGFloat {
        offset + ((value - inset - offset) / gridPitch).rounded() * gridPitch + inset;
    }
    return NSPoint(x: snap(origin.x, offset.x, cellInset.x), y: snap(origin.y, offset.y, cellInset.y));
}

func moveToGrid(_ window: NSWindow) {
    window.setFrame(NSRect(origin: snapToGrid(window.frame.origin), size: window.frame.size), display: true, animate: true);
    window.saveFrame(usingName: "CpuWidget");
}

class DragView: NSVisualEffectView {
    private var grabOffset = NSPoint.zero;

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true; }

    // The whole card drags, including over the labels and icons.
    override func hitTest(_ point: NSPoint) -> NSView? { frame.contains(point) ? self : nil; }

    override func mouseDown(with event: NSEvent) {
        guard let window else { return; }
        let mouse = NSEvent.mouseLocation;
        grabOffset = NSPoint(x: mouse.x - window.frame.origin.x, y: mouse.y - window.frame.origin.y);
    }

    override func mouseDragged(with event: NSEvent) {
        let mouse = NSEvent.mouseLocation;
        window?.setFrameOrigin(NSPoint(x: mouse.x - grabOffset.x, y: mouse.y - grabOffset.y));
    }

    override func mouseUp(with event: NSEvent) {
        guard let window else { return; }
        // The desktop grid means nothing over other apps, so a floating card stays where it is dropped.
        if keepOnTop { window.saveFrame(usingName: "CpuWidget"); } else { moveToGrid(window); }
    }
}

let keepOnTopKey = "KeepOnTop";
var keepOnTop: Bool {
    get { UserDefaults.standard.bool(forKey: keepOnTopKey); }
    set { UserDefaults.standard.set(newValue, forKey: keepOnTopKey); }
}

func applyLevel(_ window: NSWindow) {
    // On the desktop: one above Finder's desktop icons, which otherwise swallow the clicks.
    window.level = keepOnTop ? .floating : NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1);
    // Full screen apps get their own space, which shows only auxiliary windows.
    window.collectionBehavior = keepOnTop
        ? [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        : [.canJoinAllSpaces, .stationary, .ignoresCycle];
}

final class MenuTarget: NSObject {
    @objc func toggleKeepOnTop(_ item: NSMenuItem) {
        keepOnTop.toggle();
        item.state = keepOnTop ? .on : .off;
        applyLevel(window);
        if !keepOnTop { moveToGrid(window); }
    }
}

let application = NSApplication.shared;
application.setActivationPolicy(.accessory);

let window = NSWindow(
    contentRect: NSRect(origin: NSPoint(x: 40, y: 60), size: widgetSize),
    styleMask: .borderless,
    backing: .buffered,
    defer: false
);
applyLevel(window);
window.isOpaque = false;
window.backgroundColor = .clear;
window.appearance = NSAppearance(named: .darkAqua);
window.setFrameAutosaveName("CpuWidget");
// The saved frame restores the old size too, so keep only its position.
window.setContentSize(widgetSize);

let background = DragView(frame: NSRect(origin: .zero, size: widgetSize));
background.material = .hudWindow;
background.blendingMode = .behindWindow;
background.state = .active;
background.maskImage = NSImage(size: widgetSize, flipped: false) { rect in
    NSBezierPath(roundedRect: rect, xRadius: cornerRadius, yRadius: cornerRadius).fill();
    return true;
};
window.contentView = background;

let menuTarget = MenuTarget();
let keepOnTopItem = NSMenuItem(title: "Keep on Top", action: #selector(MenuTarget.toggleKeepOnTop(_:)), keyEquivalent: "");
keepOnTopItem.target = menuTarget;
keepOnTopItem.state = keepOnTop ? .on : .off;
background.menu = NSMenu();
background.menu?.addItem(keepOnTopItem);

let content = NSView(frame: background.bounds);
content.wantsLayer = true;
content.layer?.cornerRadius = cornerRadius;
content.layer?.borderWidth = 0.5;
content.layer?.borderColor = NSColor.white.withAlphaComponent(0.15).cgColor;
background.addSubview(content);

let headerY = widgetSize.height - padding - headerHeight;
let headerIcon = NSImageView(frame: NSRect(x: padding, y: headerY + 1, width: iconSize, height: iconSize));
headerIcon.image = NSImage(systemSymbolName: "cpu", accessibilityDescription: nil)?
    .withSymbolConfiguration(.init(pointSize: 14, weight: .semibold));
headerIcon.contentTintColor = .systemTeal;
let titleLabel = makeLabel(size: 14, weight: .bold, color: .labelColor);
titleLabel.stringValue = "CPU";
titleLabel.frame = NSRect(x: padding + iconSize + 8, y: headerY + 1, width: 80, height: 18);
let totalLabel = makeLabel(size: 12, weight: .medium, color: .secondaryLabelColor);
totalLabel.alignment = .right;
totalLabel.frame = NSRect(x: widgetSize.width - padding - 160, y: headerY + 2, width: 160, height: 16);
[headerIcon, titleLabel, totalLabel].forEach(content.addSubview);

let firstRowY = headerY - 8 - rowHeight;
let rows = (0..<processCount).map { index in
    ProcessRow(in: content, y: firstRowY - CGFloat(index) * (rowHeight + rowSpacing));
};

func refresh() {
    let processes = readProcesses();
    let cores = Double(ProcessInfo.processInfo.activeProcessorCount);
    let total = processes.reduce(0) { $0 + $1.percent } / cores;
    totalLabel.stringValue = "\(Int(total.rounded()))% of \(Int(cores)) cores";
    let top = Array(groupByName(processes).prefix(processCount));
    let scale = max(100, top.first?.percent ?? 0);
    for (index, row) in rows.enumerated() {
        row.show(index < top.count ? top[index] : nil, scale: scale);
    }
}

window.orderFront(nil);
if !keepOnTop { moveToGrid(window); }

Timer.scheduledTimer(withTimeInterval: refreshSeconds, repeats: true) { _ in refresh(); }.fire();

// Renders the card to a PNG and quits, to check the layout without screen recording access.
if let snapshotPath = ProcessInfo.processInfo.environment["CPU_WIDGET_SNAPSHOT"] {
    DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
        // The blur does not render offscreen, so stand in a dark fill for it.
        content.layer?.backgroundColor = NSColor(white: 0.15, alpha: 1).cgColor;
        let representation = content.bitmapImageRepForCachingDisplay(in: content.bounds)!;
        content.cacheDisplay(in: content.bounds, to: representation);
        try? representation.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: snapshotPath));
        exit(0);
    };
}

application.run();
