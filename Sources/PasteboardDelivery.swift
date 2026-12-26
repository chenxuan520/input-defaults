import AppKit
import OSLog

@MainActor
final class PasteboardDelivery {
    static let shared = PasteboardDelivery()
    private let pasteboard: NSPasteboard
    private var tail: Task<Bool, Never>?
    private let logger = VoiceDiagnostics.logger("paste")

    init(pasteboard: NSPasteboard = .general) { self.pasteboard = pasteboard }

    func copy(_ text: String) async -> Bool {
        await submit(text, isCurrent: { true }, post: nil)
    }

    func paste(_ text: String, isCurrent: @escaping () -> Bool, post: @escaping () async -> Bool) async -> Bool {
        await submit(text, isCurrent: isCurrent, post: post)
    }

    private func submit(_ text: String, isCurrent: @escaping () -> Bool, post: (() async -> Bool)?) async -> Bool {
        let previous = tail
        let task = Task { @MainActor [pasteboard, logger] in
            _ = await previous?.value
            guard !Task.isCancelled, isCurrent() else {
                logger.notice("delivery_skipped reason=cancelled_or_target_changed")
                return false
            }
            pasteboard.clearContents()
            guard pasteboard.setString(text, forType: .string) else {
                logger.error("delivery_failed reason=clipboard_write")
                return false
            }
            guard let post else { return true }
            do { try await Task.sleep(for: .milliseconds(50)) }
            catch { return false }
            guard !Task.isCancelled, isCurrent() else { return false }
            guard await post() else {
                logger.error("delivery_failed reason=event_creation")
                return false
            }
            logger.notice("paste_posted characters=\(text.count)")
            // CGEvent没有消费回执；串行保留剪贴板350ms给目标处理，不能据此宣称文字已落地。
            // 已投递按键的保留期独立于录音取消，后续复制和录音仍须等待它结束。
            let hold = Task { try? await Task.sleep(for: .milliseconds(350)) }
            _ = await hold.value
            logger.notice("paste_hold_released")
            return true
        }
        tail = task
        return await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
    }
}
