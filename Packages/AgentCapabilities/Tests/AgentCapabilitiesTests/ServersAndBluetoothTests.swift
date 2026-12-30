import BridgeProtocol
import Foundation
import Testing
@testable import AgentCapabilities

@Suite("Running Servers")
struct ServersTests {
    @Test func devServerFilter() {
        #expect(ServerScanner.isDevServer(path: "/opt/homebrew/bin/node", name: "node"))
        #expect(ServerScanner.isDevServer(path: "/opt/homebrew/opt/postgresql@15/bin/postgres", name: "postgres"))
        #expect(ServerScanner.isDevServer(path: "/Applications/Postgres.app/Contents/Versions/16/bin/postgres", name: "postgres"))
        #expect(ServerScanner.isDevServer(path: "/Users/me/Library/Android/sdk/platform-tools/adb", name: "adb"))
        #expect(!ServerScanner.isDevServer(path: "/Applications/IntelliJ IDEA.app/Contents/MacOS/idea", name: "idea"))
        #expect(!ServerScanner.isDevServer(path: "/Applications/Dia.app/Contents/Resources/agent-server-resources/dist/agent-server",
                                           name: "agent-server"))
        #expect(!ServerScanner.isDevServer(path: "/usr/libexec/rapportd", name: "rapportd"))
        #expect(!ServerScanner.isDevServer(path: "/System/Library/CoreServices/ControlCenter.app/Contents/MacOS/ControlCenter",
                                           name: "ControlCenter"))
        #expect(!ServerScanner.isDevServer(path: "/Users/me/.local/bin/claude", name: "claude"))
    }

    static func node(_ pid: Int32, _ parent: Int32, _ name: String) -> ServerScanner.ProcessNode {
        ServerScanner.ProcessNode(pid: pid, parent: parent, group: pid, name: name)
    }

    @Test func restartSourceIsTheCommandTypedInTheShell() {
        // node ← sh -c (npm's) ← npm ← -zsh ← login ← Terminal
        let chain = [Self.node(50, 40, "node"), Self.node(40, 30, "sh"), Self.node(30, 20, "npm"),
                     Self.node(20, 10, "-zsh"), Self.node(10, 5, "login"), Self.node(5, 1, "Terminal")]
        #expect(ServerScanner.sourceIndex(chain) == 2)
        // python3 typed straight in zsh.
        #expect(ServerScanner.sourceIndex([Self.node(9, 8, "python3"), Self.node(8, 7, "zsh"), Self.node(7, 1, "iTerm2")]) == 0)
        // brew services: launchd's child, no shell.
        #expect(ServerScanner.sourceIndex([Self.node(3, 1, "postgres")]) == nil)
    }

    @Test func procArgsParse() {
        var data = withUnsafeBytes(of: Int32(3)) { Array($0) }
        data += Array("/opt/homebrew/bin/node".utf8) + [0, 0, 0]
        for word in ["node", "server.js", "--port=3000"] { data += Array(word.utf8) + [0] }
        data += Array("PATH=/usr/bin".utf8) + [0]
        #expect(ServerScanner.parseProcArgs(data) == ["node", "server.js", "--port=3000"])
    }

    @Test func restartScriptQuotesEveryWord() {
        let source = RestartSource(pid: 1, processGroup: 1, shellPID: 2, shellProcessGroup: 2,
                                   arguments: ["npm", "run", "dev", "it's"], folder: "/Users/me/My App")
        let body = ServersHandler.restartBody(source, label: "My App")
        #expect(body.contains("cd '/Users/me/My App' || exit 1"))
        #expect(body.contains("'npm' 'run' 'dev' 'it'\\''s'"))
        #expect(TerminalScript.quote("a'b") == "'a'\\''b'")
    }

    @Test func rows() {
        let server = ListeningServer(pid: 42, started: 1_000, name: "node", path: "/opt/homebrew/bin/node", folder: "/Users/me/web",
                                     ports: [5173, 24678], network: false, restart: nil)
        let row = ServerRow.row(server, id: server.id, cpu: nil, restarting: false,
                                now: Date(timeIntervalSince1970: 1_000 + 7_300), home: "/Users/me").fields
        #expect(row["id"] == .string("42:1000"))
        #expect(row["ref"] == .string("42:1000"))
        #expect(row["label"] == .string("web"))
        #expect(row["detail"] == .string(":5173 +1 · node · 2 h"))
        #expect(row["ports"] == .string(":5173, :24678"))
        #expect(row["kindSymbol"] == .string("macwindow"))
        #expect(row["scopeSymbol"] == .string("laptopcomputer") && row["scopeTone"] == .string("secondary"))
        #expect(row["canRestart"] == .bool(false))
        #expect(row["startedFrom"] == .string("Background service"))
        var home = server
        home.folder = "/Users/me"
        #expect(ServersHandler.label(home, home: "/Users/me") == "node")
    }

    @Test func restartKeepsTheRow() {
        let source = RestartSource(pid: 40, processGroup: 40, shellPID: 39, shellProcessGroup: 39,
                                   arguments: ["npm", "run", "dev"], folder: "/Users/me/web")
        let old = ListeningServer(pid: 42, started: 1_000, name: "node", path: "/opt/homebrew/bin/node", folder: "/Users/me/web",
                                  ports: [5173], network: true, restart: source)
        var new = old
        new.pid = 77
        new.started = 2_000
        #expect(ServerRow.stableID(old) == ServerRow.stableID(new))
        let rows = ServerRow.rows([], restarts: [old], cpu: [:], now: Date(timeIntervalSince1970: 2_000), home: "/Users/me")
        #expect(rows.count == 1 && rows[0].restarting)
        #expect(rows[0].fields["idle"] == .bool(false) && rows[0].fields["detail"] == .string("Opening Terminal on the Mac"))
    }
}

@Suite("Bluetooth widget")
struct BluetoothTests {
    @Test func kinds() {
        #expect(BluetoothKind(major: 0x04, minor: 0x06) == .headphones)
        #expect(BluetoothKind(major: 0x04, minor: 0x05) == .speaker)
        #expect(BluetoothKind(major: 0x05, minor: 0x10) == .keyboard)
        #expect(BluetoothKind(major: 0x05, minor: 0x20) == .pointer)
        #expect(BluetoothKind(major: 0x05, minor: 0x02) == .gameController)
        #expect(BluetoothKind(major: 0x02, minor: 0x03) == .phone)
        #expect(BluetoothKind(major: 0x00, minor: 0x00, name: "Magic Trackpad") == .pointer)
        #expect(BluetoothKind.keyboard.isInput && BluetoothKind.pointer.isInput && !BluetoothKind.headphones.isInput)
        #expect(BluetoothKind.other.symbol == "dot.radiowaves.left.and.right")
    }

    @Test func addresses() {
        #expect(BluetoothAddress.normalised("A4:83:E7:12:34:5F") == "a4-83-e7-12-34-5f")
        #expect(BluetoothAddress.isValid("a4-83-e7-12-34-5f"))
        #expect(!BluetoothAddress.isValid("a4-83-e7"))
        #expect(!BluetoothAddress.isValid("zz-83-e7-12-34-5f"))
    }

    @Test func profilerBatteries() {
        let json = #"""
        {"SPBluetoothDataType":[{"controller_properties":{"controller_state":"attrib_on"},
         "device_connected":[{"AirPods Pro":{"device_address":"AA:BB:CC:DD:EE:01","device_batteryLevelLeft":"80%",
           "device_batteryLevelRight":"75 %","device_batteryLevelCase":"40%"}},
          {"Speaker":{"device_address":"AA:BB:CC:DD:EE:02","device_batteryLevelMain":"55%"}},
          {"Mouse":{"device_address":"AA:BB:CC:DD:EE:03"}}],
         "device_not_connected":[{"Old":{"device_address":"AA:BB:CC:DD:EE:04","device_batteryLevelMain":"9%"}}]}]}
        """#
        let levels = SystemProfilerBattery.parse(Data(json.utf8))
        #expect(levels["aa-bb-cc-dd-ee-01"] == BluetoothBattery(left: 80, right: 75, box: 40))
        #expect(levels["aa-bb-cc-dd-ee-02"] == BluetoothBattery(main: 55))
        #expect(levels["aa-bb-cc-dd-ee-03"] == nil && levels["aa-bb-cc-dd-ee-04"] == nil)
        #expect(BluetoothBattery(left: 80, right: 75, box: 40).text == "L 80% · R 75% · Case 40%")
    }

    @Test func rows() {
        let keyboard = BluetoothDeviceInfo(address: "AA:BB:CC:DD:EE:05", name: "Magic Keyboard", kind: .keyboard, connected: true,
                                           battery: BluetoothBattery(main: 64))
        let row = BluetoothHandler.row(keyboard)
        #expect(row["id"] == .string("aa-bb-cc-dd-ee-05"))
        #expect(row["status"] == .string("Connected · 64%"))
        #expect(row["input"] == .bool(true) && row["output"] == .bool(false) && row["notConnected"] == .bool(false))
        let headphones = BluetoothDeviceInfo(address: "aa-bb-cc-dd-ee-06", name: "Buds", kind: .headphones, connected: false)
        #expect(BluetoothHandler.row(headphones)["status"] == .string("Not connected"))
        #expect(BluetoothHandler.row(headphones)["input"] == .bool(false))
        #expect(BluetoothHandler.row(headphones)["nameTone"] == .string("secondary"))
        #expect(headphones.symbol == "earbuds")
        let mouse = BluetoothDeviceInfo(address: "aa-bb-cc-dd-ee-07", name: "Magic Mouse", kind: .pointer, connected: true,
                                        battery: BluetoothBattery(main: 15))
        let mouseRow = BluetoothHandler.row(mouse)
        #expect(mouseRow["battery"] == .string("15%") && mouseRow["batteryLow"] == .string("Low"))
        #expect(mouseRow["batterySymbol"] == .string("battery.25percent") && mouseRow["batteryTone"] == .string("critical"))
        #expect(mouse.symbol == "magicmouse")
        #expect(BluetoothBattery(main: 64).symbol == "battery.75percent")
        #expect(BluetoothBattery(left: 80, right: 75).symbol.isEmpty)
    }
}

@Suite("Servers and Bluetooth catalog")
struct ServersBluetoothCatalogTests {
    /// Level 8 draws the design; levels 3–7 the fallback.
    @Test func validAtLevels3To8() throws {
        let data = try JSONEncoder().encode(WidgetCatalog(catalogVersion: 1, widgets: ServersWidgets.all + BluetoothWidgets.all))
        for level in [3, 6, 8] {
            let report = CatalogLoader.load(data, rendererLevel: level)
            #expect(report.catalogError == nil)
            for widget in report.widgets {
                switch widget.status {
                case .ready where level == 8, .fallback where level < 8: continue
                default:
                    Issue.record("level \(level) \(widget.id): \(widget.status)")
                    continue
                }
            }
        }
    }

    @Test func operationsAreRegistered() {
        for op in [OperationID.serversStop, .serversRestart, .bluetoothConnect, .bluetoothDisconnect, .bluetoothDisconnectInput] {
            #expect(OperationRegistry.v1[op] != nil, "\(op.rawValue)")
        }
    }
}
