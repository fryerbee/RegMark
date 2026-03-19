# RegMark

A Stacks blockchain smart contract that profiles compliance-officer effectiveness by tracking enforcement accuracy, policy update cadence, and regulatory alignment. RegMark provides an on-chain, tamper-resistant record of how well each compliance officer performs their duties, producing a composite effectiveness score derived from verifiable activity data.

---

## Table of Contents

- [Overview](#overview)
- [Features](#features)
- [Architecture](#architecture)
- [Contract Reference](#contract-reference)
  - [Constants](#constants)
  - [Data Structures](#data-structures)
  - [Admin Functions](#admin-functions)
  - [Officer Registration](#officer-registration)
  - [Enforcement Tracking](#enforcement-tracking)
  - [Policy Update Tracking](#policy-update-tracking)
  - [Score Override](#score-override)
  - [Read-Only Functions](#read-only-functions)
- [Scoring Model](#scoring-model)
- [Error Codes](#error-codes)
- [Installation](#installation)
- [Testing](#testing)
- [Deployment](#deployment)
- [Security Considerations](#security-considerations)

---

## Overview

RegMark is a transparency and accountability layer for compliance teams. It assigns each compliance officer a numeric effectiveness profile based on three pillars:

1. **Enforcement Accuracy** - the ratio of enforcement actions later confirmed correct versus overturned.
2. **Policy Update Cadence** - whether an officer is actively maintaining and updating regulatory policies.
3. **Regulatory Alignment** - a qualitative-to-quantitative score reflecting how well policy updates align with current regulations.

All records are immutable once committed. Reviews are written by authorized auditors, creating an independent verification layer. The contract owner may override alignment scores for manual audit corrections.

---

## Features

- Register and manage compliance officer profiles with department metadata.
- Submit enforcement actions and record peer-reviewed outcomes (correct, incorrect, pending).
- Record policy updates with a three-tier alignment rating (high, medium, low).
- Automatically compute and persist a weighted composite effectiveness score on every state change.
- Maintain per-officer indexed histories of enforcements and policy updates for off-chain pagination.
- Reverse-lookup an officer ID from a principal address.
- Grant or revoke auditor privileges independently of contract ownership.
- Read-only scorecard endpoint returning a full summary in a single call.
- Manual alignment score override restricted to the contract owner.

---

## Architecture

```
CONTRACT-OWNER
    |
    +-- set-auditor --> authorized-auditors map
    |
    +-- register-officer --> officer-profiles
    |                        principal-to-officer
    |
    +-- submit-enforcement --> enforcement-records
    |                          officer-enforcement-index
    |
    +-- review-enforcement --> enforcement-records (outcome)
    |                          officer-profiles (counters + score refresh)
    |
    +-- record-policy-update --> policy-records
    |                            officer-policy-index
    |                            officer-profiles (alignment avg + score refresh)
    |
    +-- set-alignment-score --> officer-profiles (direct override + score refresh)
```

Score refreshes are triggered automatically after every `review-enforcement`, `record-policy-update`, and `set-alignment-score` call.

---

## Contract Reference

### Constants

| Constant | Value | Description |
|---|---|---|
| `MAX-SCORE` | `u100` | Upper bound for all score fields |
| `MIN-SCORE` | `u0` | Lower bound for all score fields |
| `STATUS-ACTIVE` | `u1` | Officer is actively tracked |
| `STATUS-INACTIVE` | `u2` | Officer is no longer active |
| `STATUS-SUSPENDED` | `u3` | Officer is suspended pending review |
| `OUTCOME-CORRECT` | `u1` | Enforcement action confirmed correct |
| `OUTCOME-INCORRECT` | `u2` | Enforcement action overturned |
| `OUTCOME-PENDING` | `u3` | Enforcement outcome not yet determined |
| `ALIGNMENT-HIGH` | `u1` | Policy strongly aligned with regulations |
| `ALIGNMENT-MEDIUM` | `u2` | Policy partially aligned with regulations |
| `ALIGNMENT-LOW` | `u3` | Policy weakly aligned with regulations |

---

### Data Structures

**`officer-profiles`** — keyed by `officer-id`

| Field | Type | Description |
|---|---|---|
| `address` | `principal` | Blockchain address of the officer |
| `name` | `string-ascii 64` | Officer display name |
| `department` | `string-ascii 64` | Organizational department |
| `registered-at` | `uint` | Block height at registration |
| `status` | `uint` | Active, inactive, or suspended |
| `total-enforcements` | `uint` | Total enforcement actions submitted |
| `correct-enforcements` | `uint` | Count of correct outcomes |
| `incorrect-enforcements` | `uint` | Count of overturned outcomes |
| `pending-enforcements` | `uint` | Count awaiting review |
| `total-policies-updated` | `uint` | Total policy updates recorded |
| `last-policy-update` | `uint` | Block height of most recent policy update |
| `alignment-score` | `uint` | Running average alignment score (0-100) |
| `overall-score` | `uint` | Weighted composite effectiveness score (0-100) |

**`enforcement-records`** — keyed by `enforcement-id`

| Field | Type | Description |
|---|---|---|
| `officer-id` | `uint` | Officer who performed the action |
| `case-ref` | `string-ascii 64` | External case reference number |
| `description` | `string-ascii 256` | Description of the enforcement action |
| `submitted-at` | `uint` | Block height when submitted |
| `reviewed-at` | `uint` | Block height when reviewed (0 if pending) |
| `outcome` | `uint` | Outcome code |
| `reviewer` | `optional principal` | Address of the auditor who reviewed |
| `notes` | `string-ascii 256` | Reviewer notes |

**`policy-records`** — keyed by `policy-id`

| Field | Type | Description |
|---|---|---|
| `officer-id` | `uint` | Officer who submitted the update |
| `policy-ref` | `string-ascii 64` | External policy reference identifier |
| `summary` | `string-ascii 256` | Summary of the policy change |
| `updated-at` | `uint` | Block height when recorded |
| `alignment` | `uint` | Alignment level constant |

---

### Admin Functions

#### `set-auditor`

```clarity
(set-auditor (auditor principal) (enabled bool))
```

Grants or revokes auditor privileges for the specified principal. Only the contract owner may call this function.

| Parameter | Type | Description |
|---|---|---|
| `auditor` | `principal` | The principal to grant or revoke |
| `enabled` | `bool` | `true` to grant, `false` to revoke |

**Returns:** `(ok true)` on success.
**Authorization:** Contract owner only.

---

### Officer Registration

#### `register-officer`

```clarity
(register-officer (address principal) (name (string-ascii 64)) (department (string-ascii 64)))
```

Creates a new compliance officer profile. The officer starts in `STATUS-ACTIVE` with all counters at zero.

| Parameter | Type | Description |
|---|---|---|
| `address` | `principal` | Blockchain address to associate with the officer |
| `name` | `string-ascii 64` | Officer name (must be non-empty) |
| `department` | `string-ascii 64` | Department name (must be non-empty) |

**Returns:** `(ok officer-id)` — the newly assigned officer ID.
**Authorization:** Contract owner or authorized auditor.
**Errors:** `ERR-OFFICER-EXISTS` if the address is already registered.

---

#### `set-officer-status`

```clarity
(set-officer-status (officer-id uint) (new-status uint))
```

Updates an officer's status to active, inactive, or suspended. Enforcement submissions are blocked for non-active officers.

| Parameter | Type | Description |
|---|---|---|
| `officer-id` | `uint` | Target officer |
| `new-status` | `uint` | One of `STATUS-ACTIVE`, `STATUS-INACTIVE`, `STATUS-SUSPENDED` |

**Returns:** `(ok true)` on success.
**Authorization:** Contract owner or authorized auditor.

---

### Enforcement Tracking

#### `submit-enforcement`

```clarity
(submit-enforcement (officer-id uint) (case-ref (string-ascii 64)) (description (string-ascii 256)))
```

Records a new enforcement action attributed to an officer. The action is created with `OUTCOME-PENDING` and increments the officer's `pending-enforcements` counter.

| Parameter | Type | Description |
|---|---|---|
| `officer-id` | `uint` | The officer performing the enforcement |
| `case-ref` | `string-ascii 64` | External case reference (must be non-empty) |
| `description` | `string-ascii 256` | Description of the action (must be non-empty) |

**Returns:** `(ok enforcement-id)` — the newly assigned enforcement record ID.
**Authorization:** Contract owner or authorized auditor.
**Errors:** `ERR-NOT-ACTIVE` if the officer is not in `STATUS-ACTIVE`.

---

#### `review-enforcement`

```clarity
(review-enforcement (enforcement-id uint) (outcome uint) (notes (string-ascii 256)))
```

Records the outcome of a pending enforcement action. Updates the officer's correct or incorrect counters, decrements pending, and triggers a score refresh.

| Parameter | Type | Description |
|---|---|---|
| `enforcement-id` | `uint` | The enforcement record to review |
| `outcome` | `uint` | Either `OUTCOME-CORRECT` or `OUTCOME-INCORRECT` |
| `notes` | `string-ascii 256` | Reviewer commentary |

**Returns:** `(ok true)` on success.
**Authorization:** Contract owner or authorized auditor.
**Errors:** `ERR-ALREADY-REVIEWED` if the record is not in a pending state.

---

### Policy Update Tracking

#### `record-policy-update`

```clarity
(record-policy-update (officer-id uint) (policy-ref (string-ascii 64)) (summary (string-ascii 256)) (alignment uint))
```

Records a regulatory policy update made by an officer. Computes a running average of the officer's alignment score and triggers a score refresh.

| Parameter | Type | Description |
|---|---|---|
| `officer-id` | `uint` | The officer submitting the update |
| `policy-ref` | `string-ascii 64` | External policy reference (must be non-empty) |
| `summary` | `string-ascii 256` | Policy change summary (must be non-empty) |
| `alignment` | `uint` | One of `ALIGNMENT-HIGH`, `ALIGNMENT-MEDIUM`, `ALIGNMENT-LOW` |

**Returns:** `(ok policy-id)` — the newly assigned policy record ID.
**Authorization:** Contract owner or authorized auditor.
**Errors:** `ERR-NOT-ACTIVE` if the officer is not in `STATUS-ACTIVE`.

---

### Score Override

#### `set-alignment-score`

```clarity
(set-alignment-score (officer-id uint) (score uint))
```

Directly sets the alignment score for an officer, bypassing the running average. Intended for manual audit corrections. Triggers a score refresh after the update.

| Parameter | Type | Description |
|---|---|---|
| `officer-id` | `uint` | Target officer |
| `score` | `uint` | New alignment score (0-100 inclusive) |

**Returns:** `(ok true)` on success.
**Authorization:** Contract owner only.
**Errors:** `ERR-INVALID-SCORE` if the value is outside the 0-100 range.

---

### Read-Only Functions

#### `get-officer-profile`

```clarity
(get-officer-profile (officer-id uint))
```

Returns the full raw profile map entry for an officer.

---

#### `get-officer-id`

```clarity
(get-officer-id (address principal))
```

Reverse-lookup: returns the officer ID associated with a given principal address.

---

#### `get-enforcement-accuracy`

```clarity
(get-enforcement-accuracy (officer-id uint))
```

Returns the enforcement accuracy as a percentage integer (0-100). Returns `u0` if no enforcements have been reviewed.

---

#### `get-overall-score`

```clarity
(get-overall-score (officer-id uint))
```

Returns the persisted composite effectiveness score (0-100).

---

#### `get-alignment-score`

```clarity
(get-alignment-score (officer-id uint))
```

Returns the persisted regulatory alignment score (0-100).

---

#### `get-enforcement-record`

```clarity
(get-enforcement-record (enforcement-id uint))
```

Returns the full enforcement record for a given enforcement ID.

---

#### `get-policy-record`

```clarity
(get-policy-record (policy-id uint))
```

Returns the full policy record for a given policy ID.

---

#### `get-officer-enforcement-at`

```clarity
(get-officer-enforcement-at (officer-id uint) (index uint))
```

Returns the enforcement ID stored at the given index in an officer's enforcement history. Use with `total-enforcements` from the profile to paginate.

---

#### `get-officer-policy-at`

```clarity
(get-officer-policy-at (officer-id uint) (index uint))
```

Returns the policy ID stored at the given index in an officer's policy history. Use with `total-policies-updated` from the profile to paginate.

---

#### `get-total-officers`

```clarity
(get-total-officers)
```

Returns the total number of registered officer profiles.

---

#### `get-blocks-since-last-policy-update`

```clarity
(get-blocks-since-last-policy-update (officer-id uint))
```

Returns the number of Stacks blocks elapsed since the officer's last policy update. Returns `u0` if no policy update has ever been recorded.

---

#### `is-authorized-auditor`

```clarity
(is-authorized-auditor (address principal))
```

Returns `(ok true)` if the given principal is an authorized auditor, `(ok false)` otherwise.

---

#### `get-scorecard`

```clarity
(get-scorecard (officer-id uint))
```

Returns a comprehensive summary tuple for an officer in a single call. The returned tuple contains:

| Field | Description |
|---|---|
| `officer-id` | Officer identifier |
| `name` | Officer name |
| `department` | Department name |
| `status` | Current status code |
| `enforcement-accuracy` | Accuracy percentage (0-100) |
| `total-enforcements` | Total enforcement count |
| `correct-enforcements` | Correct enforcement count |
| `incorrect-enforcements` | Incorrect enforcement count |
| `pending-enforcements` | Pending enforcement count |
| `total-policies-updated` | Total policy updates |
| `alignment-score` | Regulatory alignment score (0-100) |
| `overall-score` | Composite effectiveness score (0-100) |
| `last-policy-update` | Block height of last policy update |
| `registered-at` | Block height of registration |

---

## Scoring Model

The composite `overall-score` is a weighted integer in the range 0-100 computed as follows:

```
accuracy-score      = (correct-enforcements * 100) / total-enforcements
                      (0 if total-enforcements = 0)

cadence-bonus       = 20 if total-policies-updated > 0, else 0

overall-score       = (accuracy-score * 50 / 100)
                    + (alignment-score * 30 / 100)
                    + cadence-bonus
```

| Component | Weight | Description |
|---|---|---|
| Enforcement accuracy | 50% | Correct outcomes as a fraction of all reviewed enforcements |
| Regulatory alignment | 30% | Running average of alignment-level scores across all policy updates |
| Policy cadence bonus | 20% | Flat bonus awarded once any policy update is on record |

**Alignment level to score mapping:**

| Alignment Level | Score Contribution |
|---|---|
| `ALIGNMENT-HIGH` | 100 |
| `ALIGNMENT-MEDIUM` | 60 |
| `ALIGNMENT-LOW` | 20 |

The alignment score stored on the officer profile is a running average recomputed on each `record-policy-update` call using:

```
new-alignment = ((old-alignment * old-count) + new-alignment-score) / (old-count + 1)
```

---

## Error Codes

| Code | Constant | Cause |
|---|---|---|
| `u100` | `ERR-NOT-AUTHORIZED` | Caller lacks required permissions |
| `u101` | `ERR-OFFICER-NOT-FOUND` | No officer registered under the given ID or address |
| `u102` | `ERR-OFFICER-EXISTS` | The principal is already registered as an officer |
| `u103` | `ERR-INVALID-SCORE` | Score value is outside the 0-100 range |
| `u104` | `ERR-INVALID-PARAMS` | A required string parameter is empty or an enum value is out of range |
| `u105` | `ERR-RECORD-NOT-FOUND` | No enforcement or policy record found for the given ID |
| `u106` | `ERR-ALREADY-REVIEWED` | The enforcement record has already been reviewed |
| `u107` | `ERR-INVALID-STATUS` | The supplied status code is not one of the valid constants |
| `u108` | `ERR-NOT-ACTIVE` | The officer is not in `STATUS-ACTIVE`; submission is blocked |

---

## Installation

### Prerequisites

- [Clarinet](https://github.com/hirosystems/clarinet) version 2.x or later
- [Node.js](https://nodejs.org/) 18 or later (for the Clarinet test runner)
- [Git](https://git-scm.com/)

### Steps

1. Clone the repository.

```bash
git clone https://github.com/your-org/regmark.git
cd regmark
```

2. Verify Clarinet is installed.

```bash
clarinet --version
```

3. Install project dependencies if a `package.json` is present.

```bash
npm install
```

4. Check the contract for syntax errors and type correctness.

```bash
clarinet check
```

---

## Testing

Run the full test suite using the Clarinet test runner.

```bash
clarinet test
```

To run a single test file:

```bash
clarinet test tests/regmark_test.ts
```

To open an interactive Clarinet console session for manual exploration:

```bash
clarinet console
```

Example console interactions:

```clarity
;; Register an officer
(contract-call? .regmark register-officer 'ST1PQHQKV0RJXZFY1DGX8MNSNYVE3VGZJSRTPGZGM "Alice Nguyen" "Risk & Compliance")

;; Submit an enforcement action
(contract-call? .regmark submit-enforcement u1 "CASE-2024-001" "Flagged undisclosed related-party transaction")

;; Review the enforcement
(contract-call? .regmark review-enforcement u1 u1 "Confirmed after independent audit review")

;; Record a policy update
(contract-call? .regmark record-policy-update u1 "POL-AML-2024-03" "Updated AML thresholds per FinCEN guidance" u1)

;; Get the full scorecard
(contract-call? .regmark get-scorecard u1)
```

---

## Deployment

### Devnet (Local)

1. Start a local Stacks devnet.

```bash
clarinet integrate
```

2. The contract is deployed automatically from `Clarinet.toml` to the devnet deployer address.

### Testnet

1. Ensure you have a funded testnet wallet. Export the mnemonic as an environment variable or reference your `--secret-key`.

2. Deploy using the Clarinet deploy command targeting testnet.

```bash
clarinet deploy --testnet
```

3. Confirm the deployment transaction in the [Stacks Explorer](https://explorer.hiro.so/?chain=testnet) using the returned transaction ID.

4. Once confirmed, set initial auditors by calling `set-auditor` from the deployer address.

```bash
clarinet call --testnet .regmark set-auditor ST2AUDITOR_ADDRESS true
```

### Mainnet

1. Audit the contract with a qualified smart-contract security auditor before any mainnet deployment.

2. Deploy using the mainnet flag.

```bash
clarinet deploy --mainnet
```

3. Verify the contract source on the Stacks Explorer contract verification interface.

4. Transfer or document the deployer address (`CONTRACT-OWNER`) securely, as it holds exclusive rights to `set-auditor` and `set-alignment-score`.

---

## Security Considerations

- **Owner key custody**: The `CONTRACT-OWNER` constant is set to `tx-sender` at deploy time. Loss of access to this key permanently blocks admin operations. Use a multisig or hardware wallet for mainnet deployments.
- **Auditor trust**: Authorized auditors can register officers, submit enforcements, and record reviews. Grant auditor privileges only to known, trusted principals.
- **Integer arithmetic**: Clarity uses unsigned integers. All division operations may truncate fractional results, producing floor values. This is expected behavior for the scoring model.
- **Immutable records**: Enforcement and policy records cannot be deleted or amended after creation. Only the outcome of a pending enforcement can be updated, and only once.
- **No cross-contract calls**: RegMark does not call any external contracts, removing re-entrancy and dependency risks.
- **Block height timestamps**: All timestamps are recorded as Stacks block heights, not wall-clock time. Off-chain consumers should convert using average block times where calendar time is needed.