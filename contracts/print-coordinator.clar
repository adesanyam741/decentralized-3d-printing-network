;; title: print-coordinator
;; version: 1.0.0
;; summary: Decentralized 3D printing network coordinator managing job matching, quality verification, and automated payments
;; description: This smart contract coordinates the entire 3D printing workflow from order placement to delivery verification and payment release

;; constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_NOT_AUTHORIZED (err u100))
(define-constant ERR_INVALID_DATA (err u101))
(define-constant ERR_JOB_NOT_FOUND (err u102))
(define-constant ERR_INSUFFICIENT_FUNDS (err u103))
(define-constant ERR_PRINTER_NOT_FOUND (err u104))
(define-constant ERR_ALREADY_EXISTS (err u105))
(define-constant ERR_JOB_NOT_AVAILABLE (err u106))
(define-constant ERR_QUALITY_FAILED (err u107))
(define-constant ERR_UNAUTHORIZED_OPERATOR (err u108))

;; Job status constants
(define-constant STATUS_PENDING "pending")
(define-constant STATUS_ASSIGNED "assigned")
(define-constant STATUS_IN_PROGRESS "in_progress")
(define-constant STATUS_QUALITY_CHECK "quality_check")
(define-constant STATUS_COMPLETED "completed")
(define-constant STATUS_CANCELLED "cancelled")

;; Quality levels
(define-constant QUALITY_BASIC u1)
(define-constant QUALITY_STANDARD u2)
(define-constant QUALITY_PREMIUM u3)

;; Platform fees (in basis points)
(define-constant PLATFORM_FEE_BP u250) ;; 2.5%
(define-constant QUALITY_ASSURANCE_FEE_BP u100) ;; 1%

;; data vars
(define-data-var next-job-id uint u1)
(define-data-var next-printer-id uint u1)
(define-data-var total-jobs-completed uint u0)
(define-data-var total-volume-printed uint u0)
(define-data-var platform-revenue uint u0)

;; data maps
(define-map print-jobs
    uint  ;; job-id
    {
        customer: principal,
        operator: (optional principal),
        design-hash: (string-ascii 64),
        material-type: (string-ascii 50),
        quantity: uint,
        dimensions: (string-ascii 100),
        quality-level: uint,
        payment-amount: uint,
        deadline: uint,
        status: (string-ascii 20),
        created-at: uint,
        assigned-at: (optional uint),
        completed-at: (optional uint),
        special-requirements: (string-ascii 200)
    }
)

(define-map printer-operators
    principal
    {
        printer-id: uint,
        location: (string-ascii 100),
        capabilities: (string-ascii 200),
        materials-supported: (string-ascii 150),
        quality-rating: uint,
        total-jobs-completed: uint,
        active: bool,
        hourly-rate: uint,
        availability-hours: (string-ascii 50),
        verified: bool,
        registered-at: uint
    }
)

(define-map job-bids
    { job-id: uint, operator: principal }
    {
        bid-amount: uint,
        estimated-completion: uint,
        proposed-quality: uint,
        operator-notes: (string-ascii 200),
        bid-timestamp: uint,
        accepted: bool
    }
)

(define-map quality-reports
    uint  ;; job-id
    {
        verifier: principal,
        dimensional-accuracy: uint,
        surface-quality: uint,
        material-consistency: uint,
        overall-score: uint,
        notes: (string-ascii 300),
        verified-at: uint,
        passed: bool
    }
)

(define-map design-files
    (string-ascii 64)  ;; design-hash
    {
        owner: principal,
        encrypted-location: (string-ascii 200),
        access-permissions: uint,
        usage-count: uint,
        royalty-rate: uint,
        created-at: uint,
        active: bool
    }
)

(define-map job-payments
    uint  ;; job-id
    {
        total-amount: uint,
        operator-payment: uint,
        platform-fee: uint,
        quality-fee: uint,
        escrow-released: bool,
        payment-timestamp: (optional uint)
    }
)

(define-map sustainability-metrics
    uint  ;; job-id
    {
        material-used: uint,
        energy-consumed: uint,
        carbon-footprint: uint,
        waste-generated: uint,
        local-production: bool,
        sustainability-score: uint
    }
)

;; Escrow balances
(define-map escrow-balances principal uint)

;; private functions
(define-private (is-contract-owner)
    (is-eq tx-sender CONTRACT_OWNER)
)

(define-private (calculate-platform-fee (amount uint))
    (/ (* amount PLATFORM_FEE_BP) u10000)
)

(define-private (calculate-quality-fee (amount uint))
    (/ (* amount QUALITY_ASSURANCE_FEE_BP) u10000)
)

(define-private (validate-job-data (material-type (string-ascii 50)) (quantity uint) (quality-level uint) (payment-amount uint))
    (and 
        (> (len material-type) u0)
        (> quantity u0)
        (and (>= quality-level QUALITY_BASIC) (<= quality-level QUALITY_PREMIUM))
        (> payment-amount u1000) ;; Minimum payment threshold
    )
)

(define-private (calculate-quality-score (dimensional uint) (surface uint) (material uint))
    (/ (+ dimensional (+ surface material)) u3)
)

(define-private (is-job-available (job-id uint))
    (let ((job (unwrap! (map-get? print-jobs job-id) false)))
        (is-eq (get status job) STATUS_PENDING)
    )
)

(define-private (update-operator-stats (operator principal) (job-id uint))
    (let ((operator-data (unwrap! (map-get? printer-operators operator) false)))
        (map-set printer-operators operator (merge operator-data {
            total-jobs-completed: (+ (get total-jobs-completed operator-data) u1)
        }))
        true
    )
)

;; public functions
(define-public (register-printer-operator (location (string-ascii 100)) (capabilities (string-ascii 200)) 
                                         (materials-supported (string-ascii 150)) (hourly-rate uint) 
                                         (availability-hours (string-ascii 50)))
    (let (
        (caller tx-sender)
        (printer-id (var-get next-printer-id))
    )
    (asserts! (is-none (map-get? printer-operators caller)) ERR_ALREADY_EXISTS)
    (asserts! (> (len location) u0) ERR_INVALID_DATA)
    (asserts! (> hourly-rate u0) ERR_INVALID_DATA)
    
    (map-set printer-operators caller {
        printer-id: printer-id,
        location: location,
        capabilities: capabilities,
        materials-supported: materials-supported,
        quality-rating: u0,
        total-jobs-completed: u0,
        active: true,
        hourly-rate: hourly-rate,
        availability-hours: availability-hours,
        verified: false,
        registered-at: block-height
    })
    
    (var-set next-printer-id (+ printer-id u1))
    (ok printer-id)
    )
)

(define-public (create-print-job (design-hash (string-ascii 64)) (material-type (string-ascii 50)) 
                                (quantity uint) (dimensions (string-ascii 100)) (quality-level uint) 
                                (payment-amount uint) (deadline uint) (special-requirements (string-ascii 200)))
    (let (
        (caller tx-sender)
        (job-id (var-get next-job-id))
    )
    (asserts! (validate-job-data material-type quantity quality-level payment-amount) ERR_INVALID_DATA)
    (asserts! (> deadline block-height) ERR_INVALID_DATA)
    (asserts! (> (len design-hash) u0) ERR_INVALID_DATA)
    
    ;; Transfer payment to escrow
    (try! (stx-transfer? payment-amount caller (as-contract tx-sender)))
    
    (map-set print-jobs job-id {
        customer: caller,
        operator: none,
        design-hash: design-hash,
        material-type: material-type,
        quantity: quantity,
        dimensions: dimensions,
        quality-level: quality-level,
        payment-amount: payment-amount,
        deadline: deadline,
        status: STATUS_PENDING,
        created-at: block-height,
        assigned-at: none,
        completed-at: none,
        special-requirements: special-requirements
    })
    
    (map-set job-payments job-id {
        total-amount: payment-amount,
        operator-payment: (- payment-amount (+ (calculate-platform-fee payment-amount) (calculate-quality-fee payment-amount))),
        platform-fee: (calculate-platform-fee payment-amount),
        quality-fee: (calculate-quality-fee payment-amount),
        escrow-released: false,
        payment-timestamp: none
    })
    
    (var-set next-job-id (+ job-id u1))
    (ok job-id)
    )
)

(define-public (submit-bid (job-id uint) (bid-amount uint) (estimated-completion uint) 
                         (proposed-quality uint) (operator-notes (string-ascii 200)))
    (let (
        (caller tx-sender)
        (job (unwrap! (map-get? print-jobs job-id) ERR_JOB_NOT_FOUND))
        (operator (unwrap! (map-get? printer-operators caller) ERR_PRINTER_NOT_FOUND))
    )
    (asserts! (is-job-available job-id) ERR_JOB_NOT_AVAILABLE)
    (asserts! (get active operator) ERR_NOT_AUTHORIZED)
    (asserts! (> estimated-completion block-height) ERR_INVALID_DATA)
    (asserts! (and (>= proposed-quality QUALITY_BASIC) (<= proposed-quality QUALITY_PREMIUM)) ERR_INVALID_DATA)
    
    (map-set job-bids { job-id: job-id, operator: caller } {
        bid-amount: bid-amount,
        estimated-completion: estimated-completion,
        proposed-quality: proposed-quality,
        operator-notes: operator-notes,
        bid-timestamp: block-height,
        accepted: false
    })
    
    (ok job-id)
    )
)

(define-public (accept-bid (job-id uint) (operator principal))
    (let (
        (caller tx-sender)
        (job (unwrap! (map-get? print-jobs job-id) ERR_JOB_NOT_FOUND))
        (bid (unwrap! (map-get? job-bids { job-id: job-id, operator: operator }) ERR_INVALID_DATA))
    )
    (asserts! (is-eq caller (get customer job)) ERR_NOT_AUTHORIZED)
    (asserts! (is-job-available job-id) ERR_JOB_NOT_AVAILABLE)
    
    ;; Update job status and assign operator
    (map-set print-jobs job-id (merge job {
        operator: (some operator),
        status: STATUS_ASSIGNED,
        assigned-at: (some block-height)
    }))
    
    ;; Mark bid as accepted
    (map-set job-bids { job-id: job-id, operator: operator } (merge bid {
        accepted: true
    }))
    
    (ok job-id)
    )
)

(define-public (start-production (job-id uint))
    (let (
        (caller tx-sender)
        (job (unwrap! (map-get? print-jobs job-id) ERR_JOB_NOT_FOUND))
    )
    (asserts! (is-eq (some caller) (get operator job)) ERR_UNAUTHORIZED_OPERATOR)
    (asserts! (is-eq (get status job) STATUS_ASSIGNED) ERR_INVALID_DATA)
    
    (map-set print-jobs job-id (merge job {
        status: STATUS_IN_PROGRESS
    }))
    
    (ok job-id)
    )
)

(define-public (submit-for-quality-check (job-id uint))
    (let (
        (caller tx-sender)
        (job (unwrap! (map-get? print-jobs job-id) ERR_JOB_NOT_FOUND))
    )
    (asserts! (is-eq (some caller) (get operator job)) ERR_UNAUTHORIZED_OPERATOR)
    (asserts! (is-eq (get status job) STATUS_IN_PROGRESS) ERR_INVALID_DATA)
    
    (map-set print-jobs job-id (merge job {
        status: STATUS_QUALITY_CHECK
    }))
    
    (ok job-id)
    )
)

(define-public (verify-quality (job-id uint) (dimensional-accuracy uint) (surface-quality uint) 
                              (material-consistency uint) (notes (string-ascii 300)) (passed bool))
    (let (
        (caller tx-sender)
        (job (unwrap! (map-get? print-jobs job-id) ERR_JOB_NOT_FOUND))
        (overall-score (calculate-quality-score dimensional-accuracy surface-quality material-consistency))
    )
    (asserts! (is-eq (get status job) STATUS_QUALITY_CHECK) ERR_INVALID_DATA)
    ;; For MVP, allow anyone to verify quality - in production this would be restricted to verified quality inspectors
    
    (map-set quality-reports job-id {
        verifier: caller,
        dimensional-accuracy: dimensional-accuracy,
        surface-quality: surface-quality,
        material-consistency: material-consistency,
        overall-score: overall-score,
        notes: notes,
        verified-at: block-height,
        passed: passed
    })
    
    (asserts! passed ERR_QUALITY_FAILED)
    
    (map-set print-jobs job-id (merge job {
        status: STATUS_COMPLETED,
        completed-at: (some block-height)
    }))
    
    (ok job-id)
    )
)

(define-public (reject-quality (job-id uint) (reason (string-ascii 300)))
    (let (
        (caller tx-sender)
        (job (unwrap! (map-get? print-jobs job-id) ERR_JOB_NOT_FOUND))
    )
    (asserts! (is-eq (get status job) STATUS_QUALITY_CHECK) ERR_INVALID_DATA)
    
    (map-set print-jobs job-id (merge job {
        status: STATUS_ASSIGNED  ;; Return to assigned status for rework
    }))
    
    (ok job-id)
    )
)

(define-public (release-payment (job-id uint))
    (let (
        (job (unwrap! (map-get? print-jobs job-id) ERR_JOB_NOT_FOUND))
        (payment-info (unwrap! (map-get? job-payments job-id) ERR_JOB_NOT_FOUND))
        (operator (unwrap! (get operator job) ERR_UNAUTHORIZED_OPERATOR))
    )
    (asserts! (is-eq (get status job) STATUS_COMPLETED) ERR_INVALID_DATA)
    (asserts! (not (get escrow-released payment-info)) ERR_INVALID_DATA)
    
    ;; Release payment to operator
    (try! (as-contract (stx-transfer? (get operator-payment payment-info) tx-sender operator)))
    
    ;; Update platform revenue
    (var-set platform-revenue (+ (var-get platform-revenue) (get platform-fee payment-info)))
    
    ;; Update payment status
    (map-set job-payments job-id (merge payment-info {
        escrow-released: true,
        payment-timestamp: (some block-height)
    }))
    
    ;; Update global stats
    (var-set total-jobs-completed (+ (var-get total-jobs-completed) u1))
    
    ;; Update operator stats
    (update-operator-stats operator job-id)
    
    (ok job-id)
    )
)

(define-public (cancel-job (job-id uint))
    (let (
        (caller tx-sender)
        (job (unwrap! (map-get? print-jobs job-id) ERR_JOB_NOT_FOUND))
        (payment-info (unwrap! (map-get? job-payments job-id) ERR_JOB_NOT_FOUND))
    )
    (asserts! (is-eq caller (get customer job)) ERR_NOT_AUTHORIZED)
    (asserts! (or (is-eq (get status job) STATUS_PENDING) (is-eq (get status job) STATUS_ASSIGNED)) ERR_INVALID_DATA)
    
    ;; Refund payment to customer
    (try! (as-contract (stx-transfer? (get total-amount payment-info) tx-sender caller)))
    
    (map-set print-jobs job-id (merge job {
        status: STATUS_CANCELLED
    }))
    
    (ok job-id)
    )
)

(define-public (register-design-file (design-hash (string-ascii 64)) (encrypted-location (string-ascii 200)) 
                                    (access-permissions uint) (royalty-rate uint))
    (let (
        (caller tx-sender)
    )
    (asserts! (is-none (map-get? design-files design-hash)) ERR_ALREADY_EXISTS)
    (asserts! (> (len design-hash) u0) ERR_INVALID_DATA)
    (asserts! (<= royalty-rate u1000) ERR_INVALID_DATA) ;; Max 10% royalty
    
    (map-set design-files design-hash {
        owner: caller,
        encrypted-location: encrypted-location,
        access-permissions: access-permissions,
        usage-count: u0,
        royalty-rate: royalty-rate,
        created-at: block-height,
        active: true
    })
    
    (ok design-hash)
    )
)

(define-public (update-sustainability-metrics (job-id uint) (material-used uint) (energy-consumed uint) 
                                             (carbon-footprint uint) (waste-generated uint) (local-production bool))
    (let (
        (caller tx-sender)
        (job (unwrap! (map-get? print-jobs job-id) ERR_JOB_NOT_FOUND))
        (sustainability-score (if local-production (+ u75 (/ (- u1000 carbon-footprint) u10)) (/ (- u1000 carbon-footprint) u10)))
    )
    (asserts! (is-eq (some caller) (get operator job)) ERR_UNAUTHORIZED_OPERATOR)
    
    (map-set sustainability-metrics job-id {
        material-used: material-used,
        energy-consumed: energy-consumed,
        carbon-footprint: carbon-footprint,
        waste-generated: waste-generated,
        local-production: local-production,
        sustainability-score: sustainability-score
    })
    
    (var-set total-volume-printed (+ (var-get total-volume-printed) material-used))
    (ok job-id)
    )
)

;; read only functions
(define-read-only (get-job-info (job-id uint))
    (map-get? print-jobs job-id)
)

(define-read-only (get-operator-info (operator principal))
    (map-get? printer-operators operator)
)

(define-read-only (get-job-bid (job-id uint) (operator principal))
    (map-get? job-bids { job-id: job-id, operator: operator })
)

(define-read-only (get-quality-report (job-id uint))
    (map-get? quality-reports job-id)
)

(define-read-only (get-design-file-info (design-hash (string-ascii 64)))
    (map-get? design-files design-hash)
)

(define-read-only (get-payment-info (job-id uint))
    (map-get? job-payments job-id)
)

(define-read-only (get-sustainability-metrics (job-id uint))
    (map-get? sustainability-metrics job-id)
)

(define-read-only (get-platform-stats)
    {
        next-job-id: (var-get next-job-id),
        next-printer-id: (var-get next-printer-id),
        total-jobs-completed: (var-get total-jobs-completed),
        total-volume-printed: (var-get total-volume-printed),
        platform-revenue: (var-get platform-revenue)
    }
)
