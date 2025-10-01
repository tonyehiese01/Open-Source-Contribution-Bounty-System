;; Open Source Contribution Bounty System
;; A decentralized platform for managing open source project bounties

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-unauthorized (err u102))
(define-constant err-already-exists (err u103))
(define-constant err-invalid-amount (err u104))
(define-constant err-bounty-closed (err u105))
(define-constant err-bounty-open (err u106))
(define-constant err-insufficient-funds (err u107))
(define-constant err-already-submitted (err u108))
(define-constant err-not-submitted (err u109))
(define-constant err-invalid-deadline (err u110))
(define-constant err-invalid-timestamp (err u111))

;; Data Variables
(define-data-var bounty-nonce uint u0)
(define-data-var submission-nonce uint u0)
(define-data-var platform-fee-percentage uint u5) ;; 5% platform fee

;; Bounty Status
(define-constant status-open u1)
(define-constant status-in-progress u2)
(define-constant status-completed u3)
(define-constant status-cancelled u4)

;; Data Maps
(define-map bounties
  { bounty-id: uint }
  {
    creator: principal,
    title: (string-ascii 100),
    description: (string-ascii 500),
    reward: uint,
    status: uint,
    deadline: uint, ;; Unix timestamp - must be validated off-chain
    winner: (optional principal),
    created-at: uint
  }
)

(define-map submissions
  { submission-id: uint }
  {
    bounty-id: uint,
    contributor: principal,
    proof-url: (string-ascii 200),
    submitted-at: uint,
    approved: bool
  }
)

(define-map bounty-submissions
  { bounty-id: uint, contributor: principal }
  { submission-id: uint }
)

(define-map user-bounties
  { creator: principal, index: uint }
  { bounty-id: uint }
)

(define-map user-bounty-count
  { creator: principal }
  { count: uint }
)

(define-map user-submissions
  { contributor: principal, index: uint }
  { submission-id: uint }
)

(define-map user-submission-count
  { contributor: principal }
  { count: uint }
)

;; Read-only functions
(define-read-only (get-bounty (bounty-id uint))
  (map-get? bounties { bounty-id: bounty-id })
)

(define-read-only (get-submission (submission-id uint))
  (map-get? submissions { submission-id: submission-id })
)

(define-read-only (get-bounty-submission (bounty-id uint) (contributor principal))
  (map-get? bounty-submissions { bounty-id: bounty-id, contributor: contributor })
)

(define-read-only (get-platform-fee-percentage)
  (ok (var-get platform-fee-percentage))
)

(define-read-only (get-user-bounty-count (creator principal))
  (default-to u0 (get count (map-get? user-bounty-count { creator: creator })))
)

(define-read-only (get-user-submission-count (contributor principal))
  (default-to u0 (get count (map-get? user-submission-count { contributor: contributor })))
)

(define-read-only (get-user-bounty-at-index (creator principal) (index uint))
  (map-get? user-bounties { creator: creator, index: index })
)

(define-read-only (get-user-submission-at-index (contributor principal) (index uint))
  (map-get? user-submissions { contributor: contributor, index: index })
)

(define-read-only (is-deadline-passed (bounty-id uint) (current-timestamp uint))
  (match (get-bounty bounty-id)
    bounty (ok (>= current-timestamp (get deadline bounty)))
    (err err-not-found)
  )
)

;; Private functions
(define-private (calculate-platform-fee (amount uint))
  (/ (* amount (var-get platform-fee-percentage)) u100)
)

(define-private (calculate-contributor-reward (amount uint))
  (- amount (calculate-platform-fee amount))
)

;; Public functions

;; Create a new bounty
;; Caller must provide current-timestamp and ensure deadline > current-timestamp
(define-public (create-bounty 
  (title (string-ascii 100))
  (description (string-ascii 500))
  (reward uint)
  (deadline uint)
  (current-timestamp uint))
  (let
    (
      (bounty-id (var-get bounty-nonce))
      (creator tx-sender)
      (user-count (get-user-bounty-count creator))
    )
    ;; Validate inputs
    (asserts! (> reward u0) err-invalid-amount)
    (asserts! (> deadline current-timestamp) err-invalid-deadline)
    (asserts! (> current-timestamp u0) err-invalid-timestamp)
    
    ;; Transfer reward to contract
    (try! (stx-transfer? reward tx-sender (as-contract tx-sender)))
    
    ;; Store bounty
    (map-set bounties
      { bounty-id: bounty-id }
      {
        creator: creator,
        title: title,
        description: description,
        reward: reward,
        status: status-open,
        deadline: deadline,
        winner: none,
        created-at: current-timestamp
      }
    )
    
    ;; Track user's bounties
    (map-set user-bounties
      { creator: creator, index: user-count }
      { bounty-id: bounty-id }
    )
    
    (map-set user-bounty-count
      { creator: creator }
      { count: (+ user-count u1) }
    )
    
    ;; Increment nonce
    (var-set bounty-nonce (+ bounty-id u1))
    
    (ok bounty-id)
  )
)

;; Submit a contribution for a bounty
;; Caller must provide current-timestamp to verify deadline hasn't passed
(define-public (submit-contribution 
  (bounty-id uint)
  (proof-url (string-ascii 200))
  (current-timestamp uint))
  (let
    (
      (bounty (unwrap! (get-bounty bounty-id) err-not-found))
      (submission-id (var-get submission-nonce))
      (contributor tx-sender)
      (user-sub-count (get-user-submission-count contributor))
    )
    ;; Validate bounty is open
    (asserts! (is-eq (get status bounty) status-open) err-bounty-closed)
    
    ;; Check deadline hasn't passed (must be verified off-chain)
    (asserts! (< current-timestamp (get deadline bounty)) err-invalid-deadline)
    (asserts! (> current-timestamp u0) err-invalid-timestamp)
    
    ;; Check user hasn't already submitted
    (asserts! (is-none (get-bounty-submission bounty-id contributor)) err-already-submitted)
    
    ;; Create submission
    (map-set submissions
      { submission-id: submission-id }
      {
        bounty-id: bounty-id,
        contributor: contributor,
        proof-url: proof-url,
        submitted-at: current-timestamp,
        approved: false
      }
    )
    
    ;; Link submission to bounty and contributor
    (map-set bounty-submissions
      { bounty-id: bounty-id, contributor: contributor }
      { submission-id: submission-id }
    )
    
    ;; Track user's submissions
    (map-set user-submissions
      { contributor: contributor, index: user-sub-count }
      { submission-id: submission-id }
    )
    
    (map-set user-submission-count
      { contributor: contributor }
      { count: (+ user-sub-count u1) }
    )
    
    ;; Update bounty status
    (map-set bounties
      { bounty-id: bounty-id }
      (merge bounty { status: status-in-progress })
    )
    
    ;; Increment nonce
    (var-set submission-nonce (+ submission-id u1))
    
    (ok submission-id)
  )
)

;; Approve a submission and distribute rewards
(define-public (approve-submission (submission-id uint))
  (let
    (
      (submission (unwrap! (get-submission submission-id) err-not-found))
      (bounty-id (get bounty-id submission))
      (bounty (unwrap! (get-bounty bounty-id) err-not-found))
      (contributor (get contributor submission))
      (reward (get reward bounty))
      (platform-fee (calculate-platform-fee reward))
      (contributor-reward (calculate-contributor-reward reward))
    )
    ;; Only bounty creator can approve
    (asserts! (is-eq tx-sender (get creator bounty)) err-unauthorized)
    
    ;; Bounty must be in progress or open
    (asserts! (or 
      (is-eq (get status bounty) status-in-progress)
      (is-eq (get status bounty) status-open)
    ) err-bounty-closed)
    
    ;; Update submission
    (map-set submissions
      { submission-id: submission-id }
      (merge submission { approved: true })
    )
    
    ;; Update bounty
    (map-set bounties
      { bounty-id: bounty-id }
      (merge bounty { 
        status: status-completed,
        winner: (some contributor)
      })
    )
    
    ;; Transfer reward to contributor
    (try! (as-contract (stx-transfer? contributor-reward tx-sender contributor)))
    
    ;; Transfer platform fee to contract owner
    (try! (as-contract (stx-transfer? platform-fee tx-sender contract-owner)))
    
    (ok true)
  )
)

;; Cancel a bounty and refund (only if no submissions or still open)
(define-public (cancel-bounty (bounty-id uint))
  (let
    (
      (bounty (unwrap! (get-bounty bounty-id) err-not-found))
      (reward (get reward bounty))
    )
    ;; Only creator can cancel
    (asserts! (is-eq tx-sender (get creator bounty)) err-unauthorized)
    
    ;; Bounty must be open (no submissions yet)
    (asserts! (is-eq (get status bounty) status-open) err-bounty-closed)
    
    ;; Update bounty status
    (map-set bounties
      { bounty-id: bounty-id }
      (merge bounty { status: status-cancelled })
    )
    
    ;; Refund the creator
    (try! (as-contract (stx-transfer? reward tx-sender (get creator bounty))))
    
    (ok true)
  )
)

;; Reclaim bounty after deadline (creator provides proof deadline passed)
;; Off-chain verification required for current-timestamp
(define-public (reclaim-expired-bounty (bounty-id uint) (current-timestamp uint))
  (let
    (
      (bounty (unwrap! (get-bounty bounty-id) err-not-found))
      (reward (get reward bounty))
    )
    ;; Only creator can reclaim
    (asserts! (is-eq tx-sender (get creator bounty)) err-unauthorized)
    
    ;; Verify timestamp is valid
    (asserts! (> current-timestamp u0) err-invalid-timestamp)
    
    ;; Deadline must have passed (caller asserts this with current-timestamp)
    (asserts! (>= current-timestamp (get deadline bounty)) err-invalid-deadline)
    
    ;; Bounty must not be completed
    (asserts! (not (is-eq (get status bounty) status-completed)) err-bounty-closed)
    
    ;; Update bounty status
    (map-set bounties
      { bounty-id: bounty-id }
      (merge bounty { status: status-cancelled })
    )
    
    ;; Refund the creator
    (try! (as-contract (stx-transfer? reward tx-sender (get creator bounty))))
    
    (ok true)
  )
)

;; Reject a submission (allows creator to reject and keep bounty open)
(define-public (reject-submission (submission-id uint))
  (let
    (
      (submission (unwrap! (get-submission submission-id) err-not-found))
      (bounty-id (get bounty-id submission))
      (bounty (unwrap! (get-bounty bounty-id) err-not-found))
    )
    ;; Only bounty creator can reject
    (asserts! (is-eq tx-sender (get creator bounty)) err-unauthorized)
    
    ;; Bounty must be in progress
    (asserts! (is-eq (get status bounty) status-in-progress) err-bounty-closed)
    
    ;; Set bounty back to open status
    (map-set bounties
      { bounty-id: bounty-id }
      (merge bounty { status: status-open })
    )
    
    (ok true)
  )
)

;; Admin: Update platform fee
(define-public (set-platform-fee (new-fee uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (<= new-fee u20) err-invalid-amount) ;; Max 20% fee
    (var-set platform-fee-percentage new-fee)
    (ok true)
  )
)