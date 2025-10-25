;; Maintenance Incentive Distributor Contract
;; Monitors IoT sensors, alerts on risk conditions, verifies maintenance completion,
;; distributes premium discounts, and manages accident prevention

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-authorized (err u101))
(define-constant err-not-found (err u102))
(define-constant err-already-exists (err u103))
(define-constant err-invalid-amount (err u104))
(define-constant err-already-claimed (err u105))
(define-constant err-insufficient-balance (err u106))
(define-constant err-device-inactive (err u107))
(define-constant err-alert-not-found (err u108))
(define-constant err-maintenance-verified (err u109))

;; Data Variables
(define-data-var policyholder-counter uint u0)
(define-data-var device-counter uint u0)
(define-data-var alert-counter uint u0)
(define-data-var maintenance-counter uint u0)
(define-data-var base-discount-rate uint u100) ;; 1% = u100

;; Data Maps
(define-map policyholders
  { policyholder-id: uint }
  {
    owner: principal,
    name: (string-ascii 100),
    policy-number: (string-ascii 50),
    premium-amount: uint,
    discount-balance: uint,
    total-alerts: uint,
    total-maintenances: uint,
    prevented-claims: uint,
    registered-at: uint,
    active: bool
  }
)

(define-map devices
  { device-id: uint }
  {
    policyholder-id: uint,
    device-type: (string-ascii 50),
    location: (string-ascii 100),
    alert-threshold: uint,
    last-reading: uint,
    last-reading-time: uint,
    active: bool,
    registered-at: uint
  }
)

(define-map alerts
  { alert-id: uint }
  {
    device-id: uint,
    policyholder-id: uint,
    alert-type: (string-ascii 50),
    severity: uint,
    sensor-reading: uint,
    alert-time: uint,
    resolved: bool,
    maintenance-id: uint
  }
)

(define-map maintenance-records
  { maintenance-id: uint }
  {
    alert-id: uint,
    policyholder-id: uint,
    device-id: uint,
    verified-by: principal,
    completion-time: uint,
    cost: uint,
    discount-earned: uint,
    notes: (string-ascii 200)
  }
)

(define-map discount-claims
  { policyholder-id: uint, claim-id: uint }
  {
    amount: uint,
    claimed-at: uint,
    applied: bool
  }
)

(define-map principal-to-policyholder
  { owner: principal }
  { policyholder-id: uint }
)

;; Private Functions
(define-private (is-contract-owner)
  (is-eq tx-sender contract-owner)
)

(define-private (get-policyholder-by-principal (owner principal))
  (map-get? principal-to-policyholder { owner: owner })
)

(define-private (calculate-discount-amount (maintenance-cost uint) (severity uint))
  (let
    (
      (base-rate (var-get base-discount-rate))
      (multiplier (if (>= severity u8) u3 (if (>= severity u5) u2 u1)))
    )
    (/ (* maintenance-cost base-rate multiplier) u10000)
  )
)

;; Public Functions - Administrative
(define-public (register-policyholder
  (name (string-ascii 100))
  (policy-number (string-ascii 50))
  (premium-amount uint)
)
  (let
    (
      (policyholder-id (+ (var-get policyholder-counter) u1))
    )
    (asserts! (> premium-amount u0) err-invalid-amount)
    (asserts! (is-none (get-policyholder-by-principal tx-sender)) err-already-exists)
    
    (map-set policyholders
      { policyholder-id: policyholder-id }
      {
        owner: tx-sender,
        name: name,
        policy-number: policy-number,
        premium-amount: premium-amount,
        discount-balance: u0,
        total-alerts: u0,
        total-maintenances: u0,
        prevented-claims: u0,
        registered-at: block-height,
        active: true
      }
    )
    
    (map-set principal-to-policyholder
      { owner: tx-sender }
      { policyholder-id: policyholder-id }
    )
    
    (var-set policyholder-counter policyholder-id)
    (ok policyholder-id)
  )
)

(define-public (add-device
  (policyholder-id uint)
  (device-type (string-ascii 50))
  (location (string-ascii 100))
  (alert-threshold uint)
)
  (let
    (
      (device-id (+ (var-get device-counter) u1))
      (policyholder (unwrap! (map-get? policyholders { policyholder-id: policyholder-id }) err-not-found))
    )
    (asserts! (is-eq tx-sender (get owner policyholder)) err-not-authorized)
    (asserts! (get active policyholder) err-not-authorized)
    
    (map-set devices
      { device-id: device-id }
      {
        policyholder-id: policyholder-id,
        device-type: device-type,
        location: location,
        alert-threshold: alert-threshold,
        last-reading: u0,
        last-reading-time: u0,
        active: true,
        registered-at: block-height
      }
    )
    
    (var-set device-counter device-id)
    (ok device-id)
  )
)

(define-public (set-alert-threshold (device-id uint) (new-threshold uint))
  (let
    (
      (device (unwrap! (map-get? devices { device-id: device-id }) err-not-found))
      (policyholder (unwrap! (map-get? policyholders { policyholder-id: (get policyholder-id device) }) err-not-found))
    )
    (asserts! (is-eq tx-sender (get owner policyholder)) err-not-authorized)
    
    (ok (map-set devices
      { device-id: device-id }
      (merge device { alert-threshold: new-threshold })
    ))
  )
)

(define-public (update-discount-rate (new-rate uint))
  (begin
    (asserts! (is-contract-owner) err-owner-only)
    (var-set base-discount-rate new-rate)
    (ok true)
  )
)

;; Public Functions - Operations
(define-public (record-sensor-data (device-id uint) (reading uint))
  (let
    (
      (device (unwrap! (map-get? devices { device-id: device-id }) err-not-found))
    )
    (asserts! (get active device) err-device-inactive)
    
    (ok (map-set devices
      { device-id: device-id }
      (merge device {
        last-reading: reading,
        last-reading-time: block-height
      })
    ))
  )
)

(define-public (trigger-alert (device-id uint) (sensor-reading uint))
  (let
    (
      (device (unwrap! (map-get? devices { device-id: device-id }) err-not-found))
      (alert-id (+ (var-get alert-counter) u1))
      (policyholder (unwrap! (map-get? policyholders { policyholder-id: (get policyholder-id device) }) err-not-found))
      (severity (if (>= sensor-reading (* (get alert-threshold device) u2)) u10
                (if (>= sensor-reading (/ (* (get alert-threshold device) u15) u10)) u7 u5)))
    )
    (asserts! (get active device) err-device-inactive)
    
    (map-set alerts
      { alert-id: alert-id }
      {
        device-id: device-id,
        policyholder-id: (get policyholder-id device),
        alert-type: (get device-type device),
        severity: severity,
        sensor-reading: sensor-reading,
        alert-time: block-height,
        resolved: false,
        maintenance-id: u0
      }
    )
    
    (map-set policyholders
      { policyholder-id: (get policyholder-id device) }
      (merge policyholder {
        total-alerts: (+ (get total-alerts policyholder) u1)
      })
    )
    
    (var-set alert-counter alert-id)
    (ok alert-id)
  )
)

(define-public (verify-maintenance
  (alert-id uint)
  (cost uint)
  (notes (string-ascii 200))
)
  (let
    (
      (alert (unwrap! (map-get? alerts { alert-id: alert-id }) err-alert-not-found))
      (maintenance-id (+ (var-get maintenance-counter) u1))
      (policyholder (unwrap! (map-get? policyholders { policyholder-id: (get policyholder-id alert) }) err-not-found))
      (discount-amount (calculate-discount-amount cost (get severity alert)))
    )
    (asserts! (not (get resolved alert)) err-maintenance-verified)
    (asserts! (is-eq tx-sender (get owner policyholder)) err-not-authorized)
    
    (map-set maintenance-records
      { maintenance-id: maintenance-id }
      {
        alert-id: alert-id,
        policyholder-id: (get policyholder-id alert),
        device-id: (get device-id alert),
        verified-by: tx-sender,
        completion-time: block-height,
        cost: cost,
        discount-earned: discount-amount,
        notes: notes
      }
    )
    
    (map-set alerts
      { alert-id: alert-id }
      (merge alert {
        resolved: true,
        maintenance-id: maintenance-id
      })
    )
    
    (map-set policyholders
      { policyholder-id: (get policyholder-id alert) }
      (merge policyholder {
        discount-balance: (+ (get discount-balance policyholder) discount-amount),
        total-maintenances: (+ (get total-maintenances policyholder) u1)
      })
    )
    
    (var-set maintenance-counter maintenance-id)
    (ok maintenance-id)
  )
)

(define-public (record-prevented-claim (policyholder-id uint) (claim-value uint))
  (let
    (
      (policyholder (unwrap! (map-get? policyholders { policyholder-id: policyholder-id }) err-not-found))
    )
    (asserts! (is-contract-owner) err-owner-only)
    
    (ok (map-set policyholders
      { policyholder-id: policyholder-id }
      (merge policyholder {
        prevented-claims: (+ (get prevented-claims policyholder) u1)
      })
    ))
  )
)

;; Read-only Functions
(define-read-only (get-policyholder-details (policyholder-id uint))
  (map-get? policyholders { policyholder-id: policyholder-id })
)

(define-read-only (get-device-status (device-id uint))
  (map-get? devices { device-id: device-id })
)

(define-read-only (get-alert-details (alert-id uint))
  (map-get? alerts { alert-id: alert-id })
)

(define-read-only (get-maintenance-record (maintenance-id uint))
  (map-get? maintenance-records { maintenance-id: maintenance-id })
)

(define-read-only (get-discount-balance (policyholder-id uint))
  (match (map-get? policyholders { policyholder-id: policyholder-id })
    policyholder (ok (get discount-balance policyholder))
    err-not-found
  )
)

(define-read-only (get-prevention-stats (policyholder-id uint))
  (match (map-get? policyholders { policyholder-id: policyholder-id })
    policyholder (ok {
      total-alerts: (get total-alerts policyholder),
      total-maintenances: (get total-maintenances policyholder),
      prevented-claims: (get prevented-claims policyholder),
      discount-balance: (get discount-balance policyholder)
    })
    err-not-found
  )
)

(define-read-only (get-policyholder-id-by-principal (owner principal))
  (map-get? principal-to-policyholder { owner: owner })
)

(define-read-only (get-base-discount-rate)
  (ok (var-get base-discount-rate))
)

(define-read-only (get-counters)
  (ok {
    policyholders: (var-get policyholder-counter),
    devices: (var-get device-counter),
    alerts: (var-get alert-counter),
    maintenances: (var-get maintenance-counter)
  })
)


;; title: maintenance-incentive-distributor
;; version:
;; summary:
;; description:

;; traits
;;

;; token definitions
;;

;; constants
;;

;; data vars
;;

;; data maps
;;

;; public functions
;;

;; read only functions
;;

;; private functions
;;

