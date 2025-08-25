;;BioLock
;; A zero-knowledge medical license verification platform with privacy preservation

;; Error constants
(define-constant ERR_BOARD_ONLY (err u200))
(define-constant ERR_LICENSE_NOT_FOUND (err u201))
(define-constant ERR_DUPLICATE_LICENSE (err u202))
(define-constant ERR_INVALID_CERTIFICATION (err u203))
(define-constant ERR_ACCESS_FORBIDDEN (err u204))
(define-constant ERR_LICENSE_EXPIRED (err u205))
(define-constant ERR_LICENSE_SUSPENDED (err u206))
(define-constant ERR_INVALID_INPUT (err u207))

;; Contract state
(define-data-var medical-board principal tx-sender)
(define-data-var platform-suspended bool false)
(define-data-var total-hospitals uint u0)
(define-data-var total-licenses uint u0)

;; Input validation helpers
(define-private (is-valid-hospital-name (name (string-ascii 50)))
    (and (> (len name) u0) (<= (len name) u50))
)

(define-private (is-valid-license-id (id (string-ascii 32)))
    (and (> (len id) u0) (<= (len id) u32))
)

(define-private (is-valid-certification-hash (hash (buff 32)))
    (is-eq (len hash) u32)
)

;; Core data structures
(define-map licensed-hospitals principal {
    hospital-name: (string-ascii 50),
    licensed-at: uint,
    authorized: bool
})

(define-map medical-certifications {
    physician: principal,
    license-id: (string-ascii 32)
} {
    medical-proof: (buff 32),
    hospital: principal,
    issued-at: uint,
    expires-at: uint,
    suspended: bool,
    specialty-hash: (buff 32)
})

(define-map certification-validations (buff 32) {
    verification-proof: (buff 32),
    verified-at: uint,
    credibility-score: uint,
    proof-utilized: bool
})

(define-map verification-nullifiers (buff 32) bool)

;; Administrative functions
(define-public (authorize-hospital (hospital principal) (hospital-name (string-ascii 50)))
    (begin
        (asserts! (is-eq tx-sender (var-get medical-board)) ERR_BOARD_ONLY)
        (asserts! (not (var-get platform-suspended)) ERR_ACCESS_FORBIDDEN)
        (asserts! (is-valid-hospital-name hospital-name) ERR_INVALID_INPUT)
        (asserts! (is-none (map-get? licensed-hospitals hospital)) ERR_DUPLICATE_LICENSE)
        (map-set licensed-hospitals hospital {
            hospital-name: hospital-name,
            licensed-at: stacks-block-height,
            authorized: true
        })
        (var-set total-hospitals (+ (var-get total-hospitals) u1))
        (ok true)
    )
)

(define-public (revoke-hospital-license (hospital principal))
    (begin
        (asserts! (is-eq tx-sender (var-get medical-board)) ERR_BOARD_ONLY)
        (let ((hospital-data (unwrap! (map-get? licensed-hospitals hospital) ERR_LICENSE_NOT_FOUND)))
            (map-set licensed-hospitals hospital (merge hospital-data {authorized: false}))
            (ok true)
        )
    )
)

;; Core credential functions
(define-public (issue-medical-license 
    (physician principal)
    (license-id (string-ascii 32))
    (medical-proof (buff 32))
    (expires-at uint)
    (specialty-hash (buff 32)))
    (let ((hospital-info (unwrap! (map-get? licensed-hospitals tx-sender) ERR_ACCESS_FORBIDDEN)))
        (asserts! (not (var-get platform-suspended)) ERR_ACCESS_FORBIDDEN)
        (asserts! (get authorized hospital-info) ERR_ACCESS_FORBIDDEN)
        (asserts! (is-valid-license-id license-id) ERR_INVALID_INPUT)
        (asserts! (is-valid-certification-hash medical-proof) ERR_INVALID_INPUT)
        (asserts! (is-valid-certification-hash specialty-hash) ERR_INVALID_INPUT)
        (asserts! (> expires-at stacks-block-height) ERR_LICENSE_EXPIRED)
        (asserts! (is-none (map-get? medical-certifications {physician: physician, license-id: license-id})) ERR_DUPLICATE_LICENSE)
        (map-set medical-certifications {physician: physician, license-id: license-id} {
            medical-proof: medical-proof,
            hospital: tx-sender,
            issued-at: stacks-block-height,
            expires-at: expires-at,
            suspended: false,
            specialty-hash: specialty-hash
        })
        (var-set total-licenses (+ (var-get total-licenses) u1))
        (ok true)
    )
)

(define-public (verify-medical-certification 
    (verification-id (buff 32))
    (verification-proof (buff 32))
    (proof-nullifier (buff 32))
    (credibility-score uint))
    (begin
        (asserts! (not (var-get platform-suspended)) ERR_ACCESS_FORBIDDEN)
        (asserts! (is-valid-certification-hash verification-id) ERR_INVALID_INPUT)
        (asserts! (is-valid-certification-hash verification-proof) ERR_INVALID_INPUT)
        (asserts! (is-valid-certification-hash proof-nullifier) ERR_INVALID_INPUT)
        (asserts! (<= credibility-score u10) ERR_INVALID_CERTIFICATION)
        (asserts! (is-none (map-get? verification-nullifiers proof-nullifier)) ERR_INVALID_CERTIFICATION)
        (map-set verification-nullifiers proof-nullifier true)
        (map-set certification-validations verification-id {
            verification-proof: verification-proof,
            verified-at: stacks-block-height,
            credibility-score: credibility-score,
            proof-utilized: true
        })
        (ok credibility-score)
    )
)

(define-public (suspend-medical-license 
    (physician principal)
    (license-id (string-ascii 32)))
    (let ((license (unwrap! (map-get? medical-certifications {physician: physician, license-id: license-id}) ERR_LICENSE_NOT_FOUND)))
        (asserts! (is-valid-license-id license-id) ERR_INVALID_INPUT)
        (asserts! (is-eq tx-sender (get hospital license)) ERR_ACCESS_FORBIDDEN)
        (asserts! (not (get suspended license)) ERR_LICENSE_SUSPENDED)
        (map-set medical-certifications {physician: physician, license-id: license-id}
            (merge license {suspended: true}))
        (ok true)
    )
)

;; Emergency controls
(define-public (suspend-platform)
    (begin
        (asserts! (is-eq tx-sender (var-get medical-board)) ERR_BOARD_ONLY)
        (var-set platform-suspended true)
        (ok true)
    )
)

(define-public (resume-platform)
    (begin
        (asserts! (is-eq tx-sender (var-get medical-board)) ERR_BOARD_ONLY)
        (var-set platform-suspended false)
        (ok true)
    )
)

;; Read-only functions
(define-read-only (get-license-status (physician principal) (license-id (string-ascii 32)))
    (match (map-get? medical-certifications {physician: physician, license-id: license-id})
        license (ok {
            active: (and (not (get suspended license)) (> (get expires-at license) stacks-block-height)),
            issued-at: (get issued-at license),
            expires-at: (get expires-at license),
            hospital: (get hospital license)
        })
        ERR_LICENSE_NOT_FOUND
    )
)

(define-read-only (check-certification-exists (verification-id (buff 32)))
    (is-some (map-get? certification-validations verification-id))
)

(define-read-only (is-hospital-authorized (hospital principal))
    (match (map-get? licensed-hospitals hospital)
        info (get authorized info)
        false
    )
)

(define-read-only (get-platform-status)
    {
        board: (var-get medical-board),
        suspended: (var-get platform-suspended),
        total-hospitals: (var-get total-hospitals),
        total-licenses: (var-get total-licenses)
    }
)