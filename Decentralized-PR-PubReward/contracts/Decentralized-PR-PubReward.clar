;; Decentralized Peer Review & Publication Rewards Smart Contract
;; This contract manages manuscript submissions, peer reviews, and reward distribution

;; Error constants
(define-constant ERR-NOT-AUTHORIZED (err u100))
(define-constant ERR-MANUSCRIPT-NOT-FOUND (err u101))
(define-constant ERR-ALREADY-REVIEWED (err u102))
(define-constant ERR-INSUFFICIENT-REVIEWS (err u103))
(define-constant ERR-ALREADY-PUBLISHED (err u104))
(define-constant ERR-INVALID-SCORE (err u105))
(define-constant ERR-NOT-REVIEWER (err u106))
(define-constant ERR-MANUSCRIPT-NOT-PUBLISHED (err u107))
(define-constant ERR-INSUFFICIENT-FUNDS (err u108))
(define-constant ERR-INVALID-TIMESTAMP (err u109))

;; Contract owner
(define-constant CONTRACT-OWNER tx-sender)

;; Manuscript statuses
(define-constant STATUS-SUBMITTED u1)
(define-constant STATUS-UNDER-REVIEW u2)
(define-constant STATUS-PUBLISHED u3)
(define-constant STATUS-REJECTED u4)

;; Reward amounts (in micro-STX)
(define-constant REVIEWER-REWARD u1000000) ;; 1 STX
(define-constant AUTHOR-REWARD u5000000)   ;; 5 STX
(define-constant PUBLICATION-REWARD u2000000) ;; 2 STX

;; Minimum reviews required for publication decision
(define-constant MIN-REVIEWS-REQUIRED u3)

;; Data structures
(define-map manuscripts
    { manuscript-id: uint }
    {
        author: principal,
        title: (string-ascii 200),
        abstract: (string-ascii 1000),
        content-hash: (string-ascii 64),
        status: uint,
        submission-time: uint,
        total-reviews: uint,
        average-score: uint,
        publication-time: (optional uint)
    }
)

(define-map reviews
    { manuscript-id: uint, reviewer: principal }
    {
        score: uint, ;; 1-10 scale
        comments: (string-ascii 500),
        review-time: uint,
        rewarded: bool
    }
)

(define-map reviewers
    { reviewer: principal }
    {
        total-reviews: uint,
        reputation-score: uint,
        is-active: bool,
        registration-time: uint
    }
)

(define-map manuscript-reviewers
    { manuscript-id: uint }
    { assigned-reviewers: (list 10 principal) }
)

;; Data variables for time tracking
(define-data-var next-manuscript-id uint u1)
(define-data-var total-manuscripts uint u0)
(define-data-var total-published uint u0)
(define-data-var global-timestamp uint u0)

;; Internal function to increment timestamp
(define-private (increment-timestamp)
    (var-set global-timestamp (+ (var-get global-timestamp) u1))
)

;; Get current timestamp
(define-read-only (get-current-timestamp)
    (var-get global-timestamp)
)

;; Register as a reviewer with optional timestamp
(define-public (register-reviewer (timestamp (optional uint)))
    (let ((reviewer tx-sender)
          (current-time (match timestamp t t (begin (increment-timestamp) (var-get global-timestamp)))))
        (map-set reviewers
            { reviewer: reviewer }
            {
                total-reviews: u0,
                reputation-score: u100, ;; Starting reputation
                is-active: true,
                registration-time: current-time
            }
        )
        (ok true)
    )
)

;; Submit a manuscript with optional timestamp
(define-public (submit-manuscript 
    (title (string-ascii 200))
    (abstract (string-ascii 1000))
    (content-hash (string-ascii 64))
    (timestamp (optional uint)))
    (let ((manuscript-id (var-get next-manuscript-id))
          (author tx-sender)
          (current-time (match timestamp t t (begin (increment-timestamp) (var-get global-timestamp)))))
        (map-set manuscripts
            { manuscript-id: manuscript-id }
            {
                author: author,
                title: title,
                abstract: abstract,
                content-hash: content-hash,
                status: STATUS-SUBMITTED,
                submission-time: current-time,
                total-reviews: u0,
                average-score: u0,
                publication-time: none
            }
        )
        (var-set next-manuscript-id (+ manuscript-id u1))
        (var-set total-manuscripts (+ (var-get total-manuscripts) u1))
        (ok manuscript-id)
    )
)

;; Assign reviewers to a manuscript (only contract owner can do this initially)
(define-public (assign-reviewers 
    (manuscript-id uint)
    (reviewers-list (list 10 principal)))
    (begin
        (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
        (asserts! (is-some (map-get? manuscripts { manuscript-id: manuscript-id })) ERR-MANUSCRIPT-NOT-FOUND)
        
        (map-set manuscript-reviewers
            { manuscript-id: manuscript-id }
            { assigned-reviewers: reviewers-list }
        )
        
        ;; Update manuscript status to under review
        (let ((manuscript-data (unwrap! (map-get? manuscripts { manuscript-id: manuscript-id }) ERR-MANUSCRIPT-NOT-FOUND)))
            (map-set manuscripts
                { manuscript-id: manuscript-id }
                (merge manuscript-data { status: STATUS-UNDER-REVIEW })
            )
        )
        (ok true)
    )
)

;; Submit a review with optional timestamp
(define-public (submit-review 
    (manuscript-id uint)
    (score uint)
    (comments (string-ascii 500))
    (timestamp (optional uint)))
    (let ((reviewer tx-sender)
          (manuscript-data (unwrap! (map-get? manuscripts { manuscript-id: manuscript-id }) ERR-MANUSCRIPT-NOT-FOUND))
          (reviewer-data (unwrap! (map-get? reviewers { reviewer: reviewer }) ERR-NOT-REVIEWER))
          (current-time (match timestamp t t (begin (increment-timestamp) (var-get global-timestamp)))))
        
        ;; Validate inputs
        (asserts! (and (>= score u1) (<= score u10)) ERR-INVALID-SCORE)
        (asserts! (is-none (map-get? reviews { manuscript-id: manuscript-id, reviewer: reviewer })) ERR-ALREADY-REVIEWED)
        (asserts! (get is-active reviewer-data) ERR-NOT-AUTHORIZED)
        
        ;; Submit review
        (map-set reviews
            { manuscript-id: manuscript-id, reviewer: reviewer }
            {
                score: score,
                comments: comments,
                review-time: current-time,
                rewarded: false
            }
        )
        
        ;; Update manuscript with new review count and average score
        (let ((new-total-reviews (+ (get total-reviews manuscript-data) u1))
              (current-total-score (* (get average-score manuscript-data) (get total-reviews manuscript-data)))
              (new-total-score (+ current-total-score score))
              (new-average-score (/ new-total-score new-total-reviews)))
            
            (map-set manuscripts
                { manuscript-id: manuscript-id }
                (merge manuscript-data {
                    total-reviews: new-total-reviews,
                    average-score: new-average-score
                })
            )
        )
        
        ;; Update reviewer stats
        (map-set reviewers
            { reviewer: reviewer }
            (merge reviewer-data {
                total-reviews: (+ (get total-reviews reviewer-data) u1),
                reputation-score: (+ (get reputation-score reviewer-data) u10)
            })
        )
        
        (ok true)
    )
)

;; Publish manuscript (automated based on reviews) with optional timestamp
(define-public (publish-manuscript (manuscript-id uint) (timestamp (optional uint)))
    (let ((manuscript-data (unwrap! (map-get? manuscripts { manuscript-id: manuscript-id }) ERR-MANUSCRIPT-NOT-FOUND))
          (current-time (match timestamp t t (begin (increment-timestamp) (var-get global-timestamp)))))
        
        ;; Check if manuscript has enough reviews
        (asserts! (>= (get total-reviews manuscript-data) MIN-REVIEWS-REQUIRED) ERR-INSUFFICIENT-REVIEWS)
        (asserts! (not (is-eq (get status manuscript-data) STATUS-PUBLISHED)) ERR-ALREADY-PUBLISHED)
        
        ;; Check if average score is above threshold (>= 7)
        (if (>= (get average-score manuscript-data) u7)
            ;; Publish the manuscript
            (begin
                (map-set manuscripts
                    { manuscript-id: manuscript-id }
                    (merge manuscript-data {
                        status: STATUS-PUBLISHED,
                        publication-time: (some current-time)
                    })
                )
                (var-set total-published (+ (var-get total-published) u1))
                
                ;; Reward author
                (try! (stx-transfer? AUTHOR-REWARD (as-contract tx-sender) (get author manuscript-data)))
                
                (ok { published: true, status: "published" })
            )
            ;; Reject the manuscript
            (begin
                (map-set manuscripts
                    { manuscript-id: manuscript-id }
                    (merge manuscript-data { status: STATUS-REJECTED })
                )
                (ok { published: false, status: "rejected" })
            )
        )
    )
)

;; Claim reviewer rewards
(define-public (claim-reviewer-reward (manuscript-id uint))
    (let ((reviewer tx-sender)
          (review-data (unwrap! (map-get? reviews { manuscript-id: manuscript-id, reviewer: reviewer }) ERR-NOT-REVIEWER))
          (manuscript-data (unwrap! (map-get? manuscripts { manuscript-id: manuscript-id }) ERR-MANUSCRIPT-NOT-FOUND)))
        
        ;; Check if manuscript is published and reviewer hasn't been rewarded yet
        (asserts! (is-eq (get status manuscript-data) STATUS-PUBLISHED) ERR-MANUSCRIPT-NOT-PUBLISHED)
        (asserts! (not (get rewarded review-data)) ERR-ALREADY-REVIEWED)
        
        ;; Mark as rewarded and transfer tokens
        (map-set reviews
            { manuscript-id: manuscript-id, reviewer: reviewer }
            (merge review-data { rewarded: true })
        )
        
        (try! (stx-transfer? REVIEWER-REWARD (as-contract tx-sender) reviewer))
        (ok true)
    )
)

;; Batch register multiple reviewers (admin function)
(define-public (batch-register-reviewers (reviewers-list (list 50 principal)) (timestamp (optional uint)))
    (begin
        (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
        (let ((current-time (match timestamp t t (begin (increment-timestamp) (var-get global-timestamp)))))
            (map register-reviewer-internal reviewers-list (list current-time current-time current-time current-time current-time current-time current-time current-time current-time current-time current-time current-time current-time current-time current-time current-time current-time current-time current-time current-time current-time current-time current-time current-time current-time current-time current-time current-time current-time current-time current-time current-time current-time current-time current-time current-time current-time current-time current-time current-time current-time current-time current-time current-time current-time current-time current-time current-time current-time current-time))
        )
        (ok true)
    )
)

;; Internal function for batch registration
(define-private (register-reviewer-internal (reviewer principal) (reg-time uint))
    (map-set reviewers
        { reviewer: reviewer }
        {
            total-reviews: u0,
            reputation-score: u100,
            is-active: true,
            registration-time: reg-time
        }
    )
)

;; Update global timestamp manually (admin function)
(define-public (update-timestamp (new-timestamp uint))
    (begin
        (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
        (asserts! (> new-timestamp (var-get global-timestamp)) ERR-INVALID-TIMESTAMP)
        (var-set global-timestamp new-timestamp)
        (ok true)
    )
)

;; Read-only functions

;; Get manuscript details
(define-read-only (get-manuscript (manuscript-id uint))
    (map-get? manuscripts { manuscript-id: manuscript-id })
)

;; Get review details
(define-read-only (get-review (manuscript-id uint) (reviewer principal))
    (map-get? reviews { manuscript-id: manuscript-id, reviewer: reviewer })
)

;; Get reviewer profile
(define-read-only (get-reviewer (reviewer principal))
    (map-get? reviewers { reviewer: reviewer })
)

;; Get contract stats
(define-read-only (get-contract-stats)
    {
        total-manuscripts: (var-get total-manuscripts),
        total-published: (var-get total-published),
        next-manuscript-id: (var-get next-manuscript-id),
        current-timestamp: (var-get global-timestamp)
    }
)

;; Get assigned reviewers for a manuscript
(define-read-only (get-manuscript-reviewers (manuscript-id uint))
    (map-get? manuscript-reviewers { manuscript-id: manuscript-id })
)

;; Check if user is registered reviewer
(define-read-only (is-registered-reviewer (user principal))
    (is-some (map-get? reviewers { reviewer: user }))
)

;; Get manuscripts by status
(define-read-only (get-manuscripts-by-author (author principal))
    ;; Note: This would require iterating through all manuscripts
    ;; For production, consider maintaining an author->manuscripts mapping
    (ok "Use off-chain indexing for efficient author manuscript lookup")
)

;; Fund the contract (for rewards distribution)
(define-public (fund-contract (amount uint))
    (stx-transfer? amount tx-sender (as-contract tx-sender))
)

;; Emergency withdraw (only contract owner)
(define-public (emergency-withdraw (amount uint))
    (begin
        (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
        (try! (stx-transfer? amount (as-contract tx-sender) CONTRACT-OWNER))
        (ok true)
    )
)

;; Deactivate reviewer (admin function)
(define-public (deactivate-reviewer (reviewer principal))
    (begin
        (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
        (let ((reviewer-data (unwrap! (map-get? reviewers { reviewer: reviewer }) ERR-NOT-REVIEWER)))
            (map-set reviewers
                { reviewer: reviewer }
                (merge reviewer-data { is-active: false })
            )
        )
        (ok true)
    )
)

;; Reactivate reviewer (admin function)
(define-public (reactivate-reviewer (reviewer principal))
    (begin
        (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
        (let ((reviewer-data (unwrap! (map-get? reviewers { reviewer: reviewer }) ERR-NOT-REVIEWER)))
            (map-set reviewers
                { reviewer: reviewer }
                (merge reviewer-data { is-active: true })
            )
        )
        (ok true)
    )
)