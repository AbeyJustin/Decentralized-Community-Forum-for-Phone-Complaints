;; RewardDistribution.clar

(define-trait escrow-trait
  (
    (lock-funds (uint principal uint) (response bool uint))
    (release-funds (uint principal uint) (response bool uint))
    (refund-funds (uint principal uint) (response bool uint))
  )
)

(define-trait validation-trait
  (
    (finalize-validation (uint int) (response (string-ascii 20) uint))
    (get-solution-score (uint) (response int uint))
  )
)

(define-trait solution-trait
  (
    (get-solution (uint) (response {complaint-id: uint, solver: principal, advice: (optional (string-utf8 1000)), meetup-location: (optional (string-ascii 100)), status: (string-ascii 20)} uint))
  )
)

(define-trait complaint-trait
  (
    (get-complaint (uint) (response {poster: principal, description: (string-utf8 500), category: (string-ascii 50), bounty: uint, status: (string-ascii 20), timestamp: uint} uint))
    (update-complaint-status (uint (string-ascii 20)) (response bool uint))
  )
)

(define-trait user-trait
  (
    (update-reputation (principal int) (response bool uint))
  )
)

(define-constant ERR-NOT-AUTHORIZED u100)
(define-constant ERR-INVALID-SOLUTION u101)
(define-constant ERR-INVALID-COMPLAINT u102)
(define-constant ERR-INSUFFICIENT-BOUNTY u103)
(define-constant ERR-VALIDATION-FAILED u104)
(define-constant ERR-DISTRIBUTION-ALREADY_DONE u105)
(define-constant ERR-INVALID-THRESHOLD u106)
(define-constant ERR-INVALID-FEE-RATE u107)
(define-constant ERR-TRANSFER-FAILED u108)
(define-constant ERR-INVALID-TIMESTAMP u109)
(define-constant ERR-DISPUTE_ACTIVE u110)
(define-constant ERR-NO-SOLUTIONS u111)
(define-constant ERR-INVALID-RECIPIENT u112)
(define-constant ERR-PLATFORM-FEE-NOT-SET u113)
(define-constant ERR-INVALID-AMOUNT u114)
(define-constant ERR-COMPLAINT-CLOSED u115)
(define-constant ERR-SOLUTION-REJECTED u116)
(define-constant ERR-INVALID-STATUS u117)
(define-constant ERR-MAX-SOLVERS-EXCEEDED u118)
(define-constant ERR-INVALID-REPUTATION-DELTA u119)
(define-constant ERR-AUTHORITY-NOT-VERIFIED u120)

(define-data-var platform-fee-rate uint u5)
(define-data-var min-validation-threshold int 10)
(define-data-var max-solvers-per-complaint uint u5)
(define-data-var dispute-window uint u144)
(define-data-var authority-contract (optional principal) none)
(define-data-var next-distribution-id uint u0)

(define-map distributions uint {complaint-id: uint, solution-ids: (list 5 uint), timestamp: uint, status: (string-ascii 20), total-bounty: uint})
(define-map distributed-rewards {distribution-id: uint, solver: principal} uint)
(define-map disputes uint {complaint-id: uint, initiator: principal, timestamp: uint, resolved: bool})

(define-read-only (get-distribution (id uint))
  (map-get? distributions id)
)

(define-read-only (get-distributed-reward (distribution-id uint) (solver principal))
  (map-get? distributed-rewards {distribution-id: distribution-id, solver: solver})
)

(define-read-only (get-dispute (id uint))
  (map-get? disputes id)
)

(define-read-only (get-platform-fee-rate)
  (ok (var-get platform-fee-rate))
)

(define-read-only (is-dispute-active (complaint-id uint))
  (match (map-get? disputes complaint-id)
    d (and (not (get resolved d)) (< (- block-height (get timestamp d)) (var-get dispute-window)))
    false
  )
)

(define-private (validate-solution (solution-id uint) (solution-contract <solution-trait>))
  (let ((sol (unwrap! (contract-call? solution-contract get-solution solution-id) (err ERR-INVALID-SOLUTION))))
    (if (is-eq (get status sol) "pending")
      (ok sol)
      (err ERR-SOLUTION-REJECTED)
    )
  )
)

(define-private (validate-complaint (complaint-id uint) (complaint-contract <complaint-trait>))
  (let ((comp (unwrap! (contract-call? complaint-contract get-complaint complaint-id) (err ERR-INVALID-COMPLAINT))))
    (if (is-eq (get status comp) "open")
      (ok comp)
      (err ERR-COMPLAINT-CLOSED)
    )
  )
)

(define-private (calculate-platform-fee (bounty uint))
  (let ((fee-rate (var-get platform-fee-rate)))
    (/ (* bounty fee-rate) u100)
  )
)

(define-private (calculate-solver-share (bounty uint) (score int) (total-score int))
  (if (> total-score 0)
    (/ (* bounty (to-uint score)) (to-uint total-score))
    u0
  )
)

(define-private (update-reputation (solver principal) (delta int) (user-contract <user-trait>))
  (if (or (> delta 0) (< delta 0))
    (contract-call? user-contract update-reputation solver delta)
    (ok false)
  )
)

(define-public (set-platform-fee-rate (new-rate uint))
  (begin
    (asserts! (is-eq tx-sender (unwrap! (var-get authority-contract) (err ERR-AUTHORITY-NOT-VERIFIED))) (err ERR-NOT-AUTHORIZED))
    (asserts! (and (> new-rate u0) (<= new-rate u10)) (err ERR-INVALID-FEE-RATE))
    (var-set platform-fee-rate new-rate)
    (ok true)
  )
)

(define-public (set-min-validation-threshold (new-threshold int))
  (begin
    (asserts! (is-eq tx-sender (unwrap! (var-get authority-contract) (err ERR-AUTHORITY-NOT-VERIFIED))) (err ERR-NOT-AUTHORIZED))
    (asserts! (> new-threshold 0) (err ERR-INVALID-THRESHOLD))
    (var-set min-validation-threshold new-threshold)
    (ok true)
  )
)

(define-public (set-dispute-window (new-window uint))
  (begin
    (asserts! (is-eq tx-sender (unwrap! (var-get authority-contract) (err ERR-AUTHORITY-NOT-VERIFIED))) (err ERR-NOT-AUTHORIZED))
    (asserts! (> new-window u0) (err ERR-INVALID-TIMESTAMP))
    (var-set dispute-window new-window)
    (ok true)
  )
)

(define-public (set-authority-contract (contract-principal principal))
  (begin
    (asserts! (is-none (var-get authority-contract)) (err ERR-AUTHORITY-NOT-VERIFIED))
    (var-set authority-contract (some contract-principal))
    (ok true)
  )
)

(define-public (initiate-dispute (complaint-id uint))
  (let ((comp (map-get? distributions complaint-id)))
    (match comp
      c (begin
          (asserts! (is-eq (get status c) "distributed") (err ERR-INVALID-STATUS))
          (asserts! (not (is-dispute-active complaint-id)) (err ERR-DISPUTE_ACTIVE))
          (map-set disputes complaint-id {complaint-id: complaint-id, initiator: tx-sender, timestamp: block-height, resolved: false})
          (print {event: "dispute-initiated", complaint-id: complaint-id})
          (ok true)
        )
      (err ERR-INVALID-COMPLAINT)
    )
  )
)

(define-public (resolve-dispute (dispute-id uint) (resolved bool))
  (let ((disp (map-get? disputes dispute-id)))
    (match disp
      d (begin
          (asserts! (is-eq tx-sender (unwrap! (var-get authority-contract) (err ERR-AUTHORITY-NOT-VERIFIED))) (err ERR-NOT-AUTHORIZED))
          (map-set disputes dispute-id (merge d {resolved: resolved}))
          (print {event: "dispute-resolved", dispute-id: dispute-id, resolved: resolved})
          (ok true)
        )
      (err ERR-INVALID-COMPLAINT)
    )
  )
)

(define-public (distribute-rewards (complaint-id uint) (solution-ids (list 5 uint)) (escrow-contract <escrow-trait>) (validation-contract <validation-trait>) (solution-contract <solution-trait>) (complaint-contract <complaint-trait>) (user-contract <user-trait>))
  (let (
      (comp (try! (validate-complaint complaint-id complaint-contract)))
      (bounty (get bounty comp))
      (platform-fee (calculate-platform-fee bounty))
      (net-bounty (- bounty platform-fee))
      (total-score (fold sum-scores solution-ids 0 validation-contract))
      (dist-id (var-get next-distribution-id))
      (auth (unwrap! (var-get authority-contract) (err ERR-AUTHORITY-NOT-VERIFIED)))
    )
    (asserts! (> bounty u0) (err ERR-INSUFFICIENT-BOUNTY))
    (asserts! (not (is-dispute-active complaint-id)) (err ERR-DISPUTE_ACTIVE))
    (asserts! (<= (len solution-ids) (var-get max-solvers-per-complaint)) (err ERR-MAX-SOLVERS-EXCEEDED))
    (asserts! (> (len solution-ids) u0) (err ERR-NO-SOLUTIONS))
    (try! (fold validate-and-distribute solution-ids (ok {net-bounty: net-bounty, total-score: total-score, dist-id: dist-id, escrow-contract: escrow-contract, validation-contract: validation-contract, solution-contract: solution-contract, user-contract: user-contract})))
    (try! (stx-transfer? platform-fee tx-sender auth))
    (try! (contract-call? complaint-contract update-complaint-status complaint-id "resolved"))
    (map-set distributions dist-id {complaint-id: complaint-id, solution-ids: solution-ids, timestamp: block-height, status: "distributed", total-bounty: bounty})
    (var-set next-distribution-id (+ dist-id u1))
    (print {event: "rewards-distributed", dist-id: dist-id, complaint-id: complaint-id})
    (ok dist-id)
  )
)

(define-private (sum-scores (solution-id uint) (acc int) (validation-contract <validation-trait>))
  (let ((score (unwrap! (contract-call? validation-contract get-solution-score solution-id) acc)))
    (if (>= score (var-get min-validation-threshold))
      (+ acc score)
      acc
    )
  )
)

(define-private (validate-and-distribute (solution-id uint) (params (response {net-bounty: uint, total-score: int, dist-id: uint, escrow-contract: <escrow-trait>, validation-contract: <validation-trait>, solution-contract: <solution-trait>, user-contract: <user-trait>} uint)))
  (match params
    p (let (
        (sol (try! (validate-solution solution-id (get solution-contract p))))
        (status (unwrap! (contract-call? (get validation-contract p) finalize-validation solution-id (var-get min-validation-threshold)) (err ERR-VALIDATION-FAILED)))
        (score (unwrap! (contract-call? (get validation-contract p) get-solution-score solution-id) (err ERR-VALIDATION-FAILED)))
        (share (calculate-solver-share (get net-bounty p) score (get total-score p)))
        (solver (get solver sol))
      )
      (asserts! (is-eq status "accepted") (err ERR-SOLUTION-REJECTED))
      (asserts! (> share u0) (err ERR-INVALID-AMOUNT))
      (try! (contract-call? (get escrow-contract p) release-funds share solver (get complaint-id sol)))
      (map-set distributed-rewards {distribution-id: (get dist-id p), solver: solver} share)
      (try! (update-reputation solver 10 (get user-contract p)))
      (print {event: "reward-distributed", solution-id: solution-id, solver: solver, amount: share})
      (ok p)
    )
    err (err err)
  )
)

(define-public (refund-bounty (complaint-id uint) (escrow-contract <escrow-trait>) (complaint-contract <complaint-trait>))
  (let ((comp (try! (validate-complaint complaint-id complaint-contract)))
        (poster (get poster comp))
        (bounty (get bounty comp)))
    (asserts! (is-eq tx-sender poster) (err ERR-NOT-AUTHORIZED))
    (try! (contract-call? escrow-contract refund-funds bounty poster complaint-id))
    (try! (contract-call? complaint-contract update-complaint-status complaint-id "refunded"))
    (print {event: "bounty-refunded", complaint-id: complaint-id, amount: bounty})
    (ok true)
  )
)