;; contracts/Escrow.clar
(define-trait escrow-trait
  (
    (create-escrow (uint principal (optional uint) uint (string-ascii 10)) (response uint uint))
    (release-funds (uint principal) (response bool uint))
    (refund-funds (uint) (response bool uint))
    (raise-dispute (uint (string-ascii 20)) (response bool uint))
    (resolve-dispute (uint bool) (response bool uint))
    (set-authority-contract (principal) (response bool uint))
    (set-max-escrows (uint) (response bool uint))
    (set-creation-fee (uint) (response bool uint))
    (set-default-timeout (uint) (response bool uint))
    (check-escrow-existence (uint) (response bool uint))
  )
)

(define-constant ERR-NOT-AUTHORIZED u100)
(define-constant ERR-INVALID-AMOUNT u101)
(define-constant ERR-INVALID-RECIPIENT u102)
(define-constant ERR-INVALID-ID u103)
(define-constant ERR-ESCROW-NOT-FOUND u104)
(define-constant ERR-ESCROW-ALREADY-EXISTS u105)
(define-constant ERR-INVALID-TIMEOUT u106)
(define-constant ERR-ESCROW-EXPIRED u107)
(define-constant ERR-DISPUTE-NOT-ALLOWED u108)
(define-constant ERR-FEE-EXCEEDED u109)
(define-constant ERR-INVALID-FEE u110)
(define-constant ERR-MAX-ESCROWS-EXCEEDED u111)
(define-constant ERR-INVALID-STATUS u112)
(define-constant ERR-REFUND-NOT-ALLOWED u113)
(define-constant ERR-RELEASE-NOT-AUTHORIZED u114)
(define-constant ERR-TIMESTAMP-INVALID u115)
(define-constant ERR-AUTHORITY-NOT-SET u116)
(define-constant ERR-DISPUTE-RESOLUTION-FAILED u117)

(define-data-var next-escrow-id uint u0)
(define-data-var max-escrows uint u500)
(define-data-var creation-fee uint u500)
(define-data-var authority-contract (optional principal) none)
(define-data-var default-timeout uint u144)  ;; 24 hours in blocks approx

(define-map escrows
  uint
  {
    id: uint,
    amount: uint,
    poster: principal,
    solver: principal,
    status: (string-ascii 20),
    timeout: uint,
    created-at: uint,
    resolved-at: (optional uint),
    fee: uint,
    currency: (string-ascii 10)
  }
)

(define-map escrows-by-poster
  { poster: principal, id: uint }
  bool
)

(define-map escrow-disputes
  uint
  {
    dispute-id: uint,
    resolver: principal,
    resolution: (string-ascii 20),
    resolved-at: uint
  }
)

(define-read-only (get-escrow (id uint))
  (map-get? escrows id)
)

(define-read-only (get-escrow-dispute (id uint))
  (map-get? escrow-disputes id)
)

(define-read-only (is-escrow-registered (id uint))
  (is-some (map-get? escrows id))
)

(define-read-only (get-escrow-count)
  (ok (var-get next-escrow-id))
)

(define-private (validate-amount (amount uint))
  (if (> amount u0)
      (ok true)
      (err ERR-INVALID-AMOUNT))
)

(define-private (validate-recipient (recipient principal))
  (if (is-principal recipient)
      (ok true)
      (err ERR-INVALID-RECIPIENT))
)

(define-private (validate-id (id uint))
  (if (> id u0)
      (ok true)
      (err ERR-INVALID-ID))
)

(define-private (validate-timeout (timeout uint))
  (if (> timeout u0)
      (ok true)
      (err ERR-INVALID-TIMEOUT))
)

(define-private (validate-fee (fee uint))
  (if (<= fee (var-get creation-fee))
      (ok true)
      (err ERR-INVALID-FEE))
)

(define-private (validate-status (status (string-ascii 20)))
  (if (or (is-eq status "active") (is-eq status "released") (is-eq status "refunded") (is-eq status "disputed"))
      (ok true)
      (err ERR-INVALID-STATUS))
)

(define-private (validate-currency (cur (string-ascii 10)))
  (if (or (is-eq cur "STX") (is-eq cur "sBTC"))
      (ok true)
      (err ERR-INVALID-CURRENCY))
)

(define-private (validate-timestamp (ts uint))
  (if (>= ts block-height)
      (ok true)
      (err ERR-TIMESTAMP-INVALID))
)

(define-private (validate-principal (p principal))
  (if (not (is-eq p .authority-contract))
      (ok true)
      (err ERR-NOT-AUTHORIZED))
)

(define-private (check-expired (escrow (response { id: uint, amount: uint, poster: principal, solver: principal, status: (string-ascii 20), timeout: uint, created-at: uint, resolved-at: (optional uint), fee: uint, currency: (string-ascii 10) } uint)))
  (match escrow
    e (let ((current-time block-height)
            (timeout-time (+ (get created-at e) (get timeout e))))
        (if (> current-time timeout-time)
            (err ERR-ESCROW-EXPIRED)
            (ok e)))
    (err ERR-ESCROW-NOT-FOUND))
)

(define-public (set-authority-contract (contract-principal principal))
  (begin
    (try! (validate-principal contract-principal))
    (asserts! (is-none (var-get authority-contract)) (err ERR-AUTHORITY-NOT-SET))
    (var-set authority-contract (some contract-principal))
    (ok true))
)

(define-public (set-max-escrows (new-max uint))
  (begin
    (asserts! (> new-max u0) (err ERR-INVALID-AMOUNT))
    (asserts! (is-some (var-get authority-contract)) (err ERR-AUTHORITY-NOT-SET))
    (var-set max-escrows new-max)
    (ok true))
)

(define-public (set-creation-fee (new-fee uint))
  (begin
    (asserts! (>= new-fee u0) (err ERR-INVALID-FEE))
    (asserts! (is-some (var-get authority-contract)) (err ERR-AUTHORITY-NOT-SET))
    (var-set creation-fee new-fee)
    (ok true))
)

(define-public (set-default-timeout (new-timeout uint))
  (begin
    (try! (validate-timeout new-timeout))
    (asserts! (is-some (var-get authority-contract)) (err ERR-AUTHORITY-NOT-SET))
    (var-set default-timeout new-timeout)
    (ok true))
)

(define-public (create-escrow
  (amount uint)
  (solver principal)
  (timeout (optional uint))
  (fee uint)
  (currency (string-ascii 10))
)
  (let (
        (next-id (var-get next-escrow-id))
        (current-max (var-get max-escrows))
        (auth (var-get authority-contract))
        (actual-timeout (match timeout t t (var-get default-timeout)))
        (authority-recipient (unwrap! auth (err ERR-AUTHORITY-NOT-SET)))
      )
    (asserts! (< next-id current-max) (err ERR-MAX-ESCROWS-EXCEEDED))
    (try! (validate-amount amount))
    (try! (validate-recipient solver))
    (try! (validate-timeout actual-timeout))
    (try! (validate-fee fee))
    (try! (validate-currency currency))
    (asserts! (is-none (map-get? escrows next-id)) (err ERR-ESCROW-ALREADY-EXISTS))
    (try! (stx-transfer? fee tx-sender authority-recipient))
    (as-contract
      (try! (stx-transfer? amount tx-sender (as-contract tx-sender))))
    (map-set escrows next-id
      {
        id: next-id,
        amount: amount,
        poster: tx-sender,
        solver: solver,
        status: "active",
        timeout: actual-timeout,
        created-at: block-height,
        resolved-at: none,
        fee: fee,
        currency: currency
      }
    )
    (map-set escrows-by-poster { poster: tx-sender, id: next-id } true)
    (var-set next-escrow-id (+ next-id u1))
    (print { event: "escrow-created", id: next-id })
    (ok next-id))
)

(define-public (release-funds (id uint) (recipient principal))
  (let ((escrow (unwrap! (map-get? escrows id) (err ERR-ESCROW-NOT-FOUND)))
        (current-time block-height))
    (try! (check-expired (ok escrow)))
    (asserts! (is-eq (get status escrow) "active") (err ERR-INVALID-STATUS))
    (asserts! (or (is-eq (get solver escrow) tx-sender) (is-eq (get poster escrow) tx-sender)) (err ERR-RELEASE-NOT-AUTHORIZED))
    (asserts! (is-eq recipient (get solver escrow)) (err ERR-INVALID-RECIPIENT))
    (let ((amount (get amount escrow)))
      (as-contract (stx-transfer? amount (as-contract tx-sender) recipient))
      (map-set escrows id
        (merge escrow
          {
            status: "released",
            resolved-at: (some current-time)
          }
        )
      )
      (print { event: "escrow-released", id: id })
      (ok true)))
)

(define-public (refund-funds (id uint))
  (let ((escrow (unwrap! (map-get? escrows id) (err ERR-ESCROW-NOT-FOUND)))
        (current-time block-height))
    (try! (check-expired (ok escrow)))
    (asserts! (is-eq (get status escrow) "active") (err ERR-INVALID-STATUS))
    (asserts! (is-eq (get poster escrow) tx-sender) (err ERR-REFUND-NOT-ALLOWED))
    (let ((amount (get amount escrow)))
      (as-contract (stx-transfer? amount (as-contract tx-sender) tx-sender))
      (map-set escrows id
        (merge escrow
          {
            status: "refunded",
            resolved-at: (some current-time)
          }
        )
      )
      (print { event: "escrow-refunded", id: id })
      (ok true)))
)

(define-public (raise-dispute (id uint) (resolution (string-ascii 20)))
  (let ((escrow (unwrap! (map-get? escrows id) (err ERR-ESCROW-NOT-FOUND)))
        (current-time block-height))
    (try! (check-expired (ok escrow)))
    (asserts! (is-eq (get status escrow) "active") (err ERR-INVALID-STATUS))
    (asserts! (or (is-eq (get poster escrow) tx-sender) (is-eq (get solver escrow) tx-sender)) (err ERR-NOT-AUTHORIZED))
    (try! (validate-status resolution))
    (map-set escrow-disputes id
      {
        dispute-id: id,
        resolver: tx-sender,
        resolution: resolution,
        resolved-at: current-time
      }
    )
    (map-set escrows id
      (merge escrow { status: "disputed" })
    )
    (print { event: "escrow-disputed", id: id })
    (ok true))
)

(define-public (resolve-dispute (id uint) (to-solver bool))
  (let ((escrow (unwrap! (map-get? escrows id) (err ERR-ESCROW-NOT-FOUND)))
        (dispute (unwrap! (map-get? escrow-disputes id) (err ERR-DISPUTE-NOT-ALLOWED)))
        (current-time block-height))
    (asserts! (is-some (var-get authority-contract)) (err ERR-AUTHORITY-NOT-SET))
    (asserts! (is-eq (get status escrow) "disputed") (err ERR-INVALID-STATUS))
    (asserts! (is-eq (get resolver dispute) tx-sender) (err ERR-NOT-AUTHORIZED))
    (if to-solver
        (try! (release-funds id (get solver escrow)))
        (try! (refund-funds id))
    )
    (map-set escrows id
      (merge escrow
        {
          status: (if to-solver "released" "refunded"),
          resolved-at: (some current-time)
        }
      )
    )
    (print { event: "dispute-resolved", id: id, to-solver: to-solver })
    (ok true))
)

(define-public (check-escrow-existence (id uint))
  (ok (is-escrow-registered id))
)