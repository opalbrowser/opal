import Foundation
import Testing
@testable import Opal

@MainActor
struct GeminiToolErrorTests {
    @Test func theRecordedCLIToolErrorShapeIsAcceptedForABrowserHookDenial() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/GeminiRegistry/hook-denial.ndjson")
        // Replay the real CLI's exact ERROR event shape under the browser
        // hook's reason. The original text-only transcript still must fail.
        let recorded = try String(contentsOf: file, encoding: .utf8)
            .replacingOccurrences(of: "Opal text-only chats do not run tools.", with: "Opal gives Gemini only its own browser tools.")
        var stream = GeminiStream(opalTools: true)
        _ = try stream.prompt("The recorded hook probe")
        let events = stream.receive(Data(recorded.utf8)) + stream.end(code: 0)
        #expect(!events.contains { if case .failed = $0 { return true }; return false })
        #expect(events.contains { if case .step(let item) = $0 { return item.name == "run_command" && item.state == .failed }; return false })
        #expect(events.contains { if case .result(let result) = $0 { return result.succeeded }; return false })
    }

    private func step(_ stream: inout GeminiStream, index: Int, state: String, name: String,
                      error: [String: String]? = nil, type: String = "tool") throws -> [GeminiStream.Event] {
        var tool: [String: Any] = ["name": name]
        if let error { tool["error"] = error }
        return stream.receive(try GeminiRunnerTests.line(["event": "step_update", "step_update": [
            "conversation_id": "G1", "step_index": index, "state": state, "step_type": type,
            "tool_name": name, "tool_info": tool]]))
    }

    /// Real agy 1.4.4 hook-denial transcripts use ERROR, not DONE, for
    /// a denied tool. The CLI must be allowed to recover through Opal.
    @Test func nativeErrorDeniedByOpalCanRecoverThroughItsBrowserTools() throws {
        var stream = GeminiStream(opalTools: true)
        _ = try stream.prompt("Read the page using Opal")
        _ = try GeminiRunnerTests.initialize(&stream)
        _ = try step(&stream, index: 1, state: "ACTIVE", name: "list_resources")
        let ended = try step(&stream, index: 1, state: "ERROR", name: "list_resources", error: [
            "type": "TOOL_ERROR", "message": "tool call denied by pre-tool hook: Opal gives Gemini only its own browser tools."])
        #expect(!stream.broken)
        #expect(ended.contains { if case .step(let item) = $0 { return item.state == .failed }; return false })
        let browser = try step(&stream, index: 2, state: "DONE", name: GeminiRunnerTests.opalTool)
        #expect(browser.contains { if case .step(let item) = $0 { return item.state == .done }; return false })
        #expect(try GeminiRunnerTests.result(&stream)?.succeeded == true)
        #expect(stream.end(code: 0).isEmpty)
    }

    @Test(arguments: [true, false])
    func aOpalToolErrorIsTerminalFailureEvenWithoutAnErrorObject(hasError: Bool) throws {
        var stream = GeminiStream(opalTools: true)
        _ = try stream.prompt("Read the page")
        _ = try GeminiRunnerTests.initialize(&stream)
        let events = try step(&stream, index: 1, state: "ERROR", name: GeminiRunnerTests.opalTool,
                              error: hasError ? ["type": "TOOL_ERROR", "message": "Could not open page"] : nil)
        #expect(!stream.broken, "A valid ERROR tool event must remain a typed failure")
        #expect(events.contains { if case .step(let item) = $0 { return item.state == .failed }; return false })
        #expect(try GeminiRunnerTests.result(&stream)?.succeeded == false)
    }

    @Test(arguments: [true, false])
    func aLaterSuccessfulOpalToolRecoversARecoverableOpalToolError(hasError: Bool) throws {
        var stream = GeminiStream(opalTools: true)
        _ = try stream.prompt("Read the page")
        _ = try GeminiRunnerTests.initialize(&stream)
        let failed = try step(&stream, index: 1, state: "ERROR", name: GeminiRunnerTests.opalTool,
                              error: hasError ? ["type": "TOOL_ERROR", "message": "Could not open page"] : nil)
        #expect(!stream.broken)
        #expect(failed.contains { if case .step(let item) = $0 { return item.state == .failed }; return false })
        let recovered = try step(&stream, index: 2, state: "DONE", name: GeminiRunnerTests.opalTool)
        #expect(recovered.contains { if case .step(let item) = $0 { return item.state == .done }; return false })
        #expect(try GeminiRunnerTests.result(&stream)?.succeeded == true)
        #expect(stream.end(code: 0).isEmpty)
    }

    @Test func denialWordsInSuccessfulToolOutputDoNotFailTheTurn() throws {
        var stream = GeminiStream(opalTools: true)
        _ = try stream.prompt("Read the page")
        _ = try GeminiRunnerTests.initialize(&stream)
        let events = stream.receive(try GeminiRunnerTests.line(["event": "step_update", "step_update": [
            "conversation_id": "G1", "step_index": 1, "state": "DONE", "step_type": "tool",
            "tool_name": GeminiRunnerTests.opalTool, "tool_info": ["output": "Colab says: permission denied for this account."]]]))
        #expect(events.contains { if case .step(let item) = $0 { return item.state == .done }; return false })
        #expect(try GeminiRunnerTests.result(&stream)?.succeeded == true)
        #expect(stream.end(code: 0).isEmpty)
    }

    @Test func denialOutputOnAFailedOpalToolStillFailsEvenAfterALaterSuccess() throws {
        var stream = GeminiStream(opalTools: true)
        _ = try stream.prompt("Read the page")
        _ = try GeminiRunnerTests.initialize(&stream)
        let events = stream.receive(try GeminiRunnerTests.line(["event": "step_update", "step_update": [
            "conversation_id": "G1", "step_index": 1, "state": "ERROR", "step_type": "tool",
            "tool_name": GeminiRunnerTests.opalTool, "tool_info": ["output": "headless mode cannot prompt for approval, auto-denied"]]]))
        #expect(events.contains { if case .step(let item) = $0 { return item.state == .failed }; return false })
        _ = try step(&stream, index: 2, state: "DONE", name: GeminiRunnerTests.opalTool)
        #expect(try GeminiRunnerTests.result(&stream)?.succeeded == false)
    }

    @Test func structuredMCPErrorWithDenialContentStillFailsEvenAfterALaterSuccess() throws {
        var stream = GeminiStream(opalTools: true)
        _ = try stream.prompt("Read the page")
        _ = try GeminiRunnerTests.initialize(&stream)
        let events = stream.receive(try GeminiRunnerTests.line(["event": "step_update", "step_update": [
            "conversation_id": "G1", "step_index": 1, "state": "DONE", "step_type": "tool",
            "tool_name": GeminiRunnerTests.opalTool,
            "tool_info": ["output": ["isError": true, "content": [["type": "text", "text": "permission denied"]]]]]]))
        #expect(events.contains { if case .step(let item) = $0 { return item.state == .failed }; return false })
        _ = try step(&stream, index: 2, state: "DONE", name: GeminiRunnerTests.opalTool)
        #expect(try GeminiRunnerTests.result(&stream)?.succeeded == false)
    }

    @Test func aNativeRecoveryNeverErasesALaterOpalToolFailure() throws {
        var stream = GeminiStream(opalTools: true)
        _ = try stream.prompt("Read through Opal")
        _ = try GeminiRunnerTests.initialize(&stream)
        _ = try step(&stream, index: 1, state: "ERROR", name: "list_resources", error: [
            "type": "TOOL_ERROR", "message": "Opal gives Gemini only its own browser tools."])
        _ = try step(&stream, index: 2, state: "ERROR", name: GeminiRunnerTests.opalTool)
        stream.diagnostic("list_resources auto-denied by Opal's pre-tool hook.\n")
        #expect(try GeminiRunnerTests.result(&stream)?.succeeded == false)
    }

    @Test(arguments: ["ERROR", "DONE"])
    func anUnconfirmedNativeTerminalStepStillFailsClosed(state: String) throws {
        var stream = GeminiStream(opalTools: true)
        _ = try stream.prompt("Use Opal only")
        _ = try GeminiRunnerTests.initialize(&stream)
        _ = try step(&stream, index: 1, state: state, name: "run_command",
                     error: state == "ERROR" ? ["type": "TOOL_ERROR", "message": "Unknown error"] : nil)
        #expect(stream.broken)
        #expect(try GeminiRunnerTests.result(&stream) == nil)
    }

    @Test func toolErrorNeverGrantsToolsToATextChat() throws {
        var stream = GeminiStream()
        _ = try stream.prompt("Text only")
        _ = try GeminiRunnerTests.initialize(&stream)
        _ = try step(&stream, index: 1, state: "ERROR", name: "list_resources", error: [
            "type": "TOOL_ERROR", "message": "tool call denied by pre-tool hook: Opal text-only chats do not run tools."])
        #expect(stream.broken)
    }

    @Test(arguments: ["ERROR", "CANCELED", "future-state"])
    func unsupportedResponseStatesRemainInvalid(state: String) throws {
        var stream = GeminiStream()
        _ = try stream.prompt("Answer")
        _ = try GeminiRunnerTests.initialize(&stream)
        _ = try step(&stream, index: 1, state: state, name: "", type: "agent_response")
        #expect(stream.broken)
    }
}
