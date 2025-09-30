# FixPhone: Decentralized Community Forum for Phone Complaints

## Overview

FixPhone is a Web3 project built on the Stacks blockchain using Clarity smart contracts. It creates a decentralized user community forum where individuals can post complaints or issues related to mobile phones (e.g., hardware failures, software bugs, network problems). Solvers in the community can provide virtual advice or propose in-person meetups for hands-on fixes. Successful solvers are rewarded with cryptocurrency (using STX or a custom SIP-10 token) based on user bounties and community validation. This incentivizes high-quality help while fostering a trustless, peer-to-peer support network.

The project solves real-world problems such as:
- **Centralized Forum Limitations**: Traditional forums (e.g., Reddit, manufacturer support sites) often suffer from slow responses, biased moderation, or lack of incentives for experts.
- **Access to Reliable Help**: Users in remote areas or with niche issues struggle to find affordable, trustworthy repairs. FixPhone enables global virtual advice and localized in-person meetups.
- **Incentive Misalignment**: Experts aren't rewarded fairly in free forums. Crypto rewards encourage participation and quality.
- **Trust and Verification**: Blockchain ensures transparent bounties, immutable records, and community-driven validation to prevent scams.

By leveraging Stacks' Bitcoin-secured layer, FixPhone ensures security, low fees, and integration with BTC for cross-chain rewards if needed.

## Key Features
- **Post Complaints**: Users post issues with optional bounties (in STX or tokens).
- **Submit Solutions**: Solvers provide text-based virtual advice or propose geo-tagged in-person meetups.
- **Community Validation**: Votes and acceptances determine reward distribution.
- **Rewards System**: Escrow-held funds released to solvers upon success.
- **User Profiles**: Decentralized identities with reputation scores.
- **Governance**: Token holders vote on platform rules.

## Technology Stack
- **Blockchain**: Stacks (Bitcoin L2).
- **Smart Contract Language**: Clarity (decidable, secure, non-Turing complete).
- **Tokens**: Native STX for transactions; custom SIP-10 fungible token (FIX) for rewards and governance.
- **Frontend (Not Included)**: Suggested integration with Hiro Wallet for user interactions; build a dApp UI in React/Vue.
- **Off-Chain Components**: IPFS for storing detailed complaint/solution media (e.g., photos of phone damage); optional Oracle for geo-verification of meetups.

## Smart Contracts
The project consists of 6 core smart contracts, designed for modularity, security, and composability. Each contract is written in Clarity and focuses on a specific aspect of the system. Below are descriptions, key functions, and full code listings.

### 1. UserRegistry.clar
**Purpose**: Manages user registrations, profiles, and reputation scores. Users register with a unique ID, location (for meetups), and build reputation based on solved complaints.

```clarity
(define-trait user-trait
  (
    (get-reputation (principal) (response uint uint))
    (update-reputation (principal int) (response bool uint))
  )
)

(define-map users principal { location: (string-ascii 100), reputation: int })
(define-data-var next-user-id uint u0)

(define-public (register-user (location (string-ascii 100)))
  (let ((user-id (var-get next-user-id)))
    (map-set users tx-sender { location: location, reputation: 0 })
    (var-set next-user-id (+ user-id u1))
    (ok true)
  )
)

(define-public (get-user-info (user principal))
  (map-get? users user)
)

(define-public (update-reputation (user principal) (delta int))
  (match (map-get? users user)
    info (let ((new-rep (+ (get reputation info) delta)))
           (map-set users user (merge info { reputation: new-rep }))
           (ok true))
    (err u1)  ;; User not found
  )
)

(define-read-only (get-reputation (user principal))
  (match (map-get? users user)
    info (ok (get reputation info))
    (err u1)
  )
)
```

### 2. ComplaintPosting.clar
**Purpose**: Allows users to post complaints with descriptions, categories (e.g., hardware, software), and optional bounties. Integrates with escrow for fund locking.

```clarity
(use-trait escrow-trait .Escrow.escrow-trait)

(define-map complaints uint { poster: principal, description: (string-utf8 500), category: (string-ascii 50), bounty: uint, status: (string-ascii 20) })
(define-data-var next-complaint-id uint u0)

(define-public (post-complaint (description (string-utf8 500)) (category (string-ascii 50)) (bounty uint) (escrow-contract <escrow-trait>))
  (let ((id (var-get next-complaint-id)))
    (try! (contract-call? escrow-contract lock-funds bounty tx-sender id))
    (map-set complaints id { poster: tx-sender, description: description, category: category, bounty: bounty, status: "open" })
    (var-set next-complaint-id (+ id u1))
    (ok id)
  )
)

(define-public (get-complaint (id uint))
  (map-get? complaints id)
)

(define-public (close-complaint (id uint))
  (match (map-get? complaints id)
    info (if (is-eq (get poster info) tx-sender)
           (begin
             (map-set complaints id (merge info { status: "closed" }))
             (ok true))
           (err u2))  ;; Not poster
    (err u1)  ;; Not found
  )
)
```

### 3. SolutionSubmission.clar
**Purpose**: Solvers submit virtual advice (text) or in-person meetup proposals (with location). Links to complaints.

```clarity
(use-trait user-trait .UserRegistry.user-trait)

(define-map solutions uint { complaint-id: uint, solver: principal, advice: (optional (string-utf8 1000)), meetup-location: (optional (string-ascii 100)), status: (string-ascii 20) })
(define-data-var next-solution-id uint u0)

(define-public (submit-solution (complaint-id uint) (advice (optional (string-utf8 1000))) (meetup-location (optional (string-ascii 100))) (user-reg <user-trait>))
  (let ((id (var-get next-solution-id))
        (rep (unwrap! (contract-call? user-reg get-reputation tx-sender) (err u3))))
    (if (>= rep 0)  ;; Basic reputation check
      (begin
        (map-set solutions id { complaint-id: complaint-id, solver: tx-sender, advice: advice, meetup-location: meetup-location, status: "pending" })
        (var-set next-solution-id (+ id u1))
        (ok id))
      (err u4)  ;; Low reputation
    )
  )
)

(define-public (get-solution (id uint))
  (map-get? solutions id)
)
```

### 4. ValidationVoting.clar
**Purpose**: Community voting on solutions. Uses reputation-weighted votes to accept/reject solutions.

```clarity
(use-trait user-trait .UserRegistry.user-trait)

(define-map votes { solution-id: uint, voter: principal } int)
(define-map solution-scores uint int)

(define-public (vote-on-solution (solution-id uint) (vote int) (user-reg <user-trait>))  ;; vote: 1 for yes, -1 for no
  (let ((rep (unwrap! (contract-call? user-reg get-reputation tx-sender) (err u3))))
    (map-set votes { solution-id: solution-id, voter: tx-sender } vote)
    (map-set solution-scores solution-id (+ (default-to 0 (map-get? solution-scores solution-id)) (* rep vote)))
    (ok true)
  )
)

(define-read-only (get-solution-score (solution-id uint))
  (ok (default-to 0 (map-get? solution-scores solution-id)))
)

(define-public (finalize-validation (solution-id uint) (threshold int))
  (let ((score (unwrap! (get-solution-score solution-id) (err u1))))
    (if (>= score threshold)
      (ok "accepted")
      (ok "rejected")
    )
  )
)
```

### 5. RewardDistribution.clar
**Purpose**: Distributes rewards from escrow to solvers upon successful validation. Handles token transfers.

```clarity
(use-trait escrow-trait .Escrow.escrow-trait)
(use-trait validation-trait .ValidationVoting.validation-trait)

(define-public (distribute-reward (solution-id uint) (complaint-id uint) (escrow-contract <escrow-trait>) (validation-contract <validation-trait>))
  (let ((status (unwrap! (contract-call? validation-contract finalize-validation solution-id 10) (err u5)))  ;; Example threshold
        (solver (get solver (unwrap! (contract-call? .SolutionSubmission get-solution solution-id) (err u1))))
        (bounty (get bounty (unwrap! (contract-call? .ComplaintPosting get-complaint complaint-id) (err u1)))))
    (if (is-eq status "accepted")
      (try! (contract-call? escrow-contract release-funds bounty solver complaint-id))
      (err u6)  ;; Not accepted
    )
    (ok true)
  )
)
```

### 6. Escrow.clar
**Purpose**: Securely holds bounties in escrow until solutions are validated. Supports STX and SIP-10 tokens.

```clarity
(define-trait escrow-trait
  (
    (lock-funds (uint principal uint) (response bool uint))
    (release-funds (uint principal uint) (response bool uint))
  )
)

(define-map escrows uint { amount: uint, locker: principal })

(define-public (lock-funds (amount uint) (locker principal) (id uint))
  (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))
  (map-set escrows id { amount: amount, locker: locker })
  (ok true)
)

(define-public (release-funds (amount uint) (recipient principal) (id uint))
  (match (map-get? escrows id)
    info (if (is-eq (get locker info) tx-sender)  ;; Or validated caller
           (begin
             (as-contract (try! (stx-transfer? amount tx-sender recipient)))
             (map-delete escrows id)
             (ok true))
           (err u2))
    (err u1)
  )
)
```

## Deployment and Usage
1. **Install Clarity Tools**: Use the Stacks CLI (`stacks-cli`) or Hiro's Clarinet for local testing.
2. **Deploy Contracts**: Deploy in order: UserRegistry → ComplaintPosting → SolutionSubmission → ValidationVoting → Escrow → RewardDistribution.
   - Use `clarinet deploy` for local devnet.
3. **Interact**: Use Hiro Wallet or Stacks.js to call functions.
4. **Testing**: Write tests in Clarinet (e.g., for registering users, posting complaints, and distributing rewards).
5. **Token Setup**: Implement a SIP-10 contract for FIX tokens if extending beyond STX.

## Security Considerations
- Clarity's decidability prevents reentrancy and infinite loops.
- Use traits for composability and upgradability.
- Reputation system deters spam.
- Audit before mainnet deployment.

## Future Enhancements
- Integrate oracles for meetup verification (e.g., GPS proofs).
- DAO governance for fee adjustments.
- NFT badges for top solvers.

## License
MIT License. Feel free to fork and contribute!