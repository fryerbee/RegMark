;; RegMark - Compliance Officer Effectiveness Profiling
;; Tracks enforcement accuracy, policy update cadence, and regulatory alignment
;; for compliance officers on the Stacks blockchain.

;; ============================================================
;; CONSTANTS
;; ============================================================

(define-constant CONTRACT-OWNER tx-sender)

(define-constant ERR-NOT-AUTHORIZED        (err u100))
(define-constant ERR-OFFICER-NOT-FOUND     (err u101))
(define-constant ERR-OFFICER-EXISTS        (err u102))
(define-constant ERR-INVALID-SCORE        (err u103))
(define-constant ERR-INVALID-PARAMS       (err u104))
(define-constant ERR-RECORD-NOT-FOUND     (err u105))
(define-constant ERR-ALREADY-REVIEWED     (err u106))
(define-constant ERR-INVALID-STATUS       (err u107))
(define-constant ERR-NOT-ACTIVE           (err u108))

;; Score bounds (0-100)
(define-constant MAX-SCORE u100)
(define-constant MIN-SCORE u0)

;; Officer status codes
(define-constant STATUS-ACTIVE   u1)
(define-constant STATUS-INACTIVE u2)
(define-constant STATUS-SUSPENDED u3)

;; Enforcement outcome codes
(define-constant OUTCOME-CORRECT   u1)  ;; enforcement action was correct
(define-constant OUTCOME-INCORRECT u2)  ;; enforcement action was incorrect / overturned
(define-constant OUTCOME-PENDING   u3)  ;; outcome not yet determined

;; Policy alignment levels
(define-constant ALIGNMENT-HIGH   u1)
(define-constant ALIGNMENT-MEDIUM u2)
(define-constant ALIGNMENT-LOW    u3)

;; ============================================================
;; DATA MAPS AND VARS
;; ============================================================

;; Global counters
(define-data-var next-officer-id     uint u1)
(define-data-var next-enforcement-id uint u1)
(define-data-var next-policy-id      uint u1)
(define-data-var total-officers      uint u0)

;; Authorized auditors who can submit reviews
(define-map authorized-auditors principal bool)

;; Core officer profile
(define-map officer-profiles
  { officer-id: uint }
  {
    address:               principal,
    name:                  (string-ascii 64),
    department:            (string-ascii 64),
    registered-at:         uint,           ;; stacks-block-height at registration
    status:                uint,           ;; STATUS-ACTIVE | STATUS-INACTIVE | STATUS-SUSPENDED
    total-enforcements:    uint,
    correct-enforcements:  uint,
    incorrect-enforcements: uint,
    pending-enforcements:  uint,
    total-policies-updated: uint,
    last-policy-update:    uint,           ;; stacks-block-height of last policy update
    alignment-score:       uint,           ;; 0-100 composite regulatory alignment score
    overall-score:         uint            ;; 0-100 composite effectiveness score
  }
)

;; Reverse lookup: principal -> officer-id
(define-map principal-to-officer principal uint)

;; Enforcement action records
(define-map enforcement-records
  { enforcement-id: uint }
  {
    officer-id:   uint,
    case-ref:     (string-ascii 64),    ;; external case reference
    description:  (string-ascii 256),
    submitted-at: uint,                 ;; stacks-block-height
    reviewed-at:  uint,                 ;; stacks-block-height (0 = not yet reviewed)
    outcome:      uint,                 ;; OUTCOME-CORRECT | OUTCOME-INCORRECT | OUTCOME-PENDING
    reviewer:     (optional principal),
    notes:        (string-ascii 256)
  }
)

;; Policy update records
(define-map policy-records
  { policy-id: uint }
  {
    officer-id:  uint,
    policy-ref:  (string-ascii 64),
    summary:     (string-ascii 256),
    updated-at:  uint,                  ;; stacks-block-height
    alignment:   uint                   ;; ALIGNMENT-HIGH | ALIGNMENT-MEDIUM | ALIGNMENT-LOW
  }
)

;; Per-officer list of enforcement IDs (indexed by submission order)
(define-map officer-enforcement-index
  { officer-id: uint, index: uint }
  { enforcement-id: uint }
)

;; Per-officer list of policy IDs (indexed by submission order)
(define-map officer-policy-index
  { officer-id: uint, index: uint }
  { policy-id: uint }
)

;; ============================================================
;; PRIVATE HELPERS
;; ============================================================

(define-private (is-owner)
  (is-eq tx-sender CONTRACT-OWNER)
)

(define-private (is-auditor)
  (default-to false (map-get? authorized-auditors tx-sender))
)

(define-private (is-owner-or-auditor)
  (or (is-owner) (is-auditor))
)

(define-private (valid-score (score uint))
  (and (>= score MIN-SCORE) (<= score MAX-SCORE))
)

;; Convert alignment level to a numeric score component (0-100)
(define-private (alignment-level-to-score (level uint))
  (if (is-eq level ALIGNMENT-HIGH)
    u100
    (if (is-eq level ALIGNMENT-MEDIUM)
      u60
      u20))  ;; ALIGNMENT-LOW
)

;; Compute a weighted overall effectiveness score from component metrics.
;; Weight breakdown:
;;   - Enforcement accuracy  : 50%
;;   - Regulatory alignment  : 30%
;;   - Remaining cadence gap : 20% (flat bonus once any policies are recorded)
(define-private (compute-overall-score
    (correct            uint)
    (total-enforcements uint)
    (alignment          uint)
    (total-policies     uint))
  (let (
    (accuracy-score
      (if (> total-enforcements u0)
        (/ (* correct u100) total-enforcements)
        u0))
    (cadence-bonus
      (if (> total-policies u0) u20 u0))
    (weighted-accuracy  (/ (* accuracy-score u50) u100))
    (weighted-alignment (/ (* alignment u30) u100))
  )
    (+ weighted-accuracy (+ weighted-alignment cadence-bonus))
  )
)

;; Recompute and persist the overall-score for an officer.
(define-private (refresh-officer-score (officer-id uint))
  (match (map-get? officer-profiles { officer-id: officer-id })
    profile
      (let (
        (correct  (get correct-enforcements  profile))
        (total    (get total-enforcements    profile))
        (align    (get alignment-score       profile))
        (policies (get total-policies-updated profile))
        (new-overall (compute-overall-score correct total align policies))
      )
        (map-set officer-profiles
          { officer-id: officer-id }
          (merge profile { overall-score: new-overall }))
        true
      )
    false
  )
)

;; ============================================================
;; ADMIN FUNCTIONS
;; ============================================================

;; Grant or revoke auditor privileges
(define-public (set-auditor (auditor principal) (enabled bool))
  (begin
    (asserts! (is-owner) ERR-NOT-AUTHORIZED)
    (map-set authorized-auditors auditor enabled)
    (ok true)
  )
)

;; ============================================================
;; OFFICER REGISTRATION
;; ============================================================

;; Register a new compliance officer profile
(define-public (register-officer
    (address    principal)
    (name       (string-ascii 64))
    (department (string-ascii 64)))
  (begin
    (asserts! (is-owner-or-auditor) ERR-NOT-AUTHORIZED)
    (asserts! (is-none (map-get? principal-to-officer address)) ERR-OFFICER-EXISTS)
    (asserts! (> (len name) u0)       ERR-INVALID-PARAMS)
    (asserts! (> (len department) u0) ERR-INVALID-PARAMS)
    (let (
      (officer-id (var-get next-officer-id))
    )
      (map-set officer-profiles
        { officer-id: officer-id }
        {
          address:               address,
          name:                  name,
          department:            department,
          registered-at:         stacks-block-height,
          status:                STATUS-ACTIVE,
          total-enforcements:    u0,
          correct-enforcements:  u0,
          incorrect-enforcements: u0,
          pending-enforcements:  u0,
          total-policies-updated: u0,
          last-policy-update:    u0,
          alignment-score:       u0,
          overall-score:         u0
        }
      )
      (map-set principal-to-officer address officer-id)
      (var-set next-officer-id (+ officer-id u1))
      (var-set total-officers  (+ (var-get total-officers) u1))
      (ok officer-id)
    )
  )
)

;; Update officer status (active / inactive / suspended)
(define-public (set-officer-status (officer-id uint) (new-status uint))
  (begin
    (asserts! (is-owner-or-auditor) ERR-NOT-AUTHORIZED)
    (asserts!
      (or (is-eq new-status STATUS-ACTIVE)
          (is-eq new-status STATUS-INACTIVE)
          (is-eq new-status STATUS-SUSPENDED))
      ERR-INVALID-STATUS)
    (match (map-get? officer-profiles { officer-id: officer-id })
      profile
        (begin
          (map-set officer-profiles
            { officer-id: officer-id }
            (merge profile { status: new-status }))
          (ok true)
        )
      ERR-OFFICER-NOT-FOUND
    )
  )
)

;; ============================================================
;; ENFORCEMENT TRACKING
;; ============================================================

;; Submit a new enforcement action attributed to an officer
(define-public (submit-enforcement
    (officer-id  uint)
    (case-ref    (string-ascii 64))
    (description (string-ascii 256)))
  (begin
    (asserts! (is-owner-or-auditor) ERR-NOT-AUTHORIZED)
    (asserts! (> (len case-ref) u0)    ERR-INVALID-PARAMS)
    (asserts! (> (len description) u0) ERR-INVALID-PARAMS)
    (match (map-get? officer-profiles { officer-id: officer-id })
      profile
        (begin
          (asserts! (is-eq (get status profile) STATUS-ACTIVE) ERR-NOT-ACTIVE)
          (let (
            (enf-id (var-get next-enforcement-id))
            (idx    (get total-enforcements profile))
          )
            (map-set enforcement-records
              { enforcement-id: enf-id }
              {
                officer-id:   officer-id,
                case-ref:     case-ref,
                description:  description,
                submitted-at: stacks-block-height,
                reviewed-at:  u0,
                outcome:      OUTCOME-PENDING,
                reviewer:     none,
                notes:        ""
              }
            )
            (map-set officer-enforcement-index
              { officer-id: officer-id, index: idx }
              { enforcement-id: enf-id }
            )
            (map-set officer-profiles
              { officer-id: officer-id }
              (merge profile {
                total-enforcements:   (+ (get total-enforcements profile) u1),
                pending-enforcements: (+ (get pending-enforcements profile) u1)
              })
            )
            (var-set next-enforcement-id (+ enf-id u1))
            (ok enf-id)
          )
        )
      ERR-OFFICER-NOT-FOUND
    )
  )
)

;; Review a pending enforcement action and record the outcome
(define-public (review-enforcement
    (enforcement-id uint)
    (outcome        uint)
    (notes          (string-ascii 256)))
  (begin
    (asserts! (is-owner-or-auditor) ERR-NOT-AUTHORIZED)
    (asserts!
      (or (is-eq outcome OUTCOME-CORRECT) (is-eq outcome OUTCOME-INCORRECT))
      ERR-INVALID-PARAMS)
    (match (map-get? enforcement-records { enforcement-id: enforcement-id })
      record
        (begin
          (asserts! (is-eq (get outcome record) OUTCOME-PENDING) ERR-ALREADY-REVIEWED)
          (let (
            (officer-id (get officer-id record))
          )
            (match (map-get? officer-profiles { officer-id: officer-id })
              profile
                (let (
                  (new-correct
                    (if (is-eq outcome OUTCOME-CORRECT)
                      (+ (get correct-enforcements profile) u1)
                      (get correct-enforcements profile)))
                  (new-incorrect
                    (if (is-eq outcome OUTCOME-INCORRECT)
                      (+ (get incorrect-enforcements profile) u1)
                      (get incorrect-enforcements profile)))
                  (new-pending (- (get pending-enforcements profile) u1))
                )
                  (map-set enforcement-records
                    { enforcement-id: enforcement-id }
                    (merge record {
                      outcome:     outcome,
                      reviewed-at: stacks-block-height,
                      reviewer:    (some tx-sender),
                      notes:       notes
                    })
                  )
                  (map-set officer-profiles
                    { officer-id: officer-id }
                    (merge profile {
                      correct-enforcements:   new-correct,
                      incorrect-enforcements: new-incorrect,
                      pending-enforcements:   new-pending
                    })
                  )
                  (refresh-officer-score officer-id)
                  (ok true)
                )
              ERR-OFFICER-NOT-FOUND
            )
          )
        )
      ERR-RECORD-NOT-FOUND
    )
  )
)

;; ============================================================
;; POLICY UPDATE TRACKING
;; ============================================================

;; Record a regulatory policy update made by an officer
(define-public (record-policy-update
    (officer-id uint)
    (policy-ref (string-ascii 64))
    (summary    (string-ascii 256))
    (alignment  uint))
  (begin
    (asserts! (is-owner-or-auditor) ERR-NOT-AUTHORIZED)
    (asserts! (> (len policy-ref) u0) ERR-INVALID-PARAMS)
    (asserts! (> (len summary) u0)    ERR-INVALID-PARAMS)
    (asserts!
      (or (is-eq alignment ALIGNMENT-HIGH)
          (is-eq alignment ALIGNMENT-MEDIUM)
          (is-eq alignment ALIGNMENT-LOW))
      ERR-INVALID-PARAMS)
    (match (map-get? officer-profiles { officer-id: officer-id })
      profile
        (begin
          (asserts! (is-eq (get status profile) STATUS-ACTIVE) ERR-NOT-ACTIVE)
          (let (
            (pol-id       (var-get next-policy-id))
            (pol-idx      (get total-policies-updated profile))
            (align-score  (alignment-level-to-score alignment))
            (old-align    (get alignment-score profile))
            (old-count    (get total-policies-updated profile))
            ;; Running average: new-avg = ((old-avg * count) + new-score) / (count + 1)
            (new-align
              (if (is-eq old-count u0)
                align-score
                (/ (+ (* old-align old-count) align-score) (+ old-count u1))))
          )
            (map-set policy-records
              { policy-id: pol-id }
              {
                officer-id: officer-id,
                policy-ref: policy-ref,
                summary:    summary,
                updated-at: stacks-block-height,
                alignment:  alignment
              }
            )
            (map-set officer-policy-index
              { officer-id: officer-id, index: pol-idx }
              { policy-id: pol-id }
            )
            (map-set officer-profiles
              { officer-id: officer-id }
              (merge profile {
                total-policies-updated: (+ old-count u1),
                last-policy-update:     stacks-block-height,
                alignment-score:        new-align
              })
            )
            (var-set next-policy-id (+ pol-id u1))
            (refresh-officer-score officer-id)
            (ok pol-id)
          )
        )
      ERR-OFFICER-NOT-FOUND
    )
  )
)

;; ============================================================
;; SCORE OVERRIDE (manual audit correction)
;; ============================================================

;; Allow owner to directly set the alignment score for an officer
(define-public (set-alignment-score (officer-id uint) (score uint))
  (begin
    (asserts! (is-owner) ERR-NOT-AUTHORIZED)
    (asserts! (valid-score score) ERR-INVALID-SCORE)
    (match (map-get? officer-profiles { officer-id: officer-id })
      profile
        (begin
          (map-set officer-profiles
            { officer-id: officer-id }
            (merge profile { alignment-score: score }))
          (refresh-officer-score officer-id)
          (ok true)
        )
      ERR-OFFICER-NOT-FOUND
    )
  )
)

;; ============================================================
;; READ-ONLY FUNCTIONS
;; ============================================================

;; Get the full profile for a compliance officer
(define-read-only (get-officer-profile (officer-id uint))
  (match (map-get? officer-profiles { officer-id: officer-id })
    profile (ok profile)
    ERR-OFFICER-NOT-FOUND
  )
)

;; Look up officer ID by principal address
(define-read-only (get-officer-id (address principal))
  (match (map-get? principal-to-officer address)
    officer-id (ok officer-id)
    ERR-OFFICER-NOT-FOUND
  )
)

;; Get enforcement accuracy for an officer as a percentage (0-100)
(define-read-only (get-enforcement-accuracy (officer-id uint))
  (match (map-get? officer-profiles { officer-id: officer-id })
    profile
      (let (
        (total   (get total-enforcements   profile))
        (correct (get correct-enforcements profile))
      )
        (ok
          (if (> total u0)
            (/ (* correct u100) total)
            u0))
      )
    ERR-OFFICER-NOT-FOUND
  )
)

;; Get the composite overall effectiveness score for an officer
(define-read-only (get-overall-score (officer-id uint))
  (match (map-get? officer-profiles { officer-id: officer-id })
    profile (ok (get overall-score profile))
    ERR-OFFICER-NOT-FOUND
  )
)

;; Get the regulatory alignment score for an officer
(define-read-only (get-alignment-score (officer-id uint))
  (match (map-get? officer-profiles { officer-id: officer-id })
    profile (ok (get alignment-score profile))
    ERR-OFFICER-NOT-FOUND
  )
)

;; Get a specific enforcement record by ID
(define-read-only (get-enforcement-record (enforcement-id uint))
  (match (map-get? enforcement-records { enforcement-id: enforcement-id })
    record (ok record)
    ERR-RECORD-NOT-FOUND
  )
)

;; Get a specific policy record by ID
(define-read-only (get-policy-record (policy-id uint))
  (match (map-get? policy-records { policy-id: policy-id })
    record (ok record)
    ERR-RECORD-NOT-FOUND
  )
)

;; Get the enforcement ID at a given index for an officer
(define-read-only (get-officer-enforcement-at (officer-id uint) (index uint))
  (match (map-get? officer-enforcement-index { officer-id: officer-id, index: index })
    entry (ok (get enforcement-id entry))
    ERR-RECORD-NOT-FOUND
  )
)

;; Get the policy ID at a given index for an officer
(define-read-only (get-officer-policy-at (officer-id uint) (index uint))
  (match (map-get? officer-policy-index { officer-id: officer-id, index: index })
    entry (ok (get policy-id entry))
    ERR-RECORD-NOT-FOUND
  )
)

;; Get total number of registered officers
(define-read-only (get-total-officers)
  (ok (var-get total-officers))
)

;; Get the number of blocks elapsed since an officer last submitted a policy update.
;; Returns u0 if no policy update has been recorded yet.
(define-read-only (get-blocks-since-last-policy-update (officer-id uint))
  (match (map-get? officer-profiles { officer-id: officer-id })
    profile
      (let (
        (last (get last-policy-update profile))
      )
        (ok
          (if (is-eq last u0)
            u0
            (- stacks-block-height last)))
      )
    ERR-OFFICER-NOT-FOUND
  )
)

;; Check whether a given principal is an authorized auditor
(define-read-only (is-authorized-auditor (address principal))
  (ok (default-to false (map-get? authorized-auditors address)))
)

;; Get a full scorecard summary for an officer
(define-read-only (get-scorecard (officer-id uint))
  (match (map-get? officer-profiles { officer-id: officer-id })
    profile
      (let (
        (total   (get total-enforcements   profile))
        (correct (get correct-enforcements profile))
        (accuracy
          (if (> total u0)
            (/ (* correct u100) total)
            u0))
      )
        (ok {
          officer-id:             officer-id,
          name:                   (get name profile),
          department:             (get department profile),
          status:                 (get status profile),
          enforcement-accuracy:   accuracy,
          total-enforcements:     total,
          correct-enforcements:   correct,
          incorrect-enforcements: (get incorrect-enforcements profile),
          pending-enforcements:   (get pending-enforcements profile),
          total-policies-updated: (get total-policies-updated profile),
          alignment-score:        (get alignment-score profile),
          overall-score:          (get overall-score profile),
          last-policy-update:     (get last-policy-update profile),
          registered-at:          (get registered-at profile)
        })
      )
    ERR-OFFICER-NOT-FOUND
  )
)
