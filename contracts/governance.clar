;; title: governance
;; version: 1.0.0
;; summary: IrrigDAO Governance Smart Contract
;; description: This contract manages DAO governance including member registration, proposals, voting, and treasury management

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u200))
(define-constant err-not-member (err u201))
(define-constant err-insufficient-stake (err u202))
(define-constant err-proposal-not-found (err u203))
(define-constant err-already-voted (err u204))
(define-constant err-voting-ended (err u205))
(define-constant err-voting-active (err u206))
(define-constant err-insufficient-quorum (err u207))
(define-constant err-proposal-not-approved (err u208))
(define-constant err-already-executed (err u209))
(define-constant err-invalid-parameters (err u210))
(define-constant err-member-exists (err u211))
(define-constant err-invalid-proposal-type (err u212))

;; Minimum stake required to join DAO (1000 STX in microSTX)
(define-constant min-stake u1000000000)

;; Quorum percentage (30%)
(define-constant quorum-percentage u30)

;; Voting period in blocks (approximately 7 days)
(define-constant default-voting-period u1008)

;; Data variables
(define-data-var total-members uint u0)
(define-data-var proposal-id-nonce uint u0)
(define-data-var treasury-balance uint u0)

;; Member management
(define-map members principal {
  stake-amount: uint,
  join-height: uint,
  voting-power: uint,
  proposals-created: uint,
  votes-cast: uint,
  last-activity-height: uint,
  active: bool
})

;; Proposal management
(define-map proposals uint {
  creator: principal,
  title: (string-ascii 100),
  description: (string-ascii 500),
  proposal-type: (string-ascii 20),
  target: (optional principal),
  amount: uint,
  start-height: uint,
  end-height: uint,
  yes-votes: uint,
  no-votes: uint,
  total-voters: uint,
  executed: bool,
  approved: bool
})

;; Vote tracking
(define-map votes {proposal-id: uint, voter: principal} {
  vote: bool,
  voting-power: uint,
  block-height: uint
})

;; Treasury transactions
(define-map treasury-history uint {
  transaction-type: (string-ascii 20),
  amount: uint,
  recipient: (optional principal),
  proposal-id: (optional uint),
  block-height: uint,
  description: (string-ascii 200)
})

(define-data-var transaction-id-nonce uint u0)

;; Public functions

;; Register as a DAO member
(define-public (register-member (stake-amount uint))
  (begin
    ;; Validate minimum stake
    (asserts! (>= stake-amount min-stake) err-insufficient-stake)
    ;; Check if user is already a member
    (asserts! (is-none (map-get? members tx-sender)) err-member-exists)
    
    ;; Transfer stake from user to contract
    (try! (stx-transfer? stake-amount tx-sender (as-contract tx-sender)))
    
    ;; Calculate voting power (stake amount divided by minimum stake)
    (let ((voting-power (/ stake-amount min-stake)))
      ;; Register member
      (map-set members tx-sender {
        stake-amount: stake-amount,
        join-height: stacks-block-height,
        voting-power: voting-power,
        proposals-created: u0,
        votes-cast: u0,
        last-activity-height: stacks-block-height,
        active: true
      })
      
      ;; Increment total members
      (var-set total-members (+ (var-get total-members) u1))
      
      ;; Add to treasury
      (var-set treasury-balance (+ (var-get treasury-balance) stake-amount))
      
      ;; Record treasury transaction
      (record-treasury-transaction "member_join" stake-amount none none "New member registration")
      
      (ok voting-power)
    )
  )
)

;; Create a governance proposal
(define-public (create-proposal (title (string-ascii 100)) (description (string-ascii 500)) (proposal-type (string-ascii 20)) (target (optional principal)) (amount uint))
  (begin
    ;; Check if sender is a member
    (asserts! (is-member tx-sender) err-not-member)
    ;; Validate proposal type
    (asserts! (is-valid-proposal-type proposal-type) err-invalid-proposal-type)
    
    (let
      (
        (new-proposal-id (+ (var-get proposal-id-nonce) u1))
        (end-height (+ stacks-block-height default-voting-period))
        (member-data (unwrap-panic (map-get? members tx-sender)))
      )
      ;; Create proposal
      (map-set proposals new-proposal-id {
        creator: tx-sender,
        title: title,
        description: description,
        proposal-type: proposal-type,
        target: target,
        amount: amount,
        start-height: stacks-block-height,
        end-height: end-height,
        yes-votes: u0,
        no-votes: u0,
        total-voters: u0,
        executed: false,
        approved: false
      })
      
      ;; Update member's proposal count
      (map-set members tx-sender (merge member-data {
        proposals-created: (+ (get proposals-created member-data) u1),
        last-activity-height: stacks-block-height
      }))
      
      ;; Update nonce
      (var-set proposal-id-nonce new-proposal-id)
      
      (ok new-proposal-id)
    )
  )
)

;; Cast vote on proposal
(define-public (cast-vote (proposal-id uint) (vote bool))
  (begin
    ;; Check if sender is a member
    (asserts! (is-member tx-sender) err-not-member)
    ;; Check if proposal exists
    (asserts! (is-some (map-get? proposals proposal-id)) err-proposal-not-found)
    ;; Check if user hasn't voted yet
    (asserts! (is-none (map-get? votes {proposal-id: proposal-id, voter: tx-sender})) err-already-voted)
    
    (let
      (
        (proposal (unwrap-panic (map-get? proposals proposal-id)))
        (member-data (unwrap-panic (map-get? members tx-sender)))
        (voting-power (get voting-power member-data))
      )
      ;; Check if voting is still active
      (asserts! (<= stacks-block-height (get end-height proposal)) err-voting-ended)
      
      ;; Record vote
      (map-set votes {proposal-id: proposal-id, voter: tx-sender} {
        vote: vote,
        voting-power: voting-power,
        block-height: stacks-block-height
      })
      
      ;; Update proposal vote counts
      (map-set proposals proposal-id (merge proposal {
        yes-votes: (if vote (+ (get yes-votes proposal) voting-power) (get yes-votes proposal)),
        no-votes: (if vote (get no-votes proposal) (+ (get no-votes proposal) voting-power)),
        total-voters: (+ (get total-voters proposal) u1)
      }))
      
      ;; Update member's vote count and activity
      (map-set members tx-sender (merge member-data {
        votes-cast: (+ (get votes-cast member-data) u1),
        last-activity-height: stacks-block-height
      }))
      
      (ok vote)
    )
  )
)

;; Execute approved proposal
(define-public (execute-proposal (proposal-id uint))
  (begin
    ;; Check if proposal exists
    (asserts! (is-some (map-get? proposals proposal-id)) err-proposal-not-found)
    
    (let ((proposal (unwrap-panic (map-get? proposals proposal-id))))
      ;; Check if voting has ended
      (asserts! (> stacks-block-height (get end-height proposal)) err-voting-active)
      ;; Check if not already executed
      (asserts! (not (get executed proposal)) err-already-executed)
      
      ;; Check if proposal has sufficient support
      (let
        (
          (total-voting-power (calculate-total-voting-power))
          (yes-votes (get yes-votes proposal))
          (no-votes (get no-votes proposal))
          (total-votes (+ yes-votes no-votes))
          (quorum-required (/ (* total-voting-power quorum-percentage) u100))
          (proposal-approved (and (>= total-votes quorum-required) (> yes-votes no-votes)))
        )
        
        ;; Mark proposal as executed and set approval status
        (map-set proposals proposal-id (merge proposal {
          executed: true,
          approved: proposal-approved
        }))
        
        ;; Execute proposal if approved
        (if proposal-approved
          (begin
            ;; Execute based on proposal type
            (try! (execute-proposal-action proposal))
            (ok true)
          )
          (ok false)
        )
      )
    )
  )
)

;; Update member status
(define-public (update-member-status (member principal) (active bool))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (is-some (map-get? members member)) err-not-member)
    
    (let ((member-data (unwrap-panic (map-get? members member))))
      (map-set members member (merge member-data {
        active: active,
        last-activity-height: stacks-block-height
      }))
      (ok active)
    )
  )
)

;; Add funds to treasury
(define-public (add-to-treasury (amount uint))
  (begin
    ;; Transfer STX from user to contract
    (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))
    ;; Update treasury balance
    (var-set treasury-balance (+ (var-get treasury-balance) amount))
    ;; Record transaction
    (record-treasury-transaction "donation" amount none none "Treasury donation")
    (ok amount)
  )
)

;; Read-only functions

;; Get member details
(define-read-only (get-member-details (member principal))
  (map-get? members member)
)

;; Get proposal details
(define-read-only (get-proposal-details (proposal-id uint))
  (map-get? proposals proposal-id)
)

;; Get vote details
(define-read-only (get-vote-details (proposal-id uint) (voter principal))
  (map-get? votes {proposal-id: proposal-id, voter: voter})
)

;; Check if address is a member
(define-read-only (is-member (address principal))
  (match (map-get? members address)
    member (get active member)
    false
  )
)

;; Get DAO statistics
(define-read-only (get-dao-stats)
  {
    total-members: (var-get total-members),
    total-proposals: (var-get proposal-id-nonce),
    treasury-balance: (var-get treasury-balance),
    total-voting-power: (calculate-total-voting-power)
  }
)

;; Get proposal result
(define-read-only (get-proposal-result (proposal-id uint))
  (match (map-get? proposals proposal-id)
    proposal (some {
      executed: (get executed proposal),
      approved: (get approved proposal),
      yes-votes: (get yes-votes proposal),
      no-votes: (get no-votes proposal),
      total-voters: (get total-voters proposal)
    })
    none
  )
)

;; Get treasury transaction history
(define-read-only (get-treasury-transaction (transaction-id uint))
  (map-get? treasury-history transaction-id)
)

;; Private functions

;; Calculate total voting power of all active members
(define-private (calculate-total-voting-power)
  ;; This is simplified - in a full implementation, you'd iterate through all members
  ;; For now, we estimate based on treasury balance and minimum stake
  (/ (var-get treasury-balance) min-stake)
)

;; Check if proposal type is valid
(define-private (is-valid-proposal-type (proposal-type (string-ascii 20)))
  (or
    (is-eq proposal-type "fund_allocation")
    (or
      (is-eq proposal-type "parameter_change")
      (or
        (is-eq proposal-type "member_removal")
        (is-eq proposal-type "system_upgrade")
      )
    )
  )
)

;; Execute proposal action based on type
(define-private (execute-proposal-action (proposal (tuple (creator principal) (title (string-ascii 100)) (description (string-ascii 500)) (proposal-type (string-ascii 20)) (target (optional principal)) (amount uint) (start-height uint) (end-height uint) (yes-votes uint) (no-votes uint) (total-voters uint) (executed bool) (approved bool))))
  (let
    (
      (proposal-type (get proposal-type proposal))
      (amount (get amount proposal))
      (target (get target proposal))
    )
    (if (is-eq proposal-type "fund_allocation")
      (match target
        recipient (begin
          (try! (as-contract (stx-transfer? amount tx-sender recipient)))
          (var-set treasury-balance (- (var-get treasury-balance) amount))
          (record-treasury-transaction "fund_allocation" amount (some recipient) (some (get start-height proposal)) "Approved fund allocation")
          (ok true)
        )
        (ok false)
      )
      ;; For other proposal types, just record the execution
      (begin
        (record-treasury-transaction "other_action" u0 none (some (get start-height proposal)) "Other governance action executed")
        (ok true)
      )
    )
  )
)

;; Record treasury transaction
(define-private (record-treasury-transaction (transaction-type (string-ascii 20)) (amount uint) (recipient (optional principal)) (proposal-id (optional uint)) (description (string-ascii 200)))
  (begin
    (let ((new-transaction-id (+ (var-get transaction-id-nonce) u1)))
      (map-set treasury-history new-transaction-id {
        transaction-type: transaction-type,
        amount: amount,
        recipient: recipient,
        proposal-id: proposal-id,
        block-height: stacks-block-height,
        description: description
      })
      (var-set transaction-id-nonce new-transaction-id)
      new-transaction-id
    )
  )
)

