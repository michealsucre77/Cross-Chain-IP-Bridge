;; Cross-Chain IP Bridge Smart Contract
;; Enables transfer and verification of Intellectual Property across chains

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-unauthorized (err u200))
(define-constant err-invalid-signature (err u201))
(define-constant err-already-bridged (err u202))
(define-constant err-not-found (err u203))
(define-constant err-invalid-chain (err u204))
(define-constant err-already-claimed (err u205))
(define-constant err-expired (err u206))
(define-constant err-invalid-proof (err u207))
(define-constant err-relay-not-authorized (err u208))
(define-constant err-insufficient-confirmations (err u209))
(define-constant err-invalid-ip-data (err u210))

;; Data Variables
(define-data-var bridge-sequence uint u0)
(define-data-var total-bridged-assets uint u0)
(define-data-var min-confirmations uint u3)
(define-data-var bridge-fee uint u1000000) ;; 1 STX in microSTX

;; Chain identifiers
(define-constant chain-stacks u1)
(define-constant chain-ethereum u2)
(define-constant chain-polygon u3)
(define-constant chain-arbitrum u4)
(define-constant chain-optimism u5)

;; IP Asset Status
(define-constant status-pending u1)
(define-constant status-confirmed u2)
(define-constant status-claimed u3)
(define-constant status-revoked u4)

;; Data Maps

;; Store IP assets being bridged
(define-map ip-bridge-requests
    { request-id: uint }
    {
        ip-hash: (buff 32),
        owner: principal,
        source-chain: uint,
        target-chain: uint,
        metadata-uri: (string-ascii 256),
        ip-type: (string-ascii 50),
        timestamp: uint,
        status: uint,
        value-estimate: uint
    }
)

;; Store cross-chain proofs
(define-map cross-chain-proofs
    { request-id: uint, proof-index: uint }
    {
        proof-hash: (buff 32),
        relay-signer: principal,
        signature: (buff 65),
        confirmation-time: uint
    }
)

;; Track confirmation count per request
(define-map confirmation-tracker
    { request-id: uint }
    {
        confirmations: uint,
        confirmed-by: (list 10 principal)
    }
)

;; Store claimed IP assets on this chain
(define-map claimed-ip-assets
    { ip-hash: (buff 32) }
    {
        original-owner: principal,
        current-owner: principal,
        source-chain: uint,
        bridge-request-id: uint,
        claim-time: uint,
        metadata-uri: (string-ascii 256),
        ip-type: (string-ascii 50)
    }
)

;; Authorized relays for cross-chain verification
(define-map authorized-relays
    { relay: principal }
    {
        authorized: bool,
        total-confirmations: uint,
        reputation-score: uint
    }
)

;; Track relay confirmations per request to prevent double-confirmation
(define-map relay-confirmations
    { request-id: uint, relay: principal }
    { confirmed: bool }
)

;; IP ownership history across chains
(define-map ip-ownership-history
    { ip-hash: (buff 32), sequence: uint }
    {
        owner: principal,
        network-id: uint,
        transfer-type: (string-ascii 20),
        timestamp: uint
    }
)

;; Chain configuration
(define-map supported-chains
    { network-id: uint }
    {
        chain-name: (string-ascii 50),
        enabled: bool,
        bridge-contract: (buff 32)
    }
)

;; Merkle roots for batch verification
(define-map bridge-batch-roots
    { batch-id: uint }
    {
        merkle-root: (buff 32),
        network-id: uint,
        timestamp: uint,
        asset-count: uint
    }
)

;; Read-only functions

(define-read-only (get-bridge-sequence)
    (var-get bridge-sequence)
)

(define-read-only (get-bridge-request (request-id uint))
    (map-get? ip-bridge-requests { request-id: request-id })
)

(define-read-only (get-claimed-ip (ip-hash (buff 32)))
    (map-get? claimed-ip-assets { ip-hash: ip-hash })
)

(define-read-only (get-confirmation-count (request-id uint))
    (default-to 
        { confirmations: u0, confirmed-by: (list) }
        (map-get? confirmation-tracker { request-id: request-id })
    )
)

(define-read-only (is-relay-authorized (relay principal))
    (default-to 
        false
        (get authorized (map-get? authorized-relays { relay: relay }))
    )
)

(define-read-only (get-relay-info (relay principal))
    (map-get? authorized-relays { relay: relay })
)

(define-read-only (get-cross-chain-proof (request-id uint) (proof-index uint))
    (map-get? cross-chain-proofs { request-id: request-id, proof-index: proof-index })
)

(define-read-only (get-min-confirmations)
    (var-get min-confirmations)
)

(define-read-only (get-bridge-fee)
    (var-get bridge-fee)
)

(define-read-only (is-chain-supported (network-id uint))
    (default-to 
        false
        (get enabled (map-get? supported-chains { network-id: network-id }))
    )
)

(define-read-only (get-ip-ownership-record (ip-hash (buff 32)) (sequence uint))
    (map-get? ip-ownership-history { ip-hash: ip-hash, sequence: sequence })
)

;; Verify if IP is already bridged
(define-read-only (is-ip-already-bridged (ip-hash (buff 32)))
    (is-some (get-claimed-ip ip-hash))
)

;; Public functions

;; Initialize a bridge request to transfer IP to another chain
(define-public (initiate-bridge-request
    (ip-hash (buff 32))
    (target-chain uint)
    (metadata-uri (string-ascii 256))
    (ip-type (string-ascii 50))
    (value-estimate uint))
    
    (let (
        (request-id (+ (var-get bridge-sequence) u1))
        (current-time (var-get bridge-sequence))
    )
        ;; Validate inputs
        (asserts! (is-chain-supported target-chain) err-invalid-chain)
        (asserts! (> value-estimate u0) err-invalid-ip-data)
        
        ;; Check if IP is already claimed on this chain
        (asserts! (is-none (get-claimed-ip ip-hash)) err-already-bridged)
        
        ;; Create bridge request
        (map-set ip-bridge-requests
            { request-id: request-id }
            {
                ip-hash: ip-hash,
                owner: tx-sender,
                source-chain: chain-stacks,
                target-chain: target-chain,
                metadata-uri: metadata-uri,
                ip-type: ip-type,
                timestamp: current-time,
                status: status-pending,
                value-estimate: value-estimate
            }
        )
        
        ;; Initialize confirmation tracker
        (map-set confirmation-tracker
            { request-id: request-id }
            { confirmations: u0, confirmed-by: (list) }
        )
        
        ;; Update sequence
        (var-set bridge-sequence request-id)
        (var-set total-bridged-assets (+ (var-get total-bridged-assets) u1))
        
        ;; Record in ownership history
        (record-ownership-change ip-hash tx-sender chain-stacks "bridge-out" current-time)
        
        (ok request-id)
    )
)

;; Relay confirms a bridge request from another chain
(define-public (relay-confirm-bridge
    (request-id uint)
    (proof-hash (buff 32))
    (signature (buff 65)))
    
    (let (
        (relay tx-sender)
        (request (unwrap! (get-bridge-request request-id) err-not-found))
        (tracker (get-confirmation-count request-id))
        (current-confirmations (get confirmations tracker))
        (confirmed-list (get confirmed-by tracker))
    )
        ;; Verify relay is authorized
        (asserts! (is-relay-authorized relay) err-relay-not-authorized)
        
        ;; Check relay hasn't already confirmed this request
        (asserts! 
            (is-none (map-get? relay-confirmations { request-id: request-id, relay: relay }))
            err-already-claimed
        )
        
        ;; Store proof
        (map-set cross-chain-proofs
            { request-id: request-id, proof-index: current-confirmations }
            {
                proof-hash: proof-hash,
                relay-signer: relay,
                signature: signature,
                confirmation-time: (var-get bridge-sequence)
            }
        )
        
        ;; Mark relay as having confirmed
        (map-set relay-confirmations
            { request-id: request-id, relay: relay }
            { confirmed: true }
        )
        
        ;; Update confirmation count
        (let (
            (new-confirmations (+ current-confirmations u1))
            (new-confirmed-list (unwrap-panic (as-max-len? (append confirmed-list relay) u10)))
        )
            (map-set confirmation-tracker
                { request-id: request-id }
                { confirmations: new-confirmations, confirmed-by: new-confirmed-list }
            )
            
            ;; If reached min confirmations, update status
            (if (>= new-confirmations (var-get min-confirmations))
                (map-set ip-bridge-requests
                    { request-id: request-id }
                    (merge request { status: status-confirmed })
                )
                true
            )
        )
        
        ;; Update relay stats
        (update-relay-stats relay)
        
        (ok true)
    )
)

;; Claim IP asset on this chain after bridge confirmation
(define-public (claim-bridged-ip
    (request-id uint)
    (ip-hash (buff 32)))
    
    (let (
        (request (unwrap! (get-bridge-request request-id) err-not-found))
        (tracker (get-confirmation-count request-id))
        (current-time (var-get bridge-sequence))
    )
        ;; Verify request is for this user
        (asserts! (is-eq tx-sender (get owner request)) err-unauthorized)
        
        ;; Verify sufficient confirmations
        (asserts! 
            (>= (get confirmations tracker) (var-get min-confirmations))
            err-insufficient-confirmations
        )
        
        ;; Verify status is confirmed
        (asserts! (is-eq (get status request) status-confirmed) err-invalid-proof)
        
        ;; Verify IP hash matches
        (asserts! (is-eq ip-hash (get ip-hash request)) err-invalid-ip-data)
        
        ;; Check not already claimed
        (asserts! (is-none (get-claimed-ip ip-hash)) err-already-claimed)
        
        ;; Claim the IP asset
        (map-set claimed-ip-assets
            { ip-hash: ip-hash }
            {
                original-owner: (get owner request),
                current-owner: tx-sender,
                source-chain: (get source-chain request),
                bridge-request-id: request-id,
                claim-time: current-time,
                metadata-uri: (get metadata-uri request),
                ip-type: (get ip-type request)
            }
        )
        
        ;; Update request status
        (map-set ip-bridge-requests
            { request-id: request-id }
            (merge request { status: status-claimed })
        )
        
        ;; Record in ownership history
        (record-ownership-change ip-hash tx-sender (get target-chain request) "bridge-in" current-time)
        
        (ok true)
    )
)

;; Transfer ownership of claimed IP asset
(define-public (transfer-ip-ownership
    (ip-hash (buff 32))
    (new-owner principal))
    
    (let (
        (asset (unwrap! (get-claimed-ip ip-hash) err-not-found))
        (current-time (var-get bridge-sequence))
    )
        ;; Verify sender is current owner
        (asserts! (is-eq tx-sender (get current-owner asset)) err-unauthorized)
        
        ;; Update ownership
        (map-set claimed-ip-assets
            { ip-hash: ip-hash }
            (merge asset { current-owner: new-owner })
        )
        
        ;; Record in ownership history
        (record-ownership-change ip-hash new-owner chain-stacks "transfer" current-time)
        
        (ok true)
    )
)

;; Submit batch Merkle root for efficient verification
(define-public (submit-bridge-batch
    (batch-id uint)
    (merkle-root (buff 32))
    (network-id uint)
    (asset-count uint))
    
    (let (
        (current-time (var-get bridge-sequence))
    )
        ;; Only authorized relays can submit batches
        (asserts! (is-relay-authorized tx-sender) err-relay-not-authorized)
        (asserts! (is-chain-supported network-id) err-invalid-chain)
        
        (map-set bridge-batch-roots
            { batch-id: batch-id }
            {
                merkle-root: merkle-root,
                network-id: network-id,
                timestamp: current-time,
                asset-count: asset-count
            }
        )
        
        (ok true)
    )
)

;; Verify an IP asset against a batch Merkle root
(define-public (verify-batch-membership
    (batch-id uint)
    (ip-hash (buff 32))
    (merkle-proof (list 10 (buff 32))))
    
    (let (
        (batch (unwrap! (map-get? bridge-batch-roots { batch-id: batch-id }) err-not-found))
        (computed-root (fold compute-merkle-hash merkle-proof ip-hash))
    )
        (asserts! (is-eq computed-root (get merkle-root batch)) err-invalid-proof)
        (ok true)
    )
)

;; Admin functions

;; Add or update authorized relay
(define-public (set-authorized-relay
    (relay principal)
    (authorized bool))
    
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-unauthorized)
        
        (map-set authorized-relays
            { relay: relay }
            {
                authorized: authorized,
                total-confirmations: u0,
                reputation-score: u100
            }
        )
        
        (ok true)
    )
)

;; Configure supported chain
(define-public (configure-chain
    (network-id uint)
    (chain-name (string-ascii 50))
    (enabled bool)
    (bridge-contract (buff 32)))
    
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-unauthorized)
        
        (map-set supported-chains
            { network-id: network-id }
            {
                chain-name: chain-name,
                enabled: enabled,
                bridge-contract: bridge-contract
            }
        )
        
        (ok true)
    )
)

;; Update minimum confirmations required
(define-public (set-min-confirmations (new-min uint))
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-unauthorized)
        (asserts! (> new-min u0) err-invalid-ip-data)
        (var-set min-confirmations new-min)
        (ok true)
    )
)

;; Update bridge fee
(define-public (set-bridge-fee (new-fee uint))
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-unauthorized)
        (var-set bridge-fee new-fee)
        (ok true)
    )
)

;; Emergency revoke bridge request
(define-public (revoke-bridge-request (request-id uint))
    (let (
        (request (unwrap! (get-bridge-request request-id) err-not-found))
    )
        (asserts! 
            (or (is-eq tx-sender contract-owner) (is-eq tx-sender (get owner request)))
            err-unauthorized
        )
        
        (map-set ip-bridge-requests
            { request-id: request-id }
            (merge request { status: status-revoked })
        )
        
        (ok true)
    )
)

;; Private functions

;; Record ownership change in history
(define-private (record-ownership-change
    (ip-hash (buff 32))
    (owner principal)
    (network-id uint)
    (transfer-type (string-ascii 20))
    (timestamp uint))
    
    (let (
        (sequence (+ u1 (default-to u0 (get-history-sequence ip-hash))))
    )
        (map-set ip-ownership-history
            { ip-hash: ip-hash, sequence: sequence }
            {
                owner: owner,
                network-id: network-id,
                transfer-type: transfer-type,
                timestamp: timestamp
            }
        )
        true
    )
)

;; Get the latest sequence number for an IP asset's history
(define-private (get-history-sequence (ip-hash (buff 32)))
    (let (
        (check-seq (var-get bridge-sequence))
    )
        ;; Simple approach: use bridge sequence as a proxy
        (some check-seq)
    )
)

;; Update relay statistics
(define-private (update-relay-stats (relay principal))
    (let (
        (relay-info (unwrap-panic (get-relay-info relay)))
        (new-count (+ (get total-confirmations relay-info) u1))
    )
        (map-set authorized-relays
            { relay: relay }
            (merge relay-info { total-confirmations: new-count })
        )
        true
    )
)

;; Helper for Merkle proof computation
(define-private (compute-merkle-hash (sibling (buff 32)) (current (buff 32)))
    (sha256 (concat current sibling))
)

;; Initialize supported chains at deployment
(begin
    (map-set supported-chains { network-id: chain-ethereum } 
        { chain-name: "Ethereum", enabled: true, bridge-contract: 0x00 })
    (map-set supported-chains { network-id: chain-polygon } 
        { chain-name: "Polygon", enabled: true, bridge-contract: 0x00 })
    (map-set supported-chains { network-id: chain-arbitrum } 
        { chain-name: "Arbitrum", enabled: true, bridge-contract: 0x00 })
    (map-set supported-chains { network-id: chain-optimism } 
        { chain-name: "Optimism", enabled: true, bridge-contract: 0x00 })
)