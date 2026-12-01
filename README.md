# Spark Prime Vault (`spPRIME`)

An upgradeable (UUPS), yield-accruing vault token denominated in an underlying asset (e.g., USDC) that holds its liquidity in an ERC-4626 savings sleeve (e.g., `spUSDC`), featuring asynchronous FIFO queues for deposits, deposit cancellations, and redemptions in capacity- and liquidity-constrained environments.

`totalAssets()` (`totalSupply * chi`) is the value owed to share holders at the administered rate, not the assets held by the vault. The vault's savings share balance also backs pending deposits and cancellations, and `TAKER_ROLE` can move it out for external allocation, so it does not track `totalAssets()`.

The vault token is a standard ERC-20 (with EIP-2612-style `permit`, supporting both EOA and ERC-1271 signatures) whose `decimals` match the underlying asset. Transfers to the zero address or to the vault itself are rejected.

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
- `drip()` (public) compounds accumulated interest into the accumulator `chi`. It is also invoked by `setVSR`, `impair`, `requestDeposit`, `requestRedeem`, and all `process*` functions. `requestDepositCancellation` does **not** drip.
- Share-to-asset conversion: `assets = shares * nowChi() / RAY`, where `nowChi()` is the up-to-date `chi` without writing state.
- Initialized with `chi = vsr = minVSR = maxVSR = RAY` (0% yield) until the admin sets bounds and `OPERATOR_ROLE` sets a rate.
- `vsr` must stay within `[minVSR, maxVSR]`. Bounds are configured by `DEFAULT_ADMIN_ROLE` with `minVSR >= RAY` and `maxVSR <= MAX_VSR` (100% APY).
- **Loss Realization**: While paused, `LOSS_MANAGER_ROLE` can call `impair(assets_)` to settle the pending drip and rewrite `chi` so that `totalAssets` is decremented by `assets_`. Pausing first blocks deposit and redeem requests and their processing so they cannot front-run the impairment; deposit cancellations remain available while paused. `assets_` must be nonzero and at most `totalAssets`, and `totalSupply` must be non-zero. Impairing the full `totalAssets` sets `chi` to zero and bricks every conversion until an upgrade. Gains are not booked on-chain; yield reaches holders only through the VSR.

### 2. User Registration & Freezing

Minting and burning are permissioned. Every user has a `userStatus`: `NONE` (the default), `WHITELISTED` or `BLACKLISTED`.

- **Registration**: A user asks to be whitelisted off-chain (in the front end). After the address is screened off-chain (e.g. Chainalysis), `COMPLIANCE_ROLE` calls `setUserRegistered(user)`, which sets the status to `WHITELISTED`.
- **Requests**: `requestDeposit`, `requestRedeem` and `requestDepositCancellation` revert with `NotWhitelisted` unless the caller is `WHITELISTED`. Requests have no `recipient`: shares and assets always go to the request `owner`.
- **Transfers**: Shares are freely transferable, including to users that are not registered, but a holder must be `WHITELISTED` to redeem them.
- **Freezing**: `COMPLIANCE_ROLE` calls `freezeUser(user)`, which sets the status to `BLACKLISTED`. A frozen user cannot send or receive shares, spend an allowance (`transferFrom`), make requests, or `claim`. Calling `setUserRegistered(user)` again unfreezes it.
- **Funds of frozen users**: All of a frozen user's funds end up as USDC in `claimableAssetsOf[user]`, which can only be claimed once the user is unfrozen.
  - `freezeUser` queues all of the user's shares for redemption, without a fee or minimum. They earn the VSR until processed, like any queued redeem.
  - A pending deposit request of a frozen user is never filled: `processPendingDeposits` moves it to the deposit cancellation queue. `COMPLIANCE_ROLE` can also cancel it on behalf of the user with `requestDepositCancellation`.
  - Deposit cancellation and redeem requests of a frozen user are still processed, but the assets are not sent. They are credited as claimable assets instead.

### 3. Deposits & Deposit Queue

Deposits are two-step: the user's assets go to the savings sleeve immediately, and vault shares are minted once there is capacity.

- **Request**: `requestDeposit(assets, referral)` pulls `assets` from the caller, deposits them into the savings vault (`spUSDC`) and queues a request denominated in **savings shares**. Requires a whitelisted caller and `assets >= minDeposit`. Emits `Referral` (with the integrator's `referral` code) and `DepositRequest`.
- **Instant Fill**: If the new request is the only pending deposit (nothing queued ahead of it) and capacity is available, it is processed within the same transaction.
- **Queueing**: Otherwise the request waits in the FIFO `_depositRequests` queue. Queued depositors keep earning savings yield while waiting, since the vault holds their savings shares.
- **Capacity**: Fills are bounded by `availableCapacity() = maxCapacity - totalSupply` (floored at 0), converted to savings shares.
- **Processing**: `OPERATOR_ROLE` calls `processPendingDeposits(maxSavingsShares, maxRequests)`. Savings shares are converted to assets and then minted as `spPrime` to each request's `owner` at the current `chi`. Requests can be **partially filled**; a partially filled request stays at the head of the queue.

### 4. Deposit Cancellation & Cancellation Queue

- **Request**: The request `owner` (only, while whitelisted) calls `requestDepositCancellation(requestId, savingsShares)` on a still-pending deposit. If the owner is frozen, only `COMPLIANCE_ROLE` can call it on the owner's behalf. `savingsShares` must be at least `minDepositCancellation` and at most the request's unfilled savings shares; they move to the FIFO `_depositCancellationRequests` queue.
- **Partial cancellation**: If all unfilled savings shares are cancelled, the deposit request is removed. Otherwise it keeps the rest and its position in the deposit queue.
- **Cleanup**: Fully cancelled entries (zero shares) stay in the deposit queue until `processPendingDeposits` (or an instant fill) skips over them, which happens even when there is no available capacity. An instant fill is still possible behind cancelled entries, since it depends on `pendingDepositSavingsShares` rather than the queue length.
- **Processing**: `OPERATOR_ROLE` calls `processPendingDepositCancellations(maxSavingsShares, maxRequests)`, which redeems the savings shares for the underlying asset and sends it to the `owner`. Bounded by what the savings vault can redeem (`maxRedeem`). Because the refund is made from the queued savings shares, it includes all savings yield accrued while queued. Partial fills are supported.

### 5. Redemptions & Redeem Queue

Redemptions are always asynchronous (there is no instant fill).

- **Request**: `requestRedeem(shares)` transfers `shares` from the caller into the vault. Requires a whitelisted caller and `shares >= minRedeem` (checked before the fee).
- **Redeem Fee**: The fee is taken **upfront in shares**: `fee = ceil(shares * redeemFeeRate / WAD)` is burned immediately, and only `shares - fee` is queued. The rate is locked in at request time. Emits `RedeemRequest(requestId, owner, sharesToBurn, feeSharesBurned)`.
- **Queueing**: Queued shares are escrowed in the vault (counted in `pendingRedeemShares`) and keep earning vault yield until processed.
- **Processing**: `OPERATOR_ROLE` calls `processPendingRedeems(maxShares, maxRequests)`. Bounded by `availableLiquidAssets()` (the savings vault's `maxWithdraw` for the vault). For each fill, the escrowed shares are burned, their value is converted to savings shares (rounding down, so rounding stays with the vault), and those savings shares are redeemed from the savings vault straight to the `owner`. Partial fills are supported.

### 6. Handling Failing Redemptions & Claims

- Assets are paid out to request owners by the savings vault directly. If the owner is frozen, or the redemption of savings shares to the owner fails, the assets are instead redeemed to the vault and credited to `claimableAssetsOf[owner]`, so a failing request cannot block the queue. Emits `ClaimableAssetsIncreased`.
- `claim(account)` is permissionless and always sends the assets to `account`; it reverts while the account is frozen or transferring the assets to it fails.
- If the fallback redemption to the vault also fails (e.g. the savings vault is reverted for some reason or the vault itself cannot receive), the whole `process*` call reverts.

### 7. Liquidity

- **`take(savingsShares)`**: The `TAKER_ROLE` can transfer any **savings shares** (e.g., `spUSDC`) held by the vault, including those backing pending deposits and cancellations, to itself for external allocation. Reverts if the amount exceeds the vault's balance. Emits `Take`.

### 8. Queue Mechanics

- All three queues (deposit, deposit cancellation, redeem) are FIFO and are processed with `maxRequests` bounding the number of entries visited per call, so processing can be batched.
- Each queue's head is tracked by a processed counter (`processedDepositCount`, `processedDepositCancellationCount`, `processedRedeemCount`); fully filled entries are deleted and the head advances past them.
- Aggregate pending amounts are tracked in `pendingDepositSavingsShares`, `pendingCancelledDepositSavingsShares`, and `pendingRedeemShares`. `totalClaimable` tracks the sum of `claimableAssetsOf`.
- Pending requests can be inspected with `pending{Deposit,DepositCancellation,Redeem}RequestsLength()`, `getPending{Deposit,DepositCancellation,Redeem}Request(requestId)` (reverts with `InvalidRequestId` if outside the pending range), `pending*Requests()` (full pending list; the deposit list can include fully cancelled entries with zero shares), or `getPending*Requests(startId, length)`. The ranged getter reverts if `startId` is before the queue head (`StartIdTooSmall`) or greater than the queue length (`StartIdTooLarge`); `length` is clamped to the entries available, so overshooting or a `length` of zero returns a shorter or empty array rather than reverting.

### 9. Pausing

- `PAUSER_ROLE` can `pause`; `UNPAUSER_ROLE` can `unpause`.
- While paused, `requestDeposit`, `requestRedeem`, `processPendingDeposits`, and `processPendingRedeems` revert.
- Deposit cancellations stay available so depositors can always exit: `requestDepositCancellation` and `processPendingDepositCancellations` work while paused. `claim`, `take`, `drip`, and ERC-20 transfers/approvals also remain available.
- `impair` can only be called while paused.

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

| Parameter                | Setter (role)                                      | Notes                                                                |
| ------------------------ | -------------------------------------------------- | -------------------------------------------------------------------- |
| `maxCapacity`            | `setCapacity` (`OPERATOR_ROLE`)                    | Max `totalSupply` used to size deposit fills. At most `uint128` max. |
| `minDeposit`             | `setMinDeposit` (`DEFAULT_ADMIN_ROLE`)             | Minimum assets per `requestDeposit`. Nonzero.                        |
| `minDepositCancellation` | `setMinDepositCancellation` (`DEFAULT_ADMIN_ROLE`) | Minimum savings shares per `requestDepositCancellation`. Nonzero.    |
| `minRedeem`              | `setMinRedeem` (`DEFAULT_ADMIN_ROLE`)              | Minimum shares per `requestRedeem`. Nonzero.                         |
| `minVSR`/`maxVSR`        | `setVSRBounds` (`DEFAULT_ADMIN_ROLE`)              | `RAY <= minVSR <= maxVSR <= MAX_VSR`.                                |
| `vsr`                    | `setVSR` (`OPERATOR_ROLE`)                         | Must be within `[minVSR, maxVSR]`; drips before updating.            |
| `maxRedeemFeeRate`       | `setMaxRedeemFeeRate` (`DEFAULT_ADMIN_ROLE`)       | Wad; capped by the `MAX_REDEEM_FEE` constant (1%).                   |
| `redeemFeeRate`          | `setRedeemFeeRate` (`REDEEM_FEE_SETTER_ROLE`)      | Wad; must be `<= maxRedeemFeeRate`.                                  |

---

## Roles & Permissions

| Role                         | Permitted Actions                                                                                                                             | Description                                                                                                                           |
| ---------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------- |
| **`DEFAULT_ADMIN_ROLE`**     | `setMaxRedeemFeeRate`, `setMinDeposit`, `setMinDepositCancellation`, `setMinRedeem`, `setVSRBounds`, `upgradeToAndCall` (`_authorizeUpgrade`) | Governs vault parameters, bounds, and contract upgrades.                                                                              |
| **`LOSS_MANAGER_ROLE`**      | `impair`                                                                                                                                      | Writes down `totalAssets` (and by extension `chi`) to realize a loss (only while paused). Cannot increase `chi`.                      |
| **`COMPLIANCE_ROLE`**        | `setUserRegistered`, `freezeUser`, `requestDepositCancellation` (frozen owner only)                                                           | Whitelists users after off-chain screening, freezes and unfreezes them, and cancels the pending deposits of frozen users.             |
| **`OPERATOR_ROLE`**          | `setCapacity`, `setVSR`                                                                                                                       | Sets the deposit capacity and the Vault Savings Rate within configured bounds (`[minVSR, maxVSR]`).                                   |
| **`OPERATOR_ROLE`**          | `processPendingDeposits`, `processPendingDepositCancellations`, `processPendingRedeems`                                                       | Settles the deposit, deposit-cancellation, and redeem queues (deposits and redeems only while unpaused).                              |
| **`TAKER_ROLE`**             | `take`                                                                                                                                        | Withdraws any savings shares held by the vault, including those backing pending deposits and cancellations, for portfolio allocation. |
| **`REDEEM_FEE_SETTER_ROLE`** | `setRedeemFeeRate`                                                                                                                            | Configures the redemption fee rate (≤ `maxRedeemFeeRate`).                                                                            |
| **`PAUSER_ROLE`**            | `pause`                                                                                                                                       | Emergency pause of deposit/redeem requests and their processing (deposit cancellations stay available).                               |
| **`UNPAUSER_ROLE`**          | `unpause`                                                                                                                                     | Unpause of requests and queue processing.                                                                                             |
| **Whitelisted user**         | `requestDeposit`, `requestRedeem`, `requestDepositCancellation` (own requests)                                                                | Only whitelisted users can make requests, and only the `owner` of a deposit request can cancel it.                                    |
| **Public / Permissionless**  | `claim`, `drip`, ERC-20 (`approve`, `transfer`, `transferFrom`), `permit`, view functions                                                     | Transfers (not to or from frozen users), rate accrual, and claiming assets owed to owners whose payouts were held at process-time.    |

`AccessControlEnumerable` is used, so role members can be enumerated on-chain.

---
