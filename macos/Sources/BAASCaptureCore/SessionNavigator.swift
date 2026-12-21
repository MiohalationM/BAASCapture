import Foundation

/// Pure deterministic To-Do workflow navigator: tracks active task, skips, auto-advance, and retake.
public struct SessionNavigator: Sendable, Equatable {
    public var tasks: [CaptureTaskItem]
    public var gapsOnly: Bool
    public var activeKey: String?
    public var lastCapturedKey: String?
    public var skippedKeys: Set<String>

    public init(
        tasks: [CaptureTaskItem] = [],
        gapsOnly: Bool = false,
        activeKey: String? = nil,
        lastCapturedKey: String? = nil,
        skippedKeys: Set<String> = []
    ) {
        self.tasks = tasks
        self.gapsOnly = gapsOnly
        self.activeKey = activeKey
        self.lastCapturedKey = lastCapturedKey
        self.skippedKeys = skippedKeys
        ensureValidActiveKey()
    }

    public var visibleTasks: [CaptureTaskItem] {
        if gapsOnly {
            return tasks.filter { $0.audit.hasGap || $0.isCaptured }
        }
        return tasks
    }

    public var activeTask: CaptureTaskItem? {
        guard let activeKey else { return visibleTasks.first }
        return visibleTasks.first { $0.key == activeKey } ?? visibleTasks.first
    }

    public var lastCapturedTask: CaptureTaskItem? {
        guard let lastCapturedKey else { return nil }
        return tasks.first { $0.key == lastCapturedKey && $0.isCaptured }
    }

    public var capturedCount: Int {
        visibleTasks.filter(\.isCaptured).count
    }

    public var totalCount: Int {
        visibleTasks.count
    }

    public var isAllCaptured: Bool {
        totalCount > 0 && visibleTasks.allSatisfy { task in
            guard let capture = task.capture else { return false }
            return !capture.quality.isError
        }
    }

    public mutating func ensureValidActiveKey() {
        let list = visibleTasks
        guard !list.isEmpty else {
            activeKey = nil
            return
        }
        if let activeKey, list.contains(where: { $0.key == activeKey }) {
            return
        }
        if let firstPending = list.first(where: { !$0.isCaptured && !skippedKeys.contains($0.key) }) {
            activeKey = firstPending.key
        } else if let firstUncaptured = list.first(where: { !$0.isCaptured }) {
            activeKey = firstUncaptured.key
        } else {
            activeKey = list.first?.key
        }
    }

    public mutating func select(key: String) {
        if visibleTasks.contains(where: { $0.key == key }) {
            activeKey = key
        }
    }

    /// Record a freshly captured item, mark it checked, pin it in review strip, and auto-advance to next uncaptured item.
    public mutating func recordCapture(_ record: CaptureRecord) {
        guard let idx = tasks.firstIndex(where: { $0.key == record.key }) else { return }
        tasks[idx].capture = record
        skippedKeys.remove(record.key)
        lastCapturedKey = record.key
        // A selection made while waiting for the device takes precedence over auto-advance.
        guard activeKey == record.key else { return }

        // A failed quality check needs an immediate retake. Keep the task focused
        // instead of silently advancing past a frame that cannot be used.
        if record.quality.isError {
            activeKey = record.key
            return
        }

        // Advance to the next uncaptured, non-skipped task in visible order
        let list = visibleTasks
        if let curPos = list.firstIndex(where: { $0.key == record.key }) {
            let after = list[(curPos + 1)...]
            let before = list[..<curPos]
            if let next = after.first(where: { !$0.isCaptured && !skippedKeys.contains($0.key) }) {
                activeKey = next.key
                return
            }
            if let wrap = before.first(where: { !$0.isCaptured && !skippedKeys.contains($0.key) }) {
                activeKey = wrap.key
                return
            }
            if let skippedNext = (Array(after) + Array(before)).first(where: { !$0.isCaptured }) {
                activeKey = skippedNext.key
                return
            }
        }
    }

    /// Skip the current active item and jump to the next item in the list.
    public mutating func skipCurrent() {
        let list = visibleTasks
        guard let curKey = activeTask?.key,
              let curPos = list.firstIndex(where: { $0.key == curKey }) else { return }
        if !list[curPos].isCaptured {
            skippedKeys.insert(curKey)
        }
        let nextPos = (curPos + 1) % list.count
        activeKey = list[nextPos].key
    }

    /// Move to the previous item in the visible list.
    public mutating func movePrevious() {
        let list = visibleTasks
        guard let curKey = activeTask?.key,
              let curPos = list.firstIndex(where: { $0.key == curKey }) else { return }
        let prevPos = (curPos - 1 + list.count) % list.count
        activeKey = list[prevPos].key
    }

    /// Clear a captured item (e.g. before retaking) and focus it immediately.
    @discardableResult
    public mutating func prepareRetakeLast() -> String? {
        guard let key = lastCapturedTask?.key else { return nil }
        clearCapture(key: key)
        return key
    }

    public mutating func clearCapture(key: String) {
        guard let idx = tasks.firstIndex(where: { $0.key == key }) else { return }
        tasks[idx].capture = nil
        skippedKeys.remove(key)
        // Never turn a repeated retake hotkey into a delete of another frame.
        if lastCapturedKey == key { lastCapturedKey = nil }
        if !tasks[idx].audit.hasGap { gapsOnly = false }
        activeKey = key
    }
}
