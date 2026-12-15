# Spark Prime Vault (`spPRIME`)

An upgradeable (UUPS), yield-accruing vault token denominated in an underlying asset (e.g., USDC) that holds its liquidity in an ERC-4626 savings sleeve (e.g., `spUSDC`), featuring asynchronous FIFO queues for deposits, deposit cancellations, and redemptions in capacity- and liquidity-constrained environments.

`totalAssets()` (`totalSupply * nowChi() / RAY`) is the value owed to share holders at the administered rate, not the assets held by the vault. The vault's savings share balance also backs pending deposits and cancellations, and `TAKER_ROLE` can move it out for external allocation, so it does not track `totalAssets()`.

The vault token is a standard ERC-20 (with EIP-2612-style `permit`, supporting both EOA and ERC-1271 signatures) whose `decimals` match the underlying asset. Transfers to the zero address or to the vault itself are rejected, and `FROZEN` accounts cannot send, receive, or execute transfers of vault tokens.

> [!WARNING]
> **THIS VAULT IS INTENDED TO BE USED WITH `spark-vaults-v2@v1.0.1` AS THE `savings` VAULT. ANY OTHER `savings` IMPLEMENTATION SHOULD BE REVIEWED FROM FIRST PRINCIPLES.**
>
> If another vault is used, it must AT LEAST adhere to these standards:
>
> **Savings vault**
>
> - `redeem(shares, receiver, owner)` succeeds for any amount, including zero shares, or shares that round to zero assets. This is because processing the redeem and cancellation queues can call `redeem` with 0 or dust amounts that are worth zero assets.
> - `maxWithdraw(address(this))` and `maxRedeem(address(this))` return amounts that a `redeem` in the same block will honour in full.
> - No deposit or exit fee. `convertToAssets`, `convertToShares`, and the executed amounts agree up to rounding, and the full asset amount reaches the receiver.
> - The share price never decreases.
> - Redemptions are synchronous and pay out to an arbitrary receiver.
> - `deposit` accepts the vault as both caller and receiver.
>
> **Underlying asset**
>
> - `transfer` succeeds for any amount, including zero.

## Core Mechanisms

### 1. Rate Accumulator (`chi` & `vsr`)

- Yield accrues continuously via the Vault Savings Rate (`vsr`), a per-second compounding factor (ray).
- `drip()` (public) compounds accumulated interest into the accumulator `chi`. It is also invoked by `setVSR`, `impair`, `requestRedeem`, `processPendingDeposits`, and `processPendingRedeems`. `requestDeposit`, `requestDepositCancellation`, and `processPendingDepositCancellations` do **not** drip.
- Share-to-asset conversion: `assets = shares * nowChi() / RAY`, where `nowChi()` is the up-to-date `chi` without writing state.
- Initialized with `chi = vsr = minVSR = maxVSR = RAY` (0% yield) until the admin sets bounds and `OPERATOR_ROLE` sets a rate.
- `vsr` must stay within `[minVSR, maxVSR]`. Bounds are configured by `DEFAULT_ADMIN_ROLE` with `minVSR >= RAY` and `maxVSR <= MAX_VSR` (100% APY).
- **Loss Realization**: While paused, `LOSS_MANAGER_ROLE` can call `impair(assets_)` to settle the pending drip and rewrite `chi` so that `totalAssets` is decremented by `assets_`. Pausing first blocks deposit and redeem requests and their processing so they cannot front-run the impairment; deposit cancellations remain available while paused. `assets_` must be nonzero and at most `totalAssets`, and `totalSupply` must be non-zero. Impairing the full `totalAssets` sets `chi` to zero and bricks `convertToShares` (and deposit/redeem processing) until an upgrade. Gains are not booked on-chain; yield reaches holders only through the VSR.

### 2. Deposits & Deposit Queue

Deposits are two-step: the user's assets go to the savings sleeve immediately, and vault shares are minted once there is capacity.

- **Request**: `requestDeposit(assets, referral)` (callable only by `REGISTERED` accounts) pulls `assets` from the caller (`owner`), deposits them into the savings vault (`spUSDC`), and queues a request denominated in **savings shares**. Requires `assets >= minDeposit`. Emits `Referral` (with the integrator's `referral` code) and `DepositRequest`.
- **Queueing**: The request waits in the FIFO `_depositRequests` queue until processed by `OPERATOR_ROLE`. Queued depositors keep earning savings yield while waiting, since the vault holds their savings shares.
- **Capacity**: Fills are bounded by `availableCapacity() = maxCapacity - totalSupply` (floored at 0), converted to assets at `nowChi()` and then to savings shares.
- **Processing**: `OPERATOR_ROLE` calls `processPendingDeposits(maxSavingsShares, maxRequests)`. Savings shares are converted to assets and then minted as `spPrime` to each request's `owner` at the current `chi`. Requests can be **partially filled**; a partially filled request stays at the head of the queue. If a visited non-cancelled request's `owner` does not have `REGISTERED` status, `processPendingDeposits` reverts with `AccountNotRegistered` until `OPERATOR_ROLE` cancels it.

### 3. Deposit Cancellation & Cancellation Queue

- **Request**: `requestDepositCancellation(requestId, savingsShares)` can be called on a still-pending deposit by the request's `owner` if they have `REGISTERED` status, or by `OPERATOR_ROLE` for any pending deposit request regardless of the `owner`'s status. `savingsShares` must be at least `minDepositCancellation` (for a partial cancellation request) and at most the request's unfilled savings shares; they move to the FIFO `_depositCancellationRequests` queue.
- **Partial cancellation**: If all unfilled savings shares are cancelled, the deposit request is removed. Otherwise it keeps the rest and its position in the deposit queue.
- **Cleanup**: Fully cancelled entries (zero shares) stay in the deposit queue until `processPendingDeposits` skips over them, which happens even when there is no available capacity.
- **Processing**: `OPERATOR_ROLE` calls `processPendingDepositCancellations(maxSavingsShares, maxRequests)`, which redeems the savings shares for the underlying asset and sends it to the `owner` (if `REGISTERED`, otherwise crediting `claimableAssetsOf[owner]`). Bounded by what the savings vault can redeem (`maxRedeem`). Because the refund is made from the queued savings shares, it includes all savings yield accrued while queued. Partial fills are supported.

### 4. Redemptions & Redeem Queue

- **Request**: `requestRedeem(shares)` (callable only by `REGISTERED` accounts) transfers `shares` from the caller (`owner`) into the vault and requires `shares >= minRedeem` (checked before the fee).
- **Redeem Fee**: The fee is taken **upfront in shares**: `fee = ceil(shares * redeemFeeRate / WAD)` is burned immediately, and only `shares - fee` is queued. The rate is locked in at request time. Emits `RedeemRequest(requestId, owner, sharesToBurn, feeSharesBurned)`.
- **Queueing**: Queued shares are escrowed in the vault (counted in `pendingRedeemShares`) and keep earning vault yield until processed.
- **Processing**: `OPERATOR_ROLE` calls `processPendingRedeems(maxShares, maxRequests)`. Bounded by `availableLiquidAssets()` (the savings vault's `maxWithdraw` for the vault). For each fill, the escrowed shares are burned, their value is converted to savings shares (rounding down, so rounding stays with the vault), and those savings shares are redeemed from the savings vault straight to the `owner` (if `REGISTERED`, otherwise crediting `claimableAssetsOf[owner]`). Partial fills are supported.

### 5. Handling Failing Redemptions & Claims

- Assets are paid out to `REGISTERED` owners by the savings vault directly. If the `owner` is not `REGISTERED` (i.e., `NONE` or `FROZEN`), the direct redemption to the owner is skipped; instead, the assets are redeemed directly to the vault and credited to `claimableAssetsOf[owner]`. The same fallback also occurs if the redemption of savings shares to a `REGISTERED` owner fails, so a failing request cannot block the queue. Emits `ClaimableAssetsIncreased`.
- `claim(owner)` is permissionless for non-`FROZEN` accounts (reverts if either the caller or `owner` has `FROZEN` status) and always sends the assets to `owner`; it reverts if transferring the assets to `owner` fails.
- If the fallback redemption to the vault also fails (e.g. the savings vault reverted for some reason or the vault itself cannot receive), the whole `process*` call reverts.

### 6. Liquidity

- **`take(savingsShares)`**: The `TAKER_ROLE` can transfer any **savings shares** (e.g., `spUSDC`) held by the vault, including those backing pending deposits and cancellations, to itself for external allocation. Reverts if the amount exceeds the vault's balance. Emits `Take`.

### 7. Queue Mechanics

- All three queues (deposit, deposit cancellation, redeem) are FIFO and are processed with `maxRequests` bounding the number of entries visited per call, so processing can be batched.
- Each queue's head is tracked by a processed counter (`processedDepositCount`, `processedDepositCancellationCount`, `processedRedeemCount`); fully filled entries are deleted and the head advances past them (for deposits, `processPendingDeposits` also advances past fully cancelled entries).
- Aggregate pending amounts are tracked in `pendingDepositSavingsShares` (use this to check whether active deposits are waiting), `pendingCancelledDepositSavingsShares`, and `pendingRedeemShares`. `totalClaimable` tracks the sum of `claimableAssetsOf`.
- Pending requests can be inspected with `pending{Deposit,DepositCancellation,Redeem}RequestsLength()` (for deposits, includes fully cancelled entries not yet skipped over by `processPendingDeposits`), `getPending{Deposit,DepositCancellation,Redeem}Request(requestId)` (reverts with `InvalidRequestId` if outside the pending range), `pending*Requests()` (full pending list; the deposit list can include fully cancelled entries with zero shares), or `getPending*Requests(startId, length)`. The ranged getter reverts if `startId` is before the queue head (`StartIdTooSmall`) or greater than the queue length (`StartIdTooLarge`); `length` is clamped to the entries available, so overshooting or a `length` of zero returns a shorter or empty array rather than reverting.

### 8. Pausing

- `PAUSER_ROLE` can `pause`; `UNPAUSER_ROLE` can `unpause`.
- While paused, `requestDeposit`, `requestRedeem`, `processPendingDeposits`, and `processPendingRedeems` revert.
- Deposit cancellations stay available so `REGISTERED` depositors can always exit (for `NONE` and `FROZEN` owners, only `OPERATOR_ROLE` can request a cancellation): `requestDepositCancellation` and `processPendingDepositCancellations` work while paused. `claim`, `take`, `drip`, `setAccountStatus`, and ERC-20 transfers/approvals also remain available.
- `impair` can only be called while paused.

### 9. Account Statuses

Every address has an `AccountStatus` stored in `accountStatusOf` (defaulting to `NONE`), which `WARDEN_ROLE` can update for any address (other than the zero address and the vault itself) via `setAccountStatus(account, status)` (emitting `AccountStatusSet`). Anyone can call `requestRegistration(account)` (including while paused and regardless of account status) to emit `RegistrationRequest(caller, account)` without modifying `accountStatusOf`:

- **`NONE`** (default): Cannot call `requestDeposit`, `requestDepositCancellation` (as request owner), or `requestRedeem`, and cannot have pending deposits filled (`processPendingDeposits` reverts if it reaches a non-cancelled deposit belonging to a non-`REGISTERED` owner until `OPERATOR_ROLE` cancels it). Non-`FROZEN`, so it can send/receive `spPrime` tokens and call/receive `claim`. When its pending cancellations or redemptions are processed, assets are redeemed to the vault and credited to `claimableAssetsOf` instead of sent directly.
- **`REGISTERED`**: Can call `requestDeposit`, `requestRedeem`, and `requestDepositCancellation` (for its own deposit requests), have pending deposits filled, send/receive `spPrime` tokens, call/receive `claim`, and receive direct asset payouts when cancellations or redemptions are processed.
- **`FROZEN`**: Blocked from calling `requestDeposit`, `requestDepositCancellation` (as request owner), or `requestRedeem`, having pending deposits filled, sending/receiving/executing `spPrime` token transfers (`transfer`, `transferFrom`), and calling/receiving `claim`. When its pending cancellations or redemptions are processed, assets are redeemed to the vault and credited to `claimableAssetsOf` (where they remain non-claimable while `FROZEN`). `OPERATOR_ROLE` can call `requestDepositCancellation` on its behalf (as well as for `NONE` or `REGISTERED` owners).

### 10. Savings Vault Assumptions

The vault is designed for Spark Vault V2 savings vaults (e.g., `spUSDC`) and relies on the following:

- **Deposits from the vault are accepted**: `requestDeposit` deposits into the savings vault with the vault as caller and receiver. It reverts if the vault holds the savings vault's `TAKER_ROLE` (Spark Vault V2 rejects deposits from takers) or if the deposit would exceed the savings vault's deposit cap.
- **No fees**: `convertToShares`/`convertToAssets` are used for pricing, so deposits and redemptions must not charge fees.
- **Share price never falls**: savings shares are worth at least as many assets over time.
- **`maxRedeem`/`maxWithdraw` are honoured**: amounts within these bounds can be redeemed in the same transaction (`maxWithdraw` sizes redeem fills, `maxRedeem` sizes cancellation fills).
- **Synchronous payout**: `redeem` delivers assets in the same call.
- **Zero amounts succeed**: `redeem` of zero (or of dust that converts to zero assets) does not revert, and the asset accepts zero-value transfers. Queue remainders can produce such calls.

---

## Configuration

| Parameter                | Setter (role)                                      | Notes                                                                     |
| ------------------------ | -------------------------------------------------- | ------------------------------------------------------------------------- |
| `maxCapacity`            | `setCapacity` (`OPERATOR_ROLE`)                    | Max `totalSupply` used to size deposit fills. At most `uint128` max.      |
| `minDeposit`             | `setMinDeposit` (`DEFAULT_ADMIN_ROLE`)             | Minimum assets per `requestDeposit`. Nonzero.                             |
| `minDepositCancellation` | `setMinDepositCancellation` (`DEFAULT_ADMIN_ROLE`) | Minimum savings shares per partial `requestDepositCancellation`. Nonzero. |
| `minRedeem`              | `setMinRedeem` (`DEFAULT_ADMIN_ROLE`)              | Minimum shares per `requestRedeem`. Nonzero.                              |
| `minVSR`/`maxVSR`        | `setVSRBounds` (`DEFAULT_ADMIN_ROLE`)              | `RAY <= minVSR <= maxVSR <= MAX_VSR`.                                     |
| `vsr`                    | `setVSR` (`OPERATOR_ROLE`)                         | Must be within `[minVSR, maxVSR]`; drips before updating.                 |
| `maxRedeemFeeRate`       | `setMaxRedeemFeeRate` (`DEFAULT_ADMIN_ROLE`)       | Wad; capped by the `MAX_REDEEM_FEE` constant (1%).                        |
| `redeemFeeRate`          | `setRedeemFeeRate` (`REDEEM_FEE_SETTER_ROLE`)      | Wad; must be `<= maxRedeemFeeRate`.                                       |

---

## Roles & Permissions

| Role                         | Permitted Actions                                                                                                                             | Description                                                                                                                           |
| ---------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------- |
| **`DEFAULT_ADMIN_ROLE`**     | `setMaxRedeemFeeRate`, `setMinDeposit`, `setMinDepositCancellation`, `setMinRedeem`, `setVSRBounds`, `upgradeToAndCall` (`_authorizeUpgrade`) | Governs vault parameters, bounds, and contract upgrades.                                                                              |
| **`LOSS_MANAGER_ROLE`**      | `impair`                                                                                                                                      | Writes down `totalAssets` (and by extension `chi`) to realize a loss (only while paused). Cannot increase `chi`.                      |
| **`WARDEN_ROLE`**            | `setAccountStatus`                                                                                                                            | Sets account statuses to enable or disable requests and transfers.                                                                    |
| **`OPERATOR_ROLE`**          | `setCapacity`, `setVSR`                                                                                                                       | Sets deposit capacity, and the Vault Savings Rate within configured bounds.                                                           |
| **`OPERATOR_ROLE`**          | `processPendingDeposits`, `processPendingDepositCancellations`, `processPendingRedeems`, `requestDepositCancellation`                         | Settles the request queues (deposits and redeems only while unpaused) and cancels pending deposits.                                   |
| **`TAKER_ROLE`**             | `take`                                                                                                                                        | Withdraws any savings shares held by the vault, including those backing pending deposits and cancellations, for portfolio allocation. |
| **`REDEEM_FEE_SETTER_ROLE`** | `setRedeemFeeRate`                                                                                                                            | Configures the redemption fee rate (≤ `maxRedeemFeeRate`).                                                                            |
| **`PAUSER_ROLE`**            | `pause`                                                                                                                                       | Emergency pause of deposit/redeem requests and their processing (deposit cancellations stay available).                               |
| **`UNPAUSER_ROLE`**          | `unpause`                                                                                                                                     | Unpause of requests and queue processing.                                                                                             |
| **`REGISTERED` accounts**    | `requestDeposit`, `requestRedeem`, `requestDepositCancellation` (as request `owner`)                                                          | Only `REGISTERED` accounts can create deposit or redeem requests, or cancel their own deposit requests.                               |
| **Non-`FROZEN` accounts**    | `claim`, ERC-20 (`transfer`, `transferFrom`)                                                                                                  | Both `NONE` and `REGISTERED` accounts can send/receive `spPrime` tokens and claim assets (`FROZEN` accounts are blocked).             |
| **Public / Permissionless**  | `requestRegistration`, `approve`, `permit`, `drip`, view functions                                                                            | Registration request signaling, token approvals, rate accrual, and read-only queries.                                                 |

`AccessControlEnumerable` is used, so role members can be enumerated on-chain.

---
