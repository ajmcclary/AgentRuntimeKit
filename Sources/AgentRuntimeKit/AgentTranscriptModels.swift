import Foundation

/// How much of a turn's detail is kept.
///
/// This package distinguishes only ``full`` from the other tiers: a leading run of non-full
/// turns forms the compaction frontier. The host's compactor decides when a turn changes
/// tier and what each reduced tier drops. Changing a turn's tier does not remove its
/// activities. Raw values are persisted; decoding an unknown value throws.
public enum AgentTranscriptRetentionTier: String, Codable, Sendable, CaseIterable {
	/// The turn keeps its activities; any summary on it is a rebuildable cache.
	case full
	/// The first reduced tier. The turn's summary is durable.
	case condensed
	/// Reduced further than ``condensed``. The turn's summary is durable.
	case summary
	/// The most reduced tier. The turn's summary is durable.
	case archived
}

/// Progress of one provider response span.
///
/// A span normally starts ``open`` and the host moves it once to a finished case. The package
/// does not enforce transitions or set the span's `completedAt` to match. Raw values are
/// persisted; decoding an unknown value throws.
public enum AgentTranscriptSpanLifecycle: String, Codable, Sendable, Equatable {
	/// The provider may still add activities.
	case open
	/// The response finished normally.
	case completed
	/// The response ended with an error.
	case failed
	/// The response was stopped before it finished.
	case cancelled
}

/// The part an activity plays in a turn, independent of how its row is displayed.
///
/// Role complements ``AgentTranscriptActivity/itemKind``: assistant text can be reclassified as
/// ``progress`` while its item kind, and so its projected row, stays the same. Raw values are
/// persisted; decoding an unknown value throws.
public enum AgentTranscriptActivityRole: String, Codable, Sendable, Equatable {
	/// Assistant text. The default for both assistant item kinds.
	case assistant
	/// Interim narration. Never chosen by default; the caller must pass it.
	case progress
	/// A tool call or result.
	case toolExecution
	/// Other context. The default for a user item stored as an activity.
	case note
	/// A host or system message.
	case system
	/// An error message.
	case error
	/// Reasoning text kept as its own activity.
	case thinking
}

/// Outcome or progress of a tool execution, as classified by the host.
///
/// The package does not derive this from `toolIsError`, an exit code or result JSON, and does
/// not enforce transitions. Raw values are persisted; decoding an unknown value throws.
public enum AgentTranscriptToolStatus: String, Codable, Sendable, Equatable {
	/// Requested but not started, for example while awaiting approval.
	case pending
	/// Started, with no final result yet.
	case running
	/// Finished successfully.
	case success
	/// Finished with a result that deserves attention but is not a failure.
	case warning
	/// Finished unsuccessfully.
	case failed
	/// Stopped before finishing.
	case cancelled
	/// The host could not determine the outcome.
	case unknown
}

/// Tool details attached to an ``AgentTranscriptActivity``.
///
/// Only the name, invocation ID, arguments, result and error flag reach a projected
/// ``AgentChatItem``. The remaining fields exist only on the transcript.
public struct AgentTranscriptToolExecution: Codable, Sendable, Equatable {
	/// Host-assigned identity for the execution. It is separate from the activity's row ID, and the
	/// package neither generates it nor checks that it is unique.
	public var stableExecutionID: String
	/// Tool name as reported by the provider, or `nil` when unknown.
	public var toolName: String?
	/// Correlates a call with its result; both rows keep their own item IDs. `nil` when the
	/// provider supplied no usable identifier.
	public var invocationID: UUID?
	/// Argument JSON as text. Not validated; `nil` when unavailable or dropped.
	public var argsJSON: String?
	/// Result JSON as text. Not validated; `nil` before a result exists or when dropped.
	public var resultJSON: String?
	/// The provider's error flag; `nil` means it did not report one, not that the tool succeeded.
	public var toolIsError: Bool?
	public var status: AgentTranscriptToolStatus
	/// Whether the host kept a summary instead of the full payloads. Setting it does not clear them.
	public var summaryOnly: Bool
	/// Provider's process identifier for command tools. An opaque string, not necessarily a system PID.
	public var processID: String?
	/// Process exit code, or `nil` when the tool has none or has not exited.
	public var exitCode: Int?
	/// Short host-written description of the execution.
	public var summaryText: String?
	/// File paths the host considers relevant to this execution.
	public var keyPaths: [String]

	public init(
		stableExecutionID: String,
		toolName: String?,
		invocationID: UUID?,
		argsJSON: String?,
		resultJSON: String?,
		toolIsError: Bool?,
		status: AgentTranscriptToolStatus,
		summaryOnly: Bool = false,
		processID: String? = nil,
		exitCode: Int? = nil,
		summaryText: String? = nil,
		keyPaths: [String] = []
	) {
		self.stableExecutionID = stableExecutionID
		self.toolName = toolName
		self.invocationID = invocationID
		self.argsJSON = argsJSON
		self.resultJSON = resultJSON
		self.toolIsError = toolIsError
		self.status = status
		self.summaryOnly = summaryOnly
		self.processID = processID
		self.exitCode = exitCode
		self.summaryText = summaryText
		self.keyPaths = keyPaths
	}
}

/// One response event stored in a turn, projected to one display row by ``toItem(text:isStreaming:)``.
///
/// ``id`` is shared with the ``AgentChatItem`` the activity came from and the row it projects to,
/// so two activities with the same text remain different messages. Equality compares every field,
/// including `id`.
///
/// Decoding requires every non-optional field, including empty arrays and `false` flags.
public struct AgentTranscriptActivity: Codable, Identifiable, Sendable, Equatable {
	/// Row identity. Keep it when updating a streaming message; use a new one for a new message.
	public let id: UUID
	/// When the event occurred. Breaks ties between equal ``sequenceIndex`` values.
	public var timestamp: Date
	/// Primary sort key. Give each request and activity in a transcript a distinct value.
	public var sequenceIndex: Int
	public var role: AgentTranscriptActivityRole
	/// The kind given to the projected row.
	public var itemKind: AgentChatItemKind
	public var text: String
	public var attachments: [AgentImageAttachment]
	public var taggedFileAttachments: [AgentTaggedFileAttachment]
	/// Workflow selected for the message. Its runtime-only `template` is not persisted.
	public var workflow: AgentWorkflowDefinition?
	public var codexGoalMode: AgentCodexGoalModeMetadata?
	/// `true` for a local echo that was not sent to the provider; `nil` reads as `false`.
	public var isLocalControlPlaneEcho: Bool?
	/// Whether `text` may still grow. Persisted here, so settle it before saving a finished message.
	public var isStreaming: Bool
	/// Tool details. Without it, a tool activity projects to a row with no tool metadata.
	public var toolExecution: AgentTranscriptToolExecution?
	/// Reasoning that accompanies this message, or `nil` when none was provided.
	public var reasoning: String?
	/// Whether the text reads as an answer rather than interim narration. ``init(from:toolExecution:role:sealsAssistantBoundary:)``
	/// computes it with a text heuristic; later edits to `text` do not update it.
	public var isSubstantiveAssistant: Bool
	/// Host marker for a break between assistant messages. Stored but not acted on in this package.
	public var sealsAssistantBoundary: Bool

	public init(
		id: UUID,
		timestamp: Date,
		sequenceIndex: Int,
		role: AgentTranscriptActivityRole,
		itemKind: AgentChatItemKind,
		text: String,
		attachments: [AgentImageAttachment] = [],
		taggedFileAttachments: [AgentTaggedFileAttachment] = [],
		workflow: AgentWorkflowDefinition? = nil,
		codexGoalMode: AgentCodexGoalModeMetadata? = nil,
		isLocalControlPlaneEcho: Bool? = nil,
		isStreaming: Bool = false,
		toolExecution: AgentTranscriptToolExecution? = nil,
		reasoning: String? = nil,
		isSubstantiveAssistant: Bool = false,
		sealsAssistantBoundary: Bool = false
	) {
		self.id = id
		self.timestamp = timestamp
		self.sequenceIndex = sequenceIndex
		self.role = role
		self.itemKind = itemKind
		self.text = text
		self.attachments = attachments
		self.taggedFileAttachments = taggedFileAttachments
		self.workflow = workflow
		self.codexGoalMode = codexGoalMode
		self.isLocalControlPlaneEcho = isLocalControlPlaneEcho
		self.isStreaming = isStreaming
		self.toolExecution = toolExecution
		self.reasoning = reasoning
		self.isSubstantiveAssistant = isSubstantiveAssistant
		self.sealsAssistantBoundary = sealsAssistantBoundary
	}

	/// Stores a chat item as an activity, keeping its ID, timestamp and sequence index.
	///
	/// The item's tool fields are not copied. For `toolCall` and `toolResult` items, pass a
	/// `toolExecution` carrying them or they are lost.
	///
	/// - Parameters:
	///   - item: The row to store. Store a turn's user message as an ``AgentTranscriptRequestAnchor`` instead.
	///   - toolExecution: Tool details to attach.
	///   - role: Overrides the role derived from the item's kind.
	///   - sealsAssistantBoundary: See ``sealsAssistantBoundary``.
	public init(from item: AgentChatItem, toolExecution: AgentTranscriptToolExecution? = nil, role: AgentTranscriptActivityRole? = nil, sealsAssistantBoundary: Bool = false) {
		self.id = item.id
		self.timestamp = item.timestamp
		self.sequenceIndex = item.sequenceIndex
		self.role = role ?? Self.defaultRole(for: item)
		self.itemKind = item.kind
		self.text = item.text
		self.attachments = item.attachments
		self.taggedFileAttachments = item.taggedFileAttachments
		self.workflow = item.workflow
		self.codexGoalMode = item.codexGoalMode
		self.isLocalControlPlaneEcho = item.isLocalControlPlaneEcho ? true : nil
		self.isStreaming = item.isStreaming
		self.toolExecution = toolExecution
		self.reasoning = item.reasoning
		self.isSubstantiveAssistant = Self.defaultIsSubstantiveAssistant(for: item)
		self.sealsAssistantBoundary = sealsAssistantBoundary
	}

	/// Projects the activity to a display row with the same ID, timestamp and sequence index.
	///
	/// The stored activity is unchanged. Role, tool status and other transcript-only fields have no
	/// counterpart on the row, so converting back cannot recover them.
	///
	/// - Parameters:
	///   - overrideText: Text for the row; `nil` uses the stored text.
	///   - overrideStreaming: Streaming flag for the row; `nil` uses the stored flag.
	public func toItem(text overrideText: String? = nil, isStreaming overrideStreaming: Bool? = nil) -> AgentChatItem {
		AgentChatItem(
			id: id,
			timestamp: timestamp,
			kind: itemKind,
			text: overrideText ?? text,
			attachments: attachments,
			taggedFileAttachments: taggedFileAttachments,
			toolName: toolExecution?.toolName,
			toolInvocationID: toolExecution?.invocationID,
			toolArgsJSON: toolExecution?.argsJSON,
			toolResultJSON: toolExecution?.resultJSON,
			toolIsError: toolExecution?.toolIsError,
			reasoning: reasoning,
			sequenceIndex: sequenceIndex,
			isStreaming: overrideStreaming ?? isStreaming,
			workflow: workflow,
			codexGoalMode: codexGoalMode,
			isLocalControlPlaneEcho: isLocalControlPlaneEcho ?? false
		)
	}

	private static func defaultRole(for item: AgentChatItem) -> AgentTranscriptActivityRole {
		switch item.kind {
		case .assistant, .assistantInline:
			return .assistant
		case .toolCall, .toolResult:
			return .toolExecution
		case .system:
			return .system
		case .error:
			return .error
		case .thinking:
			return .thinking
		case .user:
			return .note
		}
	}

	private static func defaultIsSubstantiveAssistant(for item: AgentChatItem) -> Bool {
		guard item.kind == .assistant || item.kind == .assistantInline else { return false }
		guard AgentDisplayableText.hasDisplayableBody(item.text) else { return false }
		let trimmed = item.text.trimmingCharacters(in: .whitespacesAndNewlines)
		if !item.attachments.isEmpty || !item.taggedFileAttachments.isEmpty || item.workflow != nil {
			return true
		}
		if trimmed.contains("\n") || trimmed.count >= 80 || trimmed.contains("```") {
			return true
		}
		let markdownHeavyMarkers = ["- ", "* ", "1. ", "## ", "### "]
		if markdownHeavyMarkers.contains(where: { trimmed.contains($0) }) {
			return true
		}
		let lowered = trimmed.lowercased()
		let lowSignalPrefixes = [
			"checking", "looking", "searching", "reading", "running", "thinking",
			"inspecting", "opening", "fetching", "planning", "using tool", "verifying",
			"validating", "confirming", "reviewing", "scanning", "probing", "trying",
			"applying", "editing", "updating"
		]
		if lowSignalPrefixes.contains(where: { lowered.hasPrefix($0) }) {
			return false
		}
		if let lastCharacter = trimmed.last, ".!?".contains(lastCharacter) {
			return true
		}
		if trimmed.contains(":") && trimmed.count >= 24 {
			return true
		}
		return false
	}
}

/// The user message that started a turn.
///
/// It is stored apart from the turn's activities, so `allActivities` does not include it.
public struct AgentTranscriptRequestAnchor: Codable, Identifiable, Sendable, Equatable {
	/// Identity shared with the source item and the projected row. Not the turn's ID.
	public let id: UUID
	/// When the message was sent. Breaks ties between equal ``sequenceIndex`` values.
	public var timestamp: Date
	/// Sort key drawn from the same sequence as the transcript's activities.
	public var sequenceIndex: Int
	public var text: String
	public var attachments: [AgentImageAttachment]
	public var taggedFileAttachments: [AgentTaggedFileAttachment]
	/// Workflow selected for the message. Its runtime-only `template` is not persisted.
	public var workflow: AgentWorkflowDefinition?
	public var codexGoalMode: AgentCodexGoalModeMetadata?
	/// `true` for a local echo that was not sent to the provider; `nil` reads as `false`.
	public var isLocalControlPlaneEcho: Bool?

	/// Captures a user item. The kind is not checked: any item becomes a request, and its tool
	/// fields, reasoning and streaming flag are dropped.
	public init(from item: AgentChatItem) {
		self.id = item.id
		self.timestamp = item.timestamp
		self.sequenceIndex = item.sequenceIndex
		self.text = item.text
		self.attachments = item.attachments
		self.taggedFileAttachments = item.taggedFileAttachments
		self.workflow = item.workflow
		self.codexGoalMode = item.codexGoalMode
		self.isLocalControlPlaneEcho = item.isLocalControlPlaneEcho ? true : nil
	}

	/// Projects the request to a `user` row with the same ID, timestamp and sequence index.
	public func toItem() -> AgentChatItem {
		AgentChatItem(
			id: id,
			timestamp: timestamp,
			kind: .user,
			text: text,
			attachments: attachments,
			taggedFileAttachments: taggedFileAttachments,
			sequenceIndex: sequenceIndex,
			workflow: workflow,
			codexGoalMode: codexGoalMode,
			isLocalControlPlaneEcho: isLocalControlPlaneEcho ?? false
		)
	}
}

/// Host-written digest of a turn, used in place of activities that compaction removed.
public struct AgentTranscriptTurnSummary: Codable, Sendable, Equatable {
	/// Row identity for the summary of the turn's middle section. Defaults to a new UUID; pass the
	/// previous value when rebuilding a summary that should keep its row.
	public var middleSummaryItemID: UUID
	public var requestText: String?
	public var conclusionText: String?
	public var compactConclusionText: String?
	public var middleSummaryText: String?
	public var toolCount: Int
	public var notableToolNames: [String]
	public var keyPaths: [String]
	/// Number of activities the summary stands in for.
	public var compactedActivityCount: Int
	public var hadWarning: Bool
	public var hadError: Bool
	/// Latest user interaction in the turn, or `nil` when not recorded.
	public var lastUserInteractionAt: Date?

	public init(
		middleSummaryItemID: UUID = UUID(),
		requestText: String?,
		conclusionText: String?,
		compactConclusionText: String?,
		middleSummaryText: String?,
		toolCount: Int,
		notableToolNames: [String],
		keyPaths: [String],
		compactedActivityCount: Int,
		hadWarning: Bool,
		hadError: Bool,
		lastUserInteractionAt: Date? = nil
	) {
		self.middleSummaryItemID = middleSummaryItemID
		self.requestText = requestText
		self.conclusionText = conclusionText
		self.compactConclusionText = compactConclusionText
		self.middleSummaryText = middleSummaryText
		self.toolCount = toolCount
		self.notableToolNames = notableToolNames
		self.keyPaths = keyPaths
		self.compactedActivityCount = compactedActivityCount
		self.hadWarning = hadWarning
		self.hadError = hadError
		self.lastUserInteractionAt = lastUserInteractionAt
	}
}

// Moved to core (transcript-core step 5): this cache is a stored property of the
// persisted `AgentTranscriptProviderResponseSpan`, so it is in the span's compile
// closure even though it is itself transient (excluded from CodingKeys). Access is
// widened to `public` so the app-side projection/compaction code that reads and
// writes `span.fullRenderGroupedHistoryCache` continues to compile across the
// package boundary.
/// In-memory grouped-history result with the inputs it was built from. Never persisted.
public struct AgentTranscriptFullRenderGroupedHistoryCache: Sendable, Equatable {
	/// Number of detailed tool rows allowed when the cache was built.
	public let detailedToolTailLimit: Int
	/// Host-computed fingerprint of the collapsed content. Rebuild when it no longer matches.
	public let collapseDigest: String
	public let summary: AgentTranscriptGroupedHistorySummary

	public init(
		detailedToolTailLimit: Int,
		collapseDigest: String,
		summary: AgentTranscriptGroupedHistorySummary
	) {
		self.detailedToolTailLimit = detailedToolTailLimit
		self.collapseDigest = collapseDigest
		self.summary = summary
	}
}

/// One provider response within a turn. A turn may hold several.
///
/// Encoding omits ``fullRenderGroupedHistoryCache``, and equality ignores it. A missing
/// `activities` key decodes as an empty array.
public struct AgentTranscriptProviderResponseSpan: Codable, Identifiable, Sendable, Equatable {
	/// Host-side identity, stable across saves. Not the provider's turn ID.
	public let id: UUID
	/// The provider's own turn identifier, kept as an opaque string; `nil` when unknown.
	public var providerTurnID: String?
	/// Host run that produced this span, or `nil` when not tracked.
	public var runID: UUID?
	public var lifecycle: AgentTranscriptSpanLifecycle
	public var startedAt: Date
	public var lastActivityAt: Date?
	/// When the span ended. Set it together with ``lifecycle``; neither updates the other.
	public var completedAt: Date?
	/// Stored events. Array order is preserved on disk but does not decide display order.
	public var activities: [AgentTranscriptActivity]
	/// Durable for compacted turns; rebuildable cache for full turns.
	public var collapsedSummary: AgentTranscriptGroupedHistorySummary?
	/// Transient in-memory cache for completed full-turn grouped-history rendering.
	public var fullRenderGroupedHistoryCache: AgentTranscriptFullRenderGroupedHistoryCache?

	public init(
		id: UUID = UUID(),
		providerTurnID: String? = nil,
		runID: UUID? = nil,
		lifecycle: AgentTranscriptSpanLifecycle = .open,
		startedAt: Date,
		lastActivityAt: Date? = nil,
		completedAt: Date? = nil,
		activities: [AgentTranscriptActivity] = [],
		collapsedSummary: AgentTranscriptGroupedHistorySummary? = nil
	) {
		self.id = id
		self.providerTurnID = providerTurnID
		self.runID = runID
		self.lifecycle = lifecycle
		self.startedAt = startedAt
		self.lastActivityAt = lastActivityAt
		self.completedAt = completedAt
		self.activities = activities
		self.collapsedSummary = collapsedSummary
		self.fullRenderGroupedHistoryCache = nil
	}

	enum CodingKeys: String, CodingKey {
		case id
		case providerTurnID
		case runID
		case lifecycle
		case startedAt
		case lastActivityAt
		case completedAt
		case activities
		case collapsedSummary
	}

	public init(from decoder: Decoder) throws {
		let container = try decoder.container(keyedBy: CodingKeys.self)
		id = try container.decode(UUID.self, forKey: .id)
		providerTurnID = try container.decodeIfPresent(String.self, forKey: .providerTurnID)
		runID = try container.decodeIfPresent(UUID.self, forKey: .runID)
		lifecycle = try container.decode(AgentTranscriptSpanLifecycle.self, forKey: .lifecycle)
		startedAt = try container.decode(Date.self, forKey: .startedAt)
		lastActivityAt = try container.decodeIfPresent(Date.self, forKey: .lastActivityAt)
		completedAt = try container.decodeIfPresent(Date.self, forKey: .completedAt)
		activities = try container.decodeIfPresent([AgentTranscriptActivity].self, forKey: .activities) ?? []
		collapsedSummary = try container.decodeIfPresent(AgentTranscriptGroupedHistorySummary.self, forKey: .collapsedSummary)
		fullRenderGroupedHistoryCache = nil
	}

	public func encode(to encoder: Encoder) throws {
		var container = encoder.container(keyedBy: CodingKeys.self)
		try container.encode(id, forKey: .id)
		try container.encodeIfPresent(providerTurnID, forKey: .providerTurnID)
		try container.encodeIfPresent(runID, forKey: .runID)
		try container.encode(lifecycle, forKey: .lifecycle)
		try container.encode(startedAt, forKey: .startedAt)
		try container.encodeIfPresent(lastActivityAt, forKey: .lastActivityAt)
		try container.encodeIfPresent(completedAt, forKey: .completedAt)
		try container.encode(activities, forKey: .activities)
		try container.encodeIfPresent(collapsedSummary, forKey: .collapsedSummary)
	}

	public static func == (lhs: AgentTranscriptProviderResponseSpan, rhs: AgentTranscriptProviderResponseSpan) -> Bool {
		lhs.id == rhs.id
			&& lhs.providerTurnID == rhs.providerTurnID
			&& lhs.runID == rhs.runID
			&& lhs.lifecycle == rhs.lifecycle
			&& lhs.startedAt == rhs.startedAt
			&& lhs.lastActivityAt == rhs.lastActivityAt
			&& lhs.completedAt == rhs.completedAt
			&& lhs.activities == rhs.activities
			&& lhs.collapsedSummary == rhs.collapsedSummary
	}

	/// Whether the span still holds activities, as opposed to only a collapsed summary.
	public var hasStoredActivities: Bool {
		!activities.isEmpty
	}
}

/// One user request and the provider responses to it.
///
/// A missing `responseSpans` key decodes as an empty array. `id`, `retentionTier` and
/// `startedAt` are required.
public struct AgentTranscriptTurn: Codable, Identifiable, Sendable, Equatable {
	/// Turn identity, distinct from the request's row ID. The compaction frontier refers to it.
	public let id: UUID
	/// The user message, or `nil` for a turn that did not start with one.
	public var request: AgentTranscriptRequestAnchor?
	/// Provider responses. Display order comes from sequence indices, not from this array.
	public var responseSpans: [AgentTranscriptProviderResponseSpan]
	/// ID of the activity holding the turn's final answer. It is not validated, and it can outlive the
	/// activity it names once compaction removes that activity.
	public var conclusionActivityID: UUID?
	public var retentionTier: AgentTranscriptRetentionTier
	/// Durable for non-full turns; rebuildable cache for full turns.
	public var summary: AgentTranscriptTurnSummary?
	/// Last recorded run state. Despite the name it can hold an active state while the turn runs.
	/// `nil` means none was recorded.
	public var terminalState: AgentSessionRunState?
	public var startedAt: Date
	public var lastActivityAt: Date?
	/// When the turn ended. Setting it does not update ``terminalState``.
	public var completedAt: Date?
	/// Durable visibility cap for completed full turns whose tool history collapsed.
	/// `nil` means no cap was needed; frozen caps limit this turn but do not reserve global tail budget.
	public var frozenDetailedToolTailLimit: Int?

	public init(
		id: UUID = UUID(),
		request: AgentTranscriptRequestAnchor? = nil,
		responseSpans: [AgentTranscriptProviderResponseSpan] = [],
		conclusionActivityID: UUID? = nil,
		retentionTier: AgentTranscriptRetentionTier = .full,
		summary: AgentTranscriptTurnSummary? = nil,
		terminalState: AgentSessionRunState? = nil,
		startedAt: Date,
		lastActivityAt: Date? = nil,
		completedAt: Date? = nil,
		frozenDetailedToolTailLimit: Int? = nil
	) {
		self.id = id
		self.request = request
		self.responseSpans = responseSpans
		self.conclusionActivityID = conclusionActivityID
		self.retentionTier = retentionTier
		self.summary = summary
		self.terminalState = terminalState
		self.startedAt = startedAt
		self.lastActivityAt = lastActivityAt
		self.completedAt = completedAt
		self.frozenDetailedToolTailLimit = frozenDetailedToolTailLimit
	}

	enum CodingKeys: String, CodingKey {
		case id
		case request
		case responseSpans
		case conclusionActivityID
		case retentionTier
		case summary
		case terminalState
		case startedAt
		case lastActivityAt
		case completedAt
		case frozenDetailedToolTailLimit
	}

	public init(from decoder: Decoder) throws {
		let container = try decoder.container(keyedBy: CodingKeys.self)
		id = try container.decode(UUID.self, forKey: .id)
		request = try container.decodeIfPresent(AgentTranscriptRequestAnchor.self, forKey: .request)
		responseSpans = try container.decodeIfPresent([AgentTranscriptProviderResponseSpan].self, forKey: .responseSpans) ?? []
		conclusionActivityID = try container.decodeIfPresent(UUID.self, forKey: .conclusionActivityID)
		retentionTier = try container.decode(AgentTranscriptRetentionTier.self, forKey: .retentionTier)
		summary = try container.decodeIfPresent(AgentTranscriptTurnSummary.self, forKey: .summary)
		terminalState = try container.decodeIfPresent(AgentSessionRunState.self, forKey: .terminalState)
		startedAt = try container.decode(Date.self, forKey: .startedAt)
		lastActivityAt = try container.decodeIfPresent(Date.self, forKey: .lastActivityAt)
		completedAt = try container.decodeIfPresent(Date.self, forKey: .completedAt)
		frozenDetailedToolTailLimit = try container.decodeIfPresent(Int.self, forKey: .frozenDetailedToolTailLimit)
	}

	public func encode(to encoder: Encoder) throws {
		var container = encoder.container(keyedBy: CodingKeys.self)
		try container.encode(id, forKey: .id)
		try container.encodeIfPresent(request, forKey: .request)
		try container.encode(responseSpans, forKey: .responseSpans)
		try container.encodeIfPresent(conclusionActivityID, forKey: .conclusionActivityID)
		try container.encode(retentionTier, forKey: .retentionTier)
		try container.encodeIfPresent(summary, forKey: .summary)
		try container.encodeIfPresent(terminalState, forKey: .terminalState)
		try container.encode(startedAt, forKey: .startedAt)
		try container.encodeIfPresent(lastActivityAt, forKey: .lastActivityAt)
		try container.encodeIfPresent(completedAt, forKey: .completedAt)
		try container.encodeIfPresent(frozenDetailedToolTailLimit, forKey: .frozenDetailedToolTailLimit)
	}

	/// Whether the turn has a completion date or has no active run state.
	///
	/// A turn with neither value currently reports `true`, so set an active ``terminalState`` while work is in
	/// progress. This does not mean the turn succeeded; read ``terminalState`` for the outcome.
	public var isCompleted: Bool {
		completedAt != nil || !(terminalState?.isActive ?? false)
	}

	/// Activities from every span, ordered by sequence index and then timestamp.
	///
	/// The request is not included. Activities equal in both keys have no guaranteed relative order.
	/// The array is sorted on each access.
	public var allActivities: [AgentTranscriptActivity] {
		responseSpans.flatMap(\.activities).sorted { lhs, rhs in
			if lhs.sequenceIndex == rhs.sequenceIndex {
				return lhs.timestamp < rhs.timestamp
			}
			return lhs.sequenceIndex < rhs.sequenceIndex
		}
	}

	/// Whether any span still holds activities.
	public var hasStoredActivities: Bool {
		responseSpans.contains(where: { !$0.activities.isEmpty })
	}

	/// Whether the turn is in a reduced tier and all its activities have been removed.
	public var isStructurallyCompacted: Bool {
		retentionTier != .full && !hasStoredActivities
	}
}

/// Marks the leading turns that compaction has already reduced.
///
/// ``AgentTranscriptDurableFrontierSupport`` builds this value and checks it against the turns.
/// A decoded or hand-made frontier may be stale.
public struct AgentTranscriptCompactionFrontier: Codable, Sendable, Equatable {
	/// Frontier format version. Independent of the transcript's version.
	public var version: Int
	/// Number of turns in the frozen prefix.
	public var frozenPrefixTurnCount: Int
	/// ID of the last turn in the prefix, used to detect that the turns have changed.
	public var lastFrozenTurnID: UUID

	public init(version: Int = 1, frozenPrefixTurnCount: Int, lastFrozenTurnID: UUID) {
		self.version = version
		self.frozenPrefixTurnCount = frozenPrefixTurnCount
		self.lastFrozenTurnID = lastFrozenTurnID
	}
}

/// A session's turns in the form that is saved.
///
/// To show rows, project the transcript with
/// ``AgentTranscriptTextExtraction/flattenFullTranscript(_:)``. Requests and activities keep their
/// IDs through encoding, decoding and projection, so match rows by `id`, never by text.
///
/// This is a value type: a copy handed to another task does not see later edits, and the host owns
/// merging them. The host also chooses the encoder. A date strategy that drops sub-second precision
/// changes timestamps, which can turn distinct tie-breakers into equal ones.
///
/// Decoding throws if any turn is malformed; it does not skip bad entries.
public struct AgentTranscript: Codable, Sendable, Equatable {
	/// Format version written by the host. Decoding does not check or migrate it.
	public var version: Int
	/// Turns, oldest first. The latest-text helpers rely on this order.
	public var turns: [AgentTranscriptTurn]
	/// Sequence index for the host to give the next request or activity. Appending turns does not
	/// advance it, so update it alongside them.
	public var nextSequenceIndex: Int
	/// Compacted prefix, or `nil` when none is recorded. Editing `turns` does not update it.
	public var compactionFrontier: AgentTranscriptCompactionFrontier?

	public init(
		version: Int = 3,
		turns: [AgentTranscriptTurn] = [],
		nextSequenceIndex: Int = 0,
		compactionFrontier: AgentTranscriptCompactionFrontier? = nil
	) {
		self.version = version
		self.turns = turns
		self.nextSequenceIndex = nextSequenceIndex
		self.compactionFrontier = compactionFrontier
	}

	/// A transcript with no turns, the default version and a next sequence index of 0.
	public static let empty = AgentTranscript()

	/// Activities from every turn, ordered by sequence index and then timestamp.
	///
	/// User requests are not included; use ``AgentTranscriptTextExtraction/flattenFullTranscript(_:)``
	/// for those. The array is sorted on each access.
	public var allActivities: [AgentTranscriptActivity] {
		turns.flatMap(\.allActivities).sorted { lhs, rhs in
			if lhs.sequenceIndex == rhs.sequenceIndex {
				return lhs.timestamp < rhs.timestamp
			}
			return lhs.sequenceIndex < rhs.sequenceIndex
		}
	}
}

public enum AgentTranscriptCollapsedSummaryStatus: String, Codable, Sendable, Equatable {
	case neutral
	case running
	case warning
	case failure
}

public struct AgentTranscriptCollapsedSummaryDisplay: Codable, Sendable, Equatable {
	public let title: String
	public let count: Int?
	public let detailText: String?
	/// Narration text (assistant message excerpt), shown on the detail row when present.
	public let narrationText: String?
	/// Tool group chip text (e.g. "Read File ×11, Edit ×2"), shown on the title row when narration is present.
	public let toolGroupText: String?
	public let status: AgentTranscriptCollapsedSummaryStatus

	public init(
		title: String,
		count: Int? = nil,
		detailText: String? = nil,
		narrationText: String? = nil,
		toolGroupText: String? = nil,
		status: AgentTranscriptCollapsedSummaryStatus = .neutral
	) {
		self.title = title
		self.count = count
		self.detailText = detailText
		self.narrationText = narrationText
		self.toolGroupText = toolGroupText
		self.status = status
	}
}

/// Pre-computed tool group for display in collapsed cluster cards.
/// Built once in the service layer so the view doesn't need to recompute.
public struct ClusterToolGroup: Codable, Sendable, Equatable {
	public let icon: String
	public let label: String

	public init(icon: String, label: String) {
		self.icon = icon
		self.label = label
	}
}

public struct AgentTranscriptClusterSummary: Codable, Sendable, Equatable {
	public let toolCount: Int
	public let toolNames: [String]
	public let toolNameCounts: [String: Int]
	/// Pre-computed grouped chips (Navigation ×4, Edit ×2, etc.) — ready for direct rendering.
	public let toolGroups: [ClusterToolGroup]
	public let keyPaths: [String]
	public let containsRunningWork: Bool
	public let containsFailure: Bool
	public let containsWarning: Bool
	public let shortNarration: String?
	public let collapsedDisplay: AgentTranscriptCollapsedSummaryDisplay?

	public init(
		toolCount: Int,
		toolNames: [String],
		toolNameCounts: [String: Int] = [:],
		toolGroups: [ClusterToolGroup] = [],
		keyPaths: [String],
		containsRunningWork: Bool,
		containsFailure: Bool,
		containsWarning: Bool,
		shortNarration: String?,
		collapsedDisplay: AgentTranscriptCollapsedSummaryDisplay? = nil
	) {
		self.toolCount = toolCount
		self.toolNames = toolNames
		self.toolNameCounts = toolNameCounts
		self.toolGroups = toolGroups
		self.keyPaths = keyPaths
		self.containsRunningWork = containsRunningWork
		self.containsFailure = containsFailure
		self.containsWarning = containsWarning
		self.shortNarration = shortNarration
		self.collapsedDisplay = collapsedDisplay
	}
}

public struct AgentTranscriptGroupedHistorySummary: Codable, Sendable, Equatable {
	public let hiddenToolCardCount: Int
	public let hiddenAssistantCount: Int
	public let hiddenProgressCount: Int
	public let hiddenNoteCount: Int
	public let toolSummary: AgentTranscriptClusterSummary?
	public let collapsedDisplay: AgentTranscriptCollapsedSummaryDisplay?

	public init(
		hiddenToolCardCount: Int,
		hiddenAssistantCount: Int,
		hiddenProgressCount: Int,
		hiddenNoteCount: Int,
		toolSummary: AgentTranscriptClusterSummary?,
		collapsedDisplay: AgentTranscriptCollapsedSummaryDisplay? = nil
	) {
		self.hiddenToolCardCount = hiddenToolCardCount
		self.hiddenAssistantCount = hiddenAssistantCount
		self.hiddenProgressCount = hiddenProgressCount
		self.hiddenNoteCount = hiddenNoteCount
		self.toolSummary = toolSummary
		self.collapsedDisplay = collapsedDisplay
	}
}

/// Row counts from a host's projection, saved so a list can be described without rebuilding it.
public struct AgentTranscriptProjectionCounts: Codable, Sendable, Equatable {
	/// Rows visible with nothing archived away.
	public let canonicalVisibleRowCount: Int
	/// Rows shown by default. Never more than ``canonicalVisibleRowCount``.
	public let defaultPresentedRowCount: Int

	/// Rows available but not shown by default.
	public var hiddenArchivedRowCount: Int {
		max(0, canonicalVisibleRowCount - defaultPresentedRowCount)
	}

	/// Clamps negative counts to 0 and the presented count to the visible count.
	public init(
		canonicalVisibleRowCount: Int = 0,
		defaultPresentedRowCount: Int = 0
	) {
		self.canonicalVisibleRowCount = max(0, canonicalVisibleRowCount)
		self.defaultPresentedRowCount = max(0, min(defaultPresentedRowCount, self.canonicalVisibleRowCount))
	}

	public static let zero = AgentTranscriptProjectionCounts()
}
