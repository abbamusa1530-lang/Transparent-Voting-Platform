;; title: voter-identity-verification
;; version: 1.0.0
;; summary: Secure voter identity verification without compromising privacy
;; description: This contract handles voter registration, identity verification,
;;              and authentication for the transparent voting platform.
;;              It ensures only eligible voters can participate while maintaining privacy.

;; traits
;; None required for this implementation

;; token definitions
;; None required for this implementation

;; constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-NOT-AUTHORIZED (err u100))
(define-constant ERR-ALREADY-REGISTERED (err u101))
(define-constant ERR-NOT-REGISTERED (err u102))
(define-constant ERR-INVALID-CREDENTIALS (err u103))
(define-constant ERR-VERIFICATION-FAILED (err u104))
(define-constant ERR-ELECTION-NOT-FOUND (err u105))
(define-constant ERR-REGISTRATION-CLOSED (err u106))
(define-constant ERR-INVALID-HASH (err u107))
(define-constant ERR-DUPLICATE-VERIFICATION (err u108))

;; Voter status constants
(define-constant STATUS-PENDING u0)
(define-constant STATUS-VERIFIED u1)
(define-constant STATUS-REJECTED u2)
(define-constant STATUS-SUSPENDED u3)

;; data vars
(define-data-var contract-admin principal CONTRACT-OWNER)
(define-data-var registration-enabled bool true)
(define-data-var total-registered uint u0)
(define-data-var total-verified uint u0)
(define-data-var verification-fee uint u1000) ;; Fee in microSTX

;; data maps
;; Store voter registration data
(define-map voter-registry
  { voter: principal }
  {
    identity-hash: (buff 32),
    registration-block: uint,
    status: uint,
    verification-timestamp: uint,
    eligibility-proof: (buff 64),
    verification-attempts: uint
  }
)

;; Store election-specific voter eligibility
(define-map election-eligibility
  { election-id: (string-ascii 50), voter: principal }
  {
    eligible: bool,
    registration-date: uint,
    verification-authority: principal
  }
)

;; Store authorized verification authorities
(define-map verification-authorities
  { authority: principal }
  {
    authorized: bool,
    authorization-date: uint,
    authority-name: (string-ascii 100),
    jurisdiction: (string-ascii 100)
  }
)

;; Store identity verification proofs (privacy-preserving)
(define-map identity-proofs
  { proof-hash: (buff 32) }
  {
    voter: principal,
    verified: bool,
    verification-date: uint,
    proof-type: (string-ascii 50)
  }
)

;; public functions

;; Register a new voter with identity hash
(define-public (register-voter (identity-hash (buff 32)) (eligibility-proof (buff 64)))
  (let (
    (voter tx-sender)
    (current-block stacks-block-height)
  )
    (asserts! (var-get registration-enabled) ERR-REGISTRATION-CLOSED)
    (asserts! (is-none (map-get? voter-registry { voter: voter })) ERR-ALREADY-REGISTERED)
    (asserts! (> (len identity-hash) u0) ERR-INVALID-HASH)
    
    ;; Store voter registration
    (map-set voter-registry
      { voter: voter }
      {
        identity-hash: identity-hash,
        registration-block: current-block,
        status: STATUS-PENDING,
        verification-timestamp: u0,
        eligibility-proof: eligibility-proof,
        verification-attempts: u0
      }
    )
    
    ;; Increment registration counter
    (var-set total-registered (+ (var-get total-registered) u1))
    
    ;; Print event for transparency
    (print {
      event: "voter-registered",
      voter: voter,
      block: current-block,
      total-registered: (var-get total-registered)
    })
    
    (ok true)
  )
)

;; Verify voter identity by authorized authority
(define-public (verify-voter-identity (voter principal) (proof-hash (buff 32)) (proof-type (string-ascii 50)))
  (let (
    (authority tx-sender)
    (voter-data (unwrap! (map-get? voter-registry { voter: voter }) ERR-NOT-REGISTERED))
    (auth-data (unwrap! (map-get? verification-authorities { authority: authority }) ERR-NOT-AUTHORIZED))
  )
    ;; Check if authority is authorized
    (asserts! (get authorized auth-data) ERR-NOT-AUTHORIZED)
    
    ;; Check if voter is in pending status
    (asserts! (is-eq (get status voter-data) STATUS-PENDING) ERR-DUPLICATE-VERIFICATION)
    
    ;; Store identity proof
    (map-set identity-proofs
      { proof-hash: proof-hash }
      {
        voter: voter,
        verified: true,
        verification-date: stacks-block-height,
        proof-type: proof-type
      }
    )
    
    ;; Update voter status to verified
    (map-set voter-registry
      { voter: voter }
      (merge voter-data {
        status: STATUS-VERIFIED,
        verification-timestamp: stacks-block-height,
        verification-attempts: (+ (get verification-attempts voter-data) u1)
      })
    )
    
    ;; Increment verified counter
    (var-set total-verified (+ (var-get total-verified) u1))
    
    ;; Print verification event
    (print {
      event: "voter-verified",
      voter: voter,
      authority: authority,
      verification-block: stacks-block-height,
      proof-type: proof-type
    })
    
    (ok true)
  )
)

;; Authorize a verification authority (admin only)
(define-public (authorize-verification-authority 
    (authority principal) 
    (authority-name (string-ascii 100))
    (jurisdiction (string-ascii 100))
  )
  (begin
    (asserts! (is-eq tx-sender (var-get contract-admin)) ERR-NOT-AUTHORIZED)
    
    (map-set verification-authorities
      { authority: authority }
      {
        authorized: true,
        authorization-date: stacks-block-height,
        authority-name: authority-name,
        jurisdiction: jurisdiction
      }
    )
    
    (print {
      event: "authority-authorized",
      authority: authority,
      name: authority-name,
      jurisdiction: jurisdiction
    })
    
    (ok true)
  )
)

;; Register voter for specific election
(define-public (register-for-election (election-id (string-ascii 50)) (voter principal))
  (let (
    (authority tx-sender)
    (voter-data (unwrap! (map-get? voter-registry { voter: voter }) ERR-NOT-REGISTERED))
    (auth-data (unwrap! (map-get? verification-authorities { authority: authority }) ERR-NOT-AUTHORIZED))
  )
    ;; Verify authority is authorized
    (asserts! (get authorized auth-data) ERR-NOT-AUTHORIZED)
    
    ;; Verify voter is verified
    (asserts! (is-eq (get status voter-data) STATUS-VERIFIED) ERR-VERIFICATION-FAILED)
    
    ;; Register voter for election
    (map-set election-eligibility
      { election-id: election-id, voter: voter }
      {
        eligible: true,
        registration-date: stacks-block-height,
        verification-authority: authority
      }
    )
    
    (print {
      event: "election-registration",
      election-id: election-id,
      voter: voter,
      authority: authority
    })
    
    (ok true)
  )
)

;; Toggle registration status (admin only)
(define-public (toggle-registration (enabled bool))
  (begin
    (asserts! (is-eq tx-sender (var-get contract-admin)) ERR-NOT-AUTHORIZED)
    (var-set registration-enabled enabled)
    (ok enabled)
  )
)

;; read only functions

;; Check if voter is registered
(define-read-only (is-voter-registered (voter principal))
  (is-some (map-get? voter-registry { voter: voter }))
)

;; Get voter registration data
(define-read-only (get-voter-data (voter principal))
  (map-get? voter-registry { voter: voter })
)

;; Check if voter is verified
(define-read-only (is-voter-verified (voter principal))
  (match (map-get? voter-registry { voter: voter })
    voter-data (is-eq (get status voter-data) STATUS-VERIFIED)
    false
  )
)

;; Check election eligibility
(define-read-only (is-eligible-for-election (election-id (string-ascii 50)) (voter principal))
  (match (map-get? election-eligibility { election-id: election-id, voter: voter })
    eligibility-data (get eligible eligibility-data)
    false
  )
)

;; Get verification authority data
(define-read-only (get-authority-data (authority principal))
  (map-get? verification-authorities { authority: authority })
)

;; Check if authority is authorized
(define-read-only (is-authorized-authority (authority principal))
  (match (map-get? verification-authorities { authority: authority })
    auth-data (get authorized auth-data)
    false
  )
)

;; Get registration statistics
(define-read-only (get-registration-stats)
  {
    total-registered: (var-get total-registered),
    total-verified: (var-get total-verified),
    registration-enabled: (var-get registration-enabled),
    verification-fee: (var-get verification-fee)
  }
)

;; Get identity proof data
(define-read-only (get-identity-proof (proof-hash (buff 32)))
  (map-get? identity-proofs { proof-hash: proof-hash })
)

;; private functions

;; Validate identity hash format
(define-private (is-valid-identity-hash (hash (buff 32)))
  (and 
    (> (len hash) u0)
    (is-eq (len hash) u32)
  )
)

;; Check voter status
(define-private (get-voter-status (voter principal))
  (match (map-get? voter-registry { voter: voter })
    voter-data (get status voter-data)
    u999 ;; Not found status
  )
)
