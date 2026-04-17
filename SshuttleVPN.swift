import Cocoa
import Foundation

// MARK: - Logging

let logPath = "/tmp/sshuttle_vpn.log"

func log(_ msg: String) {
    let line = "[\(logTimestamp())] \(msg)\n"
    print(line, terminator: "")
    guard let data = line.data(using: .utf8) else { return }
    if FileManager.default.fileExists(atPath: logPath),
       let fh = FileHandle(forWritingAtPath: logPath) {
        fh.seekToEndOfFile(); fh.write(data); fh.closeFile()
    } else {
        try? data.write(to: URL(fileURLWithPath: logPath))
    }
}

func logTimestamp() -> String {
    let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH:mm:ss"; return f.string(from: Date())
}

// MARK: - Server Model

struct Server: Codable, Equatable {
    var id:               String = UUID().uuidString
    var name:             String
    var host:             String
    var user:             String
    var subnets:          String
    var noLatencyControl: Bool
    var forwardDNS:       Bool
    var identityFile:     String   // path to SSH private key; empty = auto-detect

    var displayName: String { name.isEmpty ? host : name }

    /// Core sshuttle args (excluding --ssh-cmd which is added by ConnectionManager)
    func buildArgs() -> [String] {
        var args = ["-r", "\(user)@\(host)"]
        args += subnets.components(separatedBy: .whitespaces).filter { !$0.isEmpty }
        if noLatencyControl { args.append("--no-latency-control") }
        if forwardDNS       { args.append("--dns") }
        return args
    }

    static var defaultServer: Server {
        Server(name: "Default", host: "77.42.42.150", user: "felix",
               subnets: "0.0.0.0/0", noLatencyControl: true, forwardDNS: false,
               identityFile: "")
    }
}

// MARK: - Server Store

final class ServerStore {
    static let shared = ServerStore()
    private let serversKey  = "servers_v3"
    private let selectedKey = "selectedServerId"

    var servers: [Server] {
        get {
            guard let data = UserDefaults.standard.data(forKey: serversKey),
                  let list = try? JSONDecoder().decode([Server].self, from: data),
                  !list.isEmpty else { return [.defaultServer] }
            return list
        }
        set {
            if let data = try? JSONEncoder().encode(newValue) {
                UserDefaults.standard.set(data, forKey: serversKey)
            }
        }
    }

    var selectedId: String {
        get { UserDefaults.standard.string(forKey: selectedKey) ?? servers.first?.id ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: selectedKey) }
    }

    var selectedServer: Server? { servers.first { $0.id == selectedId } ?? servers.first }

    func save(_ server: Server) {
        var list = servers
        if let idx = list.firstIndex(where: { $0.id == server.id }) { list[idx] = server }
        else { list.append(server) }
        servers = list
    }

    func delete(id: String) {
        let wasCurrent = (selectedId == id)
        servers = servers.filter { $0.id != id }
        if wasCurrent { selectedId = servers.first?.id ?? "" }
    }

    static func sshuttlePath() -> String? {
        let candidates = ["/opt/homebrew/bin/sshuttle", "/usr/local/bin/sshuttle",
                          "/usr/bin/sshuttle", "/usr/local/sbin/sshuttle"]
        for p in candidates where FileManager.default.fileExists(atPath: p) {
            log("Found sshuttle at: \(p)"); return p
        }
        // Fallback: ask `which`
        let which = Process()
        which.executableURL = URL(fileURLWithPath: "/usr/bin/which")
        which.arguments = ["sshuttle"]
        let pipe = Pipe(); which.standardOutput = pipe
        try? which.run(); which.waitUntilExit()
        let out = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !out.isEmpty && FileManager.default.fileExists(atPath: out) {
            log("Found sshuttle via 'which': \(out)"); return out
        }
        log("ERROR: sshuttle not found in any candidate path"); return nil
    }
}

// MARK: - Server Form

final class ServerFormView: NSView {
    private let nameField     = NSTextField()
    private let hostField     = NSTextField()
    private let userField     = NSTextField()
    private let subnetsField  = NSTextField()
    private let identityField = NSTextField()
    private let noLatencyChk  = NSButton()
    private let forwardDNSChk = NSButton()
    private let saveBtn       = NSButton()
    private let browseBtn     = NSButton()
    private let placeholder   = NSTextField(labelWithString: "Select a server,\nor press + to add one.")
    private var formViews: [NSView] = []

    var onSave: ((Server) -> Void)?
    private var current: Server?

    override init(frame: NSRect) { super.init(frame: frame); setup() }
    required init?(coder: NSCoder) { fatalError() }

    private func setup() {
        let pad: CGFloat = 18
        let lw:  CGFloat = 110
        let fw:  CGFloat = bounds.width - pad - lw - 12 - pad

        placeholder.frame = NSRect(x: 0, y: bounds.height / 2 - 20, width: bounds.width, height: 40)
        placeholder.alignment = .center; placeholder.textColor = .tertiaryLabelColor
        placeholder.font = .systemFont(ofSize: 13); addSubview(placeholder)

        var y: CGFloat = bounds.height - 22

        func addLabel(_ t: String) {
            let l = NSTextField(labelWithString: t)
            l.frame = NSRect(x: pad, y: y, width: lw, height: 22)
            l.alignment = .right; l.textColor = .secondaryLabelColor
            addSubview(l); formViews.append(l)
        }

        func addRow(_ title: String, field: NSTextField, narrowBy: CGFloat = 0) {
            addLabel(title)
            field.frame = NSRect(x: pad + lw + 8, y: y, width: fw - narrowBy, height: 22)
            field.bezelStyle = .roundedBezel; addSubview(field); formViews.append(field)
            y -= 34
        }

        addRow("Name:",       field: nameField)
        addRow("SSH Server:", field: hostField)
        addRow("SSH User:",   field: userField)
        addRow("Subnets:",    field: subnetsField)

        // Identity file row with browse button
        addLabel("Identity File:")
        identityField.frame = NSRect(x: pad + lw + 8, y: y, width: fw - 62, height: 22)
        identityField.bezelStyle = .roundedBezel
        identityField.placeholderString = "auto-detect (~/.ssh/id_*)"
        addSubview(identityField); formViews.append(identityField)

        browseBtn.title = "…"
        browseBtn.bezelStyle = .rounded
        browseBtn.frame = NSRect(x: pad + lw + 8 + fw - 56, y: y, width: 50, height: 22)
        browseBtn.target = self; browseBtn.action = #selector(browseKey)
        addSubview(browseBtn); formViews.append(browseBtn)
        y -= 34

        // Separator
        let sep = NSBox(); sep.boxType = .separator
        sep.frame = NSRect(x: pad, y: y + 8, width: bounds.width - pad * 2, height: 1)
        addSubview(sep); formViews.append(sep); y -= 14

        func addCheck(_ title: String, btn: NSButton) {
            btn.setButtonType(.switch); btn.title = title
            btn.frame = NSRect(x: pad + lw + 8, y: y, width: fw + 20, height: 18)
            addSubview(btn); formViews.append(btn); y -= 28
        }
        addCheck("No latency control  (--no-latency-control)", btn: noLatencyChk)
        addCheck("Forward DNS over tunnel  (--dns)",           btn: forwardDNSChk)

        y -= 16
        saveBtn.title = "Save"; saveBtn.bezelStyle = .rounded
        saveBtn.keyEquivalent = "\r"; saveBtn.target = self; saveBtn.action = #selector(didSave)
        saveBtn.frame = NSRect(x: pad + lw + 8, y: y, width: 90, height: 28)
        addSubview(saveBtn); formViews.append(saveBtn)

        showForm(false)
    }

    @objc private func browseKey() {
        let panel = NSOpenPanel()
        panel.title = "Select SSH Private Key"
        panel.directoryURL = URL(fileURLWithPath: "\(NSHomeDirectory())/.ssh")
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        if panel.runModal() == .OK, let url = panel.url {
            identityField.stringValue = url.path
        }
    }

    private func showForm(_ show: Bool) {
        placeholder.isHidden = show; formViews.forEach { $0.isHidden = !show }
    }

    func load(_ s: Server?) {
        current = s; showForm(s != nil)
        guard let s else { return }
        nameField.stringValue     = s.name
        hostField.stringValue     = s.host
        userField.stringValue     = s.user
        subnetsField.stringValue  = s.subnets
        identityField.stringValue = s.identityFile
        noLatencyChk.state        = s.noLatencyControl ? .on : .off
        forwardDNSChk.state       = s.forwardDNS ? .on : .off
    }

    @objc private func didSave() {
        guard var s = current else { return }
        s.name             = nameField.stringValue.trimmingCharacters(in: .whitespaces)
        s.host             = hostField.stringValue.trimmingCharacters(in: .whitespaces)
        s.user             = userField.stringValue.trimmingCharacters(in: .whitespaces)
        s.subnets          = subnetsField.stringValue.trimmingCharacters(in: .whitespaces)
        s.identityFile     = identityField.stringValue.trimmingCharacters(in: .whitespaces)
        s.noLatencyControl = noLatencyChk.state == .on
        s.forwardDNS       = forwardDNSChk.state == .on
        if s.name.isEmpty { s.name = s.host }
        current = s; onSave?(s)
    }
}

// MARK: - Preferences Window

final class PreferencesWindowController: NSWindowController,
                                          NSWindowDelegate,
                                          NSTableViewDataSource,
                                          NSTableViewDelegate {
    private let tableView  = NSTableView()
    private let scrollView = NSScrollView()
    private var formView:  ServerFormView!
    var onServersChanged: (() -> Void)?
    private var store: ServerStore { .shared }

    convenience init() {
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 380),
                           styleMask: [.titled, .closable], backing: .buffered, defer: false)
        win.title = "Sshuttle VPN – Servers"; win.center(); win.isReleasedWhenClosed = false
        self.init(window: win); win.delegate = self; buildUI()
    }

    private func buildUI() {
        guard let cv = window?.contentView else { return }
        let W = cv.bounds.width, H = cv.bounds.height, listW: CGFloat = 185

        let leftBg = NSBox()
        leftBg.boxType = .custom; leftBg.fillColor = NSColor(white: 0, alpha: 0.04)
        leftBg.borderWidth = 0; leftBg.frame = NSRect(x: 0, y: 0, width: listW, height: H)
        cv.addSubview(leftBg)

        let col = NSTableColumn(identifier: .init("name"))
        tableView.addTableColumn(col); tableView.headerView = nil; tableView.rowHeight = 30
        tableView.delegate = self; tableView.dataSource = self
        tableView.backgroundColor = .clear; tableView.selectionHighlightStyle = .sourceList

        scrollView.documentView = tableView; scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true; scrollView.drawsBackground = false
        scrollView.frame = NSRect(x: 0, y: 34, width: listW, height: H - 34)
        cv.addSubview(scrollView)

        let toolbar = NSView(frame: NSRect(x: 0, y: 0, width: listW, height: 34))
        cv.addSubview(toolbar)
        let toolSep = NSBox(); toolSep.boxType = .separator
        toolSep.frame = NSRect(x: 0, y: 33, width: listW, height: 1); toolbar.addSubview(toolSep)

        func makeBtn(_ t: String, _ sel: Selector) -> NSButton {
            let b = NSButton(title: t, target: self, action: sel)
            b.isBordered = false; b.font = .systemFont(ofSize: 18, weight: .light); return b
        }
        let addB = makeBtn("+", #selector(addServer)); addB.frame = NSRect(x: 2, y: 2, width: 30, height: 30)
        let remB = makeBtn("−", #selector(removeServer)); remB.frame = NSRect(x: 32, y: 2, width: 30, height: 30)
        toolbar.addSubview(addB); toolbar.addSubview(remB)

        let div = NSBox(); div.boxType = .separator
        div.frame = NSRect(x: listW, y: 0, width: 1, height: H); cv.addSubview(div)

        formView = ServerFormView(frame: NSRect(x: listW + 1, y: 0, width: W - listW - 1, height: H))
        formView.onSave = { [weak self] saved in
            ServerStore.shared.save(saved); self?.tableView.reloadData(); self?.onServersChanged?()
        }
        cv.addSubview(formView); reloadTable()
    }

    private func reloadTable() {
        tableView.reloadData()
        let ids = store.servers.map { $0.id }
        if let idx = ids.firstIndex(of: store.selectedId) {
            tableView.selectRowIndexes(IndexSet(integer: idx), byExtendingSelection: false)
            formView.load(store.servers[idx])
        } else if !store.servers.isEmpty {
            tableView.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
            formView.load(store.servers[0])
        }
    }

    override func showWindow(_ sender: Any?) {
        reloadTable(); super.showWindow(sender)
        window?.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true)
    }

    @objc private func addServer() {
        let s = Server(name: "New Server", host: "", user: "",
                       subnets: "0.0.0.0/0", noLatencyControl: true, forwardDNS: false, identityFile: "")
        store.save(s); store.selectedId = s.id; tableView.reloadData()
        let idx = store.servers.count - 1
        tableView.selectRowIndexes(IndexSet(integer: idx), byExtendingSelection: false)
        formView.load(store.servers[idx]); onServersChanged?()
    }

    @objc private func removeServer() {
        let row = tableView.selectedRow
        guard row >= 0, row < store.servers.count else { return }
        store.delete(id: store.servers[row].id); tableView.reloadData()
        let newRow = min(row, store.servers.count - 1)
        if newRow >= 0 {
            tableView.selectRowIndexes(IndexSet(integer: newRow), byExtendingSelection: false)
            formView.load(store.servers[newRow])
        } else { formView.load(nil) }
        onServersChanged?()
    }

    func numberOfRows(in tv: NSTableView) -> Int { store.servers.count }

    func tableView(_ tv: NSTableView, viewFor col: NSTableColumn?, row: Int) -> NSView? {
        let s = store.servers[row]
        let cell = NSTableCellView()
        let tf = NSTextField(labelWithString: s.displayName)
        tf.font = .systemFont(ofSize: 13); tf.frame = NSRect(x: 10, y: 5, width: 145, height: 20)
        cell.addSubview(tf); cell.textField = tf
        if s.id == store.selectedId {
            let mark = NSTextField(labelWithString: "✓")
            mark.font = .boldSystemFont(ofSize: 11); mark.textColor = .controlAccentColor
            mark.frame = NSRect(x: 160, y: 5, width: 16, height: 20); cell.addSubview(mark)
        }
        return cell
    }

    func tableViewSelectionDidChange(_ note: Notification) {
        let row = tableView.selectedRow
        guard row >= 0, row < store.servers.count else { return }
        store.selectedId = store.servers[row].id; formView.load(store.servers[row])
        tableView.reloadData(); onServersChanged?()
    }
}

// MARK: - SSH Command Builder

/// Builds the --ssh-cmd argument so sshuttle (running as root) can:
///   1. Find the host key in the *user's* known_hosts
///   2. Authenticate with the *user's* private key (not root's)
///   3. Use the user's ssh_config for any per-host settings
func buildSSHCmd(server: Server) -> String {
    let userHome = ProcessInfo.processInfo.environment["HOME"] ?? "/Users/\(NSUserName())"
    let fm = FileManager.default

    // ── 1. Known-hosts path ──────────────────────────────────────────────────
    let knownHosts = "\(userHome)/.ssh/known_hosts"
    log("User home: \(userHome)")
    log("known_hosts exists: \(fm.fileExists(atPath: knownHosts))")

    // ── 2. Identity file ─────────────────────────────────────────────────────
    var identityArgs: [String] = []

    if !server.identityFile.isEmpty {
        // Explicit key chosen by user in Preferences
        let expanded = server.identityFile.hasPrefix("~")
            ? userHome + server.identityFile.dropFirst()
            : server.identityFile
        if fm.fileExists(atPath: expanded) {
            identityArgs = ["-i", expanded]
            log("Using explicit identity file: \(expanded)")
        } else {
            log("WARNING: specified identity file not found: \(expanded)")
        }
    } else {
        // Auto-detect: find all private keys in ~/.ssh/
        let keyNames = ["id_ed25519", "id_ecdsa", "id_rsa", "id_dsa", "id_ecdsa_sk", "id_ed25519_sk"]
        let found = keyNames
            .map { "\(userHome)/.ssh/\($0)" }
            .filter { fm.fileExists(atPath: $0) }
        if found.isEmpty {
            log("WARNING: no SSH private key found in \(userHome)/.ssh/")
        } else {
            log("Auto-detected key(s): \(found.joined(separator: ", "))")
            // Pass all found keys; SSH will try each
            identityArgs = found.flatMap { ["-i", $0] }
        }
    }

    // ── 3. Assemble ssh command ──────────────────────────────────────────────
    //  -F  : use the user's ssh config (picks up Host aliases, Port, etc.)
    //  -o UserKnownHostsFile : use the user's known_hosts, not /var/root/.ssh/
    //  -o StrictHostKeyChecking : warn on unknown host but don't silently skip
    //  -o PreferredAuthentications : public-key only, never fall back to password
    var parts = ["ssh"]
    let sshConfig = "\(userHome)/.ssh/config"
    if fm.fileExists(atPath: sshConfig) { parts += ["-F", sshConfig] }
    parts += ["-o", "UserKnownHostsFile=\(knownHosts)"]
    parts += ["-o", "StrictHostKeyChecking=yes"]
    parts += ["-o", "PreferredAuthentications=publickey"]
    parts += ["-o", "PasswordAuthentication=no"]
    parts += identityArgs

    let cmd = parts.joined(separator: " ")
    log("ssh-cmd: \(cmd)")
    return cmd
}

// MARK: - Connection Manager

/// Runs sshuttle in the FOREGROUND inside osascript so that:
///   • osascriptProc.isRunning == true  iff sshuttle is running (no root-signal games)
///   • The process survives naturally; no nohup/backgrounding needed
///   • Disconnect = killall sshuttle (via a second osascript) + terminate osascript
final class ConnectionManager {

    private var osascriptProc: Process?
    var onDisconnect: (() -> Void)?

    var isConnected: Bool { osascriptProc?.isRunning == true }

    func start(server: Server, sshuttlePath: String, completion: @escaping (Bool, String) -> Void) {
        log("=== Connect requested ===")
        log("Server: \(server.displayName)")

        var args = server.buildArgs()
        let sshCmd = buildSSHCmd(server: server)
        args += ["--ssh-cmd", sshCmd]

        let argStr = args.map { shellQuote($0) }.joined(separator: " ")
        let fullCmd = "\(sshuttlePath) \(argStr)"
        log("Full command: \(fullCmd)")

        // Run sshuttle in the FOREGROUND — osascript blocks until sshuttle exits.
        // stdout+stderr go to the log file.
        // We do NOT background (&) or nohup — osascriptProc.isRunning is our status.
        let shellSnippet = "\(fullCmd) >> \(logPath) 2>&1"
        let escaped = shellSnippet
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let appleScript = "do shell script \"\(escaped)\" with administrator privileges"
        log("AppleScript length: \(appleScript.count) chars")

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        proc.arguments = ["-e", appleScript]
        // Capture stderr so we can surface auth errors (wrong password, etc.)
        let stderrPipe = Pipe()
        proc.standardError = stderrPipe

        proc.terminationHandler = { [weak self] p in
            let rawErr = String(data: stderrPipe.fileHandleForReading.readDataToEndOfFile(),
                                encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            log("osascript exit: \(p.terminationStatus)")
            if !rawErr.isEmpty { log("osascript stderr: \(rawErr)") }
            DispatchQueue.main.async {
                self?.osascriptProc = nil
                self?.onDisconnect?()
            }
        }

        do {
            try proc.run()
            osascriptProc = proc
            log("osascript launched — password dialog may appear…")

            // Give sshuttle a few seconds to either connect or fail fast.
            // If osascript is still running after this delay, we declare success.
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
                if self?.osascriptProc?.isRunning == true {
                    log("sshuttle still running after 4 s — declaring connected")
                    completion(true, "connected")
                } else {
                    log("sshuttle exited within 4 s — check log for errors")
                    completion(false, "sshuttle exited quickly — check View Log…")
                }
            }
        } catch {
            log("ERROR launching osascript: \(error)")
            completion(false, error.localizedDescription)
        }
    }

    func stop() {
        log("Stopping sshuttle…")
        // 1. Kill the root sshuttle processes via a privileged osascript
        // pkill -f matches any process whose full command line contains "sshuttle"
        // This catches the main sshuttle process AND all the Python child processes it spawns.
        // We also kill by the exact binary path for extra certainty, and clean up firewall rules.
        let killScript = "do shell script \"pkill -TERM -f sshuttle; sleep 1; pkill -KILL -f sshuttle; true\" with administrator privileges"
        let killer = Process()
        killer.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        killer.arguments = ["-e", killScript]
        try? killer.run()
        killer.waitUntilExit()
        log("killall sshuttle sent")
        // 2. Terminate the blocking osascript (it will exit now that sshuttle is gone)
        osascriptProc?.terminate()
        osascriptProc = nil
    }

    private func shellQuote(_ s: String) -> String {
        "'" + s.replacingOccurrences(of: "'", with: "'\"'\"'") + "'"
    }
}

// MARK: - App Delegate

final class AppDelegate: NSObject, NSApplicationDelegate {

    private var statusItem:     NSStatusItem!
    private var statusLabel:    NSMenuItem!
    private var connectItem:    NSMenuItem!
    private var disconnectItem: NSMenuItem!
    private let serverTag = 100

    private var prefsWC:   PreferencesWindowController?
    private let connection = ConnectionManager()
    private var pollTimer: Timer?

    private var isConnected: Bool { connection.isConnected }

    func applicationDidFinishLaunching(_ note: Notification) {
        log("App launched"); statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        buildMenu(); refreshUI()
    }

    private func buildMenu() {
        let menu = NSMenu()
        statusLabel = NSMenuItem(title: "Sshuttle VPN", action: nil, keyEquivalent: "")
        statusLabel.isEnabled = false; menu.addItem(statusLabel)
        menu.addItem(.separator())
        insertServerItems(into: menu, at: menu.items.count)
        menu.addItem(.separator())
        connectItem = NSMenuItem(title: "Connect", action: #selector(connect), keyEquivalent: "")
        connectItem.target = self; menu.addItem(connectItem)
        disconnectItem = NSMenuItem(title: "Disconnect", action: #selector(disconnect), keyEquivalent: "")
        disconnectItem.target = self; menu.addItem(disconnectItem)
        menu.addItem(.separator())
        let prefs = NSMenuItem(title: "Preferences…", action: #selector(openPrefs), keyEquivalent: ",")
        prefs.target = self; menu.addItem(prefs)
        let viewLog = NSMenuItem(title: "View Log…", action: #selector(openLog), keyEquivalent: "")
        viewLog.target = self; menu.addItem(viewLog)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit Sshuttle VPN",
                                action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        statusItem.menu = menu
    }

    private func insertServerItems(into menu: NSMenu, at start: Int) {
        let store = ServerStore.shared
        for (i, s) in store.servers.enumerated() {
            let item = NSMenuItem(title: "  \(s.displayName)", action: #selector(pickServer(_:)), keyEquivalent: "")
            item.target = self; item.tag = serverTag
            item.representedObject = s.id
            item.state = (s.id == store.selectedId) ? .on : .off
            menu.insertItem(item, at: start + i)
        }
    }

    private func refreshServerItems() {
        guard let menu = statusItem.menu else { return }
        menu.items.filter { $0.tag == serverTag }.forEach { menu.removeItem($0) }
        insertServerItems(into: menu, at: 2)
    }

    private func refreshUI() {
        let on   = isConnected
        let name = ServerStore.shared.selectedServer?.displayName ?? "—"
        if let btn = statusItem.button {
            let img = NSImage(systemSymbolName: on ? "lock.shield.fill" : "lock.shield",
                              accessibilityDescription: on ? "Connected" : "Disconnected")
            img?.isTemplate = !on; btn.image = img
            btn.contentTintColor = on ? .systemGreen : nil
        }
        let text = on ? "● Connected – \(name)" : "○ Disconnected"
        let attr = NSMutableAttributedString(string: text)
        attr.addAttributes([.foregroundColor: on ? NSColor.systemGreen : NSColor.secondaryLabelColor,
                             .font: NSFont.systemFont(ofSize: 12, weight: .semibold)],
                            range: NSRange(location: 0, length: attr.length))
        statusLabel.attributedTitle = attr
        connectItem.title = on ? "Connect" : "Connect  (\(name))"
        connectItem.isEnabled = !on; disconnectItem.isEnabled = on
    }

    @objc private func pickServer(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        ServerStore.shared.selectedId = id; refreshServerItems(); refreshUI()
    }

    @objc private func connect() {
        guard !isConnected else { return }
        guard let server = ServerStore.shared.selectedServer else {
            showAlert("No server", "Add a server in Preferences first."); return
        }
        guard let path = ServerStore.sshuttlePath() else {
            showAlert("sshuttle not found", "Install with: brew install sshuttle"); return
        }
        connectItem.isEnabled = false; connectItem.title = "Connecting…"

        // Called once when sshuttle exits (from terminationHandler)
        connection.onDisconnect = { [weak self] in
            log("sshuttle disconnected")
            self?.pollTimer?.invalidate()
            self?.refreshUI()
        }

        connection.start(server: server, sshuttlePath: path) { [weak self] ok, detail in
            guard let self else { return }
            if ok {
                // Lightweight UI refresh poll — just redraws the icon/menu text
                self.pollTimer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
                    self?.refreshUI()
                }
            } else {
                self.showAlert("Connection failed", "\(detail)\n\nSee View Log… for details.")
            }
            self.refreshUI()
        }
    }

    @objc private func disconnect() {
        log("Disconnecting…"); pollTimer?.invalidate(); pollTimer = nil; connection.stop()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.refreshUI() }
    }

    @objc private func openPrefs() {
        if prefsWC == nil {
            prefsWC = PreferencesWindowController()
            prefsWC?.onServersChanged = { [weak self] in self?.refreshServerItems(); self?.refreshUI() }
        }
        prefsWC?.showWindow(nil)
    }

    @objc private func openLog() {
        log("--- Log viewed ---")
        NSWorkspace.shared.open(URL(fileURLWithPath: logPath))
    }

    func applicationWillTerminate(_ note: Notification) {
        log("Terminating"); pollTimer?.invalidate(); connection.stop()
    }

    private func showAlert(_ title: String, _ body: String) {
        let a = NSAlert(); a.messageText = title; a.informativeText = body; a.alertStyle = .warning
        a.runModal()
    }
}

// MARK: - Entry Point

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
