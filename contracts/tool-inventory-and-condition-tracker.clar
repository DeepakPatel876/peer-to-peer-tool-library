;; Tool Inventory and Condition Tracker
;; Manages comprehensive inventory of shared tools with condition assessments,
;; maintenance schedules, usage instructions, and safety requirements

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-already-exists (err u102))
(define-constant err-invalid-condition (err u103))
(define-constant err-invalid-status (err u104))
(define-constant err-tool-checked-out (err u105))
(define-constant err-tool-not-checked-out (err u106))
(define-constant err-unauthorized (err u107))

;; Data Variables
(define-data-var tool-id-nonce uint u0)
(define-data-var maintenance-id-nonce uint u0)

;; Data Maps
(define-map tools
  { tool-id: uint }
  {
    name: (string-ascii 100),
    category: (string-ascii 50),
    condition: uint,
    status: (string-ascii 20),
    safety-requirements: (string-utf8 500),
    usage-instructions: (string-utf8 500),
    purchase-date: uint,
    last-maintenance: uint,
    next-maintenance: uint,
    current-holder: (optional principal),
    total-checkouts: uint,
    owner: principal
  }
)

(define-map tool-categories
  { category: (string-ascii 50) }
  {
    description: (string-utf8 200),
    total-tools: uint,
    active-tools: uint
  }
)

(define-map maintenance-records
  { maintenance-id: uint }
  {
    tool-id: uint,
    maintenance-type: (string-ascii 50),
    description: (string-utf8 300),
    performed-by: principal,
    date: uint,
    cost: uint,
    condition-before: uint,
    condition-after: uint
  }
)

(define-map checkout-history
  { tool-id: uint, checkout-id: uint }
  {
    borrower: principal,
    checkout-date: uint,
    return-date: (optional uint),
    condition-at-checkout: uint,
    condition-at-return: (optional uint),
    notes: (string-utf8 300)
  }
)

(define-map tool-checkout-counter
  { tool-id: uint }
  { count: uint }
)

;; Private Functions
(define-private (is-contract-owner)
  (is-eq tx-sender contract-owner)
)

(define-private (validate-condition (condition uint))
  (and (>= condition u1) (<= condition u10))
)

;; Public Functions - Tool Management
(define-public (add-tool
  (name (string-ascii 100))
  (category (string-ascii 50))
  (condition uint)
  (safety-requirements (string-utf8 500))
  (usage-instructions (string-utf8 500))
  (next-maintenance-days uint))
  (let
    (
      (new-tool-id (+ (var-get tool-id-nonce) u1))
      (current-block stacks-block-height)
    )
    (asserts! (is-contract-owner) err-owner-only)
    (asserts! (validate-condition condition) err-invalid-condition)
    
    (map-set tools
      { tool-id: new-tool-id }
      {
        name: name,
        category: category,
        condition: condition,
        status: "available",
        safety-requirements: safety-requirements,
        usage-instructions: usage-instructions,
        purchase-date: current-block,
        last-maintenance: current-block,
        next-maintenance: (+ current-block next-maintenance-days),
        current-holder: none,
        total-checkouts: u0,
        owner: tx-sender
      }
    )
    
    (var-set tool-id-nonce new-tool-id)
    (update-category-stats category true)
    (ok new-tool-id)
  )
)

(define-public (update-tool-condition (tool-id uint) (new-condition uint))
  (let
    (
      (tool (unwrap! (map-get? tools { tool-id: tool-id }) err-not-found))
    )
    (asserts! (is-contract-owner) err-owner-only)
    (asserts! (validate-condition new-condition) err-invalid-condition)
    
    (map-set tools
      { tool-id: tool-id }
      (merge tool { condition: new-condition })
    )
    (ok true)
  )
)

(define-public (checkout-tool (tool-id uint) (borrower principal))
  (let
    (
      (tool (unwrap! (map-get? tools { tool-id: tool-id }) err-not-found))
      (checkout-count (default-to { count: u0 } (map-get? tool-checkout-counter { tool-id: tool-id })))
      (new-checkout-id (+ (get count checkout-count) u1))
    )
    (asserts! (is-contract-owner) err-owner-only)
    (asserts! (is-eq (get status tool) "available") err-tool-checked-out)
    
    (map-set tools
      { tool-id: tool-id }
      (merge tool {
        status: "checked-out",
        current-holder: (some borrower),
        total-checkouts: (+ (get total-checkouts tool) u1)
      })
    )
    
    (map-set checkout-history
      { tool-id: tool-id, checkout-id: new-checkout-id }
      {
        borrower: borrower,
        checkout-date: stacks-block-height,
        return-date: none,
        condition-at-checkout: (get condition tool),
        condition-at-return: none,
        notes: u""
      }
    )
    
    (map-set tool-checkout-counter
      { tool-id: tool-id }
      { count: new-checkout-id }
    )
    
    (ok new-checkout-id)
  )
)

(define-public (return-tool (tool-id uint) (return-condition uint) (notes (string-utf8 300)))
  (let
    (
      (tool (unwrap! (map-get? tools { tool-id: tool-id }) err-not-found))
      (checkout-count (default-to { count: u0 } (map-get? tool-checkout-counter { tool-id: tool-id })))
      (checkout-id (get count checkout-count))
      (checkout-record (unwrap! (map-get? checkout-history { tool-id: tool-id, checkout-id: checkout-id }) err-not-found))
    )
    (asserts! (is-eq (get status tool) "checked-out") err-tool-not-checked-out)
    (asserts! (validate-condition return-condition) err-invalid-condition)
    
    (map-set tools
      { tool-id: tool-id }
      (merge tool {
        status: "available",
        current-holder: none,
        condition: return-condition
      })
    )
    
    (map-set checkout-history
      { tool-id: tool-id, checkout-id: checkout-id }
      (merge checkout-record {
        return-date: (some stacks-block-height),
        condition-at-return: (some return-condition),
        notes: notes
      })
    )
    
    (ok true)
  )
)

(define-public (schedule-maintenance (tool-id uint) (days-until-maintenance uint))
  (let
    (
      (tool (unwrap! (map-get? tools { tool-id: tool-id }) err-not-found))
    )
    (asserts! (is-contract-owner) err-owner-only)
    
    (map-set tools
      { tool-id: tool-id }
      (merge tool { next-maintenance: (+ stacks-block-height days-until-maintenance) })
    )
    (ok true)
  )
)

(define-public (record-maintenance
  (tool-id uint)
  (maintenance-type (string-ascii 50))
  (description (string-utf8 300))
  (cost uint)
  (new-condition uint))
  (let
    (
      (tool (unwrap! (map-get? tools { tool-id: tool-id }) err-not-found))
      (new-maintenance-id (+ (var-get maintenance-id-nonce) u1))
      (old-condition (get condition tool))
    )
    (asserts! (is-contract-owner) err-owner-only)
    (asserts! (validate-condition new-condition) err-invalid-condition)
    
    (map-set maintenance-records
      { maintenance-id: new-maintenance-id }
      {
        tool-id: tool-id,
        maintenance-type: maintenance-type,
        description: description,
        performed-by: tx-sender,
        date: stacks-block-height,
        cost: cost,
        condition-before: old-condition,
        condition-after: new-condition
      }
    )
    
    (map-set tools
      { tool-id: tool-id }
      (merge tool {
        condition: new-condition,
        last-maintenance: stacks-block-height
      })
    )
    
    (var-set maintenance-id-nonce new-maintenance-id)
    (ok new-maintenance-id)
  )
)

;; Private helper to update category statistics
(define-private (update-category-stats (category (string-ascii 50)) (is-addition bool))
  (let
    (
      (category-data (default-to
        { description: u"", total-tools: u0, active-tools: u0 }
        (map-get? tool-categories { category: category })
      ))
    )
    (map-set tool-categories
      { category: category }
      {
        description: (get description category-data),
        total-tools: (if is-addition
          (+ (get total-tools category-data) u1)
          (get total-tools category-data)
        ),
        active-tools: (if is-addition
          (+ (get active-tools category-data) u1)
          (get active-tools category-data)
        )
      }
    )
  )
)

;; Read-only functions
(define-read-only (get-tool (tool-id uint))
  (ok (map-get? tools { tool-id: tool-id }))
)

(define-read-only (get-tool-status (tool-id uint))
  (ok (get status (unwrap! (map-get? tools { tool-id: tool-id }) err-not-found)))
)

(define-read-only (get-maintenance-record (maintenance-id uint))
  (ok (map-get? maintenance-records { maintenance-id: maintenance-id }))
)

(define-read-only (get-checkout-history (tool-id uint) (checkout-id uint))
  (ok (map-get? checkout-history { tool-id: tool-id, checkout-id: checkout-id }))
)

(define-read-only (get-category-stats (category (string-ascii 50)))
  (ok (map-get? tool-categories { category: category }))
)

(define-read-only (get-total-tools)
  (ok (var-get tool-id-nonce))
)

(define-read-only (needs-maintenance (tool-id uint))
  (let
    (
      (tool (unwrap! (map-get? tools { tool-id: tool-id }) err-not-found))
    )
    (ok (>= stacks-block-height (get next-maintenance tool)))
  )
)

;; title: tool-inventory-and-condition-tracker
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

