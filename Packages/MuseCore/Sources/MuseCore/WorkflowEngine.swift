import Foundation

/// Deterministic multi-account DAG workflow engine (`workflow.json` v1).
/// Mirrors Android/Windows `WorkflowEngine`.
public final class WorkflowEngine {

    public static let currentSchemaVersion = 1
    public static let maxNodesPerDag = 30
    public static let defaultLeaseMs: Int64 = 30 * 60 * 1000
    public static let knownCapabilities = ["research", "browser", "writing", "code", "image_gen", "video_gen"]

    public enum NodeStatus: String, Codable, Equatable, Sendable {
        case pending = "PENDING"
        case ready = "READY"
        case running = "RUNNING"
        case verifying = "VERIFYING"
        case rework = "REWORK"
        case committed = "COMMITTED"
        case failed = "FAILED"
    }

    public struct AccountCapabilityProfile: Codable, Equatable, Sendable {
        public var accountId: Int64
        public var capabilities: [String]
        public var capabilityCooldowns: [String: Int64]

        public init(accountId: Int64, capabilities: [String] = [], capabilityCooldowns: [String: Int64] = [:]) {
            self.accountId = accountId
            self.capabilities = capabilities
            self.capabilityCooldowns = capabilityCooldowns
        }
    }

    public struct WorkflowNode: Codable, Identifiable, Equatable, Sendable {
        public var id: String { nodeId }
        public var nodeId: String
        public var title: String
        public var deps: [String]
        public var requiredCaps: [String]
        public var instructions: String
        public var criticRequired: Bool
        public var status: NodeStatus
        public var assignedAccountId: Int64
        public var attempt: Int
        public var reworkCount: Int
        public var maxReworks: Int
        public var leaseExpireAtMs: Int64
        public var outputSummary: String
        public var reworkFeedback: String

        public init(
            nodeId: String,
            title: String,
            deps: [String] = [],
            requiredCaps: [String] = [],
            instructions: String = "",
            criticRequired: Bool = false,
            status: NodeStatus = .pending,
            assignedAccountId: Int64 = 0,
            attempt: Int = 0,
            reworkCount: Int = 0,
            maxReworks: Int = 3,
            leaseExpireAtMs: Int64 = 0,
            outputSummary: String = "",
            reworkFeedback: String = ""
        ) {
            self.nodeId = nodeId
            self.title = title
            self.deps = deps
            self.requiredCaps = requiredCaps
            self.instructions = instructions
            self.criticRequired = criticRequired
            self.status = status
            self.assignedAccountId = assignedAccountId
            self.attempt = attempt
            self.reworkCount = reworkCount
            self.maxReworks = maxReworks
            self.leaseExpireAtMs = leaseExpireAtMs
            self.outputSummary = outputSummary
            self.reworkFeedback = reworkFeedback
        }
    }

    public struct WorkflowState: Codable, Equatable, Sendable {
        public var schemaVersion: Int
        public var workspaceId: String
        public var goal: String
        public var plannerAccountId: Int64
        public var graphVersion: Int
        public var createdAtMs: Int64
        public var updatedAtMs: Int64
        public var accountProfiles: [AccountCapabilityProfile]
        public var nodes: [WorkflowNode]

        public init(
            workspaceId: String,
            goal: String,
            plannerAccountId: Int64,
            accountProfiles: [AccountCapabilityProfile] = [],
            nodes: [WorkflowNode] = [],
            nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
        ) {
            self.schemaVersion = WorkflowEngine.currentSchemaVersion
            self.workspaceId = workspaceId
            self.goal = goal
            self.plannerAccountId = plannerAccountId
            self.graphVersion = 1
            self.createdAtMs = nowMs
            self.updatedAtMs = nowMs
            self.accountProfiles = accountProfiles
            self.nodes = nodes
        }
    }

    public init() {}

    /// Advances all `PENDING` nodes whose dependencies are all `COMMITTED` into `READY`,
    /// and reclaims expired `RUNNING` leases back into `READY`.
    public func refreshReadyNodes(_ state: inout WorkflowState, nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)) {
        let committedIds = Set(state.nodes.filter { $0.status == .committed }.map(\.nodeId))
        for i in state.nodes.indices {
            if state.nodes[i].status == .pending {
                let depsMet = state.nodes[i].deps.allSatisfy { committedIds.contains($0) }
                if depsMet {
                    state.nodes[i].status = .ready
                }
            } else if state.nodes[i].status == .running && state.nodes[i].leaseExpireAtMs > 0 && nowMs >= state.nodes[i].leaseExpireAtMs {
                state.nodes[i].status = .ready
                state.nodes[i].leaseExpireAtMs = 0
            }
        }
        state.updatedAtMs = nowMs
    }

    /// Recommends the best bound account matching `requiredCaps` and not in capability cooldown.
    public func recommendAccount(for node: WorkflowNode, in state: WorkflowState, nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)) -> Int64? {
        for profile in state.accountProfiles {
            let capsOk = node.requiredCaps.allSatisfy { cap in
                profile.capabilities.contains(cap) && (profile.capabilityCooldowns[cap] ?? 0) <= nowMs
            }
            if capsOk {
                return profile.accountId
            }
        }
        return state.accountProfiles.first?.accountId
    }

    public func claimNode(_ state: inout WorkflowState, nodeId: String, accountId: Int64, nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)) -> Bool {
        guard let idx = state.nodes.firstIndex(where: { $0.nodeId == nodeId }),
              state.nodes[idx].status == .ready || state.nodes[idx].status == .rework else {
            return false
        }
        state.nodes[idx].status = .running
        state.nodes[idx].assignedAccountId = accountId
        state.nodes[idx].attempt += 1
        state.nodes[idx].leaseExpireAtMs = nowMs + Self.defaultLeaseMs
        state.updatedAtMs = nowMs
        return true
    }

    public func completeNode(_ state: inout WorkflowState, nodeId: String, summary: String, nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)) -> Bool {
        guard let idx = state.nodes.firstIndex(where: { $0.nodeId == nodeId }),
              state.nodes[idx].status == .running else {
            return false
        }
        state.nodes[idx].outputSummary = summary
        state.nodes[idx].leaseExpireAtMs = 0
        state.nodes[idx].status = state.nodes[idx].criticRequired ? .verifying : .committed
        refreshReadyNodes(&state, nowMs: nowMs)
        return true
    }

    public func reviewNode(_ state: inout WorkflowState, nodeId: String, approved: Bool, feedback: String = "", nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)) -> Bool {
        guard let idx = state.nodes.firstIndex(where: { $0.nodeId == nodeId }),
              state.nodes[idx].status == .verifying else {
            return false
        }
        if approved {
            state.nodes[idx].status = .committed
        } else {
            state.nodes[idx].reworkCount += 1
            state.nodes[idx].reworkFeedback = feedback
            state.nodes[idx].status = state.nodes[idx].reworkCount > state.nodes[idx].maxReworks ? .failed : .rework
        }
        refreshReadyNodes(&state, nowMs: nowMs)
        return true
    }
}
