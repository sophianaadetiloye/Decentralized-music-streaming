;; title: artist-royalty-splitter
;; version: 1.0.0
;; summary: Decentralized music streaming with direct artist payments
;; description: Tracks streams, calculates royalties, and distributes payments to artists directly

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-not-found (err u301))
(define-constant err-unauthorized (err u302))
(define-constant err-invalid-amount (err u304))
(define-constant err-no-royalties (err u307))
(define-constant status-active u1)
(define-constant status-paused u2)

;; Data Variables
(define-data-var track-nonce uint u0)
(define-data-var platform-fee uint u5)

;; Data Maps
(define-map tracks
  { track-id: uint }
  { owner: principal, title: (string-ascii 100), price-per-stream: uint, total-streams: uint, total-earned: uint, status: uint, created-at: uint }
)

(define-map royalty-splits
  { track-id: uint, contributor: principal }
  { percentage: uint, role: (string-ascii 20), earned: uint, claimed: uint }
)

(define-map streams
  { track-id: uint, stream-id: uint }
  { listener: principal, timestamp: uint, amount-paid: uint }
)

(define-map track-stream-count { track-id: uint } { count: uint })

;; Private Functions
(define-private (set-split (track-id uint) (contributor principal) (percentage uint) (role (string-ascii 20)))
  (map-set royalty-splits { track-id: track-id, contributor: contributor }
    { percentage: percentage, role: role, earned: u0, claimed: u0 })
)

;; Public Functions
(define-public (register-track (title (string-ascii 100)) (price-per-stream uint))
  (let ((track-id (+ (var-get track-nonce) u1)))
    (begin
      (asserts! (> price-per-stream u0) err-invalid-amount)
      (map-set tracks { track-id: track-id }
        { owner: tx-sender, title: title, price-per-stream: price-per-stream, total-streams: u0,
          total-earned: u0, status: status-active, created-at: stacks-block-height })
      (set-split track-id tx-sender u100 "artist")
      (map-set track-stream-count { track-id: track-id } { count: u0 })
      (var-set track-nonce track-id)
      (ok track-id))))

(define-public (add-collaborator (track-id uint) (collaborator principal) (percentage uint) (role (string-ascii 20)))
  (let ((track (unwrap! (map-get? tracks { track-id: track-id }) err-not-found)))
    (begin
      (asserts! (is-eq tx-sender (get owner track)) err-unauthorized)
      (asserts! (<= percentage u100) err-invalid-amount)
      (set-split track-id collaborator percentage role)
      (ok true))))

(define-public (record-stream (track-id uint))
  (let ((track (unwrap! (map-get? tracks { track-id: track-id }) err-not-found))
        (stream-counter (default-to { count: u0 } (map-get? track-stream-count { track-id: track-id })))
        (stream-id (+ (get count stream-counter) u1))
        (amount (get price-per-stream track))
        (platform-cut (/ (* amount (var-get platform-fee)) u100))
        (artist-amount (- amount platform-cut)))
    (begin
      (asserts! (is-eq (get status track) status-active) err-unauthorized)
      (map-set streams { track-id: track-id, stream-id: stream-id }
        { listener: tx-sender, timestamp: stacks-block-height, amount-paid: amount })
      (map-set tracks { track-id: track-id }
        (merge track { total-streams: (+ (get total-streams track) u1),
                      total-earned: (+ (get total-earned track) artist-amount) }))
      (map-set track-stream-count { track-id: track-id } { count: stream-id })
      (ok stream-id))))

(define-public (claim-royalties (track-id uint))
  (let ((track (unwrap! (map-get? tracks { track-id: track-id }) err-not-found))
        (split (unwrap! (map-get? royalty-splits { track-id: track-id, contributor: tx-sender }) err-not-found))
        (total-earned (get total-earned track))
        (share (/ (* total-earned (get percentage split)) u100))
        (pending (- share (get claimed split))))
    (begin
      (asserts! (> pending u0) err-no-royalties)
      (map-set royalty-splits { track-id: track-id, contributor: tx-sender }
        (merge split { claimed: (+ (get claimed split) pending) }))
      (ok pending))))

(define-public (update-track-status (track-id uint) (new-status uint))
  (let ((track (unwrap! (map-get? tracks { track-id: track-id }) err-not-found)))
    (begin
      (asserts! (is-eq tx-sender (get owner track)) err-unauthorized)
      (map-set tracks { track-id: track-id } (merge track { status: new-status }))
      (ok true))))

;; Read-Only Functions
(define-read-only (get-track (track-id uint))
  (ok (unwrap! (map-get? tracks { track-id: track-id }) err-not-found)))

(define-read-only (get-split (track-id uint) (contributor principal))
  (ok (unwrap! (map-get? royalty-splits { track-id: track-id, contributor: contributor }) err-not-found)))

(define-read-only (get-stream (track-id uint) (stream-id uint))
  (ok (unwrap! (map-get? streams { track-id: track-id, stream-id: stream-id }) err-not-found)))

(define-read-only (get-stream-count (track-id uint))
  (ok (get count (default-to { count: u0 } (map-get? track-stream-count { track-id: track-id })))))

(define-read-only (get-track-stats (track-id uint))
  (let ((track (unwrap! (map-get? tracks { track-id: track-id }) err-not-found)))
    (ok { track-id: track-id, total-streams: (get total-streams track), total-earned: (get total-earned track),
          price-per-stream: (get price-per-stream track), status: (get status track) })))

(define-read-only (get-track-nonce) (ok (var-get track-nonce)))
(define-read-only (get-platform-fee) (ok (var-get platform-fee)))

(define-read-only (calculate-pending-royalties (track-id uint) (contributor principal))
  (match (map-get? tracks { track-id: track-id })
    track (match (map-get? royalty-splits { track-id: track-id, contributor: contributor })
            split (let ((share (/ (* (get total-earned track) (get percentage split)) u100)))
                    (if (> share (get claimed split)) (- share (get claimed split)) u0))
            u0)
    u0))
