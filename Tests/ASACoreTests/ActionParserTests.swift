import XCTest
@testable import ASACore

final class ActionParserTests: XCTestCase {
    func testParseSingleAcceptsStructuredActions() throws {
        let cases: [(String, ActionKind)] = [
            (#"{"type":"read","path":"/tmp/a.txt"}"#, .read),
            (#"{"type":"write","path":"/tmp/a.txt","content":"x"}"#, .write),
            (#"{"type":"edit","path":"/tmp/a.txt","old_string":"a","new_string":"b"}"#, .edit),
            (#"{"type":"multiedit","path":"/tmp/a.txt","edits":[{"old_string":"a","new_string":"b"}]}"#, .multiedit),
            (#"{"type":"evidence_read","path":"README.md"}"#, .evidenceRead),
            (#"{"type":"grep","pattern":"NEEDLE","glob":"src/**/*.go"}"#, .grep),
            (#"{"type":"glob","pattern":"src/**/*.go"}"#, .glob),
            (#"{"type":"semantic_search","query":"runtime"}"#, .semanticSearch),
            (#"{"type":"WebFetch","url":"https://example.com"}"#, .webFetch),
            (#"{"type":"WebSearch","query":"minigo docs"}"#, .webSearch)
        ]
        for (raw, kind) in cases {
            guard case .action(let proposal) = try ActionParser.parseSingle(raw) else { return XCTFail("expected action") }
            XCTAssertEqual(proposal.type, kind)
        }
    }

    func testParseSingleTrimsActionFields() throws {
        guard case .action(let proposal) = try ActionParser.parseSingle(#"{"type":"read","path":" README.md "}"#) else { return XCTFail("expected action") }
        XCTAssertEqual(proposal.path, "README.md")
    }

    func testParseSingleReturnsFinalTextForNonJSON() throws {
        XCTAssertEqual(try ActionParser.parseSingle(" done "), .finalText("done"))
    }

    func testParseSingleReturnsEmptyFinalTextForEmptyOutput() throws {
        XCTAssertEqual(try ActionParser.parseSingle(" \n "), .finalText(""))
    }

    func testParseSingleRejectsInvalidAction() {
        let invalid = [
            #"{"type":"edit","path":"/tmp/a.txt"}"#,
            #"{"type":"multiedit","path":"/tmp/a.txt","edits":[]}"#,
            #"{"type":"evidence_read"}"#,
            #"{"type":"grep"}"#,
            #"{"type":"glob"}"#,
            #"{"type":"semantic_search"}"#,
            #"{"type":"web_fetch"}"#,
            #"{"type":"web_search"}"#,
            #"{"type":"unknown"}"#
        ]
        for raw in invalid {
            XCTAssertThrowsError(try ActionParser.parseSingle(raw), raw)
        }
    }

    func testParseSingleRejectsMalformedLeadingJSON() {
        XCTAssertThrowsError(try ActionParser.parseSingle(#"{"type":"read","path":"README.md""#))
    }

    func testParseSingleExtractsActionFromProse() throws {
        let raw = "I will inspect the docs first.\n```json\n{\"type\":\"web_search\",\"query\":\"OpenAI Responses API docs\",\"limit\":3}\n```"
        guard case .action(let proposal) = try ActionParser.parseSingle(raw) else { return XCTFail("expected action") }
        XCTAssertEqual(proposal.type, .webSearch)
        XCTAssertEqual(proposal.query, "OpenAI Responses API docs")
        XCTAssertEqual(proposal.limit, 3)
    }

    func testParseSinglePrefersFirstValidActionInMixedOutput() throws {
        let raw = #"""
I'll do two steps.
{"type":"web_search","query":"OpenAI Responses API docs","limit":5}
{"type":"web_fetch","url":"https://platform.openai.com/docs/api-reference/responses"}
"""#
        guard case .action(let proposal) = try ActionParser.parseSingle(raw) else { return XCTFail("expected action") }
        XCTAssertEqual(proposal.type, .webSearch)
        XCTAssertEqual(proposal.query, "OpenAI Responses API docs")
    }

    func testObjectCandidatesIgnoreBracesInsideStrings() {
        let raw = #"prefix {"type":"write","path":"/tmp/a.txt","content":"{not json}"} suffix {"type":"read","path":"/tmp/b.txt"}"#
        let candidates = ActionParser.objectCandidates(in: raw)
        XCTAssertEqual(candidates.count, 2)
        XCTAssertTrue(candidates[0].contains(#"{not json}"#))
    }
}
