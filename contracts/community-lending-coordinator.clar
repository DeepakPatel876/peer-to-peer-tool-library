;; Community Lending Coordinator
;; Manages fair access to tools through reservation systems, usage limits,
;; and member contribution requirements with automated coordination

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u200))
(define-constant err-not-found (err u201))
(define-constant err-already-exists (err u202))
(define-constant err-unauthorized (err u203))
(define-constant err-usage-limit-exceeded (err u204))
(define-constant err-insufficient-contribution (err u205))
(define-constant err-reservation-conflict (err u206))
(define-constant err-invalid-member (err u207))
(define-constant err-dispute-not-found (err u208))

;; Data Variables
(define-data-var member-id-nonce uint u0)
(define-data-var reservation-id-nonce uint u0)
(define-data-var dispute-id-nonce uint u0)
(define-data-var policy-id-nonce uint u0)
(define-data-var min-contribution-score uint u10)
(define-data-var max-monthly-reservations uint u5)

;; Data Maps
(define-map members
  { member-id: uint }
  {
    address: principal,
    name: (string-utf8 100),
    join-date: uint,
    contribution-score: uint,
    total-reservations: uint,
    completed-reservations: uint,
    active-reservations: uint,
    volunteer-hours: uint,
    is-active: bool
  }
)

(define-map member-by-address
  { address: principal }
  { member-id: uint }
)

(define-map reservations
  { reservation-id: uint }
  {
    member-id: uint,
    tool-name: (string-ascii 100),
    start-date: uint,
    end-date: uint,
    status: (string-ascii 20),
    created-at: uint,
    notes: (string-utf8 300)
  }
)

(define-map monthly-usage
  { member-id: uint, month: uint }
  { reservation-count: uint }
)

(define-map disputes
  { dispute-id: uint }
  {
    reservation-id: uint,
    filed-by: uint,
    filed-against: uint,
    description: (string-utf8 500),
    status: (string-ascii 20),
    filed-date: uint,
    resolution: (optional (string-utf8 500)),
    resolved-by: (optional principal),
    resolved-date: (optional uint)
  }
)

(define-map policies
  { policy-id: uint }
  {
    title: (string-ascii 100),
    description: (string-utf8 500),
    created-by: principal,
    created-at: uint,
    votes-for: uint,
    votes-against: uint,
    status: (string-ascii 20)
  }
)

(define-map policy-votes
  { policy-id: uint, member-id: uint }
  { vote: bool }
)

(define-map volunteer-records
  { member-id: uint, record-id: uint }
  {
    activity: (string-ascii 100),
    hours: uint,
    date: uint,
    verified-by: principal
  }
)

(define-map volunteer-record-counter
  { member-id: uint }
  { count: uint }
)

;; Private Functions
(define-private (is-contract-owner)
  (is-eq tx-sender contract-owner)
)

(define-private (get-current-month)
  (/ stacks-block-height u4320)
)

;; Public Functions - Member Management
(define-public (register-member (name (string-utf8 100)))
  (let
    (
      (new-member-id (+ (var-get member-id-nonce) u1))
      (existing-member (map-get? member-by-address { address: tx-sender }))
    )
    (asserts! (is-none existing-member) err-already-exists)
    
    (map-set members
      { member-id: new-member-id }
      {
        address: tx-sender,
        name: name,
        join-date: stacks-block-height,
        contribution-score: u0,
        total-reservations: u0,
        completed-reservations: u0,
        active-reservations: u0,
        volunteer-hours: u0,
        is-active: true
      }
    )
    
    (map-set member-by-address
      { address: tx-sender }
      { member-id: new-member-id }
    )
    
    (var-set member-id-nonce new-member-id)
    (ok new-member-id)
  )
)

(define-public (update-contribution-score (member-id uint) (points int))
  (let
    (
      (member (unwrap! (map-get? members { member-id: member-id }) err-not-found))
      (current-score (get contribution-score member))
      (new-score (if (< points 0)
        (if (>= current-score (to-uint (- 0 points)))
          (- current-score (to-uint (- 0 points)))
          u0)
        (+ current-score (to-uint points))
      ))
    )
    (asserts! (is-contract-owner) err-owner-only)
    
    (map-set members
      { member-id: member-id }
      (merge member { contribution-score: new-score })
    )
    (ok new-score)
  )
)

(define-public (record-volunteer-activity
  (member-id uint)
  (activity (string-ascii 100))
  (hours uint))
  (let
    (
      (member (unwrap! (map-get? members { member-id: member-id }) err-not-found))
      (record-count (default-to { count: u0 } (map-get? volunteer-record-counter { member-id: member-id })))
      (new-record-id (+ (get count record-count) u1))
    )
    (asserts! (is-contract-owner) err-owner-only)
    
    (map-set volunteer-records
      { member-id: member-id, record-id: new-record-id }
      {
        activity: activity,
        hours: hours,
        date: stacks-block-height,
        verified-by: tx-sender
      }
    )
    
    (map-set members
      { member-id: member-id }
      (merge member { volunteer-hours: (+ (get volunteer-hours member) hours) })
    )
    
    (map-set volunteer-record-counter
      { member-id: member-id }
      { count: new-record-id }
    )
    
    (ok new-record-id)
  )
)

;; Public Functions - Reservation Management
(define-public (create-reservation
  (tool-name (string-ascii 100))
  (start-date uint)
  (end-date uint)
  (notes (string-utf8 300)))
  (let
    (
      (member-lookup (unwrap! (map-get? member-by-address { address: tx-sender }) err-invalid-member))
      (member-id (get member-id member-lookup))
      (member (unwrap! (map-get? members { member-id: member-id }) err-not-found))
      (current-month (get-current-month))
      (usage (default-to { reservation-count: u0 } (map-get? monthly-usage { member-id: member-id, month: current-month })))
      (new-reservation-id (+ (var-get reservation-id-nonce) u1))
    )
    (asserts! (get is-active member) err-unauthorized)
    (asserts! (>= (get contribution-score member) (var-get min-contribution-score)) err-insufficient-contribution)
    (asserts! (< (get reservation-count usage) (var-get max-monthly-reservations)) err-usage-limit-exceeded)
    
    (map-set reservations
      { reservation-id: new-reservation-id }
      {
        member-id: member-id,
        tool-name: tool-name,
        start-date: start-date,
        end-date: end-date,
        status: "pending",
        created-at: stacks-block-height,
        notes: notes
      }
    )
    
    (map-set members
      { member-id: member-id }
      (merge member {
        total-reservations: (+ (get total-reservations member) u1),
        active-reservations: (+ (get active-reservations member) u1)
      })
    )
    
    (map-set monthly-usage
      { member-id: member-id, month: current-month }
      { reservation-count: (+ (get reservation-count usage) u1) }
    )
    
    (var-set reservation-id-nonce new-reservation-id)
    (ok new-reservation-id)
  )
)

(define-public (update-reservation-status (reservation-id uint) (new-status (string-ascii 20)))
  (let
    (
      (reservation (unwrap! (map-get? reservations { reservation-id: reservation-id }) err-not-found))
      (member (unwrap! (map-get? members { member-id: (get member-id reservation) }) err-not-found))
    )
    (asserts! (is-contract-owner) err-owner-only)
    
    (map-set reservations
      { reservation-id: reservation-id }
      (merge reservation { status: new-status })
    )
    
    (if (is-eq new-status "completed")
      (map-set members
        { member-id: (get member-id reservation) }
        (merge member {
          completed-reservations: (+ (get completed-reservations member) u1),
          active-reservations: (if (> (get active-reservations member) u0)
            (- (get active-reservations member) u1)
            u0)
        })
      )
      true
    )
    
    (ok true)
  )
)

;; Public Functions - Dispute Management
(define-public (file-dispute
  (reservation-id uint)
  (filed-against-id uint)
  (description (string-utf8 500)))
  (let
    (
      (member-lookup (unwrap! (map-get? member-by-address { address: tx-sender }) err-invalid-member))
      (filer-id (get member-id member-lookup))
      (new-dispute-id (+ (var-get dispute-id-nonce) u1))
    )
    (asserts! (not (is-eq filer-id filed-against-id)) err-unauthorized)
    
    (map-set disputes
      { dispute-id: new-dispute-id }
      {
        reservation-id: reservation-id,
        filed-by: filer-id,
        filed-against: filed-against-id,
        description: description,
        status: "open",
        filed-date: stacks-block-height,
        resolution: none,
        resolved-by: none,
        resolved-date: none
      }
    )
    
    (var-set dispute-id-nonce new-dispute-id)
    (ok new-dispute-id)
  )
)

(define-public (resolve-dispute
  (dispute-id uint)
  (resolution (string-utf8 500)))
  (let
    (
      (dispute (unwrap! (map-get? disputes { dispute-id: dispute-id }) err-dispute-not-found))
    )
    (asserts! (is-contract-owner) err-owner-only)
    
    (map-set disputes
      { dispute-id: dispute-id }
      (merge dispute {
        status: "resolved",
        resolution: (some resolution),
        resolved-by: (some tx-sender),
        resolved-date: (some stacks-block-height)
      })
    )
    (ok true)
  )
)

;; Public Functions - Governance
(define-public (propose-policy
  (title (string-ascii 100))
  (description (string-utf8 500)))
  (let
    (
      (member-lookup (map-get? member-by-address { address: tx-sender }))
      (new-policy-id (+ (var-get policy-id-nonce) u1))
    )
    (asserts! (is-some member-lookup) err-invalid-member)
    
    (map-set policies
      { policy-id: new-policy-id }
      {
        title: title,
        description: description,
        created-by: tx-sender,
        created-at: stacks-block-height,
        votes-for: u0,
        votes-against: u0,
        status: "active"
      }
    )
    
    (var-set policy-id-nonce new-policy-id)
    (ok new-policy-id)
  )
)

(define-public (vote-on-policy (policy-id uint) (vote-for bool))
  (let
    (
      (member-lookup (unwrap! (map-get? member-by-address { address: tx-sender }) err-invalid-member))
      (member-id (get member-id member-lookup))
      (policy (unwrap! (map-get? policies { policy-id: policy-id }) err-not-found))
      (existing-vote (map-get? policy-votes { policy-id: policy-id, member-id: member-id }))
    )
    (asserts! (is-none existing-vote) err-already-exists)
    (asserts! (is-eq (get status policy) "active") err-unauthorized)
    
    (map-set policy-votes
      { policy-id: policy-id, member-id: member-id }
      { vote: vote-for }
    )
    
    (map-set policies
      { policy-id: policy-id }
      (if vote-for
        (merge policy { votes-for: (+ (get votes-for policy) u1) })
        (merge policy { votes-against: (+ (get votes-against policy) u1) })
      )
    )
    (ok true)
  )
)

;; Read-only functions
(define-read-only (get-member (member-id uint))
  (ok (map-get? members { member-id: member-id }))
)

(define-read-only (get-member-by-address (address principal))
  (match (map-get? member-by-address { address: address })
    member-lookup (ok (map-get? members { member-id: (get member-id member-lookup) }))
    (ok none)
  )
)

(define-read-only (get-reservation (reservation-id uint))
  (ok (map-get? reservations { reservation-id: reservation-id }))
)

(define-read-only (get-dispute (dispute-id uint))
  (ok (map-get? disputes { dispute-id: dispute-id }))
)

(define-read-only (get-policy (policy-id uint))
  (ok (map-get? policies { policy-id: policy-id }))
)

(define-read-only (get-monthly-usage (member-id uint) (month uint))
  (ok (map-get? monthly-usage { member-id: member-id, month: month }))
)

(define-read-only (get-total-members)
  (ok (var-get member-id-nonce))
)

(define-read-only (can-make-reservation (address principal))
  (match (map-get? member-by-address { address: address })
    member-lookup
      (match (map-get? members { member-id: (get member-id member-lookup) })
        member
          (ok (and
            (get is-active member)
            (>= (get contribution-score member) (var-get min-contribution-score))
          ))
        (ok false)
      )
    (ok false)
  )
)

;; title: community-lending-coordinator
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

