;; Community Broadband Funding DAO
;; A decentralized system for crowdfunding internet infrastructure and distributing revenue

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-already-exists (err u102))
(define-constant err-insufficient-funds (err u103))
(define-constant err-campaign-ended (err u104))
(define-constant err-campaign-active (err u105))
(define-constant err-not-stakeholder (err u106))
(define-constant err-proposal-not-found (err u107))
(define-constant err-already-voted (err u108))
(define-constant err-voting-closed (err u109))
(define-constant err-invalid-amount (err u110))
(define-constant err-milestone-not-found (err u111))
(define-constant err-already-claimed (err u112))
(define-constant err-campaign-not-funded (err u113))
(define-constant err-minimum-not-met (err u114))
(define-constant err-invalid-parameters (err u115))

(define-constant minimum-contribution u100000000) ;; 100 STX in microstacks
(define-constant voting-period u2016) ;; Approximately 2 weeks in blocks
(define-constant proposal-threshold u1000000000) ;; 1000 STX minimum stake to propose

;; Data Variables
(define-data-var campaign-nonce uint u0)
(define-data-var proposal-nonce uint u0)
(define-data-var milestone-nonce uint u0)
(define-data-var total-revenue uint u0)
(define-data-var total-distributed uint u0)
(define-data-var dao-paused bool false)

;; Data Maps

;; Campaign tracking
(define-map campaigns
  uint
  {
    name: (string-ascii 100),
    description: (string-utf8 500),
    goal-amount: uint,
    current-amount: uint,
    end-block: uint,
    creator: principal,
    is-active: bool,
    is-funded: bool,
    created-at: uint
  }
)

;; Stakeholder contributions per campaign
(define-map campaign-stakes
  { campaign-id: uint, stakeholder: principal }
  {
    amount: uint,
    staked-at: uint,
    claimed-rewards: uint
  }
)

;; Total stakes per stakeholder across all campaigns
(define-map stakeholder-totals
  principal
  {
    total-staked: uint,
    total-rewards: uint,
    campaigns-count: uint
  }
)

;; Infrastructure project registry
(define-map infrastructure-projects
  uint
  {
    campaign-id: uint,
    location: (string-utf8 200),
    capacity-mbps: uint,
    provider: (string-ascii 100),
    deployed: bool,
    deployment-block: uint,
    subscriber-count: uint
  }
)

;; Governance proposals
(define-map proposals
  uint
  {
    proposer: principal,
    title: (string-ascii 100),
    description: (string-utf8 500),
    requested-amount: uint,
    recipient: principal,
    votes-for: uint,
    votes-against: uint,
    start-block: uint,
    end-block: uint,
    executed: bool,
    cancelled: bool
  }
)

;; Voting records
(define-map votes
  { proposal-id: uint, voter: principal }
  {
    vote-weight: uint,
    supports: bool,
    voted-at: uint
  }
)

;; Milestone tracking for fund releases
(define-map milestones
  uint
  {
    campaign-id: uint,
    description: (string-utf8 300),
    required-amount: uint,
    released: bool,
    approved-by: (optional principal),
    release-block: uint
  }
)

;; Revenue distribution records
(define-map revenue-cycles
  uint
  {
    total-revenue: uint,
    distribution-per-stx: uint,
    cycle-block: uint,
    distributed: bool
  }
)

;; Stakeholder revenue claims
(define-map revenue-claims
  { cycle-id: uint, stakeholder: principal }
  { claimed: bool, amount: uint }
)

;; Read-only functions

(define-read-only (get-campaign (campaign-id uint))
  (map-get? campaigns campaign-id)
)

(define-read-only (get-campaign-stake (campaign-id uint) (stakeholder principal))
  (map-get? campaign-stakes { campaign-id: campaign-id, stakeholder: stakeholder })
)

(define-read-only (get-stakeholder-total (stakeholder principal))
  (default-to 
    { total-staked: u0, total-rewards: u0, campaigns-count: u0 }
    (map-get? stakeholder-totals stakeholder)
  )
)

(define-read-only (get-proposal (proposal-id uint))
  (map-get? proposals proposal-id)
)

(define-read-only (get-vote (proposal-id uint) (voter principal))
  (map-get? votes { proposal-id: proposal-id, voter: voter })
)

(define-read-only (get-infrastructure (project-id uint))
  (map-get? infrastructure-projects project-id)
)

(define-read-only (get-milestone (milestone-id uint))
  (map-get? milestones milestone-id)
)

(define-read-only (get-contract-balance)
  (stx-get-balance (as-contract tx-sender))
)

(define-read-only (get-total-revenue)
  (var-get total-revenue)
)

(define-read-only (get-total-distributed)
  (var-get total-distributed)
)

(define-read-only (is-paused)
  (var-get dao-paused)
)

(define-read-only (calculate-voting-power (stakeholder principal))
  (get total-staked (get-stakeholder-total stakeholder))
)

;; Public functions

;; Create a new crowdfunding campaign
(define-public (create-campaign 
  (name (string-ascii 100))
  (description (string-utf8 500))
  (goal-amount uint)
  (duration-blocks uint))
  (let
    (
      (campaign-id (+ (var-get campaign-nonce) u1))
      (end-block (+ stacks-block-height duration-blocks))
    )
    (asserts! (not (var-get dao-paused)) err-owner-only)
    (asserts! (> goal-amount u0) err-invalid-parameters)
    (asserts! (> duration-blocks u0) err-invalid-parameters)
    
    (map-set campaigns campaign-id
      {
        name: name,
        description: description,
        goal-amount: goal-amount,
        current-amount: u0,
        end-block: end-block,
        creator: tx-sender,
        is-active: true,
        is-funded: false,
        created-at: stacks-block-height
      }
    )
    (var-set campaign-nonce campaign-id)
    (ok campaign-id)
  )
)

;; Contribute to a campaign
(define-public (contribute-to-campaign (campaign-id uint) (amount uint))
  (let
    (
      (campaign (unwrap! (map-get? campaigns campaign-id) err-not-found))
      (existing-stake (map-get? campaign-stakes { campaign-id: campaign-id, stakeholder: tx-sender }))
      (stakeholder-info (get-stakeholder-total tx-sender))
    )
    (asserts! (not (var-get dao-paused)) err-owner-only)
    (asserts! (get is-active campaign) err-campaign-ended)
    (asserts! (<= stacks-block-height (get end-block campaign)) err-campaign-ended)
    (asserts! (>= amount minimum-contribution) err-minimum-not-met)
    
    ;; Transfer STX to contract
    (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))
    
    ;; Update campaign stake
    (match existing-stake
      stake
      (map-set campaign-stakes 
        { campaign-id: campaign-id, stakeholder: tx-sender }
        {
          amount: (+ (get amount stake) amount),
          staked-at: (get staked-at stake),
          claimed-rewards: (get claimed-rewards stake)
        }
      )
      (map-set campaign-stakes
        { campaign-id: campaign-id, stakeholder: tx-sender }
        {
          amount: amount,
          staked-at: stacks-block-height,
          claimed-rewards: u0
        }
      )
    )
    
    ;; Update campaign total
    (map-set campaigns campaign-id
      (merge campaign { current-amount: (+ (get current-amount campaign) amount) })
    )
    
    ;; Update stakeholder totals
    (map-set stakeholder-totals tx-sender
      {
        total-staked: (+ (get total-staked stakeholder-info) amount),
        total-rewards: (get total-rewards stakeholder-info),
        campaigns-count: (if (is-none existing-stake)
          (+ (get campaigns-count stakeholder-info) u1)
          (get campaigns-count stakeholder-info)
        )
      }
    )
    
    (ok true)
  )
)

;; Finalize campaign after end block
(define-public (finalize-campaign (campaign-id uint))
  (let
    (
      (campaign (unwrap! (map-get? campaigns campaign-id) err-not-found))
    )
    (asserts! (get is-active campaign) err-campaign-ended)
    (asserts! (> stacks-block-height (get end-block campaign)) err-campaign-active)
    
    (if (>= (get current-amount campaign) (get goal-amount campaign))
      (begin
        (map-set campaigns campaign-id
          (merge campaign { is-active: false, is-funded: true })
        )
        (ok true)
      )
      (begin
        (map-set campaigns campaign-id
          (merge campaign { is-active: false, is-funded: false })
        )
        (ok false)
      )
    )
  )
)

;; Submit a governance proposal
(define-public (submit-proposal
  (title (string-ascii 100))
  (description (string-utf8 500))
  (requested-amount uint)
  (recipient principal))
  (let
    (
      (proposal-id (+ (var-get proposal-nonce) u1))
      (voting-power (calculate-voting-power tx-sender))
    )
    (asserts! (not (var-get dao-paused)) err-owner-only)
    (asserts! (>= voting-power proposal-threshold) err-not-stakeholder)
    (asserts! (> requested-amount u0) err-invalid-amount)
    
    (map-set proposals proposal-id
      {
        proposer: tx-sender,
        title: title,
        description: description,
        requested-amount: requested-amount,
        recipient: recipient,
        votes-for: u0,
        votes-against: u0,
        start-block: stacks-block-height,
        end-block: (+ stacks-block-height voting-period),
        executed: false,
        cancelled: false
      }
    )
    (var-set proposal-nonce proposal-id)
    (ok proposal-id)
  )
)

;; Vote on a proposal
(define-public (vote-on-proposal (proposal-id uint) (support bool))
  (let
    (
      (proposal (unwrap! (map-get? proposals proposal-id) err-proposal-not-found))
      (voting-power (calculate-voting-power tx-sender))
      (existing-vote (map-get? votes { proposal-id: proposal-id, voter: tx-sender }))
    )
    (asserts! (not (var-get dao-paused)) err-owner-only)
    (asserts! (is-none existing-vote) err-already-voted)
    (asserts! (> voting-power u0) err-not-stakeholder)
    (asserts! (<= stacks-block-height (get end-block proposal)) err-voting-closed)
    (asserts! (not (get executed proposal)) err-voting-closed)
    (asserts! (not (get cancelled proposal)) err-voting-closed)
    
    ;; Record vote
    (map-set votes { proposal-id: proposal-id, voter: tx-sender }
      {
        vote-weight: voting-power,
        supports: support,
        voted-at: stacks-block-height
      }
    )
    
    ;; Update proposal tallies
    (map-set proposals proposal-id
      (merge proposal
        {
          votes-for: (if support (+ (get votes-for proposal) voting-power) (get votes-for proposal)),
          votes-against: (if support (get votes-against proposal) (+ (get votes-against proposal) voting-power))
        }
      )
    )
    (ok true)
  )
)

;; Execute approved proposal
(define-public (execute-proposal (proposal-id uint))
  (let
    (
      (proposal (unwrap! (map-get? proposals proposal-id) err-proposal-not-found))
    )
    (asserts! (not (var-get dao-paused)) err-owner-only)
    (asserts! (> stacks-block-height (get end-block proposal)) err-voting-closed)
    (asserts! (not (get executed proposal)) err-already-claimed)
    (asserts! (not (get cancelled proposal)) err-voting-closed)
    (asserts! (> (get votes-for proposal) (get votes-against proposal)) err-invalid-parameters)
    
    ;; Transfer funds to recipient
    (try! (as-contract (stx-transfer? (get requested-amount proposal) tx-sender (get recipient proposal))))
    
    ;; Mark as executed
    (map-set proposals proposal-id
      (merge proposal { executed: true })
    )
    (ok true)
  )
)

;; Record revenue from subscriptions
(define-public (record-revenue (amount uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (> amount u0) err-invalid-amount)
    
    (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))
    (var-set total-revenue (+ (var-get total-revenue) amount))
    (ok true)
  )
)

;; Create milestone for campaign
(define-public (create-milestone
  (campaign-id uint)
  (description (string-utf8 300))
  (required-amount uint))
  (let
    (
      (milestone-id (+ (var-get milestone-nonce) u1))
      (campaign (unwrap! (map-get? campaigns campaign-id) err-not-found))
    )
    (asserts! (is-eq tx-sender (get creator campaign)) err-owner-only)
    (asserts! (get is-funded campaign) err-campaign-not-funded)
    (asserts! (> required-amount u0) err-invalid-amount)
    
    (map-set milestones milestone-id
      {
        campaign-id: campaign-id,
        description: description,
        required-amount: required-amount,
        released: false,
        approved-by: none,
        release-block: u0
      }
    )
    (var-set milestone-nonce milestone-id)
    (ok milestone-id)
  )
)

;; Approve and release milestone funds
(define-public (release-milestone (milestone-id uint))
  (let
    (
      (milestone (unwrap! (map-get? milestones milestone-id) err-milestone-not-found))
      (campaign (unwrap! (map-get? campaigns (get campaign-id milestone)) err-not-found))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (not (get released milestone)) err-already-claimed)
    
    ;; Release funds to campaign creator
    (try! (as-contract (stx-transfer? (get required-amount milestone) tx-sender (get creator campaign))))
    
    (map-set milestones milestone-id
      (merge milestone
        {
          released: true,
          approved-by: (some tx-sender),
          release-block: stacks-block-height
        }
      )
    )
    (ok true)
  )
)

;; Register infrastructure deployment
(define-public (register-infrastructure
  (campaign-id uint)
  (location (string-utf8 200))
  (capacity-mbps uint)
  (provider (string-ascii 100)))
  (let
    (
      (campaign (unwrap! (map-get? campaigns campaign-id) err-not-found))
      (project-id campaign-id)
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (get is-funded campaign) err-campaign-not-funded)
    
    (map-set infrastructure-projects project-id
      {
        campaign-id: campaign-id,
        location: location,
        capacity-mbps: capacity-mbps,
        provider: provider,
        deployed: true,
        deployment-block: stacks-block-height,
        subscriber-count: u0
      }
    )
    (ok project-id)
  )
)

;; Update subscriber count
(define-public (update-subscribers (project-id uint) (new-count uint))
  (let
    (
      (project (unwrap! (map-get? infrastructure-projects project-id) err-not-found))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    
    (map-set infrastructure-projects project-id
      (merge project { subscriber-count: new-count })
    )
    (ok true)
  )
)

;; Emergency pause
(define-public (toggle-pause)
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (var-set dao-paused (not (var-get dao-paused)))
    (ok (var-get dao-paused))
  )
)

