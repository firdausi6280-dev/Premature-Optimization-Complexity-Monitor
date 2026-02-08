;; title: caching-layer-overkill-detector
;; version: 1.0.0
;; summary: Detects over-engineered caching solutions relative to actual traffic
;; description: Tracks caching infrastructure and traffic metrics to identify overkill patterns

;; constants
;;
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-NOT-AUTHORIZED (err u200))
(define-constant ERR-APP-NOT-FOUND (err u201))
(define-constant ERR-INVALID-TRAFFIC (err u202))
(define-constant ERR-APP-EXISTS (err u203))
(define-constant ERR-INVALID-CACHE-LAYER (err u204))
(define-constant ERR-MAX-LAYERS-REACHED (err u205))

;; Traffic thresholds (requests per day)
(define-constant TRAFFIC-LOW u1000)
(define-constant TRAFFIC-MEDIUM u10000)
(define-constant TRAFFIC-HIGH u100000)

;; Recommended cache layers per traffic level
(define-constant LAYERS-LOW u1)
(define-constant LAYERS-MEDIUM u2)
(define-constant LAYERS-HIGH u3)

;; Maximum cache layers allowed
(define-constant MAX-CACHE-LAYERS u10)

;; data vars
;;
(define-data-var total-applications uint u0)
(define-data-var total-overkill-alerts uint u0)

;; data maps
;;

;; Application registration
(define-map applications
  { app-id: (string-ascii 50) }
  {
    owner: principal,
    name: (string-ascii 100),
    created-at: uint,
    active: bool
  }
)

;; Cache layer configuration
(define-map cache-stacks
  { app-id: (string-ascii 50) }
  {
    layer-count: uint,
    last-updated: uint
  }
)

;; Individual cache layers
(define-map cache-layers
  { app-id: (string-ascii 50), layer-id: uint }
  {
    layer-type: (string-ascii 50),
    enabled: bool,
    added-at: uint
  }
)

;; Traffic metrics
(define-map traffic-stats
  { app-id: (string-ascii 50) }
  {
    requests-per-day: uint,
    page-views-per-week: uint,
    last-updated: uint
  }
)

;; Traffic history snapshots
(define-map traffic-history
  { app-id: (string-ascii 50), snapshot-id: uint }
  {
    requests-per-day: uint,
    page-views-per-week: uint,
    cache-layer-count: uint,
    overkill-score: uint,
    timestamp: uint
  }
)

;; Snapshot counter
(define-map app-snapshot-count
  { app-id: (string-ascii 50) }
  { count: uint }
)

;; Evaluation results
(define-map evaluations
  { app-id: (string-ascii 50), eval-id: uint }
  {
    is-overkill: bool,
    recommended-layers: uint,
    actual-layers: uint,
    traffic-level: (string-ascii 20),
    message: (string-ascii 200),
    timestamp: uint
  }
)

;; Evaluation counter
(define-map app-eval-count
  { app-id: (string-ascii 50) }
  { count: uint }
)

;; public functions
;;

;; Register a new application
(define-public (register-application (app-id (string-ascii 50)) (app-name (string-ascii 100)))
  (let
    (
      (existing-app (map-get? applications { app-id: app-id }))
    )
    (asserts! (is-none existing-app) ERR-APP-EXISTS)
    (map-set applications
      { app-id: app-id }
      {
        owner: tx-sender,
        name: app-name,
        created-at: stacks-block-height,
        active: true
      }
    )
    (map-set cache-stacks
      { app-id: app-id }
      {
        layer-count: u0,
        last-updated: stacks-block-height
      }
    )
    (map-set traffic-stats
      { app-id: app-id }
      {
        requests-per-day: u0,
        page-views-per-week: u0,
        last-updated: stacks-block-height
      }
    )
    (map-set app-snapshot-count
      { app-id: app-id }
      { count: u0 }
    )
    (map-set app-eval-count
      { app-id: app-id }
      { count: u0 }
    )
    (var-set total-applications (+ (var-get total-applications) u1))
    (ok true)
  )
)

;; Add a cache layer to application
(define-public (add-cache-layer (app-id (string-ascii 50)) (layer-type (string-ascii 50)))
  (let
    (
      (app (unwrap! (map-get? applications { app-id: app-id }) ERR-APP-NOT-FOUND))
      (is-owner (is-eq tx-sender (get owner app)))
      (stack (unwrap! (map-get? cache-stacks { app-id: app-id }) ERR-APP-NOT-FOUND))
      (current-count (get layer-count stack))
      (new-count (+ current-count u1))
    )
    (asserts! is-owner ERR-NOT-AUTHORIZED)
    (asserts! (get active app) ERR-NOT-AUTHORIZED)
    (asserts! (< current-count MAX-CACHE-LAYERS) ERR-MAX-LAYERS-REACHED)
    
    (map-set cache-layers
      { app-id: app-id, layer-id: new-count }
      {
        layer-type: layer-type,
        enabled: true,
        added-at: stacks-block-height
      }
    )
    
    (map-set cache-stacks
      { app-id: app-id }
      {
        layer-count: new-count,
        last-updated: stacks-block-height
      }
    )
    (ok true)
  )
)

;; Remove a cache layer
(define-public (remove-cache-layer (app-id (string-ascii 50)) (layer-id uint))
  (let
    (
      (app (unwrap! (map-get? applications { app-id: app-id }) ERR-APP-NOT-FOUND))
      (is-owner (is-eq tx-sender (get owner app)))
      (layer (unwrap! (map-get? cache-layers { app-id: app-id, layer-id: layer-id }) ERR-INVALID-CACHE-LAYER))
    )
    (asserts! is-owner ERR-NOT-AUTHORIZED)
    (map-set cache-layers
      { app-id: app-id, layer-id: layer-id }
      (merge layer { enabled: false })
    )
    (ok true)
  )
)

;; Update traffic metrics
(define-public (update-traffic (app-id (string-ascii 50)) (requests-per-day uint) (page-views-per-week uint))
  (let
    (
      (app (unwrap! (map-get? applications { app-id: app-id }) ERR-APP-NOT-FOUND))
      (is-owner (is-eq tx-sender (get owner app)))
    )
    (asserts! is-owner ERR-NOT-AUTHORIZED)
    (asserts! (get active app) ERR-NOT-AUTHORIZED)
    (asserts! (> requests-per-day u0) ERR-INVALID-TRAFFIC)
    
    (map-set traffic-stats
      { app-id: app-id }
      {
        requests-per-day: requests-per-day,
        page-views-per-week: page-views-per-week,
        last-updated: stacks-block-height
      }
    )
    
    ;; Create traffic snapshot
    (unwrap-panic (create-traffic-snapshot app-id requests-per-day page-views-per-week))
    
    (ok true)
  )
)

;; Evaluate cache stack and generate report
(define-public (evaluate-stack (app-id (string-ascii 50)))
  (let
    (
      (app (unwrap! (map-get? applications { app-id: app-id }) ERR-APP-NOT-FOUND))
      (is-owner (is-eq tx-sender (get owner app)))
      (traffic (unwrap! (map-get? traffic-stats { app-id: app-id }) ERR-APP-NOT-FOUND))
      (stack (unwrap! (map-get? cache-stacks { app-id: app-id }) ERR-APP-NOT-FOUND))
      (requests (get requests-per-day traffic))
      (actual-layers (get layer-count stack))
      (evaluation (evaluate-configuration requests actual-layers))
      (eval-data (unwrap-panic (map-get? app-eval-count { app-id: app-id })))
      (current-count (get count eval-data))
      (new-count (+ current-count u1))
    )
    (asserts! is-owner ERR-NOT-AUTHORIZED)
    
    ;; Store evaluation result
    (map-set evaluations
      { app-id: app-id, eval-id: new-count }
      evaluation
    )
    
    (map-set app-eval-count
      { app-id: app-id }
      { count: new-count }
    )
    
    ;; Update global overkill counter if detected
    (if (get is-overkill evaluation)
      (var-set total-overkill-alerts (+ (var-get total-overkill-alerts) u1))
      true
    )
    
    (ok evaluation)
  )
)

;; Deactivate application
(define-public (deactivate-application (app-id (string-ascii 50)))
  (let
    (
      (app (unwrap! (map-get? applications { app-id: app-id }) ERR-APP-NOT-FOUND))
      (is-owner (is-eq tx-sender (get owner app)))
    )
    (asserts! is-owner ERR-NOT-AUTHORIZED)
    (map-set applications
      { app-id: app-id }
      (merge app { active: false })
    )
    (ok true)
  )
)

;; read only functions
;;

;; Get application info
(define-read-only (get-application (app-id (string-ascii 50)))
  (ok (map-get? applications { app-id: app-id }))
)

;; Get cache stack info
(define-read-only (get-cache-stack (app-id (string-ascii 50)))
  (ok (map-get? cache-stacks { app-id: app-id }))
)

;; Get specific cache layer
(define-read-only (get-cache-layer (app-id (string-ascii 50)) (layer-id uint))
  (ok (map-get? cache-layers { app-id: app-id, layer-id: layer-id }))
)

;; Get traffic stats
(define-read-only (get-traffic-stats (app-id (string-ascii 50)))
  (ok (map-get? traffic-stats { app-id: app-id }))
)

;; Get traffic snapshot
(define-read-only (get-traffic-snapshot (app-id (string-ascii 50)) (snapshot-id uint))
  (ok (map-get? traffic-history { app-id: app-id, snapshot-id: snapshot-id }))
)

;; Get snapshot count
(define-read-only (get-snapshot-count (app-id (string-ascii 50)))
  (ok (default-to { count: u0 } (map-get? app-snapshot-count { app-id: app-id })))
)

;; Get evaluation result
(define-read-only (get-evaluation (app-id (string-ascii 50)) (eval-id uint))
  (ok (map-get? evaluations { app-id: app-id, eval-id: eval-id }))
)

;; Get evaluation count
(define-read-only (get-evaluation-count (app-id (string-ascii 50)))
  (ok (default-to { count: u0 } (map-get? app-eval-count { app-id: app-id })))
)

;; Get total applications
(define-read-only (get-total-applications)
  (ok (var-get total-applications))
)

;; Get total overkill alerts
(define-read-only (get-total-overkill-alerts)
  (ok (var-get total-overkill-alerts))
)

;; Calculate recommended layers based on traffic
(define-read-only (get-recommended-layers (requests-per-day uint))
  (if (< requests-per-day TRAFFIC-LOW)
    (ok LAYERS-LOW)
    (if (< requests-per-day TRAFFIC-MEDIUM)
      (ok LAYERS-MEDIUM)
      (if (< requests-per-day TRAFFIC-HIGH)
        (ok LAYERS-HIGH)
        (ok (+ LAYERS-HIGH u1))
      )
    )
  )
)

;; Get traffic level classification
(define-read-only (classify-traffic (requests-per-day uint))
  (if (< requests-per-day TRAFFIC-LOW)
    (ok "low")
    (if (< requests-per-day TRAFFIC-MEDIUM)
      (ok "medium")
      (if (< requests-per-day TRAFFIC-HIGH)
        (ok "high")
        (ok "very-high")
      )
    )
  )
)

;; private functions
;;

;; Create traffic snapshot
(define-private (create-traffic-snapshot (app-id (string-ascii 50)) (requests uint) (page-views uint))
  (let
    (
      (snapshot-data (unwrap-panic (map-get? app-snapshot-count { app-id: app-id })))
      (current-count (get count snapshot-data))
      (new-count (+ current-count u1))
      (stack (unwrap-panic (map-get? cache-stacks { app-id: app-id })))
      (layer-count (get layer-count stack))
      (recommended (unwrap-panic (get-recommended-layers requests)))
      (overkill-score (if (> layer-count recommended) (- layer-count recommended) u0))
    )
    (map-set traffic-history
      { app-id: app-id, snapshot-id: new-count }
      {
        requests-per-day: requests,
        page-views-per-week: page-views,
        cache-layer-count: layer-count,
        overkill-score: overkill-score,
        timestamp: stacks-block-height
      }
    )
    (map-set app-snapshot-count
      { app-id: app-id }
      { count: new-count }
    )
    (ok true)
  )
)

;; Evaluate cache configuration
(define-private (evaluate-configuration (requests uint) (actual-layers uint))
  (let
    (
      (recommended (unwrap-panic (get-recommended-layers requests)))
      (traffic-level (unwrap-panic (classify-traffic requests)))
      (is-overkill (> actual-layers (+ recommended u1)))
      (message (if is-overkill
        "Caching overkill detected: too many layers for current traffic"
        "Cache configuration appropriate for traffic level"
      ))
    )
    {
      is-overkill: is-overkill,
      recommended-layers: recommended,
      actual-layers: actual-layers,
      traffic-level: traffic-level,
      message: message,
      timestamp: stacks-block-height
    }
  )
)