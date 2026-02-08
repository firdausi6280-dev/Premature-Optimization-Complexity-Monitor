;; title: microservice-to-user-ratio
;; version: 1.0.0
;; summary: Monitors the relationship between deployed microservices and actual user count
;; description: Tracks microservice deployments and user metrics to alert on premature optimization

;; constants
;;
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-NOT-AUTHORIZED (err u100))
(define-constant ERR-PROJECT-NOT-FOUND (err u101))
(define-constant ERR-INVALID-METRICS (err u102))
(define-constant ERR-PROJECT-EXISTS (err u103))
(define-constant ERR-INVALID-THRESHOLD (err u104))

;; Alert level thresholds (microservices per 1000 users)
(define-constant THRESHOLD-GREEN u5)
(define-constant THRESHOLD-YELLOW u10)
(define-constant THRESHOLD-RED u10)

;; Minimum users required before alerts
(define-constant MIN-USERS-FOR-ALERT u10)

;; data vars
;;
(define-data-var total-projects uint u0)
(define-data-var global-alert-threshold uint u10)

;; data maps
;;

;; Project registration map
(define-map projects
  { project-id: (string-ascii 50) }
  {
    owner: principal,
    name: (string-ascii 100),
    created-at: uint,
    active: bool
  }
)

;; Current metrics map
(define-map project-metrics
  { project-id: (string-ascii 50) }
  {
    microservice-count: uint,
    user-count: uint,
    last-updated: uint
  }
)

;; Historical snapshots map
(define-map metric-history
  { project-id: (string-ascii 50), snapshot-id: uint }
  {
    microservice-count: uint,
    user-count: uint,
    ratio: uint,
    alert-level: (string-ascii 10),
    timestamp: uint
  }
)

;; Snapshot counter per project
(define-map project-snapshot-count
  { project-id: (string-ascii 50) }
  { count: uint }
)

;; Alert history
(define-map alert-log
  { project-id: (string-ascii 50), alert-id: uint }
  {
    alert-level: (string-ascii 10),
    ratio: uint,
    message: (string-ascii 200),
    timestamp: uint
  }
)

;; Alert counter per project
(define-map project-alert-count
  { project-id: (string-ascii 50) }
  { count: uint }
)

;; public functions
;;

;; Register a new project
(define-public (register-project (project-id (string-ascii 50)) (project-name (string-ascii 100)))
  (let
    (
      (existing-project (map-get? projects { project-id: project-id }))
    )
    (asserts! (is-none existing-project) ERR-PROJECT-EXISTS)
    (map-set projects
      { project-id: project-id }
      {
        owner: tx-sender,
        name: project-name,
        created-at: stacks-block-height,
        active: true
      }
    )
    (map-set project-metrics
      { project-id: project-id }
      {
        microservice-count: u0,
        user-count: u0,
        last-updated: stacks-block-height
      }
    )
    (map-set project-snapshot-count
      { project-id: project-id }
      { count: u0 }
    )
    (map-set project-alert-count
      { project-id: project-id }
      { count: u0 }
    )
    (var-set total-projects (+ (var-get total-projects) u1))
    (ok true)
  )
)

;; Update project metrics
(define-public (update-metrics (project-id (string-ascii 50)) (microservices uint) (users uint))
  (let
    (
      (project (unwrap! (map-get? projects { project-id: project-id }) ERR-PROJECT-NOT-FOUND))
      (is-owner (is-eq tx-sender (get owner project)))
    )
    (asserts! is-owner ERR-NOT-AUTHORIZED)
    (asserts! (get active project) ERR-NOT-AUTHORIZED)
    (asserts! (> microservices u0) ERR-INVALID-METRICS)
    (asserts! (> users u0) ERR-INVALID-METRICS)
    
    ;; Update current metrics
    (map-set project-metrics
      { project-id: project-id }
      {
        microservice-count: microservices,
        user-count: users,
        last-updated: stacks-block-height
      }
    )
    
    ;; Create snapshot
    (unwrap-panic (create-snapshot project-id microservices users))
    
    ;; Check and create alert if necessary
    (unwrap-panic (evaluate-and-alert project-id microservices users))
    
    (ok true)
  )
)

;; Deactivate a project
(define-public (deactivate-project (project-id (string-ascii 50)))
  (let
    (
      (project (unwrap! (map-get? projects { project-id: project-id }) ERR-PROJECT-NOT-FOUND))
      (is-owner (is-eq tx-sender (get owner project)))
    )
    (asserts! is-owner ERR-NOT-AUTHORIZED)
    (map-set projects
      { project-id: project-id }
      (merge project { active: false })
    )
    (ok true)
  )
)

;; Update global alert threshold (contract owner only)
(define-public (set-global-threshold (new-threshold uint))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (asserts! (> new-threshold u0) ERR-INVALID-THRESHOLD)
    (var-set global-alert-threshold new-threshold)
    (ok true)
  )
)

;; read only functions
;;

;; Get project information
(define-read-only (get-project (project-id (string-ascii 50)))
  (ok (map-get? projects { project-id: project-id }))
)

;; Get current metrics for a project
(define-read-only (get-metrics (project-id (string-ascii 50)))
  (ok (map-get? project-metrics { project-id: project-id }))
)

;; Calculate current ratio (microservices per 1000 users)
(define-read-only (calculate-ratio (project-id (string-ascii 50)))
  (let
    (
      (metrics (unwrap! (map-get? project-metrics { project-id: project-id }) ERR-PROJECT-NOT-FOUND))
      (microservices (get microservice-count metrics))
      (users (get user-count metrics))
    )
    (if (is-eq users u0)
      (ok u0)
      (ok (/ (* microservices u1000) users))
    )
  )
)

;; Get alert level based on ratio
(define-read-only (get-alert-level (ratio uint))
  (if (< ratio THRESHOLD-GREEN)
    (ok "green")
    (if (< ratio THRESHOLD-YELLOW)
      (ok "yellow")
      (ok "red")
    )
  )
)

;; Get snapshot history
(define-read-only (get-snapshot (project-id (string-ascii 50)) (snapshot-id uint))
  (ok (map-get? metric-history { project-id: project-id, snapshot-id: snapshot-id }))
)

;; Get total snapshots for project
(define-read-only (get-snapshot-count (project-id (string-ascii 50)))
  (ok (default-to { count: u0 } (map-get? project-snapshot-count { project-id: project-id })))
)

;; Get alert from history
(define-read-only (get-alert (project-id (string-ascii 50)) (alert-id uint))
  (ok (map-get? alert-log { project-id: project-id, alert-id: alert-id }))
)

;; Get total alerts for project
(define-read-only (get-alert-count (project-id (string-ascii 50)))
  (ok (default-to { count: u0 } (map-get? project-alert-count { project-id: project-id })))
)

;; Get total registered projects
(define-read-only (get-total-projects)
  (ok (var-get total-projects))
)

;; Get global threshold
(define-read-only (get-global-threshold)
  (ok (var-get global-alert-threshold))
)

;; private functions
;;

;; Create a metric snapshot
(define-private (create-snapshot (project-id (string-ascii 50)) (microservices uint) (users uint))
  (let
    (
      (snapshot-data (unwrap-panic (map-get? project-snapshot-count { project-id: project-id })))
      (current-count (get count snapshot-data))
      (new-count (+ current-count u1))
      (ratio (if (is-eq users u0) u0 (/ (* microservices u1000) users)))
      (level (unwrap-panic (get-alert-level ratio)))
    )
    (map-set metric-history
      { project-id: project-id, snapshot-id: new-count }
      {
        microservice-count: microservices,
        user-count: users,
        ratio: ratio,
        alert-level: level,
        timestamp: stacks-block-height
      }
    )
    (map-set project-snapshot-count
      { project-id: project-id }
      { count: new-count }
    )
    (ok true)
  )
)

;; Evaluate metrics and create alert if needed
(define-private (evaluate-and-alert (project-id (string-ascii 50)) (microservices uint) (users uint))
  (let
    (
      (ratio (if (is-eq users u0) u0 (/ (* microservices u1000) users)))
      (level (unwrap-panic (get-alert-level ratio)))
      (threshold (var-get global-alert-threshold))
    )
    ;; Only create alert if users meet minimum and ratio exceeds threshold
    (if (and (>= users MIN-USERS-FOR-ALERT) (>= ratio threshold))
      (let
        (
          (alert-data (unwrap-panic (map-get? project-alert-count { project-id: project-id })))
          (current-count (get count alert-data))
          (new-count (+ current-count u1))
          (message "Premature optimization detected: microservice count exceeds user base")
        )
        (map-set alert-log
          { project-id: project-id, alert-id: new-count }
          {
            alert-level: level,
            ratio: ratio,
            message: message,
            timestamp: stacks-block-height
          }
        )
        (map-set project-alert-count
          { project-id: project-id }
          { count: new-count }
        )
        (ok true)
      )
      (ok false)
    )
  )
)