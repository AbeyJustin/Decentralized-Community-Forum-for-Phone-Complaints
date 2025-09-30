// tests/reward-distribution.test.ts

import { describe, it, expect, beforeEach } from "vitest";

const ERR_NOT_AUTHORIZED = 100;
const ERR_INVALID_SOLUTION = 101;
const ERR_INVALID_COMPLAINT = 102;
const ERR_INSUFFICIENT_BOUNTY = 103;
const ERR_INVALID_THRESHOLD = 106;
const ERR_INVALID_FEE_RATE = 107;
const ERR_INVALID_TIMESTAMP = 109;
const ERR_DISPUTE_ACTIVE = 110;
const ERR_NO_SOLUTIONS = 111;
const ERR_INVALID_AMOUNT = 114;
const ERR_SOLUTION_REJECTED = 116;
const ERR_INVALID_STATUS = 117;
const ERR_MAX_SOLVERS_EXCEEDED = 118;
const ERR_AUTHORITY_NOT_VERIFIED = 120;

interface Complaint {
  poster: string;
  description: string;
  category: string;
  bounty: number;
  status: string;
  timestamp: number;
}

interface Solution {
  complaintId: number;
  solver: string;
  advice?: string;
  meetupLocation?: string;
  status: string;
}

interface Distribution {
  complaintId: number;
  solutionIds: number[];
  timestamp: number;
  status: string;
  totalBounty: number;
}

interface Dispute {
  complaintId: number;
  initiator: string;
  timestamp: number;
  resolved: boolean;
}

type Result<T> = { ok: true; value: T } | { ok: false; value: number };

class RewardDistributionMock {
  state: {
    platformFeeRate: number;
    minValidationThreshold: number;
    maxSolversPerComplaint: number;
    disputeWindow: number;
    authorityContract: string | null;
    nextDistributionId: number;
    distributions: Map<number, Distribution>;
    distributedRewards: Map<string, number>;
    disputes: Map<number, Dispute>;
  } = {
    platformFeeRate: 5,
    minValidationThreshold: 10,
    maxSolversPerComplaint: 5,
    disputeWindow: 144,
    authorityContract: null,
    nextDistributionId: 0,
    distributions: new Map(),
    distributedRewards: new Map(),
    disputes: new Map(),
  };
  blockHeight: number = 0;
  caller: string = "ST1TEST";
  stxTransfers: Array<{ amount: number; from: string; to: string }> = [];
  complaints: Map<number, Complaint> = new Map();
  solutions: Map<number, Solution> = new Map();
  solutionScores: Map<number, number> = new Map();
  reputationUpdates: Array<{ solver: string; delta: number }> = [];

  constructor() {
    this.reset();
  }

  reset() {
    this.state = {
      platformFeeRate: 5,
      minValidationThreshold: 10,
      maxSolversPerComplaint: 5,
      disputeWindow: 144,
      authorityContract: null,
      nextDistributionId: 0,
      distributions: new Map(),
      distributedRewards: new Map(),
      disputes: new Map(),
    };
    this.blockHeight = 0;
    this.caller = "ST1TEST";
    this.stxTransfers = [];
    this.complaints = new Map();
    this.solutions = new Map();
    this.solutionScores = new Map();
    this.reputationUpdates = [];
  }

  setPlatformFeeRate(newRate: number): Result<boolean> {
    if (this.caller !== this.state.authorityContract) return { ok: false, value: ERR_NOT_AUTHORIZED };
    if (newRate <= 0 || newRate > 10) return { ok: false, value: ERR_INVALID_FEE_RATE };
    this.state.platformFeeRate = newRate;
    return { ok: true, value: true };
  }

  setMinValidationThreshold(newThreshold: number): Result<boolean> {
    if (this.caller !== this.state.authorityContract) return { ok: false, value: ERR_NOT_AUTHORIZED };
    if (newThreshold <= 0) return { ok: false, value: ERR_INVALID_THRESHOLD };
    this.state.minValidationThreshold = newThreshold;
    return { ok: true, value: true };
  }

  setDisputeWindow(newWindow: number): Result<boolean> {
    if (this.caller !== this.state.authorityContract) return { ok: false, value: ERR_NOT_AUTHORIZED };
    if (newWindow <= 0) return { ok: false, value: ERR_INVALID_TIMESTAMP };
    this.state.disputeWindow = newWindow;
    return { ok: true, value: true };
  }

  setAuthorityContract(contractPrincipal: string): Result<boolean> {
    if (this.state.authorityContract !== null) return { ok: false, value: ERR_AUTHORITY_NOT_VERIFIED };
    this.state.authorityContract = contractPrincipal;
    return { ok: true, value: true };
  }

  initiateDispute(complaintId: number): Result<boolean> {
    const dist = this.state.distributions.get(complaintId);
    if (!dist) return { ok: false, value: ERR_INVALID_COMPLAINT };
    if (dist.status !== "distributed") return { ok: false, value: ERR_INVALID_STATUS };
    if (this.isDisputeActive(complaintId)) return { ok: false, value: ERR_DISPUTE_ACTIVE };
    this.state.disputes.set(complaintId, { complaintId, initiator: this.caller, timestamp: this.blockHeight, resolved: false });
    return { ok: true, value: true };
  }

  resolveDispute(disputeId: number, resolved: boolean): Result<boolean> {
    const disp = this.state.disputes.get(disputeId);
    if (!disp) return { ok: false, value: ERR_INVALID_COMPLAINT };
    if (this.caller !== this.state.authorityContract) return { ok: false, value: ERR_NOT_AUTHORIZED };
    this.state.disputes.set(disputeId, { ...disp, resolved });
    return { ok: true, value: true };
  }

  distributeRewards(complaintId: number, solutionIds: number[]): Result<number> {
    if (!this.state.authorityContract) return { ok: false, value: ERR_AUTHORITY_NOT_VERIFIED };
    const comp = this.complaints.get(complaintId);
    if (!comp || comp.status !== "open") return { ok: false, value: ERR_INVALID_COMPLAINT };
    if (comp.bounty <= 0) return { ok: false, value: ERR_INSUFFICIENT_BOUNTY };
    if (this.isDisputeActive(complaintId)) return { ok: false, value: ERR_DISPUTE_ACTIVE };
    if (solutionIds.length > this.state.maxSolversPerComplaint) return { ok: false, value: ERR_MAX_SOLVERS_EXCEEDED };
    if (solutionIds.length === 0) return { ok: false, value: ERR_NO_SOLUTIONS };
    let totalScore = 0;
    for (const sid of solutionIds) {
      const sol = this.solutions.get(sid);
      if (!sol || sol.status !== "pending" || sol.complaintId !== complaintId) return { ok: false, value: ERR_INVALID_SOLUTION };
      const score = this.solutionScores.get(sid) || 0;
      if (score < this.state.minValidationThreshold) return { ok: false, value: ERR_SOLUTION_REJECTED };
      totalScore += score;
    }
    const platformFee = Math.floor((comp.bounty * this.state.platformFeeRate) / 100);
    const netBounty = comp.bounty - platformFee;
    this.stxTransfers.push({ amount: platformFee, from: this.caller, to: this.state.authorityContract });
    const distId = this.state.nextDistributionId;
    for (const sid of solutionIds) {
      const sol = this.solutions.get(sid)!;
      const score = this.solutionScores.get(sid)!;
      const share = totalScore > 0 ? Math.floor((netBounty * score) / totalScore) : 0;
      if (share <= 0) return { ok: false, value: ERR_INVALID_AMOUNT };
      this.state.distributedRewards.set(`${distId}-${sol.solver}`, share);
      this.reputationUpdates.push({ solver: sol.solver, delta: 10 });
    }
    this.state.distributions.set(distId, { complaintId, solutionIds, timestamp: this.blockHeight, status: "distributed", totalBounty: comp.bounty });
    this.state.nextDistributionId++;
    this.complaints.set(complaintId, { ...comp, status: "resolved" });
    return { ok: true, value: distId };
  }

  refundBounty(complaintId: number): Result<boolean> {
    const comp = this.complaints.get(complaintId);
    if (!comp || comp.status !== "open") return { ok: false, value: ERR_INVALID_COMPLAINT };
    if (this.caller !== comp.poster) return { ok: false, value: ERR_NOT_AUTHORIZED };
    this.complaints.set(complaintId, { ...comp, status: "refunded" });
    return { ok: true, value: true };
  }

  getDistribution(id: number): Distribution | undefined {
    return this.state.distributions.get(id);
  }

  getDistributedReward(distributionId: number, solver: string): number | undefined {
    return this.state.distributedRewards.get(`${distributionId}-${solver}`);
  }

  getDispute(id: number): Dispute | undefined {
    return this.state.disputes.get(id);
  }

  getPlatformFeeRate(): Result<number> {
    return { ok: true, value: this.state.platformFeeRate };
  }

  isDisputeActive(complaintId: number): boolean {
    const d = this.state.disputes.get(complaintId);
    return !!d && !d.resolved && (this.blockHeight - d.timestamp) < this.state.disputeWindow;
  }
}

describe("RewardDistribution", () => {
  let contract: RewardDistributionMock;

  beforeEach(() => {
    contract = new RewardDistributionMock();
    contract.reset();
  });

  it("sets platform fee rate successfully", () => {
    contract.setAuthorityContract("ST2TEST");
    contract.caller = "ST2TEST";
    const result = contract.setPlatformFeeRate(7);
    expect(result.ok).toBe(true);
    expect(result.value).toBe(true);
    expect(contract.state.platformFeeRate).toBe(7);
  });

  it("rejects unauthorized platform fee rate change", () => {
    contract.setAuthorityContract("ST2TEST");
    const result = contract.setPlatformFeeRate(7);
    expect(result.ok).toBe(false);
    expect(result.value).toBe(ERR_NOT_AUTHORIZED);
  });

  it("sets min validation threshold successfully", () => {
    contract.setAuthorityContract("ST2TEST");
    contract.caller = "ST2TEST";
    const result = contract.setMinValidationThreshold(15);
    expect(result.ok).toBe(true);
    expect(result.value).toBe(true);
    expect(contract.state.minValidationThreshold).toBe(15);
  });

  it("sets dispute window successfully", () => {
    contract.setAuthorityContract("ST2TEST");
    contract.caller = "ST2TEST";
    const result = contract.setDisputeWindow(200);
    expect(result.ok).toBe(true);
    expect(result.value).toBe(true);
    expect(contract.state.disputeWindow).toBe(200);
  });

  it("sets authority contract successfully", () => {
    const result = contract.setAuthorityContract("ST2TEST");
    expect(result.ok).toBe(true);
    expect(result.value).toBe(true);
    expect(contract.state.authorityContract).toBe("ST2TEST");
  });

  it("initiates dispute successfully", () => {
    contract.setAuthorityContract("ST2TEST");
    contract.complaints.set(0, { poster: "ST1TEST", description: "test", category: "test", bounty: 1000, status: "open", timestamp: 0 });
    contract.solutions.set(1, { complaintId: 0, solver: "ST3SOLVER", status: "pending" });
    contract.solutionScores.set(1, 20);
    contract.distributeRewards(0, [1]);
    const result = contract.initiateDispute(0);
    expect(result.ok).toBe(true);
    expect(result.value).toBe(true);
    const dispute = contract.getDispute(0);
    expect(dispute?.initiator).toBe("ST1TEST");
  });

  it("resolves dispute successfully", () => {
    contract.setAuthorityContract("ST2TEST");
    contract.complaints.set(0, { poster: "ST1TEST", description: "test", category: "test", bounty: 1000, status: "open", timestamp: 0 });
    contract.solutions.set(1, { complaintId: 0, solver: "ST3SOLVER", status: "pending" });
    contract.solutionScores.set(1, 20);
    contract.distributeRewards(0, [1]);
    contract.initiateDispute(0);
    contract.caller = "ST2TEST";
    const result = contract.resolveDispute(0, true);
    expect(result.ok).toBe(true);
    expect(result.value).toBe(true);
    const dispute = contract.getDispute(0);
    expect(dispute?.resolved).toBe(true);
  });

  it("distributes rewards successfully", () => {
    contract.setAuthorityContract("ST2TEST");
    contract.complaints.set(0, { poster: "ST1TEST", description: "test", category: "test", bounty: 1000, status: "open", timestamp: 0 });
    contract.solutions.set(1, { complaintId: 0, solver: "ST3SOLVER", status: "pending" });
    contract.solutionScores.set(1, 20);
    const result = contract.distributeRewards(0, [1]);
    expect(result.ok).toBe(true);
    expect(result.value).toBe(0);
    const dist = contract.getDistribution(0);
    expect(dist?.status).toBe("distributed");
    expect(contract.stxTransfers).toEqual([{ amount: 50, from: "ST1TEST", to: "ST2TEST" }]);
    expect(contract.getDistributedReward(0, "ST3SOLVER")).toBe(950);
    expect(contract.reputationUpdates).toEqual([{ solver: "ST3SOLVER", delta: 10 }]);
    const updatedComp = contract.complaints.get(0);
    expect(updatedComp?.status).toBe("resolved");
  });

  it("rejects distribution with no solutions", () => {
    contract.setAuthorityContract("ST2TEST");
    contract.complaints.set(0, { poster: "ST1TEST", description: "test", category: "test", bounty: 1000, status: "open", timestamp: 0 });
    const result = contract.distributeRewards(0, []);
    expect(result.ok).toBe(false);
    expect(result.value).toBe(ERR_NO_SOLUTIONS);
  });
 
  it("refunds bounty successfully", () => {
    contract.setAuthorityContract("ST2TEST");
    contract.complaints.set(0, { poster: "ST1TEST", description: "test", category: "test", bounty: 1000, status: "open", timestamp: 0 });
    const result = contract.refundBounty(0);
    expect(result.ok).toBe(true);
    expect(result.value).toBe(true);
    const updatedComp = contract.complaints.get(0);
    expect(updatedComp?.status).toBe("refunded");
  });

  it("rejects refund by non-poster", () => {
    contract.setAuthorityContract("ST2TEST");
    contract.complaints.set(0, { poster: "ST1TEST", description: "test", category: "test", bounty: 1000, status: "open", timestamp: 0 });
    contract.caller = "ST4OTHER";
    const result = contract.refundBounty(0);
    expect(result.ok).toBe(false);
    expect(result.value).toBe(ERR_NOT_AUTHORIZED);
  });

  it("gets platform fee rate", () => {
    const result = contract.getPlatformFeeRate();
    expect(result.ok).toBe(true);
    expect(result.value).toBe(5);
  });

  it("checks if dispute is active", () => {
    contract.setAuthorityContract("ST2TEST");
    contract.complaints.set(0, { poster: "ST1TEST", description: "test", category: "test", bounty: 1000, status: "open", timestamp: 0 });
    contract.solutions.set(1, { complaintId: 0, solver: "ST3SOLVER", status: "pending" });
    contract.solutionScores.set(1, 20);
    contract.distributeRewards(0, [1]);
    contract.initiateDispute(0);
    expect(contract.isDisputeActive(0)).toBe(true);
    contract.blockHeight += 200;
    expect(contract.isDisputeActive(0)).toBe(false);
  });
});