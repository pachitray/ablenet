;; AbleNet Disability Access Verifier Smart Contract
;; This contract manages disability-related subsidy verification and distribution

;; Error codes
(define-constant ERR-UNAUTHORIZED (err u100))
(define-constant ERR-NOT-FOUND (err u101))
(define-constant ERR-ALREADY-EXISTS (err u102))
(define-constant ERR-INVALID-AMOUNT (err u103))
(define-constant ERR-INSUFFICIENT-FUNDS (err u104))
(define-constant ERR-APPLICATION-PENDING (err u105))
(define-constant ERR-APPLICATION-EXPIRED (err u106))
(define-constant ERR-INVALID-STATUS (err u107))
(define-constant ERR-SYSTEM-PAUSED (err u108))
(define-constant ERR-VERIFICATION-FAILED (err u109))
(define-constant ERR-ALREADY-PROCESSED (err u110))

;; Status constants
(define-constant STATUS-PENDING u0)
(define-constant STATUS-APPROVED u1)
(define-constant STATUS-REJECTED u2)
(define-constant STATUS-PROCESSING u3)
(define-constant STATUS-APPEALED u4)

;; Subsidy type constants
(define-constant SUBSIDY-ACCESSIBILITY-EQUIPMENT u1)
(define-constant SUBSIDY-HOME-MODIFICATION u2)
(define-constant SUBSIDY-TRANSPORTATION u3)
(define-constant SUBSIDY-ASSISTIVE-TECHNOLOGY u4)
(define-constant SUBSIDY-MEDICAL-SUPPORT u5)

;; Contract owner and system settings
(define-data-var contract-owner principal tx-sender)
(define-data-var system-paused bool false)
(define-data-var next-application-id uint u1)
(define-data-var next-user-id uint u1)
(define-data-var total-distributed uint u0)
(define-data-var max-subsidy-amount uint u10000000000) ;; 10,000 STX in microSTX

;; Data maps for storing user information
(define-map users 
    principal 
    {
        user-id: uint,
        registered-at: uint,
        disability-verified: bool,
        verification-level: uint,
        total-received: uint,
        application-count: uint,
        last-application-date: uint,
        status: uint
    }
)

;; Data map for subsidy applications
(define-map applications 
    uint 
    {
        applicant: principal,
        subsidy-type: uint,
        amount-requested: uint,
        description: (string-ascii 500),
        submitted-at: uint,
        status: uint,
        verifier: (optional principal),
        verified-at: (optional uint),
        rejection-reason: (optional (string-ascii 200)),
        appeal-deadline: (optional uint),
        distributed: bool
    }
)

;; Map for tracking authorized verifiers
(define-map verifiers 
    principal 
    {
        authorized-at: uint,
        verified-count: uint,
        active: bool,
        specialization: uint
    }
)

;; Map for subsidy limits per type
(define-map subsidy-limits 
    uint 
    {
        max-amount: uint,
        cooling-period: uint,
        verification-required: bool
    }
)

;; Map for user appeal history
(define-map appeals 
    { user: principal, application-id: uint }
    {
        appeal-reason: (string-ascii 500),
        submitted-at: uint,
        status: uint,
        reviewed-by: (optional principal),
        reviewed-at: (optional uint)
    }
)

;; Initialize subsidy limits
(map-set subsidy-limits SUBSIDY-ACCESSIBILITY-EQUIPMENT 
    { max-amount: u5000000000, cooling-period: u144, verification-required: true })
(map-set subsidy-limits SUBSIDY-HOME-MODIFICATION 
    { max-amount: u8000000000, cooling-period: u288, verification-required: true })
(map-set subsidy-limits SUBSIDY-TRANSPORTATION 
    { max-amount: u3000000000, cooling-period: u144, verification-required: false })
(map-set subsidy-limits SUBSIDY-ASSISTIVE-TECHNOLOGY 
    { max-amount: u6000000000, cooling-period: u288, verification-required: true })
(map-set subsidy-limits SUBSIDY-MEDICAL-SUPPORT 
    { max-amount: u10000000000, cooling-period: u432, verification-required: true })

;; Helper functions
(define-private (is-contract-owner)
    (is-eq tx-sender (var-get contract-owner))
)

(define-private (is-system-paused)
    (var-get system-paused)
)

(define-private (is-authorized-verifier (verifier principal))
    (match (map-get? verifiers verifier)
        verifier-data (get active verifier-data)
        false
    )
)

(define-private (get-application-by-id (app-id uint))
    (map-get? applications app-id)
)

(define-private (is-valid-subsidy-type (subsidy-type uint))
    (and 
        (>= subsidy-type SUBSIDY-ACCESSIBILITY-EQUIPMENT)
        (<= subsidy-type SUBSIDY-MEDICAL-SUPPORT)
    )
)

(define-private (calculate-next-application-date (user-principal principal) (subsidy-type uint))
    (let (
        (user-info (unwrap! (map-get? users user-principal) u0))
        (limits (unwrap! (map-get? subsidy-limits subsidy-type) u0))
    )
        (+ (get last-application-date user-info) (get cooling-period limits))
    )
)

;; Public functions for user registration
(define-public (register-user (disability-verified bool))
    (let (
        (user-id (var-get next-user-id))
    )
        (asserts! (not (is-system-paused)) ERR-SYSTEM-PAUSED)
        (asserts! (is-none (map-get? users tx-sender)) ERR-ALREADY-EXISTS)
        
        (map-set users tx-sender {
            user-id: user-id,
            registered-at: stacks-block-height,
            disability-verified: disability-verified,
            verification-level: (if disability-verified u1 u0),
            total-received: u0,
            application-count: u0,
            last-application-date: u0,
            status: u1
        })
        
        (var-set next-user-id (+ user-id u1))
        (ok user-id)
    )
)

;; Public function to apply for subsidy
(define-public (apply-for-subsidy 
    (subsidy-type uint) 
    (amount-requested uint) 
    (description (string-ascii 500))
)
    (let (
        (app-id (var-get next-application-id))
        (user-info (unwrap! (map-get? users tx-sender) ERR-NOT-FOUND))
        (limits (unwrap! (map-get? subsidy-limits subsidy-type) ERR-INVALID-STATUS))
    )
        (asserts! (not (is-system-paused)) ERR-SYSTEM-PAUSED)
        (asserts! (is-valid-subsidy-type subsidy-type) ERR-INVALID-STATUS)
        (asserts! (> amount-requested u0) ERR-INVALID-AMOUNT)
        (asserts! (<= amount-requested (get max-amount limits)) ERR-INVALID-AMOUNT)
        (asserts! (<= amount-requested (var-get max-subsidy-amount)) ERR-INVALID-AMOUNT)
        
        ;; Check cooling period
        (asserts! 
            (>= stacks-block-height (calculate-next-application-date tx-sender subsidy-type))
            ERR-APPLICATION-PENDING
        )
        
        (map-set applications app-id {
            applicant: tx-sender,
            subsidy-type: subsidy-type,
            amount-requested: amount-requested,
            description: description,
            submitted-at: stacks-block-height,
            status: STATUS-PENDING,
            verifier: none,
            verified-at: none,
            rejection-reason: none,
            appeal-deadline: none,
            distributed: false
        })
        
        ;; Update user info
        (map-set users tx-sender 
            (merge user-info {
                application-count: (+ (get application-count user-info) u1),
                last-application-date: stacks-block-height
            })
        )
        
        (var-set next-application-id (+ app-id u1))
        (ok app-id)
    )
)

;; Public function for verifiers to process applications
(define-public (process-application 
    (app-id uint) 
    (approve bool) 
    (reason (optional (string-ascii 200)))
)
    (let (
        (application (unwrap! (get-application-by-id app-id) ERR-NOT-FOUND))
        (verifier-info (unwrap! (map-get? verifiers tx-sender) ERR-UNAUTHORIZED))
    )
        (asserts! (not (is-system-paused)) ERR-SYSTEM-PAUSED)
        (asserts! (get active verifier-info) ERR-UNAUTHORIZED)
        (asserts! (is-eq (get status application) STATUS-PENDING) ERR-ALREADY-PROCESSED)
        
        (let (
            (new-status (if approve STATUS-APPROVED STATUS-REJECTED))
            (appeal-deadline (if approve none (some (+ stacks-block-height u144))))
        )
            (map-set applications app-id 
                (merge application {
                    status: new-status,
                    verifier: (some tx-sender),
                    verified-at: (some stacks-block-height),
                    rejection-reason: reason,
                    appeal-deadline: appeal-deadline
                })
            )
            
            ;; Update verifier stats
            (map-set verifiers tx-sender 
                (merge verifier-info {
                    verified-count: (+ (get verified-count verifier-info) u1)
                })
            )
            
            (ok new-status)
        )
    )
)

;; Public function to distribute approved funds
(define-public (distribute-funds (app-id uint))
    (let (
        (application (unwrap! (get-application-by-id app-id) ERR-NOT-FOUND))
        (applicant (get applicant application))
        (amount (get amount-requested application))
        (user-info (unwrap! (map-get? users applicant) ERR-NOT-FOUND))
    )
        (asserts! (not (is-system-paused)) ERR-SYSTEM-PAUSED)
        (asserts! (is-eq (get status application) STATUS-APPROVED) ERR-INVALID-STATUS)
        (asserts! (not (get distributed application)) ERR-ALREADY-PROCESSED)
        (asserts! (or (is-contract-owner) (is-authorized-verifier tx-sender)) ERR-UNAUTHORIZED)
        
        ;; Transfer funds
        (try! (stx-transfer? amount tx-sender applicant))
        
        ;; Update application as distributed
        (map-set applications app-id 
            (merge application { distributed: true })
        )
        
        ;; Update user total received
        (map-set users applicant 
            (merge user-info {
                total-received: (+ (get total-received user-info) amount)
            })
        )
        
        ;; Update total distributed
        (var-set total-distributed (+ (var-get total-distributed) amount))
        
        (ok amount)
    )
)

;; Public function to appeal a rejected application
(define-public (appeal-decision 
    (app-id uint) 
    (appeal-reason (string-ascii 500))
)
    (let (
        (application (unwrap! (get-application-by-id app-id) ERR-NOT-FOUND))
        (appeal-deadline (unwrap! (get appeal-deadline application) ERR-INVALID-STATUS))
    )
        (asserts! (not (is-system-paused)) ERR-SYSTEM-PAUSED)
        (asserts! (is-eq (get applicant application) tx-sender) ERR-UNAUTHORIZED)
        (asserts! (is-eq (get status application) STATUS-REJECTED) ERR-INVALID-STATUS)
        (asserts! (<= stacks-block-height appeal-deadline) ERR-APPLICATION-EXPIRED)
        
        (map-set appeals { user: tx-sender, application-id: app-id } {
            appeal-reason: appeal-reason,
            submitted-at: stacks-block-height,
            status: STATUS-PENDING,
            reviewed-by: none,
            reviewed-at: none
        })
        
        ;; Update application status to appealed
        (map-set applications app-id 
            (merge application { status: STATUS-APPEALED })
        )
        
        (ok true)
    )
)

;; Administrative functions
(define-public (add-verifier (verifier principal) (specialization uint))
    (begin
        (asserts! (is-contract-owner) ERR-UNAUTHORIZED)
        (asserts! (not (is-system-paused)) ERR-SYSTEM-PAUSED)
        
        (map-set verifiers verifier {
            authorized-at: stacks-block-height,
            verified-count: u0,
            active: true,
            specialization: specialization
        })
        
        (ok true)
    )
)

(define-public (remove-verifier (verifier principal))
    (let (
        (verifier-info (unwrap! (map-get? verifiers verifier) ERR-NOT-FOUND))
    )
        (asserts! (is-contract-owner) ERR-UNAUTHORIZED)
        
        (map-set verifiers verifier 
            (merge verifier-info { active: false })
        )
        
        (ok true)
    )
)

(define-public (update-subsidy-limits 
    (subsidy-type uint) 
    (max-amount uint) 
    (cooling-period uint)
)
    (begin
        (asserts! (is-contract-owner) ERR-UNAUTHORIZED)
        (asserts! (is-valid-subsidy-type subsidy-type) ERR-INVALID-STATUS)
        
        (map-set subsidy-limits subsidy-type {
            max-amount: max-amount,
            cooling-period: cooling-period,
            verification-required: true
        })
        
        (ok true)
    )
)

(define-public (emergency-pause)
    (begin
        (asserts! (is-contract-owner) ERR-UNAUTHORIZED)
        (var-set system-paused true)
        (ok true)
    )
)

(define-public (resume-system)
    (begin
        (asserts! (is-contract-owner) ERR-UNAUTHORIZED)
        (var-set system-paused false)
        (ok true)
    )
)

;; Read-only functions
(define-read-only (get-user-profile (user principal))
    (map-get? users user)
)

(define-read-only (get-application-details (app-id uint))
    (map-get? applications app-id)
)

(define-read-only (get-verifier-info (verifier principal))
    (map-get? verifiers verifier)
)

(define-read-only (get-subsidy-limits (subsidy-type uint))
    (map-get? subsidy-limits subsidy-type)
)

(define-read-only (get-system-stats)
    {
        total-distributed: (var-get total-distributed),
        next-application-id: (var-get next-application-id),
        next-user-id: (var-get next-user-id),
        system-paused: (var-get system-paused),
        max-subsidy-amount: (var-get max-subsidy-amount)
    }
)

(define-read-only (check-eligibility 
    (user principal) 
    (subsidy-type uint) 
    (amount uint)
)
    (let (
        (user-info (map-get? users user))
        (limits (map-get? subsidy-limits subsidy-type))
    )
        (match user-info
            user-data
                (match limits
                    limit-data
                        {
                            eligible: (and
                                (<= amount (get max-amount limit-data))
                                (>= stacks-block-height (calculate-next-application-date user subsidy-type))
                                (get disability-verified user-data)
                            ),
                            next-eligible-date: (calculate-next-application-date user subsidy-type),
                            max-allowed: (get max-amount limit-data)
                        }
                    { eligible: false, next-eligible-date: u0, max-allowed: u0 }
                )
            { eligible: false, next-eligible-date: u0, max-allowed: u0 }
        )
    )
)

(define-read-only (get-appeal-info (user principal) (app-id uint))
    (map-get? appeals { user: user, application-id: app-id })
)

;; title: disability-access-verifier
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

