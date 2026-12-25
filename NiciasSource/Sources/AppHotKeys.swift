import AppKit
import Carbon

enum HotkeyTarget: Equatable {
    case palette
    case musicLibrary
    case workflow(workflowID: UUID, triggerID: UUID)
}

/// Labels may differ for the same physical key (keyboard layout, localized names).
struct HotKeyChord: Hashable {
    let code: UInt32
    let modifiers: UInt32

    init(_ combo: KeyCombo) {
        code = combo.keyCode
        modifiers = combo.modifiers
    }
}

struct HotKeyPlan {
    struct Binding {
        let combo: KeyCombo
        let target: HotkeyTarget
        let label: String
    }

    private(set) var bindings: [HotKeyChord: Binding] = [:]
    private(set) var doubleTaps: [DoubleTapKey: HotkeyTarget] = [:]
    private(set) var warnings: [String] = []

    init(config: AppConfig, workflows: [Workflow]) {
        if let combo = config.mainHotkey { add(combo, .palette, "唤出主面板") }
        if let combo = config.builtIns.activeMusicHotkey { add(combo, .musicLibrary, "打开音乐库") }
        for workflow in workflows.filter(\.enabled).sorted(by: { $0.sortOrder < $1.sortOrder }) {
            for node in workflow.nodes where node.enabled {
                let target = HotkeyTarget.workflow(workflowID: workflow.id, triggerID: node.id)
                switch node.kind {
                case .triggerHotkey, .triggerPrompt:
                    if let combo = node.hotkey { add(combo, target, "工作流「\(workflow.name)」") }
                case .triggerDoubleTap:
                    for key in DoubleTapKey.allCases where node.doubleTapKey.matches(key) && doubleTaps[key] == nil {
                        doubleTaps[key] = target
                    }
                default:
                    break
                }
            }
        }
    }

    private mutating func add(_ combo: KeyCombo, _ target: HotkeyTarget, _ label: String) {
        let chord = HotKeyChord(combo)
        if let first = bindings[chord] {
            warnings.append("\(label) 的 \(combo.display) 已由\(first.label)使用")
        } else {
            bindings[chord] = Binding(combo: combo, target: target, label: label)
        }
    }
}

@MainActor
protocol HotKeyBackend: AnyObject {
    func register(_ chord: HotKeyChord, id: UInt32) throws
    func unregister(_ id: UInt32)
    func shutdown()
}

@MainActor
private final class CarbonHotKeys: HotKeyBackend {
    private var refs: [UInt32: EventHotKeyRef] = [:]
    private var handler: EventHandlerRef?
    private nonisolated static let signature: OSType = 0x504C474D

    private func installHandler() throws {
        guard handler == nil else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let callback: EventHandlerUPP = { _, event, _ in
            var key = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                           EventParamType(typeEventHotKeyID), nil,
                                           MemoryLayout<EventHotKeyID>.size, nil, &key)
            guard status == noErr, key.signature == CarbonHotKeys.signature else {
                return OSStatus(eventNotHandledErr)
            }
            let id = key.id
            DispatchQueue.main.async { HotKeyManager.shared.receive(id) }
            return noErr
        }
        let status = InstallEventHandler(GetApplicationEventTarget(), callback, 1, &spec, nil, &handler)
        guard status == noErr, handler != nil else {
            throw AppError("无法安装快捷键事件处理器（\(status)）")
        }
    }

    func register(_ chord: HotKeyChord, id: UInt32) throws {
        try installHandler()
        var ref: EventHotKeyRef?
        let identifier = EventHotKeyID(signature: Self.signature, id: id)
        let status = RegisterEventHotKey(chord.code, chord.modifiers, identifier, GetApplicationEventTarget(), 0, &ref)
        guard status == noErr, let ref else {
            throw AppError("注册失败（\(status)），可能已被系统或其他应用占用")
        }
        refs[id] = ref
    }

    func unregister(_ id: UInt32) {
        if let ref = refs.removeValue(forKey: id) { UnregisterEventHotKey(ref) }
    }

    func shutdown() {
        for id in Array(refs.keys) { unregister(id) }
        if let handler { RemoveEventHandler(handler) }
        handler = nil
    }
}

@MainActor
final class HotKeyManager {
    static let shared = HotKeyManager(backend: CarbonHotKeys())
    var onPress: ((HotkeyTarget) -> Void)?
    private let backend: any HotKeyBackend
    private var nextID: UInt32 = 0
    private var ids: [HotKeyChord: UInt32] = [:]
    private var targets: [UInt32: HotkeyTarget] = [:]

    init(backend: any HotKeyBackend) { self.backend = backend }

    func receive(_ id: UInt32) {
        if let target = targets[id] { onPress?(target) }
    }

    private func acquire(_ chord: HotKeyChord, target: HotkeyTarget) throws {
        // Never reuse an old event ID when reordering or reassigning a trigger.
        nextID &+= 1
        try backend.register(chord, id: nextID)
        ids[chord] = nextID
        targets[nextID] = target
    }

    private func release(_ chord: HotKeyChord) {
        guard let id = ids.removeValue(forKey: chord) else { return }
        targets.removeValue(forKey: id)
        backend.unregister(id)
    }

    func apply(_ plan: HotKeyPlan) -> [String] {
        var warnings = plan.warnings
        for (chord, id) in ids where plan.bindings[chord]?.target != targets[id] {
            release(chord)
        }
        for (chord, binding) in plan.bindings where ids[chord] == nil {
            do { try acquire(chord, target: binding.target) }
            catch { warnings.append("\(binding.label)（\(binding.combo.display)）\(error.localizedDescription)") }
        }
        return warnings
    }

    /// Register all new chords before retiring either old shortcut. If either registration
    /// or persistence fails, discard only the reservations made by this transaction.
    func saveSettings(_ config: AppConfig, replacing old: AppConfig, workflows: [Workflow],
                      persist: (AppConfig) throws -> Void) throws -> [String] {
        try config.builtIns.validate()
        if let main = config.mainHotkey, let music = config.builtIns.activeMusicHotkey,
           HotKeyChord(main) == HotKeyChord(music) {
            throw AppError("主面板与音乐库不能同时使用 \(main.display)")
        }
        var workflowConfig = AppConfig(mainHotkey: nil)
        workflowConfig.builtIns.musicEnabled = false
        let workflowsOnly = HotKeyPlan(config: workflowConfig, workflows: workflows)
        let changes: [(KeyCombo?, KeyCombo?, HotkeyTarget)] = [
            (config.mainHotkey, old.mainHotkey, .palette),
            (config.builtIns.activeMusicHotkey, old.builtIns.activeMusicHotkey, .musicLibrary)
        ]
        var reserved: [HotKeyChord] = []
        var reassigned: [UInt32: HotkeyTarget] = [:]
        do {
            for (newKey, oldKey, target) in changes {
                guard let newKey else { continue }
                let chord = HotKeyChord(newKey)
                guard oldKey.map(HotKeyChord.init) != chord else { continue }
                if let conflict = workflowsOnly.bindings[chord] {
                    throw AppError("\(newKey.display) 已由\(conflict.label)使用")
                }
                if let id = ids[chord] {
                    // Moving a registered chord between the two built-ins needs no Carbon call.
                    reassigned[id] = target
                } else {
                    do { try acquire(chord, target: target) }
                    catch { throw AppError("\(newKey.display) \(error.localizedDescription)") }
                    reserved.append(chord)
                }
            }
            try persist(config)
        } catch {
            for chord in reserved { release(chord) }
            throw error
        }
        for (id, target) in reassigned { targets[id] = target }
        return apply(HotKeyPlan(config: config, workflows: workflows))
    }

    func shutdown() {
        onPress = nil
        ids.removeAll()
        targets.removeAll()
        backend.shutdown()
    }
}

struct ScreenshotShortcut: Equatable {
    enum State: String {
        case registered = "已注册"
        case shadowed = "已由其他功能占用"
        case unavailable = "未注册，检查系统或其他应用占用"
    }
    let key: String
    let workflow: String
    let state: State
    var duplicates = 0
}

extension HotKeyManager {
    // Compare the saved workflow graph with Carbon's actual reservations, not
    // the unsaved draft in Settings. A duplicate isn't a system-level failure.
    func screenshotShortcuts(config: AppConfig, workflows: [Workflow]) -> [ScreenshotShortcut] {
        let plan = HotKeyPlan(config: config, workflows: workflows)
        var result: [ScreenshotShortcut] = []
        var rowByKey: [HotKeyChord: Int] = [:]
        for flow in workflows.filter(\.enabled).sorted(by: { $0.sortOrder < $1.sortOrder }) {
            guard flow.nodes.contains(where: { $0.enabled && $0.kind == .screenshot }) else { continue }
            let graph = WorkflowGraph(flow)
            for node in flow.nodes where node.enabled && (node.kind == .triggerHotkey || node.kind == .triggerPrompt) {
                guard let key = node.hotkey, graph.requirements(from: node.id).screenshot else { continue }
                let chord = HotKeyChord(key)
                if let row = rowByKey[chord] {
                    result[row].duplicates += 1
                    continue
                }
                rowByKey[chord] = result.count
                let expected = HotkeyTarget.workflow(workflowID: flow.id, triggerID: node.id)
                let state: ScreenshotShortcut.State
                if plan.bindings[chord]?.target != expected {
                    state = .shadowed
                } else {
                    state = ids[chord].flatMap { targets[$0] } == expected ? .registered : .unavailable
                }
                result.append(ScreenshotShortcut(key: key.display,
                    workflow: "\(flow.name) · \(flow.id.uuidString.prefix(8))", state: state))
            }
        }
        return result
    }
}
