;; IP Management and Royalty Distribution Contract
;; Implements SIP-009 NFT trait with royalty distribution and provenance tracking
(define-trait nft-trait (
    (get-last-token-id
        ()
        (response uint uint)
    )
    (get-token-uri
        (uint)
        (response (optional (string-ascii 256)) uint)
    )
    (get-owner
        (uint)
        (response (optional principal) uint)
    )
    (transfer
        (uint principal principal)
        (response bool uint)
    )
))
(define-non-fungible-token ip-nft uint)
(define-data-var last-id uint u0)
(define-map ip-metadata
    uint
    {
        creator: principal,
        description: (string-utf8 256),
        licensing-terms: (string-utf8 256),
    }
)
(define-map stakeholders
    uint
    (list 10 {
        who: principal,
        percent: uint,
    })
)
(define-map ownership-history
    uint
    (list 200 principal)
)
(define-map usage-count
    uint
    uint
)

;; Temporary storage for current license payment amount used in `license-ip`
(define-data-var current-payment uint u0)

;; Helper function used with `fold` to sum stakeholder percentages
(define-private (sum-stake-percent
        (stake {
            who: principal,
            percent: uint,
        })
        (acc uint)
    )
    (+ acc (get percent stake))
)

;; Tracks usage for provenance
(define-constant ERR-NOT-OWNER (err u101))
(define-constant ERR-NO-STAKEHOLDERS (err u102))
(define-constant ERR-INVALID-ID (err u103))
(define-constant ERR-INVALID-PERCENT (err u104))
(define-constant ERR-TRANSFER-FAILED (err u105))
(define-private (distribute-share
        (stake {
            who: principal,
            percent: uint,
        })
        (amount uint)
        (payer principal)
    )
    (let ((share (/ (* amount (get percent stake)) u100)))
        (stx-transfer? share payer (get who stake))
    )
)

;; Helper function used with `fold` in `license-ip` to apply royalty payments
(define-private (apply-stake-payment
        (stake {
            who: principal,
            percent: uint,
        })
        (acc (response bool uint))
    )
    (match acc
        ok-val (distribute-share stake (var-get current-payment) tx-sender)
        err-val (err err-val)
    )
)

(define-public (register-ip
        (description (string-utf8 256))
        (terms (string-utf8 256))
        (stakes (list 10 {
            who: principal,
            percent: uint,
        }))
    )
    (let (
            (id (+ (var-get last-id) u1))
            (total-percent (fold sum-stake-percent stakes u0))
        )
        (begin
            (asserts! (is-eq total-percent u100) ERR-INVALID-PERCENT)
            (try! (nft-mint? ip-nft id tx-sender))
            (map-set ip-metadata id {
                creator: tx-sender,
                description: description,
                licensing-terms: terms,
            })
            (map-set stakeholders id stakes)
            (map-set ownership-history id (list tx-sender))
            (map-set usage-count id u0)
            (var-set last-id id)
            (ok id)
        )
    )
)
(define-public (license-ip
        (id uint)
        (payment uint)
    )
    (begin
        (var-set current-payment payment)
        (let (
                (stakes (unwrap! (map-get? stakeholders id) ERR-NO-STAKEHOLDERS))
                (current-count (default-to u0 (map-get? usage-count id)))
            )
            (begin
                (try! (fold apply-stake-payment stakes (ok true)))
                (map-set usage-count id (+ current-count u1))
                (ok true)
            )
        )
    )
)
(define-public (transfer
        (id uint)
        (sender principal)
        (recipient principal)
    )
    (begin
        (asserts! (is-eq tx-sender sender) ERR-NOT-OWNER)
        (asserts! (is-some (nft-get-owner? ip-nft id)) ERR-INVALID-ID)
        (let ((history (unwrap! (map-get? ownership-history id) ERR-INVALID-ID)))
            (map-set ownership-history id history)
            (try! (nft-transfer? ip-nft id sender recipient))
            (ok true)
        )
    )
)
(define-read-only (get-last-token-id)
    (ok (var-get last-id))
)
(define-read-only (get-token-uri (id uint))
    (ok none)
)
(define-read-only (get-owner (id uint))
    (ok (nft-get-owner? ip-nft id))
)
(define-read-only (get-ip-details (id uint))
    (ok {
        metadata: (map-get? ip-metadata id),
        stakeholders: (map-get? stakeholders id),
        history: (map-get? ownership-history id),
        usage: (map-get? usage-count id),
    })
)
(define-private (get-percent (stake {
    who: principal,
    percent: uint,
}))
    (get percent stake)
)