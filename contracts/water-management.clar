;; title: water-management
;; version: 1.0.0
;; summary: IrrigDAO Water Management Smart Contract
;; description: This contract manages water resources, funding, irrigation scheduling, and water allocation for the IrrigDAO system

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-insufficient-funds (err u101))
(define-constant err-not-active-member (err u102))
(define-constant err-invalid-zone-id (err u103))
(define-constant err-invalid-amount (err u104))
(define-constant err-schedule-exists (err u105))
(define-constant err-no-schedule (err u106))
(define-constant err-invalid-parameters (err u107))
(define-constant err-invalid-state (err u108))
(define-constant err-no-rewards (err u109))
(define-constant err-zone-active (err u110))

;; Emergency state
(define-data-var emergency-state bool false)

;; Fund Management
(define-data-var total-fund-amount uint u0)
(define-data-var reserve-amount uint u0)
(define-data-var total-allocated uint u0)

;; Water Management
(define-data-var total-zones uint u0)
(define-map water-zones uint {
  active: bool,
  total-allocation: uint,
  used-allocation: uint,
  name: (string-ascii 64)
})

;; Contributor tracking
(define-map contributors principal {
  total-contribution: uint,
  last-contribution-height: uint,
  rewards-available: uint,
  rewards-claimed: uint
})

;; Irrigation Schedules
(define-map irrigation-schedules uint {
  zone-id: uint,
  start-block: uint,
  end-block: uint,
  water-amount: uint,
  active: bool,
  creator: principal
})

(define-data-var schedule-id-nonce uint u0)

;; Water Usage Tracking
(define-map zone-usage-history (tuple (zone-id uint) (block-height uint)) {
  amount-used: uint,
  efficiency-score: uint,
  timestamp: uint
})

;; Public functions

;; Fund the irrigation system with STX
(define-public (contribute-to-fund (amount uint))
  (begin
    (asserts! (> amount u0) err-invalid-amount)
    ;; Transfer STX from user to contract
    (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))
    ;; Update total fund
    (var-set total-fund-amount (+ (var-get total-fund-amount) amount))
    ;; Calculate and update reserve (10% of contribution)
    (var-set reserve-amount (+ (var-get reserve-amount) (/ (* amount u10) u100)))
    ;; Update contributor stats
    (map-set contributors tx-sender (merge
      (default-contributor tx-sender)
      {
        total-contribution: (+ (get total-contribution (default-contributor tx-sender)) amount),
        last-contribution-height: stacks-block-height,
        rewards-available: (+ (get rewards-available (default-contributor tx-sender)) (calculate-reward amount))
      }
    ))
    ;; Return success
    (ok amount)
  )
)

;; Register a new irrigation zone
(define-public (register-zone (name (string-ascii 64)))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (not (var-get emergency-state)) err-invalid-state)
    (let
      ((new-zone-id (+ (var-get total-zones) u1)))
      ;; Create new zone
      (map-set water-zones new-zone-id {
        active: true,
        total-allocation: u0,
        used-allocation: u0,
        name: name
      })
      ;; Increment zone counter
      (var-set total-zones new-zone-id)
      (ok new-zone-id)
    )
  )
)

;; Allocate water to a specific zone
(define-public (allocate-water (zone-id uint) (amount uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (not (var-get emergency-state)) err-invalid-state)
    (asserts! (> amount u0) err-invalid-amount)
    (asserts! (<= (+ amount (var-get total-allocated)) (- (var-get total-fund-amount) (var-get reserve-amount))) err-insufficient-funds)
    (asserts! (is-some (map-get? water-zones zone-id)) err-invalid-zone-id)
    
    (let
      ((zone (unwrap-panic (map-get? water-zones zone-id))))
      ;; Update zone allocation
      (map-set water-zones zone-id (merge zone {
        total-allocation: (+ (get total-allocation zone) amount)
      }))
      ;; Update total allocated
      (var-set total-allocated (+ (var-get total-allocated) amount))
      (ok amount)
    )
  )
)

;; Create a new irrigation schedule
(define-public (schedule-irrigation (zone-id uint) (start-block uint) (end-block uint) (water-amount uint))
  (begin
    (asserts! (not (var-get emergency-state)) err-invalid-state)
    (asserts! (is-some (map-get? water-zones zone-id)) err-invalid-zone-id)
    (asserts! (> water-amount u0) err-invalid-amount)
    (asserts! (> end-block start-block) err-invalid-parameters)
    (asserts! (>= start-block stacks-block-height) err-invalid-parameters)
    
    (let
      (
        (zone (unwrap-panic (map-get? water-zones zone-id)))
        (new-schedule-id (+ (var-get schedule-id-nonce) u1))
      )
      ;; Check if zone is active
      (asserts! (get active zone) err-zone-active)
      ;; Check if enough allocation available
      (asserts! (<= water-amount (- (get total-allocation zone) (get used-allocation zone))) err-insufficient-funds)
      
      ;; Create schedule
      (map-set irrigation-schedules new-schedule-id {
        zone-id: zone-id,
        start-block: start-block,
        end-block: end-block,
        water-amount: water-amount,
        active: true,
        creator: tx-sender
      })
      
      ;; Update nonce
      (var-set schedule-id-nonce new-schedule-id)
      (ok new-schedule-id)
    )
  )
)

;; Track actual water usage
(define-public (track-usage (zone-id uint) (amount-used uint) (efficiency-score uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (is-some (map-get? water-zones zone-id)) err-invalid-zone-id)
    (asserts! (> amount-used u0) err-invalid-amount)
    (asserts! (<= efficiency-score u100) err-invalid-parameters)
    
    (let
      ((zone (unwrap-panic (map-get? water-zones zone-id))))
      ;; Check if enough allocation available
      (asserts! (<= amount-used (- (get total-allocation zone) (get used-allocation zone))) err-insufficient-funds)
      
      ;; Update zone usage
      (map-set water-zones zone-id (merge zone {
        used-allocation: (+ (get used-allocation zone) amount-used)
      }))
      
      ;; Record usage history
      (map-set zone-usage-history {zone-id: zone-id, block-height: stacks-block-height} {
        amount-used: amount-used,
        efficiency-score: efficiency-score,
        timestamp: stacks-block-height
      })
      
      (ok amount-used)
    )
  )
)

;; Claim rewards
(define-public (claim-rewards)
  (begin
    (let ((contributor-data (default-contributor tx-sender)))
      ;; Check if contributor has rewards
      (asserts! (> (get rewards-available contributor-data) u0) err-no-rewards)
      
      (let ((rewards-amount (get rewards-available contributor-data)))
        ;; Update rewards claimed
        (map-set contributors tx-sender (merge contributor-data {
          rewards-available: u0,
          rewards-claimed: (+ (get rewards-claimed contributor-data) rewards-amount)
        }))
        
        ;; Transfer rewards
        (try! (as-contract (stx-transfer? rewards-amount tx-sender tx-sender)))
        (ok rewards-amount)
      )
    )
  )
)

;; Toggle emergency state
(define-public (toggle-emergency-state)
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (var-set emergency-state (not (var-get emergency-state)))
    (ok (var-get emergency-state))
  )
)

;; Read-only functions

;; Get fund details
(define-read-only (get-fund-details)
  {
    total-fund: (var-get total-fund-amount),
    reserve: (var-get reserve-amount),
    allocated: (var-get total-allocated),
    available: (- (- (var-get total-fund-amount) (var-get reserve-amount)) (var-get total-allocated))
  }
)

;; Get zone details
(define-read-only (get-zone-details (zone-id uint))
  (map-get? water-zones zone-id)
)

;; Get contributor details
(define-read-only (get-contributor-details (contributor principal))
  (default-contributor contributor)
)

;; Get schedule details
(define-read-only (get-schedule-details (schedule-id uint))
  (map-get? irrigation-schedules schedule-id)
)

;; Get usage history for a zone
(define-read-only (get-usage-history (zone-id uint) (block-height-key uint))
  (map-get? zone-usage-history {zone-id: zone-id, block-height: block-height-key})
)

;; Get active schedule count
(define-read-only (get-active-schedules-count)
  (var-get schedule-id-nonce)
)

;; Get emergency state
(define-read-only (get-emergency-state)
  (var-get emergency-state)
)

;; Private functions

;; Get default contributor data or empty if not exists
(define-private (default-contributor (contributor principal))
  (default-to
    {
      total-contribution: u0,
      last-contribution-height: u0,
      rewards-available: u0,
      rewards-claimed: u0
    }
    (map-get? contributors contributor)
  )
)

;; Calculate reward for contribution (5% of contribution)
(define-private (calculate-reward (amount uint))
  (/ (* amount u5) u100)
)

