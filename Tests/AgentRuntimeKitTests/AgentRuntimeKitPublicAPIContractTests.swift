import XCTest
import AgentRuntimeKit

/// Public-API boundary contract for AgentRuntimeKit (the first migrate.md
/// extraction). The deep behavior pins live in the per-family suites that
/// moved with the code; this file pins two things those suites cannot:
/// (1) every vocabulary family RepoPrompt consumes stays PUBLIC — this file
/// deliberately imports WITHOUT `@testable`, so any accidental
/// de-publicizing breaks compilation — and (2) the identifier/raw-value
/// formats that cross the package boundary as persisted or wire identity.
final class AgentRuntimeKitPublicAPIContractTests: XCTestCase {
	// Compile-time public-visibility pins, one alias per vocabulary family.
	// A tuple type references each member type without needing constructible
	// values; removal or de-publicizing of any member is a compile error.
	private typealias SessionFamily = (AgentSessionRunState, AgentSessionMeta, AgentSessionDataError, AgentSessionIndexEntry, AgentContextUsage)
	private typealias TranscriptFamily = (AgentTranscript, AgentTranscriptTurn, AgentTranscriptActivity, AgentTranscriptToolExecution, AgentTranscriptCompactionFrontier, AgentTranscriptCompactionMode, AgentTranscriptImportPolicy)
	private typealias ChatFamily = (AgentChatItem, AgentChatItemPersist, AgentDisplayableText, AgentChatItemKind)
	private typealias AttachmentFamily = (AgentImageAttachment, AgentImageSource, AgentTaggedFileAttachment)
	private typealias ApprovalFamily = (AgentApprovalRequest, AgentApprovalDecision, AgentApprovalKind, AgentPermissionsRequest, AgentMCPElicitationRequest)
	private typealias InteractionFamily = (AgentAskUserInteraction, AgentAskUserQuestion, AgentAskUserResponse, AgentRequestUserInputRequest, AgentRequestUserInputResponse, UserQuestionResponse, UserInstructionResponse)
	private typealias WorkflowFamily = (AgentWorkflow, AgentWorkflowDefinition)
	private typealias IdentifierFamily = (AgentModelSelectionID, AgentProviderBindingID, AgentApprovalRequestID, CodexAppServerRequestID)
	private typealias PolicyFamily = (AgentTaggedPathParser, AgentTurnMessageComposition, AgentTranscriptTextExtraction, AgentTranscriptDurableFrontierSupport, SlashSkillTokenizer, PendingSlashSkillInvocationEnvelope, PerKeyTaskStore<String>)

	func testRunStateRawIdentitySurvivesCodableRoundTrip() throws {
		// AgentSessionRunState raw strings are persisted session identity.
		let states: [AgentSessionRunState] = [.idle, .waitingForApproval, .failed]
		let encoded = try JSONEncoder().encode(states)
		XCTAssertEqual(
			String(data: encoded, encoding: .utf8),
			"[\"idle\",\"waitingForApproval\",\"failed\"]"
		)
		XCTAssertEqual(try JSONDecoder().decode([AgentSessionRunState].self, from: encoded), states)
	}

	func testModelSelectionIDFormatContract() {
		// model_id crosses the MCP boundary: `<agentRaw>:<modelRaw>`, first
		// colon delimits, model raw may itself contain colons.
		let parsed = AgentModelSelectionID.parse("claudeCode:opus[1m]")
		XCTAssertEqual(parsed?.agentRaw, "claudeCode")
		XCTAssertEqual(parsed?.modelRaw, "opus[1m]")
		XCTAssertEqual(parsed?.rawValue, "claudeCode:opus[1m]")

		let colonModel = AgentModelSelectionID.parse("codexExec:profile:high")
		XCTAssertEqual(colonModel?.agentRaw, "codexExec")
		XCTAssertEqual(colonModel?.modelRaw, "profile:high")

		// Legacy versioned format stays accepted for backward compatibility.
		let legacy = AgentModelSelectionID.parse("agent-selection:v1:codexExec:default")
		XCTAssertEqual(legacy?.rawValue, "codexExec:default")

		XCTAssertNil(AgentModelSelectionID.parse("no-delimiter"))
		XCTAssertNil(AgentModelSelectionID.parse("   "))
	}

	func testProviderBindingRawValuesArePinned() {
		// Raw values are provider-binding identity; renaming a case is a
		// data migration for anything that persisted one.
		XCTAssertEqual(
			AgentProviderBindingID.allCases.map(\.rawValue),
			["codex", "claude", "gemini", "openCode", "cursor", "antigravity"]
		)
	}

	func testAntigravityDisplayName() {
		XCTAssertEqual(AgentProviderBindingID.antigravity.displayName, "Antigravity")
	}

	func testSlashSkillTokenizerLeadingSlashContract() {
		let tokens = SlashSkillTokenizer.extractTokens(from: "  /graphify some args")
		XCTAssertEqual(tokens.count, 1)
		XCTAssertEqual(tokens.first?.name, "graphify")
		// A slash that is not the first non-whitespace character never tokenizes.
		XCTAssertEqual(SlashSkillTokenizer.extractTokens(from: "path /not-a-skill"), [])
	}

	func testReadmeTranscriptExampleKeepsRepeatedMessagesDistinct() throws {
		// Mirrors the README "Saving a transcript and showing its rows" example.
		let request = AgentChatItem.user("Run the tests twice", sequenceIndex: 0)
		let first = AgentChatItem.assistant("Tests passed.", sequenceIndex: 1)
		let second = AgentChatItem.assistant("Tests passed.", sequenceIndex: 2)

		let turn = AgentTranscriptTurn(
			request: AgentTranscriptRequestAnchor(from: request),
			responseSpans: [
				AgentTranscriptProviderResponseSpan(
					lifecycle: .completed,
					startedAt: request.timestamp,
					activities: [first, second].map { AgentTranscriptActivity(from: $0) }
				)
			],
			conclusionActivityID: second.id,
			terminalState: .completed,
			startedAt: request.timestamp
		)
		let transcript = AgentTranscript(turns: [turn], nextSequenceIndex: 3)

		let data = try JSONEncoder().encode(transcript)
		let restored = try JSONDecoder().decode(AgentTranscript.self, from: data)
		let rows = AgentTranscriptTextExtraction.flattenFullTranscript(restored)

		XCTAssertEqual(rows.map(\.text), ["Run the tests twice", "Tests passed.", "Tests passed."])
		XCTAssertEqual(rows.map(\.id), [request.id, first.id, second.id])
		XCTAssertEqual(Set(rows.map(\.id)).count, 3)
		XCTAssertEqual(
			AgentTranscriptTextExtraction.conclusionActivity(in: restored.turns[0])?.id,
			second.id
		)
	}

	func testFlattenedRowsFollowSequenceThenTimestampAcrossSpansAfterRoundTrip() throws {
		// Storage order is deliberately the reverse of display order. The repeated
		// messages share a sequence index, so only the timestamp separates them.
		func item(_ suffix: Int, _ kind: AgentChatItemKind, _ text: String, at seconds: Double, sequence: Int) -> AgentChatItem {
			AgentChatItem(
				id: UUID(uuidString: "00000000-0000-0000-0000-00000000000\(suffix)")!,
				timestamp: Date(timeIntervalSinceReferenceDate: seconds),
				kind: kind,
				text: text,
				sequenceIndex: sequence
			)
		}
		let request = item(1, .user, "check", at: 30, sequence: 0)
		let earlier = item(2, .assistant, "Done.", at: 10, sequence: 1)
		let later = item(3, .assistant, "Done.", at: 20, sequence: 1)
		let last = item(4, .assistant, "Finished.", at: 5, sequence: 2)

		func span(_ items: [AgentChatItem]) -> AgentTranscriptProviderResponseSpan {
			AgentTranscriptProviderResponseSpan(
				startedAt: Date(timeIntervalSinceReferenceDate: 0),
				activities: items.map { AgentTranscriptActivity(from: $0) }
			)
		}
		let turn = AgentTranscriptTurn(
			request: AgentTranscriptRequestAnchor(from: request),
			responseSpans: [span([last, later]), span([earlier])],
			conclusionActivityID: earlier.id,
			startedAt: Date(timeIntervalSinceReferenceDate: 0)
		)

		let data = try JSONEncoder().encode(AgentTranscript(turns: [turn], nextSequenceIndex: 3))
		let restored = try JSONDecoder().decode(AgentTranscript.self, from: data)

		// Whole-item equality also proves no field changed on the way through.
		XCTAssertEqual(
			AgentTranscriptTextExtraction.flattenFullTranscript(restored),
			[request, earlier, later, last]
		)
		// The array on disk keeps its stored order; only the projection sorts.
		XCTAssertEqual(
			restored.turns[0].responseSpans.map { $0.activities.map(\.id) },
			[[last.id, later.id], [earlier.id]]
		)
		// The conclusion resolves by ID even though its twin has identical text.
		XCTAssertEqual(
			AgentTranscriptTextExtraction.conclusionActivity(in: restored.turns[0])?.id,
			earlier.id
		)
	}
}
