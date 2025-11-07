;; Professional Liability Insurance Manager
;; Manages policy coverage, claims history, renewals, credentials, and risk assessments

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-unauthorized (err u102))
(define-constant err-invalid-dates (err u103))
(define-constant err-policy-expired (err u104))
(define-constant err-policy-inactive (err u105))
(define-constant err-invalid-amount (err u106))
(define-constant err-claim-closed (err u107))
(define-constant err-credential-expired (err u108))

;; Policy Status
(define-constant status-active u1)
(define-constant status-expired u2)
(define-constant status-cancelled u3)
(define-constant status-pending-renewal u4)

;; Claim Status
(define-constant claim-open u1)
(define-constant claim-investigating u2)
(define-constant claim-settled u3)
(define-constant claim-denied u4)
(define-constant claim-closed u5)

;; Data Variables
(define-data-var policy-id-nonce uint u0)
(define-data-var claim-id-nonce uint u0)
(define-data-var credential-id-nonce uint u0)
(define-data-var total-policies-issued uint u0)
(define-data-var total-claims-filed uint u0)
(define-data-var total-claims-paid uint u0)

;; Data Maps
(define-map policies
    { policy-id: uint }
    {
        insured: principal,
        insurer: principal,
        policy-number: (string-ascii 50),
        profession: (string-ascii 50),
        coverage-per-occurrence: uint,
        coverage-aggregate: uint,
        premium-amount: uint,
        effective-date: uint,
        expiration-date: uint,
        status: uint,
        issue-date: uint,
        renewal-count: uint
    }
)

(define-map claims
    { claim-id: uint }
    {
        policy-id: uint,
        claimant: principal,
        incident-date: uint,
        filing-date: uint,
        claim-amount: uint,
        description: (string-ascii 300),
        status: uint,
        settlement-amount: (optional uint),
        resolution-date: (optional uint),
        resolution-notes: (string-ascii 200)
    }
)

(define-map credentials
    { credential-id: uint }
    {
        professional: principal,
        credential-type: (string-ascii 50),
        credential-number: (string-ascii 50),
        issuing-authority: (string-ascii 100),
        issue-date: uint,
        expiration-date: uint,
        verified: bool,
        verification-date: (optional uint)
    }
)

(define-map professional-policies
    { professional: principal }
    { policy-ids: (list 50 uint) }
)

(define-map policy-claims
    { policy-id: uint }
    { claim-ids: (list 30 uint) }
)

(define-map professional-credentials
    { professional: principal }
    { credential-ids: (list 20 uint) }
)

(define-map insurers
    { insurer: principal }
    { authorized: bool, name: (string-ascii 100) }
)

(define-map renewals
    { original-policy-id: uint, renewal-number: uint }
    {
        new-policy-id: uint,
        renewal-date: uint,
        premium-adjustment: int,
        coverage-changes: (string-ascii 200)
    }
)

;; Authorization Functions
(define-private (is-contract-owner)
    (is-eq tx-sender contract-owner)
)

(define-private (is-authorized-insurer)
    (default-to false (get authorized (map-get? insurers { insurer: tx-sender })))
)

(define-private (can-issue-policy)
    (or (is-contract-owner) (is-authorized-insurer))
)

;; Insurer Management
(define-public (authorize-insurer (insurer principal) (name (string-ascii 100)))
    (begin
        (asserts! (is-contract-owner) err-owner-only)
        (ok (map-set insurers
            { insurer: insurer }
            { authorized: true, name: name }
        ))
    )
)

(define-public (revoke-insurer (insurer principal))
    (begin
        (asserts! (is-contract-owner) err-owner-only)
        (ok (map-set insurers
            { insurer: insurer }
            { authorized: false, name: "" }
        ))
    )
)

;; Policy Issuance
(define-public (issue-policy
    (insured principal)
    (policy-number (string-ascii 50))
    (profession (string-ascii 50))
    (coverage-per-occurrence uint)
    (coverage-aggregate uint)
    (premium-amount uint)
    (effective-date uint)
    (expiration-date uint)
)
    (let
        (
            (new-id (+ (var-get policy-id-nonce) u1))
            (current-block block-height)
            (prof-policies (default-to { policy-ids: (list) } (map-get? professional-policies { professional: insured })))
        )
        (asserts! (can-issue-policy) err-unauthorized)
        (asserts! (< effective-date expiration-date) err-invalid-dates)
        (asserts! (> coverage-per-occurrence u0) err-invalid-amount)
        (asserts! (> premium-amount u0) err-invalid-amount)
        
        (map-set policies
            { policy-id: new-id }
            {
                insured: insured,
                insurer: tx-sender,
                policy-number: policy-number,
                profession: profession,
                coverage-per-occurrence: coverage-per-occurrence,
                coverage-aggregate: coverage-aggregate,
                premium-amount: premium-amount,
                effective-date: effective-date,
                expiration-date: expiration-date,
                status: status-active,
                issue-date: current-block,
                renewal-count: u0
            }
        )
        
        ;; Add to professional's policies
        (map-set professional-policies
            { professional: insured }
            { policy-ids: (unwrap-panic (as-max-len? (append (get policy-ids prof-policies) new-id) u50)) }
        )
        
        ;; Initialize claim list for policy
        (map-set policy-claims
            { policy-id: new-id }
            { claim-ids: (list) }
        )
        
        (var-set policy-id-nonce new-id)
        (var-set total-policies-issued (+ (var-get total-policies-issued) u1))
        (ok new-id)
    )
)

;; Claims Filing
(define-public (file-claim
    (policy-id uint)
    (incident-date uint)
    (claim-amount uint)
    (description (string-ascii 300))
)
    (let
        (
            (new-claim-id (+ (var-get claim-id-nonce) u1))
            (current-block block-height)
            (policy-data (unwrap! (map-get? policies { policy-id: policy-id }) err-not-found))
            (claims-list (default-to { claim-ids: (list) } (map-get? policy-claims { policy-id: policy-id })))
        )
        (asserts! (is-eq (get status policy-data) status-active) err-policy-inactive)
        (asserts! (is-eq (get insured policy-data) tx-sender) err-unauthorized)
        (asserts! (> claim-amount u0) err-invalid-amount)
        (asserts! (>= incident-date (get effective-date policy-data)) err-invalid-dates)
        (asserts! (<= incident-date (get expiration-date policy-data)) err-invalid-dates)
        
        (map-set claims
            { claim-id: new-claim-id }
            {
                policy-id: policy-id,
                claimant: tx-sender,
                incident-date: incident-date,
                filing-date: current-block,
                claim-amount: claim-amount,
                description: description,
                status: claim-open,
                settlement-amount: none,
                resolution-date: none,
                resolution-notes: ""
            }
        )
        
        ;; Add to policy claims list
        (map-set policy-claims
            { policy-id: policy-id }
            { claim-ids: (unwrap-panic (as-max-len? (append (get claim-ids claims-list) new-claim-id) u30)) }
        )
        
        (var-set claim-id-nonce new-claim-id)
        (var-set total-claims-filed (+ (var-get total-claims-filed) u1))
        (ok new-claim-id)
    )
)

;; Update Claim Status
(define-public (update-claim-status
    (claim-id uint)
    (new-status uint)
    (settlement-amount (optional uint))
    (resolution-notes (string-ascii 200))
)
    (let
        (
            (claim-data (unwrap! (map-get? claims { claim-id: claim-id }) err-not-found))
            (policy-data (unwrap! (map-get? policies { policy-id: (get policy-id claim-data) }) err-not-found))
            (current-block block-height)
        )
        (asserts! (is-eq (get insurer policy-data) tx-sender) err-unauthorized)
        (asserts! (< (get status claim-data) claim-closed) err-claim-closed)
        
        (map-set claims
            { claim-id: claim-id }
            (merge claim-data {
                status: new-status,
                settlement-amount: settlement-amount,
                resolution-date: (if (or (is-eq new-status claim-settled) (is-eq new-status claim-denied)) 
                    (some current-block) 
                    none),
                resolution-notes: resolution-notes
            })
        )
        
        ;; Track paid claims
        (if (is-eq new-status claim-settled)
            (var-set total-claims-paid (+ (var-get total-claims-paid) u1))
            true
        )
        
        (ok true)
    )
)

;; Policy Renewal
(define-public (renew-policy
    (original-policy-id uint)
    (new-premium uint)
    (new-expiration-date uint)
    (coverage-changes (string-ascii 200))
)
    (let
        (
            (original-policy (unwrap! (map-get? policies { policy-id: original-policy-id }) err-not-found))
            (new-policy-id (+ (var-get policy-id-nonce) u1))
            (current-block block-height)
            (premium-adjustment (- (to-int new-premium) (to-int (get premium-amount original-policy))))
        )
        (asserts! (is-eq (get insurer original-policy) tx-sender) err-unauthorized)
        (asserts! (> new-expiration-date current-block) err-invalid-dates)
        
        ;; Update original policy status
        (map-set policies
            { policy-id: original-policy-id }
            (merge original-policy { status: status-expired })
        )
        
        ;; Create new policy
        (map-set policies
            { policy-id: new-policy-id }
            (merge original-policy {
                premium-amount: new-premium,
                effective-date: current-block,
                expiration-date: new-expiration-date,
                status: status-active,
                issue-date: current-block,
                renewal-count: (+ (get renewal-count original-policy) u1)
            })
        )
        
        ;; Record renewal
        (map-set renewals
            { original-policy-id: original-policy-id, renewal-number: (get renewal-count original-policy) }
            {
                new-policy-id: new-policy-id,
                renewal-date: current-block,
                premium-adjustment: premium-adjustment,
                coverage-changes: coverage-changes
            }
        )
        
        ;; Add to professional's policies
        (let ((prof-policies (default-to { policy-ids: (list) } (map-get? professional-policies { professional: (get insured original-policy) }))))
            (map-set professional-policies
                { professional: (get insured original-policy) }
                { policy-ids: (unwrap-panic (as-max-len? (append (get policy-ids prof-policies) new-policy-id) u50)) }
            )
        )
        
        ;; Initialize claim list
        (map-set policy-claims
            { policy-id: new-policy-id }
            { claim-ids: (list) }
        )
        
        (var-set policy-id-nonce new-policy-id)
        (ok new-policy-id)
    )
)

;; Credential Management
(define-public (add-credential
    (credential-type (string-ascii 50))
    (credential-number (string-ascii 50))
    (issuing-authority (string-ascii 100))
    (issue-date uint)
    (expiration-date uint)
)
    (let
        (
            (new-id (+ (var-get credential-id-nonce) u1))
            (creds (default-to { credential-ids: (list) } (map-get? professional-credentials { professional: tx-sender })))
        )
        (asserts! (< issue-date expiration-date) err-invalid-dates)
        
        (map-set credentials
            { credential-id: new-id }
            {
                professional: tx-sender,
                credential-type: credential-type,
                credential-number: credential-number,
                issuing-authority: issuing-authority,
                issue-date: issue-date,
                expiration-date: expiration-date,
                verified: false,
                verification-date: none
            }
        )
        
        (map-set professional-credentials
            { professional: tx-sender }
            { credential-ids: (unwrap-panic (as-max-len? (append (get credential-ids creds) new-id) u20)) }
        )
        
        (var-set credential-id-nonce new-id)
        (ok new-id)
    )
)

;; Verify Credential
(define-public (verify-credential (credential-id uint))
    (let
        (
            (cred-data (unwrap! (map-get? credentials { credential-id: credential-id }) err-not-found))
            (current-block block-height)
        )
        (asserts! (can-issue-policy) err-unauthorized)
        (asserts! (> (get expiration-date cred-data) current-block) err-credential-expired)
        
        (ok (map-set credentials
            { credential-id: credential-id }
            (merge cred-data {
                verified: true,
                verification-date: (some current-block)
            })
        ))
    )
)

;; Cancel Policy
(define-public (cancel-policy (policy-id uint))
    (let
        (
            (policy-data (unwrap! (map-get? policies { policy-id: policy-id }) err-not-found))
        )
        (asserts! (or 
            (is-eq (get insurer policy-data) tx-sender)
            (is-eq (get insured policy-data) tx-sender)
        ) err-unauthorized)
        
        (ok (map-set policies
            { policy-id: policy-id }
            (merge policy-data { status: status-cancelled })
        ))
    )
)

;; Read-Only Functions
(define-read-only (get-policy-details (policy-id uint))
    (ok (map-get? policies { policy-id: policy-id }))
)

(define-read-only (get-claim-details (claim-id uint))
    (ok (map-get? claims { claim-id: claim-id }))
)

(define-read-only (get-credential-info (credential-id uint))
    (ok (map-get? credentials { credential-id: credential-id }))
)

(define-read-only (get-professional-policies (professional principal))
    (ok (map-get? professional-policies { professional: professional }))
)

(define-read-only (get-policy-claims (policy-id uint))
    (ok (map-get? policy-claims { policy-id: policy-id }))
)

(define-read-only (get-professional-credentials (professional principal))
    (ok (map-get? professional-credentials { professional: professional }))
)

(define-read-only (get-renewal-info (original-policy-id uint) (renewal-number uint))
    (ok (map-get? renewals { original-policy-id: original-policy-id, renewal-number: renewal-number }))
)

(define-read-only (verify-active-coverage (professional principal) (check-date uint))
    (match (map-get? professional-policies { professional: professional })
        policies-data
            (ok (> (len (get policy-ids policies-data)) u0))
        (ok false)
    )
)

(define-read-only (get-statistics)
    (ok {
        total-policies: (var-get policy-id-nonce),
        total-issued: (var-get total-policies-issued),
        total-claims: (var-get total-claims-filed),
        claims-paid: (var-get total-claims-paid),
        total-credentials: (var-get credential-id-nonce)
    })
)

(define-read-only (is-policy-active (policy-id uint))
    (match (map-get? policies { policy-id: policy-id })
        policy-data (ok (and 
            (is-eq (get status policy-data) status-active)
            (> (get expiration-date policy-data) block-height)
        ))
        err-not-found
    )
)

