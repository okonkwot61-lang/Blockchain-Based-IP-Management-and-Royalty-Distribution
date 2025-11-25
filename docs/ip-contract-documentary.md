# IP Management and Royalty Distribution Contract – Documentary

This document explains the design and behavior of the Clarity smart contract in `contracts/ip-contract.clar`. The contract manages registration, licensing, and transfer of intellectual property (IP) NFTs, and distributes STX royalties among stakeholders.

## High-level overview

The contract models a simple IP registry and royalty distribution system:

- Each IP work is represented as a non-fungible token (NFT) (`ip-nft`).
- Every IP NFT has:
  - Metadata (creator, description, licensing terms).
  - A fixed list of stakeholders with percentage shares.
  - A usage counter (how many times it has been licensed).
  - An ownership history list.
- Anyone can license an IP by paying STX, which is automatically split among stakeholders according to their percentage shares.
- The NFT owner can transfer ownership of the IP to another principal.

All economic activity (royalty distribution) and state changes happen on-chain and are transparent.

## Data model

### NFT and core state

- **NFT definition**
  - `ip-nft`: a non-fungible token with `uint` token IDs.
- **Global variables**
  - `last-id: uint`
    - Tracks the last issued token ID. New IP registrations use `last-id + 1`.

### Maps

1. **`ip-metadata`**
   - Key: `uint` (token ID).
   - Value:
     - `creator: principal` – original creator of the IP.
     - `description: (string-utf8 256)` – human-readable description.
     - `licensing-terms: (string-utf8 256)` – text describing how the IP may be licensed.

2. **`stakeholders`**
   - Key: `uint` (token ID).
   - Value: `(list 10 {
       who: principal,
       percent: uint,
     })`
   - Each element represents one stakeholder:
     - `who`: recipient of royalty payments.
     - `percent`: stakeholder’s percentage share as an integer (e.g. `u25` for 25%).
   - The contract enforces that the sum of all `percent` values for a given token ID equals `u100` at registration time.

3. **`ownership-history`**
   - Key: `uint` (token ID).
   - Value: `(list N principal)` (N configured in the contract, currently 200).
   - Intended to track historical owners of each IP token over time.

4. **`usage-count`**
   - Key: `uint` (token ID).
   - Value: `uint` number of times the IP has been licensed.

### Helper variables and functions

- **`current-payment: uint`**
  - Temporary storage used during a `license-ip` call to store the license payment amount.

- **`sum-stake-percent(stake, acc)`** (private)
  - Used with `fold` to sum `percent` fields over the stakeholders list.

- **`distribute-share(stake, amount, payer)`** (private)
  - Computes a stakeholder’s share as:
    - `share = (amount * stake.percent) / 100`
  - Transfers `share` in STX from `payer` to `stake.who` using `stx-transfer?`.

- **`apply-stake-payment(stake, acc)`** (private)
  - Used with `fold` in `license-ip`.
  - Reads `current-payment` and calls `distribute-share` for each stakeholder, threading through a `(response bool uint)` accumulator so errors stop further distribution.

- **`get-percent(stake)`** (private)
  - Convenience helper to return `stake.percent`.

- **Error constants**
  - `ERR-NOT-OWNER` – the caller is not the expected owner.
  - `ERR-NO-STAKEHOLDERS` – there is no stakeholders list for the given IP.
  - `ERR-INVALID-ID` – the provided token ID is invalid.
  - `ERR-INVALID-PERCENT` – stakeholders’ percentages do not sum to 100.
  - `ERR-TRANSFER-FAILED` – STX transfer failed for some reason.

## Public functions

### 1. `register-ip`

**Signature (conceptual):**
- `register-ip(description, terms, stakes) -> (response uint uint)`

**Inputs:**
- `description: (string-utf8 256)`
- `terms: (string-utf8 256)`
- `stakes: (list 10 { who: principal, percent: uint })`

**Behavior:**
1. Compute a new token ID: `id = last-id + 1`.
2. Compute `total-percent` by folding over `stakes` with `sum-stake-percent`.
3. Require that `total-percent == u100`; otherwise return `ERR-INVALID-PERCENT`.
4. Mint a new NFT `ip-nft` with ID `id` to `tx-sender`.
5. Populate `ip-metadata[id]` with the creator, description, and licensing terms.
6. Store the `stakes` list under `stakeholders[id]`.
7. Initialize `ownership-history[id]` with the initial owner in the list.
8. Initialize `usage-count[id]` to `u0`.
9. Update `last-id` to the new `id`.
10. Return `(ok id)`.

**Intuition:**
- This function creates a new IP NFT and binds a fixed revenue-sharing arrangement (stakeholders + percentages) to it.

### 2. `license-ip`

**Signature (conceptual):**
- `license-ip(id, payment) -> (response bool uint)`

**Inputs:**
- `id: uint` – token ID of the IP.
- `payment: uint` – STX amount the licensee agrees to pay.

**Behavior:**
1. Set `current-payment` to the provided `payment` so helper functions can access it.
2. Retrieve the stakeholders list for `id`:
   - If missing, return `ERR-NO-STAKEHOLDERS`.
3. Read the current usage count (defaulting to `u0` if not set).
4. Use `fold apply-stake-payment stakes (ok true)` wrapped in `try!`:
   - For each stakeholder, compute their share and transfer STX from `tx-sender` to the stakeholder.
   - If any transfer fails, the entire call errors and state updates after the fold do not proceed.
5. Increment the usage count:
   - `usage-count[id] = current-count + 1`.
6. Return `(ok true)` on success.

**Flow for a caller:**
- Before calling `license-ip`, the licensee must have enough STX to cover `payment`.
- The licensee calls `license-ip(id, payment)`.
- STX are split and sent to stakeholders’ principals.
- The IP’s `usage-count` increases, which can be used for provenance / analytics.

### 3. `transfer`

**Signature (conceptual):**
- `transfer(id, sender, recipient) -> (response bool uint)`

**Inputs:**
- `id: uint` – token ID.
- `sender: principal` – current owner (must match `tx-sender`).
- `recipient: principal` – new owner.

**Behavior:**
1. Assert that `tx-sender == sender` (caller must be the owner they claim to be) or return `ERR-NOT-OWNER`.
2. Assert that `ip-nft` has some owner for `id` (otherwise `ERR-INVALID-ID`).
3. Load `ownership-history[id]` (currently reused without modification).
4. Re-set `ownership-history[id]` to that same value (placeholder for future history extension).
5. Call `nft-transfer? ip-nft id sender recipient` to move ownership.
6. Return `(ok true)`.

**Note:**
- The contract currently does not grow the ownership history list beyond the initial entry; this is a deliberate simplification to avoid list-size type issues.

## Read-only functions

### `get-last-token-id`
- Returns the latest minted token ID (`last-id`).

### `get-token-uri(id)`
- Currently returns `none` (placeholder; could be extended to point to off-chain metadata).

### `get-owner(id)`
- Returns the optional principal owner of the given token ID, mirroring `nft-get-owner?`.

### `get-ip-details(id)`
- Returns a single object containing:
  - `metadata: (optional { ... })` – value from `ip-metadata`.
  - `stakeholders: (optional (list ...))` – stakeholders for this IP.
  - `history: (optional (list ...))` – ownership history.
  - `usage: (optional uint)` – usage counter.

This makes it easy for UIs or off-chain indexers to fetch all relevant on-chain data about a given IP in one read-only call.

## Error handling and safety

- **Percentage validation**: `register-ip` ensures stakeholders’ percentages sum to exactly `u100` before minting and saving.
- **Ownership checks**: `transfer` requires that the caller is the claimed `sender` and that the token ID is valid.
- **Existence checks**: `license-ip` fails fast with `ERR-NO-STAKEHOLDERS` if the IP has no configured stakeholders.
- **Payment distribution**:
  - Implemented using `fold` with `apply-stake-payment`, which propagates the first error.
  - If any single stakeholder payment fails, the entire `license-ip` call aborts.

## Design choices and limitations

### Design choices

- **Simple percentage-based royalty splitting**
  - The system uses integer percentages (`uint`) summing to `u100`, which is simple to reason about and easy to test.

- **Per-IP stakeholders**
  - Different IPs can have completely different stakeholder lists and splits.

- **Usage tracking**
  - A simple `usage-count` is maintained for each IP ID, giving a cheap on-chain metric for how often an IP has been licensed.

### Limitations / simplifications

- **Ownership history not fully implemented**
  - Currently the contract does not append new owners to the history list to avoid list size/type issues.
  - This could be extended in a future version by implementing bounded history growth.

- **No access control on registration**
  - Any principal can call `register-ip` and declare themselves creator; there is no external verification.

- **No pricing logic**
  - The contract assumes that the off-chain caller decides an appropriate `payment` amount when invoking `license-ip`.
  - There is no on-chain enforcement of minimum or fixed prices.

- **current-payment data-var**
  - Used as a workaround for the lack of higher-order closures capturing parameters across `fold` callbacks.
  - This is safe within a single transaction, but it is a mutable global.

## How a UI or wallet would interact

### Registering a new IP

1. The UI collects from the creator:
   - Description and licensing terms text.
   - A list of stakeholder addresses and percentages summing to 100.
2. The wallet sends a transaction calling:
   - `register-ip(description, terms, stakes)`.
3. On success, the UI reads `get-last-token-id` or uses the return value to know the new IP’s `id`.

### Licensing an IP

1. The UI looks up the IP’s stakeholders and optionally displays them using `get-ip-details(id)`.
2. The user chooses a `payment` amount.
3. The wallet sends a transaction calling:
   - `license-ip(id, payment)` with enough STX attached to cover `payment`.
4. On success, the UI can:
   - Re-query `get-ip-details(id)` to see the incremented usage count.
   - Show a receipt that STX were distributed to stakeholders.

### Transferring ownership

1. The current owner chooses a new owner `recipient`.
2. The wallet sends a transaction calling:
   - `transfer(id, sender, recipient)` where `sender` equals `tx-sender`.
3. On success, `get-owner(id)` will now show the new owner.

## Possible future extensions

- Implement real ownership history appending with bounded list sizes.
- Add admin or creator-only access control for certain metadata updates.
- Introduce on-chain price schedules or auctions for licensing.
- Emit events (using `print`) for off-chain indexers to react to registrations, licenses, and transfers.
