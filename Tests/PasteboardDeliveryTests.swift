import AppKit

@main
enum PasteboardDeliveryTests {
    @MainActor static func main() async throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let writer = PasteboardDelivery(pasteboard: board)
        let editor = NSTextView()
        editor.isRichText = false
        var posted = 0
        let first = Task { @MainActor in
            await writer.paste("中文第一段。", isCurrent: { true }) {
                posted += 1
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { editor.readSelection(from: board) }
                return true
            }
        }
        while posted == 0 { await Task.yield() }
        let second = Task { @MainActor in
            await writer.paste("🙂第二段。", isCurrent: { true }) {
                posted += 1
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { editor.readSelection(from: board) }
                return true
            }
        }
        let firstResult = await first.value
        let secondResult = await second.value
        assert(firstResult && secondResult)
        assert(editor.string == "中文第一段。🙂第二段。", "Queued pastes must not both consume the second clipboard payload")

        let cancelled = Task { @MainActor in
            await writer.paste("取消前已发送。", isCurrent: { true }) {
                posted += 1
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { editor.readSelection(from: board) }
                return true
            }
        }
        while posted < 3 { await Task.yield() }
        cancelled.cancel()
        let copy = Task { @MainActor in await writer.copy("完整结果") }
        _ = await cancelled.value
        let copied = await copy.value
        assert(copied && editor.string.hasSuffix("取消前已发送。"))
        assert(board.string(forType: .string) == "完整结果", "Manual copy must recover after the bounded in-flight hold")

        let moved = await writer.paste("wrong target", isCurrent: { false }) { fatalError("Wrong target received keys") }
        assert(!moved && board.string(forType: .string) == "完整结果")
        let lost = await writer.paste("dropped by external app", isCurrent: { true }) { true }
        assert(lost, "API reports posted, not external text confirmation")
        let resumed = await writer.paste("继续输入。", isCurrent: { true }) {
            editor.readSelection(from: board)
            return true
        }
        assert(resumed && editor.string.hasSuffix("继续输入。"), "An unverifiable external paste must not deadlock future recordings")

        var blockerSent = false
        let blocker = Task { @MainActor in
            await writer.paste("正在消费。", isCurrent: { true }) { blockerSent = true; return true }
        }
        while !blockerSent { await Task.yield() }
        let neverPost = Task { @MainActor in
            await writer.paste("cancelled in queue", isCurrent: { true }) { fatalError("Cancelled queued request posted") }
        }
        await Task.yield()
        neverPost.cancel()
        _ = await blocker.value
        let skipped = await neverPost.value
        assert(!skipped)
        print("PASS: native delayed clipboard consumption, burst ordering, cancellation hold, queued cancellation, target guard, manual copy and future-session recovery; no window or AX text prerequisite")
    }
}
