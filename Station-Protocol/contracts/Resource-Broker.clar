;; Space Station Module Leasing & Resource Management Smart Contract
;; This contract manages orbital habitat modules, leasing agreements, and maintenance protocols

;; Error constants for validation and access control
(define-constant ERR-NOT-AUTHORIZED (err u100))
(define-constant ERR-MODULE-NOT-FOUND (err u101))
(define-constant ERR-LEASE-NOT-FOUND (err u102))
(define-constant ERR-LEASE-EXPIRED (err u103))
(define-constant ERR-INVALID-PARAMETERS (err u104))
(define-constant ERR-INSUFFICIENT-PAYMENT (err u105))
(define-constant ERR-MODULE-ALREADY-EXISTS (err u106))
(define-constant ERR-LEASE-ALREADY-EXISTS (err u107))
(define-constant ERR-INSPECTION-NOT-APPROVED (err u108))
(define-constant ERR-INVALID-PRESSURE-RATING (err u109))
(define-constant ERR-TRANSFER-FAILED (err u110))
(define-constant ERR-INVALID-RESOURCE-FEE (err u111))
(define-constant ERR-MAINTENANCE-CHECK-FAILED (err u112))
(define-constant ERR-INVALID-PRINCIPAL (err u113))

;; Contract owner for administrative functions
(define-constant CONTRACT-OWNER tx-sender)

;; Pressure rating constants for module classification
(define-constant PRESSURE-STANDARD u1)
(define-constant PRESSURE-ENHANCED u2)
(define-constant PRESSURE-REINFORCED u3)
(define-constant PRESSURE-MILITARY u4)

;; Lease agreement status constants
(define-constant LEASE-STATUS-ACTIVE u1)
(define-constant LEASE-STATUS-SUSPENDED u2)
(define-constant LEASE-STATUS-REVOKED u3)
(define-constant LEASE-STATUS-EXPIRED u4)

;; Safety inspection status constants
(define-constant INSPECTION-PENDING u0)
(define-constant INSPECTION-APPROVED u1)
(define-constant INSPECTION-REJECTED u2)

;; Input validation constants
(define-constant MAX-NAME-LENGTH u100)
(define-constant MAX-SPECS-LENGTH u500)
(define-constant MAX-PROTOCOLS-LENGTH u300)
(define-constant MAX-REQUIREMENTS-LENGTH u200)
(define-constant MAX-INSPECTOR-NAME-LENGTH u100)
(define-constant MAX-RESOURCE-FEE u10000) ;; 100% in basis points
(define-constant MIN-DURATION-BLOCKS u1)
(define-constant MAX-DURATION-BLOCKS u525600) ;; ~1 year in blocks
(define-constant MAX-VALIDITY-PERIOD u1051200) ;; ~2 years in blocks

;; Zero principal constant for validation
(define-constant ZERO-PRINCIPAL 'SP000000000000000000002Q6VF78)

;; Data structure for space station modules
(define-map modules
  { module-id: uint }
  {
    manufacturer: principal,
    module-name: (string-ascii 100),
    specifications: (string-ascii 500),
    blueprint-hash: (buff 32),
    pressure-rating: uint,
    inspection-status: uint,
    deployment-block: uint,
    base-rental-cost: uint,
    resource-fee: uint,
    is-operational: bool,
    total-leases-granted: uint
  }
)

;; Data structure for lease agreements with detailed terms
(define-map lease-agreements
  { lease-id: uint }
  {
    module-id: uint,
    tenant: principal,
    station-owner: principal,
    activation-date: uint,
    termination-date: uint,
    rental-payment: uint,
    resource-fee: uint,
    operational-requirements: (string-ascii 200),
    status: uint,
    maintenance-verified: bool,
    last-maintenance-check: uint
  }
)

;; Mapping to track safety inspections for modules
(define-map safety-inspections
  { module-id: uint, inspector: principal }
  {
    inspection-date: uint,
    inspection-status: uint,
    safety-protocols: (string-ascii 300),
    certification-expiry: uint
  }
)

;; Mapping to track rental payments and resource fees
(define-map payment-records
  { lease-id: uint, record-id: uint }
  {
    amount: uint,
    payment-date: uint,
    payment-category: (string-ascii 20),
    confirmed: bool
  }
)

;; Mapping for authorized safety inspectors
(define-map authorized-inspectors
  { inspector: principal }
  { authorized: bool, inspector-name: (string-ascii 100) }
)

;; Data variables for contract state management
(define-data-var next-module-id uint u1)
(define-data-var next-lease-id uint u1)
(define-data-var next-record-id uint u1)
(define-data-var station-locked bool false)
(define-data-var min-maintenance-interval uint u144) ;; blocks (~24 hours)

;; Input validation helper functions
(define-private (is-valid-string (str (string-ascii 500)) (max-len uint))
  (and (> (len str) u0) (<= (len str) max-len))
)

(define-private (is-valid-principal (principal-to-check principal))
  (not (is-eq principal-to-check ZERO-PRINCIPAL))
)

(define-private (is-valid-inspector-name (name (string-ascii 100)))
  (is-valid-string name MAX-INSPECTOR-NAME-LENGTH)
)

(define-private (is-valid-module-name (name (string-ascii 100)))
  (is-valid-string name MAX-NAME-LENGTH)
)

(define-private (is-valid-specifications (specs (string-ascii 500)))
  (is-valid-string specs MAX-SPECS-LENGTH)
)

(define-private (is-valid-protocols (protocols (string-ascii 300)))
  (is-valid-string protocols MAX-PROTOCOLS-LENGTH)
)

(define-private (is-valid-requirements (requirements (string-ascii 200)))
  (is-valid-string requirements MAX-REQUIREMENTS-LENGTH)
)

(define-private (is-valid-pressure-rating (rating uint))
  (and (>= rating PRESSURE-STANDARD) (<= rating PRESSURE-MILITARY))
)

(define-private (is-valid-resource-fee (fee uint))
  (<= fee MAX-RESOURCE-FEE)
)

(define-private (is-valid-duration (duration uint))
  (and (>= duration MIN-DURATION-BLOCKS) (<= duration MAX-DURATION-BLOCKS))
)

(define-private (is-valid-validity-period (period uint))
  (and (> period u0) (<= period MAX-VALIDITY-PERIOD))
)

(define-private (is-valid-module-id (id uint))
  (and (> id u0) (< id (var-get next-module-id)))
)

(define-private (is-valid-lease-id (id uint))
  (and (> id u0) (< id (var-get next-lease-id)))
)

(define-private (is-valid-lease-status (status uint))
  (or 
    (is-eq status LEASE-STATUS-ACTIVE)
    (is-eq status LEASE-STATUS-SUSPENDED)
    (is-eq status LEASE-STATUS-REVOKED)
  )
)

;; Administrative function to lock/unlock station operations
(define-public (set-station-lock (locked bool))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (var-set station-locked locked)
    (ok true)
  )
)

;; Function to authorize safety inspectors
(define-public (authorize-inspector (inspector principal) (name (string-ascii 100)))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (asserts! (is-valid-principal inspector) ERR-INVALID-PRINCIPAL)
    (asserts! (is-valid-inspector-name name) ERR-INVALID-PARAMETERS)
    (map-set authorized-inspectors
      { inspector: inspector }
      { authorized: true, inspector-name: name }
    )
    (ok true)
  )
)

;; Function to register a new space station module
(define-public (register-module 
  (module-name (string-ascii 100))
  (specifications (string-ascii 500))
  (blueprint-hash (buff 32))
  (pressure-rating uint)
  (base-rental-cost uint)
  (resource-fee uint))
  (let
    (
      (module-id (var-get next-module-id))
    )
    (asserts! (not (var-get station-locked)) ERR-NOT-AUTHORIZED)
    (asserts! (is-valid-module-name module-name) ERR-INVALID-PARAMETERS)
    (asserts! (is-valid-specifications specifications) ERR-INVALID-PARAMETERS)
    (asserts! (> (len blueprint-hash) u0) ERR-INVALID-PARAMETERS)
    (asserts! (is-valid-pressure-rating pressure-rating) ERR-INVALID-PRESSURE-RATING)
    (asserts! (is-valid-resource-fee resource-fee) ERR-INVALID-RESOURCE-FEE)
    (asserts! (> base-rental-cost u0) ERR-INVALID-PARAMETERS)
    
    (map-set modules
      { module-id: module-id }
      {
        manufacturer: tx-sender,
        module-name: module-name,
        specifications: specifications,
        blueprint-hash: blueprint-hash,
        pressure-rating: pressure-rating,
        inspection-status: INSPECTION-PENDING,
        deployment-block: block-height,
        base-rental-cost: base-rental-cost,
        resource-fee: resource-fee,
        is-operational: true,
        total-leases-granted: u0
      }
    )
    
    (var-set next-module-id (+ module-id u1))
    (ok module-id)
  )
)

;; Function for safety inspectors to certify modules
(define-public (certify-module 
  (module-id uint)
  (safety-protocols (string-ascii 300))
  (validity-period uint))
  (let
    (
      (module (unwrap! (map-get? modules { module-id: module-id }) ERR-MODULE-NOT-FOUND))
      (inspector-data (unwrap! (map-get? authorized-inspectors { inspector: tx-sender }) ERR-NOT-AUTHORIZED))
    )
    (asserts! (get authorized inspector-data) ERR-NOT-AUTHORIZED)
    (asserts! (is-valid-module-id module-id) ERR-INVALID-PARAMETERS)
    (asserts! (is-valid-protocols safety-protocols) ERR-INVALID-PARAMETERS)
    (asserts! (is-valid-validity-period validity-period) ERR-INVALID-PARAMETERS)
    
    (map-set safety-inspections
      { module-id: module-id, inspector: tx-sender }
      {
        inspection-date: block-height,
        inspection-status: INSPECTION-APPROVED,
        safety-protocols: safety-protocols,
        certification-expiry: (+ block-height validity-period)
      }
    )
    
    (map-set modules
      { module-id: module-id }
      (merge module { inspection-status: INSPECTION-APPROVED })
    )
    
    (ok true)
  )
)

;; Function to lease a module
(define-public (lease-module 
  (module-id uint)
  (duration-blocks uint)
  (operational-requirements (string-ascii 200))
  (payment-amount uint))
  (let
    (
      (module (unwrap! (map-get? modules { module-id: module-id }) ERR-MODULE-NOT-FOUND))
      (lease-id (var-get next-lease-id))
      (required-cost (get base-rental-cost module))
    )
    (asserts! (not (var-get station-locked)) ERR-NOT-AUTHORIZED)
    (asserts! (is-valid-module-id module-id) ERR-INVALID-PARAMETERS)
    (asserts! (is-valid-duration duration-blocks) ERR-INVALID-PARAMETERS)
    (asserts! (is-valid-requirements operational-requirements) ERR-INVALID-PARAMETERS)
    (asserts! (> payment-amount u0) ERR-INVALID-PARAMETERS)
    (asserts! (get is-operational module) ERR-MODULE-NOT-FOUND)
    (asserts! (is-eq (get inspection-status module) INSPECTION-APPROVED) ERR-INSPECTION-NOT-APPROVED)
    (asserts! (>= payment-amount required-cost) ERR-INSUFFICIENT-PAYMENT)
    
    ;; Transfer payment from tenant to manufacturer
    (try! (stx-transfer? payment-amount tx-sender (get manufacturer module)))
    
    (map-set lease-agreements
      { lease-id: lease-id }
      {
        module-id: module-id,
        tenant: tx-sender,
        station-owner: (get manufacturer module),
        activation-date: block-height,
        termination-date: (+ block-height duration-blocks),
        rental-payment: payment-amount,
        resource-fee: (get resource-fee module),
        operational-requirements: operational-requirements,
        status: LEASE-STATUS-ACTIVE,
        maintenance-verified: false,
        last-maintenance-check: block-height
      }
    )
    
    ;; Record payment
    (map-set payment-records
      { lease-id: lease-id, record-id: (var-get next-record-id) }
      {
        amount: payment-amount,
        payment-date: block-height,
        payment-category: "RENTAL-FEE",
        confirmed: true
      }
    )
    
    ;; Update module statistics
    (map-set modules
      { module-id: module-id }
      (merge module { total-leases-granted: (+ (get total-leases-granted module) u1) })
    )
    
    (var-set next-lease-id (+ lease-id u1))
    (var-set next-record-id (+ (var-get next-record-id) u1))
    
    (ok lease-id)
  )
)

;; Function to pay resource fees for ongoing module usage
(define-public (pay-resource-fee (lease-id uint) (resource-consumption uint))
  (let
    (
      (lease (unwrap! (map-get? lease-agreements { lease-id: lease-id }) ERR-LEASE-NOT-FOUND))
      (fee-amount (/ (* resource-consumption (get resource-fee lease)) u10000))
      (record-id (var-get next-record-id))
    )
    (asserts! (is-valid-lease-id lease-id) ERR-INVALID-PARAMETERS)
    (asserts! (> resource-consumption u0) ERR-INVALID-PARAMETERS)
    (asserts! (is-eq tx-sender (get tenant lease)) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get status lease) LEASE-STATUS-ACTIVE) ERR-LEASE-EXPIRED)
    (asserts! (< block-height (get termination-date lease)) ERR-LEASE-EXPIRED)
    (asserts! (> fee-amount u0) ERR-INVALID-PARAMETERS)
    
    ;; Transfer fee to station owner
    (try! (stx-transfer? fee-amount tx-sender (get station-owner lease)))
    
    ;; Record resource payment
    (map-set payment-records
      { lease-id: lease-id, record-id: record-id }
      {
        amount: fee-amount,
        payment-date: block-height,
        payment-category: "RESOURCE-FEE",
        confirmed: true
      }
    )
    
    (var-set next-record-id (+ record-id u1))
    (ok fee-amount)
  )
)

;; Function to verify lease maintenance
(define-public (verify-maintenance (lease-id uint) (maintenance-verified bool))
  (let
    (
      (lease (unwrap! (map-get? lease-agreements { lease-id: lease-id }) ERR-LEASE-NOT-FOUND))
      (inspector-data (map-get? authorized-inspectors { inspector: tx-sender }))
    )
    (asserts! (is-valid-lease-id lease-id) ERR-INVALID-PARAMETERS)
    (asserts! 
      (or 
        (is-eq tx-sender (get station-owner lease))
        (and (is-some inspector-data) (get authorized (unwrap-panic inspector-data)))
      ) 
      ERR-NOT-AUTHORIZED
    )
    
    (map-set lease-agreements
      { lease-id: lease-id }
      (merge lease { 
        maintenance-verified: maintenance-verified,
        last-maintenance-check: block-height
      })
    )
    
    (ok true)
  )
)

;; Function to suspend or revoke a lease
(define-public (update-lease-status (lease-id uint) (new-status uint))
  (let
    (
      (lease (unwrap! (map-get? lease-agreements { lease-id: lease-id }) ERR-LEASE-NOT-FOUND))
      (inspector-data (map-get? authorized-inspectors { inspector: tx-sender }))
    )
    (asserts! (is-valid-lease-id lease-id) ERR-INVALID-PARAMETERS)
    (asserts! (is-valid-lease-status new-status) ERR-INVALID-PARAMETERS)
    (asserts! 
      (or 
        (is-eq tx-sender (get station-owner lease))
        (and (is-some inspector-data) (get authorized (unwrap-panic inspector-data)))
      ) 
      ERR-NOT-AUTHORIZED
    )
    
    (map-set lease-agreements
      { lease-id: lease-id }
      (merge lease { status: new-status })
    )
    
    (ok true)
  )
)

;; Read-only function to get module information
(define-read-only (get-module (module-id uint))
  (map-get? modules { module-id: module-id })
)

;; Read-only function to get lease information
(define-read-only (get-lease (lease-id uint))
  (map-get? lease-agreements { lease-id: lease-id })
)

;; Read-only function to check if a lease is valid and active
(define-read-only (is-lease-valid (lease-id uint))
  (match (map-get? lease-agreements { lease-id: lease-id })
    lease (and 
      (is-eq (get status lease) LEASE-STATUS-ACTIVE)
      (< block-height (get termination-date lease))
    )
    false
  )
)

;; Read-only function to get safety inspection information
(define-read-only (get-safety-inspection (module-id uint) (inspector principal))
  (map-get? safety-inspections { module-id: module-id, inspector: inspector })
)

;; Read-only function to check if maintenance verification is current
(define-read-only (is-maintenance-current (lease-id uint))
  (match (map-get? lease-agreements { lease-id: lease-id })
    lease (< (- block-height (get last-maintenance-check lease)) (var-get min-maintenance-interval))
    false
  )
)

;; Read-only function to calculate resource fee for given consumption
(define-read-only (calculate-resource-fee (lease-id uint) (resource-consumption uint))
  (match (map-get? lease-agreements { lease-id: lease-id })
    lease (ok (/ (* resource-consumption (get resource-fee lease)) u10000))
    ERR-LEASE-NOT-FOUND
  )
)

;; Read-only function to get payment history for a lease
(define-read-only (get-payment-record (lease-id uint) (record-id uint))
  (map-get? payment-records { lease-id: lease-id, record-id: record-id })
)

;; Read-only function to check if an inspector is authorized
(define-read-only (is-authorized-inspector (inspector principal))
  (match (map-get? authorized-inspectors { inspector: inspector })
    inspector-data (get authorized inspector-data)
    false
  )
)

;; Read-only function to get station status
(define-read-only (get-station-status)
  {
    locked: (var-get station-locked),
    next-module-id: (var-get next-module-id),
    next-lease-id: (var-get next-lease-id),
    owner: CONTRACT-OWNER
  }
)