// SPDX-License-Identifier: AGPL-3.0-or-later
pragma solidity ^0.8.34;

import {
    IAccessControlEnumerable
} from "../lib/oz/contracts/access/extensions/IAccessControlEnumerable.sol";

import { IERC20Metadata } from "../lib/oz/contracts/token/ERC20/extensions/IERC20Metadata.sol";
import { IERC20Permit }   from "../lib/oz/contracts/token/ERC20/extensions/IERC20Permit.sol";

interface ISparkPrimeVault is IERC20Metadata, IERC20Permit, IAccessControlEnumerable {

    /**********************************************************************************************/
    /*** Enums                                                                                  ***/
    /**********************************************************************************************/

    /**
     * @notice Represents the status of an account interacting with the vault.
     * @param  NONE       Default status. Cannot call `requestDeposit`, `requestRedeem`, or
     *                    `requestDepositCancellation` (as request owner), and cannot have pending
     *                    deposits filled. Non-`FROZEN`, so can send or receive vault tokens and
     *                    claim assets. Processed redemptions and cancellations credit
     *                    `claimableAssetsOf` instead of transferring directly.
     * @param  REGISTERED Allowed to call `requestDeposit`, `requestRedeem`, and
     *                    `requestDepositCancellation` (as request owner), have pending deposits
     *                    filled, and receive direct payouts when redemptions or cancellations are
     *                    processed.
     * @param  FROZEN     Blocked from `requestDeposit`, `requestRedeem`,
     *                    `requestDepositCancellation` (as request owner), having pending deposits
     *                    filled, sending, receiving, or executing vault token transfers, and
     *                    claiming or having assets claimed for it. Processed redemptions and
     *                    cancellations credit `claimableAssetsOf`.
     */
    enum AccountStatus {
        NONE,
        REGISTERED,
        FROZEN
    }

    /**********************************************************************************************/
    /*** Structs                                                                                ***/
    /**********************************************************************************************/

    /**
     * @notice Represents a request in one of the vault's queues.
     * @param  owner     The owner of the request (who receives the proceeds when filled) and, for
     *                   deposit requests, can cancel it while `REGISTERED`.
     * @param  timestamp The timestamp of the request [unix epoch time].
     * @param  shares    The unfilled shares of the request, savings shares for deposit and deposit
     *                   cancellation requests, vault shares for redeem requests.
     */
    struct Request {
        address owner;
        uint64  timestamp;
        uint256 shares;
    }

    /**********************************************************************************************/
    /*** Events                                                                                 ***/
    /**********************************************************************************************/

    /**
     * @notice Emitted when an account's status is updated.
     * @param  caller  The address that updated the account status
     * @param  account The address whose status was updated
     * @param  status  The new status of `account`
     */
    event AccountStatusSet(
        address       indexed caller,
        address       indexed account,
        AccountStatus         status
    );

    /**
     * @notice Emitted when the maximum capacity is updated.
     * @param  caller   The address that updated the maximum capacity
     * @param  capacity The new maximum capacity [share units]
     */
    event CapacitySet(address indexed caller, uint256 capacity);

    /**
     * @notice Emitted when an owner's claimable assets are transferred to them.
     * @param  owner  The address receiving the assets
     * @param  assets The amount of assets transferred [asset units]
     */
    event Claim(address indexed owner, uint256 assets);

    /**
     * @notice Emitted when assets that could not be sent to an owner are credited to them as
     *         claimable assets.
     * @param  owner    The address credited with the claimable assets
     * @param  increase The amount of claimable assets credited [asset units]
     */
    event ClaimableAssetsIncreased(address indexed owner , uint256 increase);

    /**
     * @notice Emitted when a deposit request is filled, fully or partially.
     * @param  requestId             The ID of the deposit request
     * @param  owner                 The owner of the deposit request receiving the minted shares
     * @param  savingsSharesConsumed The amount of savings shares filled [savings share units]
     * @param  assetsConverted       The asset value of the filled savings shares [asset units]
     * @param  sharesMinted          The amount of vault shares minted to the owner [share units]
     */
    event Deposit(
        uint256 indexed requestId,
        address indexed owner,
        uint256         savingsSharesConsumed,
        uint256         assetsConverted,
        uint256         sharesMinted
    );

    /**
     * @notice Emitted when a deposit cancellation request is filled, fully or partially.
     * @param  requestId           The ID of the deposit cancellation request
     * @param  owner               The owner of the deposit cancellation request receiving the assets
     * @param  savingsSharesBurned The amount of savings shares redeemed [savings share units]
     * @param  assetsReceived      The amount of assets sent to, or made claimable by, the owner
     *                             [asset units]
     */
    event DepositCancellation(
        uint256 indexed requestId,
        address indexed owner,
        uint256         savingsSharesBurned,
        uint256         assetsReceived
    );

    /**
     * @notice Emitted when savings shares of a deposit request are cancelled, fully or partially,
     *         and moved to the deposit cancellation queue.
     * @param  caller           The address that requested the deposit cancellation
     * @param  depositRequestId The ID of the deposit request
     * @param  cancelRequestId  The ID of the new deposit cancellation request
     * @param  owner            The owner of the deposit request to receive the assets when the
     *                          cancellation is filled
     * @param  sharesCancelled  The amount of savings shares cancelled [savings share units]
     */
    event DepositCancellationRequest(
        address indexed caller,
        uint256 indexed depositRequestId,
        uint256 indexed cancelRequestId,
        address         owner,
        uint256         sharesCancelled
    );

    /**
     * @notice Emitted when a deposit is requested.
     * @param  requestId           The ID of the deposit request
     * @param  owner               The address that created the request and receives the shares when
     *                             filled
     * @param  assetsDeposited     The amount of assets deposited [asset units]
     * @param  savingsSharesMinted The amount of savings shares received for the assets
     *                             [savings share units]
     */
    event DepositRequest(
        uint256 indexed requestId,
        address indexed owner,
        uint256         assetsDeposited,
        uint256         savingsSharesMinted
    );

    /**
     * @notice Emitted during initialization and every time `drip()` is called at a new `rho`.
     * @param  chi  The new rate accumulator value after the drip operation [ray]
     * @param  diff The difference in total assets due to the rate accumulation [asset units]
     */
    event Drip(uint192 chi, uint256 diff);

    /**
     * @notice Emitted when the maximum redeem fee rate is updated.
     * @param  caller The address that updated the maximum redeem fee rate
     * @param  fee    The new maximum redeem fee rate [wad]
     */
    event MaxRedeemFeeRateSet(address indexed caller, uint256 fee);

    /**
     * @notice Emitted when the minimum deposit cancellation is updated.
     * @param  caller                 The address that updated the minimum deposit cancellation
     * @param  minDepositCancellation The new minimum deposit cancellation [savings share units]
     */
    event MinDepositCancellationSet(address indexed caller, uint256 minDepositCancellation);

    /**
     * @notice Emitted when the minimum deposit is updated.
     * @param  caller     The address that updated the minimum deposit
     * @param  minDeposit The new minimum deposit [asset units]
     */
    event MinDepositSet(address indexed caller, uint256 minDeposit);

    /**
     * @notice Emitted when the minimum redeem is updated.
     * @param  caller    The address that updated the minimum redeem
     * @param  minRedeem The new minimum redeem [share units]
     */
    event MinRedeemSet(address indexed caller, uint256 minRedeem);

    /**
     * @notice Emitted when the vault is paused.
     * @param  caller The address that paused the vault
     */
    event Paused(address indexed caller);

    /**
     * @notice Emitted when pending deposits are processed.
     * @param  caller           The address that processed the pending deposits
     * @param  maxSavingsShares The maximum amount of savings shares processed
     * @param  maxRequests      The maximum number of requests processed
     */
    event ProcessPendingDeposits(
        address indexed caller,
        uint256         maxSavingsShares,
        uint256         maxRequests
    );

    /**
     * @notice Emitted when pending deposit cancellations are processed.
     * @param  caller           The address that processed the pending deposit cancellations
     * @param  maxSavingsShares The maximum amount of savings shares processed
     * @param  maxRequests      The maximum number of requests processed
     */
    event ProcessPendingDepositCancellations(
        address indexed caller,
        uint256         maxSavingsShares,
        uint256         maxRequests
    );

    /**
     * @notice Emitted when pending redemptions are processed.
     * @param  caller           The address that processed the pending redemptions
     * @param  maxShares        The maximum amount of shares processed
     * @param  maxRequests      The maximum number of requests processed
     */
    event ProcessPendingRedeems(
        address indexed caller,
        uint256         maxShares,
        uint256         maxRequests
    );

    /**
     * @notice Emitted when a redeem request is filled, fully or partially.
     * @param  requestId           The ID of the redeem request
     * @param  owner               The owner of the redeem request receiving the assets
     * @param  sharesBurned        The amount of vault shares burned [share units]
     * @param  savingsSharesBurned The amount of savings shares redeemed [savings share units]
     * @param  assetsReceived      The amount of assets sent to, or made claimable by, the owner
     *                             [asset units]
     */
    event Redeem(
        uint256 indexed requestId,
        address indexed owner,
        uint256         sharesBurned,
        uint256         savingsSharesBurned,
        uint256         assetsReceived
    );

    /**
     * @notice Emitted when the redeem fee rate is updated.
     * @param  caller The address that updated the redeem fee rate
     * @param  fee    The new redeem fee rate [wad]
     */
    event RedeemFeeRateSet(address indexed caller, uint256 fee);

    /**
     * @notice Emitted when a redemption is requested.
     * @param  requestId       The ID of the redeem request
     * @param  owner           The address that created the request and receives the assets when
     *                         filled
     * @param  sharesToBurn    The amount of vault shares transferred in, including the fee
     *                         [share units]
     * @param  feeSharesBurned The amount of vault shares burned as the redeem fee [share units]
     */
    event RedeemRequest(
        uint256 indexed requestId,
        address indexed owner,
        uint256         sharesToBurn,
        uint256         feeSharesBurned
    );

    /**
     * @notice Emitted when a deposit is requested with referral tracking.
     * @param  referral  The referral ID (16-bit) used for tracking user acquisition
     * @param  requestId The ID of the deposit request
     * @param  owner     The address that created the request and receives the shares when filled
     * @param  assets    The amount of underlying assets deposited [asset units]
     */
    event Referral(
        uint16  indexed referral,
        uint256 indexed requestId,
        address         owner,
        uint256         assets
    );

    /**
     * @notice Emitted when a registration is requested.
     * @param  caller  The address that requested registration
     * @param  account The address to register
     */
    event RegistrationRequest(address indexed caller, address indexed account);

    /**
     * @notice Emitted when savings shares are withdrawn from the vault by accounts with
     *         `TAKER_ROLE`.
     * @param  caller The address that withdrew the savings shares
     * @param  shares The amount of savings shares withdrawn from the vault [savings share units]
     */
    event Take(address indexed caller, uint256 shares);

    /**
     * @notice Emitted when the vault is impaired.
     * @param  caller The address that impaired the total assets
     * @param  chi    The new rate accumulator value after the impairment [ray]
     * @param  assets The impairment amount [asset units]
     */
    event Impairment(address indexed caller, uint192 chi, uint256 assets);

    /**
     * @notice Emitted when the vault is unpaused.
     * @param  caller The address that unpaused the vault
     */
    event Unpaused(address indexed caller);

    /**
     * @notice Emitted when the bounds for the Vault Savings Rate (VSR) are updated.
     * @param  caller The address that updated the bounds
     * @param  minVSR The new minimum allowed VSR value [ray]
     * @param  maxVSR The new maximum allowed VSR value [ray]
     */
    event VSRBoundsSet(address indexed caller, uint256 minVSR, uint256 maxVSR);

    /**
     * @notice Emitted when the Vault Savings Rate (VSR) is updated.
     * @param  caller The address that updated the VSR
     * @param  vsr    The new VSR value after the update [ray]
     */
    event VSRSet(address indexed caller, uint256 vsr);

    /**********************************************************************************************/
    /*** Custom Errors                                                                          ***/
    /**********************************************************************************************/

    /// @notice Thrown when an account has `FROZEN` status.
    error AccountFrozen();

    /// @notice Thrown when an account does not have `REGISTERED` status.
    error AccountNotRegistered();

    /// @notice Thrown when the deposit amount is below the minimum deposit.
    error BelowMinDeposit();

    /**
     * @notice Thrown when the partial deposit cancellation amount is below the minimum deposit
     *         cancellation.
     */
    error BelowMinDepositCancellation();

    /**
     * @notice Thrown when the redeem amount is zero or below the minimum redeem for a partial
     *         balance redemption.
     */
    error BelowMinRedeem();

    /// @notice Thrown when the capacity is set above `type(uint128).max`.
    error CapacityTooHigh();

    /// @notice Thrown when the redeem fee rate is above the maximum redeem fee rate.
    error FeeTooHigh();

    /// @notice Thrown when the impairment amount is greater than total assets.
    error ImpairmentTooLarge();

    /// @notice Thrown when taking more savings shares than the vault holds.
    error InsufficientShares();

    /// @notice Thrown when an address is either zero or the vault itself.
    error InvalidAddress();

    /**
     * @notice Thrown when a request ID is past the end of the queue or, in the single-request
     *         getters, before the first unprocessed pending request.
     */
    error InvalidRequestId();

    /// @notice Thrown when an action requires the vault to be paused.
    error IsNotPaused();

    /// @notice Thrown when an action is attempted while the vault is paused.
    error IsPaused();

    /// @notice Thrown when the maximum redeem fee rate is above `MAX_REDEEM_FEE`.
    error MaxFeeTooHigh();

    /// @notice Thrown when the maximum VSR bound is above `MAX_VSR`.
    error MaxVSRTooHigh();

    /**
     * @notice Thrown when the VSR bounds are set such that the minimum is greater than the maximum.
     */
    error MinVSRGtMaxVSR();

    /// @notice Thrown when the minimum VSR bound is below `RAY`.
    error MinVSRTooLow();

    /**
     * @notice Thrown when the request has no unfilled shares because it was cancelled or already
     *         filled.
     */
    error NoRequest();

    /// @notice Thrown when the account has no claimable assets.
    error NothingToClaim();

    /// @notice Thrown when the caller is not the owner of the request.
    error NotRequestOwner();

    /// @notice Thrown when cancelling more savings shares than the deposit request has.
    error SavingsSharesTooHigh();

    /// @notice Thrown when a requested range of requests starts after the end of the queue.
    error StartIdTooLarge();

    /**
     * @notice Thrown when a requested range of requests starts before the first unprocessed
     *         pending request.
     */
    error StartIdTooSmall();

    /// @notice Thrown when the VSR is above the maximum allowed bound.
    error VSRTooHigh();

    /// @notice Thrown when the VSR is below the minimum allowed bound.
    error VSRTooLow();

    /// @notice Thrown when the impairment amount is zero.
    error ZeroImpairment();

    /// @notice Thrown when the minimum deposit is set to zero.
    error ZeroMinDeposit();

    /// @notice Thrown when the minimum deposit cancellation is set to zero.
    error ZeroMinDepositCancellation();

    /// @notice Thrown when the minimum redeem is set to zero.
    error ZeroMinRedeem();

    /**********************************************************************************************/
    /*** Initialization and upgradeability                                                      ***/
    /**********************************************************************************************/

    /**
     * @notice Initializes the vault implementation with core configuration.
     * @dev    Can only be called once. Sets the asset and decimals from `savings_`, sets
     *         `chi`/`vsr`/`minVSR`/`maxVSR` to RAY, sets `rho` to `block.timestamp`, grants
     *         `DEFAULT_ADMIN_ROLE` to `admin_`, sets the minimum deposit, deposit cancellation and
     *         redeem amounts, and approves `savings_` to spend the vault's assets. All minimums
     *         must be nonzero.
     * @param  savings_                The address of the ERC-4626 savings vault the deposited
     *                                 assets are held in
     * @param  name_                   The name of the vault token
     * @param  symbol_                 The symbol of the vault token
     * @param  admin_                  The address to be granted the admin role
     * @param  minDeposit_             The minimum amount of assets for a deposit request
     *                                 [asset units]
     * @param  minDepositCancellation_ The minimum amount of savings shares for a partial deposit
     *                                 cancellation request [savings share units]
     * @param  minRedeem_              The minimum amount of shares for a partial redeem request
     *                                 [share units]
     */
    function initialize(
        address        savings_,
        string  memory name_,
        string  memory symbol_,
        address        admin_,
        uint256        minDeposit_,
        uint256        minDepositCancellation_,
        uint256        minRedeem_
    ) external;

    /**********************************************************************************************/
    /*** Admin external functions                                                               ***/
    /**********************************************************************************************/

    /**
     * @notice Sets the maximum redeem fee rate.
     * @dev    This function can only be called by accounts with `DEFAULT_ADMIN_ROLE`.
     *         The rate must be less than or equal to `MAX_REDEEM_FEE`. The current redeem fee rate
     *         is not changed, even if it is above the new maximum.
     * @param  feeRate_ The new maximum redeem fee rate [wad]
     */
    function setMaxRedeemFeeRate(uint256 feeRate_) external;

    /**
     * @notice Sets the minimum amount of assets for a deposit request.
     * @dev    This function can only be called by accounts with `DEFAULT_ADMIN_ROLE`.
     *         The minimum must be nonzero.
     * @param  minDeposit_ The new minimum deposit [asset units]
     */
    function setMinDeposit(uint256 minDeposit_) external;

    /**
     * @notice Sets the minimum amount of savings shares for a partial deposit cancellation request.
     * @dev    This function can only be called by accounts with `DEFAULT_ADMIN_ROLE`.
     *         The minimum must be nonzero.
     * @param  minDepositCancellation_ The new minimum deposit cancellation [savings share units]
     */
    function setMinDepositCancellation(uint256 minDepositCancellation_) external;

    /**
     * @notice Sets the minimum amount of shares for a partial redeem request.
     * @dev    This function can only be called by accounts with `DEFAULT_ADMIN_ROLE`.
     *         The minimum must be nonzero.
     * @param  minRedeem_ The new minimum redeem [share units]
     */
    function setMinRedeem(uint256 minRedeem_) external;

    /**
     * @notice Sets the bounds for the Vault Savings Rate (VSR).
     * @dev    This function can only be called by accounts with `DEFAULT_ADMIN_ROLE`.
     *         `minVSR_` must be at least `RAY`, `maxVSR_` at most `MAX_VSR`, and `minVSR_` at most
     *         `maxVSR_`. The current VSR is not changed, even if it falls outside the new bounds.
     * @param  minVSR_ The new minimum allowed VSR value [ray]
     * @param  maxVSR_ The new maximum allowed VSR value [ray]
     */
    function setVSRBounds(uint256 minVSR_, uint256 maxVSR_) external;

    /**********************************************************************************************/
    /*** Loss Manager external functions                                                        ***/
    /**********************************************************************************************/

    /**
     * @notice Impairs the vault by updating the rate accumulator (`chi`) to account for the
     *         `assets_` loss.
     * @dev    This function can only be called by accounts with `LOSS_MANAGER_ROLE` while the vault
     *         is paused. Drips before computing the new `chi` as:
     *         `chi = (totalAssets() - assets_) * RAY / totalSupply`
     *         `assets_` must be nonzero and at most `totalAssets()`. Reverts if `totalSupply` is
     *         zero. Impairing the full `totalAssets()` sets `chi` to zero, after which
     *         `convertToShares` (and operations that depend on it, such as deposit and redeem
     *         processing) reverts.
     *         This is a HIGHLY SENSITIVE AND NON-REVERSIBLE ACTION, and a large enough impairment
     *         can brick the vault, requiring a contract upgrade to undo, so it must be taken with
     *         extreme care.
     * @param  assets_ The amount to impair total assets by [asset units]
     */
    function impair(uint256 assets_) external;

    /**********************************************************************************************/
    /*** Taker external functions                                                               ***/
    /**********************************************************************************************/

    /**
     * @notice Allows authorized accounts to withdraw savings shares from the vault.
     * @dev    This function can only be called by accounts with `TAKER_ROLE`.
     *         The function transfers the specified amount of savings shares to the caller.
     * @param  savingsShares_ The amount of savings shares to withdraw [savings share units]
     */
    function take(uint256 savingsShares_) external;

    /**********************************************************************************************/
    /*** Warden external functions                                                              ***/
    /**********************************************************************************************/

    /**
     * @notice Sets the status of `account_`.
     * @dev    This function can only be called by accounts with `WARDEN_ROLE`.
     *         Any address other than the zero address or the vault itself can be set to `NONE`,
     *         `REGISTERED`, or `FROZEN`.
     * @param  account_ The address whose status is being updated
     * @param  status_  The new status for `account_`
     */
    function setAccountStatus(address account_, AccountStatus status_) external;

    /**********************************************************************************************/
    /*** Operator external functions                                                            ***/
    /**********************************************************************************************/

    /**
     * @notice Sets the maximum capacity of the vault.
     * @dev    This function can only be called by accounts with `OPERATOR_ROLE`.
     *         Deposit requests are only filled while `totalSupply` is below this value.
     *         `capacity_` must be at most `type(uint128).max`, so that converting the available
     *         capacity to savings shares cannot overflow when processing deposits.
     * @param  capacity_ The new maximum capacity [share units]
     */
    function setCapacity(uint256 capacity_) external;

    /**
     * @notice Sets the Vault Savings Rate (VSR) within the configured bounds.
     * @dev    This function can only be called by accounts with `OPERATOR_ROLE`.
     *         Drips before updating the VSR, so the previous rate applies up to the current block.
     *         The VSR determines the rate at which user shares grow over time. A higher VSR means
     *         faster share growth and higher yields for depositors.
     * @param  vsr_ The new VSR value [ray]
     */
    function setVSR(uint256 vsr_) external;

    /**
     * @notice Fills pending deposit requests in queue order, minting shares to their owners.
     * @dev    This function can only be called by accounts with `OPERATOR_ROLE` while the vault is
     *         not paused. Calls `drip()` before processing. Processing is limited by
     *         `maxSavingsShares_`, `maxRequests_`, and the available capacity. Fully cancelled
     *         entries are skipped even when `maxSavingsShares_` or available capacity is zero.
     *         Reverts with `AccountNotRegistered` if a visited non-cancelled request's owner does
     *         not have `REGISTERED` status. The last processed request may be partially filled.
     * @param  maxSavingsShares_ The maximum amount of savings shares to process
     *                           [savings share units]
     * @param  maxRequests_      The maximum number of queue entries to visit, counting fully
     *                           cancelled ones
     */
    function processPendingDeposits(uint256 maxSavingsShares_, uint256 maxRequests_) external;

    /**
     * @notice Fills pending deposit cancellation requests in queue order, redeeming their savings
     *         shares for their owners.
     * @dev    This function can only be called by accounts with `OPERATOR_ROLE`, including while
     *         the vault is paused. Processing is limited by `maxSavingsShares_`, `maxRequests_`,
     *         and the savings shares the vault can redeem. The last processed request may be
     *         partially filled. For owners that are not `REGISTERED`, or when sending assets to
     *         an owner fails, assets are redeemed to the vault and credited as claimable assets.
     * @param  maxSavingsShares_ The maximum amount of savings shares to process
     *                           [savings share units]
     * @param  maxRequests_      The maximum number of queue entries to visit
     */
    function processPendingDepositCancellations(uint256 maxSavingsShares_, uint256 maxRequests_)
        external;

    /**
     * @notice Fills pending redeem requests in queue order, burning their shares and redeeming
     *         savings shares for their owners.
     * @dev    This function can only be called by accounts with `OPERATOR_ROLE` while the vault is
     *         not paused. Processing is limited by `maxShares_`, `maxRequests_`, and the available
     *         liquid assets, which are re-checked before each request. The last processed request
     *         may be partially filled. The value of the burned vault shares is converted to savings
     *         shares rounding down, which are then redeemed, so the owner receives at most that
     *         value and rounding stays with the vault. For owners that are not `REGISTERED`, or
     *         when sending assets to an owner fails, assets are redeemed to the vault and credited
     *         as claimable assets.
     * @param  maxShares_   The maximum amount of vault shares to process [share units]
     * @param  maxRequests_ The maximum number of queue entries to visit
     */
    function processPendingRedeems(uint256 maxShares_, uint256 maxRequests_) external;

    /**********************************************************************************************/
    /*** Redeem Fee Setter external functions                                                   ***/
    /**********************************************************************************************/

    /**
     * @notice Sets the redeem fee rate within the configured maximum.
     * @dev    This function can only be called by accounts with `REDEEM_FEE_SETTER_ROLE`.
     *         The rate must be less than or equal to `maxRedeemFeeRate`.
     * @param  feeRate_ The new redeem fee rate [wad]
     */
    function setRedeemFeeRate(uint256 feeRate_) external;

    /**********************************************************************************************/
    /*** Pauser external functions                                                              ***/
    /**********************************************************************************************/

    /**
     * @notice Pauses the vault.
     * @dev    This function can only be called by accounts with `PAUSER_ROLE`.
     *         While paused, deposit and redeem requests and their processing are disabled. Deposit
     *         cancellations can still be requested and processed.
     */
    function pause() external;

    /**********************************************************************************************/
    /*** Unpauser external functions                                                            ***/
    /**********************************************************************************************/

    /**
     * @notice Unpauses the vault.
     * @dev    This function can only be called by accounts with `UNPAUSER_ROLE`.
     */
    function unpause() external;

    /**********************************************************************************************/
    /*** Request functions                                                                      ***/
    /**********************************************************************************************/

    /**
     * @notice Requests to register an account with the vault.
     * @dev    Permissionless (callable regardless of account status or pause state). Only emits
     *         `RegistrationRequest` and does not modify `accountStatusOf`.
     * @param  account_ The account to register
     */
    function requestRegistration(address account_) external;

    /**
     * @notice Requests a deposit of assets, which are deposited into the savings vault and queued
     *         to be converted into shares for the caller (`owner`).
     * @dev    Can only be called by an account with `REGISTERED` status while the vault is not
     *         paused. `assets_` must be at least `minDeposit`. Updates the rate accumulator (via
     *         `drip()`) before depositing, then queues the request in the deposit queue to be
     *         processed later by `processPendingDeposits`.
     * @param  assets_    The amount of assets to deposit [asset units]
     * @param  referral_  The referral ID (16-bit) for tracking
     * @return requestId_ The ID of the deposit request
     */
    function requestDeposit(uint256 assets_, uint16 referral_)
        external
        returns (uint256 requestId_);

    /**
     * @notice Cancels `savingsShares_` of a deposit request and queues them to be redeemed for
     *         the request's owner.
     * @dev    Can be called while the vault is paused. Can be called by the request's `owner` if
     *         they have `REGISTERED` status, or by `OPERATOR_ROLE` regardless of the `owner`'s
     *         status. `savingsShares_` must be at least `minDepositCancellation` (for a partial
     *         cancellation request) and at most the unfilled savings shares of the request. If all
     *         of them are cancelled the deposit request is removed, otherwise it keeps the rest and
     *         its position in the queue. Does not drip and does not touch the rest of the deposit
     *         queue: a fully cancelled entry stays in place until `processPendingDeposits` skips
     *         over it.
     * @param  requestId_     The ID of the deposit request to cancel
     * @param  savingsShares_ The amount of savings shares to cancel [savings share units]
     * @return newRequestId_  The ID of the deposit cancellation request
     */
    function requestDepositCancellation(uint256 requestId_, uint256 savingsShares_)
        external
        returns (uint256 newRequestId_);

    /**
     * @notice Requests a redemption of shares, which are transferred to the vault and queued to be
     *         redeemed for assets for the caller (`owner`).
     * @dev    Can only be called by an account with `REGISTERED` status while the vault is not
     *         paused. `shares_` must be nonzero and either at least `minRedeem` or the caller's
     *         full share balance, checked before the fee is deducted.
     *         Updates the rate accumulator (via `drip()`) before transferring. The redeem fee is
     *         burned upfront from `shares_`, rounding up, and the remaining shares are queued.
     * @param  shares_    The amount of shares to redeem, including the fee [share units]
     * @return requestId_ The ID of the redeem request
     */
    function requestRedeem(uint256 shares_) external returns (uint256 requestId_);

    /**********************************************************************************************/
    /*** Claim functions                                                                        ***/
    /**********************************************************************************************/

    /**
     * @notice Transfers all claimable assets of `owner_` to `owner_`.
     * @dev    Permissionless for non-`FROZEN` accounts; assets always go to `owner_`.
     *         Reverts if either the caller or `owner_` has `FROZEN` status, if `owner_`
     *         has nothing to claim, or if the asset transfer fails.
     *         Claimable assets cannot be redirected to another address and there is no admin sweep,
     *         so assets of an `owner_` that can never receive are only recoverable via an upgrade.
     * @param  owner_  The address whose claimable assets are transferred to it
     * @return assets_ The amount of assets transferred [asset units]
     */
    function claim(address owner_) external returns (uint256 assets_);

    /**********************************************************************************************/
    /*** EIP712 external mutating functions                                                     ***/
    /**********************************************************************************************/

    /**
     * @notice Approves `spender_` to spend `value_` shares of `owner_` with an EIP-712 signature.
     * @dev    Supports ECDSA signatures from EOAs and ERC-1271 signatures from contracts.
     * @param  owner_     The address approving the spender
     * @param  spender_   The address being approved
     * @param  value_     The amount of shares approved [share units]
     * @param  deadline_  The timestamp after which the signature is no longer valid
     *                    [unix epoch time]
     * @param  signature_ The signature of `owner_` over the permit
     */
    function permit(
        address        owner_,
        address        spender_,
        uint256        value_,
        uint256        deadline_,
        bytes   memory signature_
    ) external;

    /**********************************************************************************************/
    /*** Rate accumulation                                                                      ***/
    /**********************************************************************************************/

    /**
     * @notice Updates the rate accumulator and returns the new value.
     * @dev    This function calculates the new `chi` value based on the time elapsed since the last
     *         `drip()` and the current VSR. The formula used is:
     *         `new_chi = old_chi * (vsr)^(block.timestamp - rho) / RAY`
     * @return nChi_ The new Chi value [ray]
     */
    function drip() external returns (uint192 nChi_);


    /**********************************************************************************************/
    /*** Constants                                                                              ***/
    /**********************************************************************************************/

    /// @notice Returns the identifier of the role that can adjust the total assets.
    function LOSS_MANAGER_ROLE() external view returns (bytes32);

    /// @notice Returns the absolute maximum allowed redeem fee rate [wad].
    function MAX_REDEEM_FEE() external view returns (uint256);

    /// @notice Returns the absolute maximum allowed Vault Savings Rate (VSR).
    function MAX_VSR() external view returns (uint256);

    /**
     * @notice Returns the identifier of the role that can cancel deposits, process the request
     *         queues, set VSR, and set capacity.
     */
    function OPERATOR_ROLE() external view returns (bytes32);

    /// @notice Returns the identifier of the role that can pause the vault.
    function PAUSER_ROLE() external view returns (bytes32);

    /// @notice Returns the EIP-712 typehash of the permit struct.
    function PERMIT_TYPEHASH() external view returns (bytes32);

    /// @notice Returns the precision multiplier representing 1.0 (1e27).
    function RAY() external view returns (uint256);

    /// @notice Returns the identifier of the role that can set the redeem fee rate.
    function REDEEM_FEE_SETTER_ROLE() external view returns (bytes32);

    /// @notice Returns the identifier of the role that can take savings shares.
    function TAKER_ROLE() external view returns (bytes32);

    /// @notice Returns the identifier of the role that can unpause the vault.
    function UNPAUSER_ROLE() external view returns (bytes32);

    /// @notice Returns the identifier of the role that can manage account statuses.
    function WARDEN_ROLE() external view returns (bytes32);

    /// @notice Returns the precision multiplier representing 1.0 (1e18).
    function WAD() external view returns (uint256);

    /**
     * @notice Returns the version of the vault implementation.
     * @return The version string.
     */
    function version() external view returns (string memory);

    /**********************************************************************************************/
    /*** Storage variables                                                                      ***/
    /**********************************************************************************************/

    /// @notice Returns the address of the ERC-4626 savings vault the deposited assets are held in.
    function savings() external view returns (address);

    /// @notice Returns the address of the underlying asset.
    function asset() external view returns (address);

    /// @notice Returns whether the vault is paused.
    function paused() external view returns (bool);

    /**
     * @notice Returns the timestamp of the last drip operation.
     * @dev    `rho` tracks when the rate accumulator was last updated.
     * @return The timestamp of the last drip [unix epoch time]
     */
    function rho() external view returns (uint64);

    /**
     * @notice Returns the current rate accumulator value [ray].
     * @dev    Chi represents the cumulative growth factor for all shares. It starts at 1e27 (`RAY`)
     *         and increases exponentially over time based on the Vault Savings Rate (VSR). The
     *         formula is: `chi = chi_old * (vsr)^(time_delta) / RAY` where `time_delta` is the time
     *         since last drip. A user's assets are `assets = user_shares * nowChi() / RAY`.
     *         It can also be set directly by `impair(assets_)`.
     */
    function chi() external view returns (uint192);

    /**
     * @notice Returns the current Vault Savings Rate [ray].
     * @dev    The VSR is the rate at which the vault's shares appreciate in value over time.
     *         It's expressed in ray (1e27).
     */
    function vsr() external view returns (uint256);

    /// @notice Returns the minimum allowed VSR value.
    function minVSR() external view returns (uint256);

    /// @notice Returns the maximum allowed VSR value.
    function maxVSR() external view returns (uint256);

    /// @notice Returns the maximum total supply of shares [share units].
    function maxCapacity() external view returns (uint256);

    /// @notice Returns the minimum amount of assets for a deposit request [asset units].
    function minDeposit() external view returns (uint256);

    /**
     * @notice Returns the minimum amount of savings shares for a partial deposit cancellation
     *         request [savings share units].
     */
    function minDepositCancellation() external view returns (uint256);

    /// @notice Returns the minimum amount of shares for a partial redeem request [share units].
    function minRedeem() external view returns (uint256);

    /// @notice Returns the fee rate burned from the shares of redeem requests [wad].
    function redeemFeeRate() external view returns (uint256);

    /// @notice Returns the maximum allowed redeem fee rate [wad].
    function maxRedeemFeeRate() external view returns (uint256);

    /// @notice Returns the total claimable assets in the vault.
    function totalClaimable() external view returns (uint256);

    /// @notice Returns the total savings shares in the deposit queue [savings share units].
    function pendingDepositSavingsShares() external view returns (uint256);

    /**
     * @notice Returns the total savings shares in the deposit cancellation queue
     *         [savings share units].
     */
    function pendingCancelledDepositSavingsShares() external view returns (uint256);

    /// @notice Returns the total vault shares in the redeem queue [share units].
    function pendingRedeemShares() external view returns (uint256);

    /**
     * @notice Returns the index of the deposit queue head. Fully cancelled requests are counted
     *         only after `processPendingDeposits` skips over them.
     */
    function processedDepositCount() external view returns (uint256);

    /// @notice Returns the number of fully processed deposit cancellation requests.
    function processedDepositCancellationCount() external view returns (uint256);

    /// @notice Returns the number of fully processed redeem requests.
    function processedRedeemCount() external view returns (uint256);

    /// @notice Returns the address of the current implementation contract.
    function implementation() external view returns (address);

    /**********************************************************************************************/
    /*** Request getter functions                                                               ***/
    /**********************************************************************************************/

    /**
     * @notice Gets the number of deposit queue entries at or after the head. Includes fully
     *         cancelled entries that `processPendingDeposits` has not yet skipped over; use
     *         `pendingDepositSavingsShares` to check whether active deposits are waiting.
     */
    function pendingDepositRequestsLength() external view returns (uint256);

    /**
     * @notice Returns a pending deposit request.
     * @dev    Reverts if `requestId_` is before the first unprocessed pending request or does not
     *         exist. A fully cancelled request still in the queue is returned with zero shares.
     * @param  requestId_ The ID of the deposit request
     * @return owner_     The owner of the request (receives the shares when filled)
     * @return timestamp_ The timestamp of the request [unix epoch time]
     * @return shares_    The unfilled savings shares of the request [savings share units]
     */
    function getPendingDepositRequest(uint256 requestId_)
        external
        view
        returns (address owner_, uint64 timestamp_, uint256 shares_);

    /**
     * @notice Returns the deposit requests from the first unprocessed pending request to the end of
     *         the queue.
     * @dev    Includes fully cancelled requests, which have zero shares.
     * @return requests_ The deposit requests
     */
    function pendingDepositRequests() external view returns (Request[] memory requests_);

    /**
     * @notice Returns `length_` deposit requests, starting from the request with ID `startId_`.
     * @dev    Returns an empty array if `length_` is zero and `startId_` is valid. Reverts if
     *         `startId_` is before the first unprocessed pending request or if `startId_` is itself
     *         past the end of the queue. Length is clamped to the number of request entries
     *         starting from `startId_`. Includes fully cancelled requests, which have zero shares.
     * @param  startId_  The first request ID to return
     * @param  length_   The number of requests to return
     * @return requests_ The deposit requests
     */
    function getPendingDepositRequests(uint256 startId_, uint256 length_)
        external
        view
        returns (Request[] memory requests_);

    /**
     * @notice Gets the number of pending deposit cancellation requests that have not yet been
     *         processed.
     */
    function pendingDepositCancellationRequestsLength() external view returns (uint256);

    /**
     * @notice Returns a pending deposit cancellation request.
     * @dev    Reverts if `requestId_` is before the first unprocessed pending request or does not
     *         exist.
     * @param  requestId_ The ID of the deposit cancellation request
     * @return owner_     The owner of the request (receives the assets when filled)
     * @return timestamp_ The timestamp of the request [unix epoch time]
     * @return shares_    The unfilled savings shares of the request [savings share units]
     */
    function getPendingDepositCancellationRequest(uint256 requestId_)
        external
        view
        returns (address owner_, uint64 timestamp_, uint256 shares_);

    /**
     * @notice Returns the deposit cancellation requests from the first unprocessed pending request
     *         to the end of the queue.
     * @return requests_ The deposit cancellation requests
     */
    function pendingDepositCancellationRequests()
        external
        view
        returns (Request[] memory requests_);

    /**
     * @notice Returns `length_` deposit cancellation requests, starting from the request with ID
     *         `startId_`.
     * @dev    Returns an empty array if `length_` is zero and `startId_` is valid. Reverts if
     *         `startId_` is before the first unprocessed pending request or if `startId_` is itself
     *         past the end of the queue. Length is clamped to the number of request entries
     *         starting from `startId_`.
     * @param  startId_  The first request ID to return
     * @param  length_   The number of requests to return
     * @return requests_ The deposit cancellation requests
     */
    function getPendingDepositCancellationRequests(uint256 startId_, uint256 length_)
        external
        view
        returns (Request[] memory requests_);

    /// @notice Gets the number of pending redeem requests that have not yet been processed.
    function pendingRedeemRequestsLength() external view returns (uint256);

    /**
     * @notice Returns a pending redeem request.
     * @dev    Reverts if `requestId_` is before the first unprocessed pending request or does not
     *         exist.
     * @param  requestId_ The ID of the redeem request
     * @return owner_     The owner of the request (receives the assets when filled)
     * @return timestamp_ The timestamp of the request [unix epoch time]
     * @return shares_    The unfilled vault shares of the request [share units]
     */
    function getPendingRedeemRequest(uint256 requestId_)
        external
        view
        returns (address owner_, uint64 timestamp_, uint256 shares_);

    /**
     * @notice Returns the redeem requests from the first unprocessed pending request to the end of
     *         the queue.
     * @return requests_ The redeem requests
     */
    function pendingRedeemRequests() external view returns (Request[] memory requests_);

    /**
     * @notice Returns `length_` redeem requests, starting from the request with ID `startId_`.
     * @dev    Returns an empty array if `length_` is zero and `startId_` is valid. Reverts if
     *         `startId_` is before the first unprocessed pending request or if `startId_` is itself
     *         past the end of the queue. Length is clamped to the number of request entries
     *         starting from `startId_`.
     * @param  startId_  The first request ID to return
     * @param  length_   The number of requests to return
     * @return requests_ The redeem requests
     */
    function getPendingRedeemRequests(uint256 startId_, uint256 length_)
        external
        view
        returns (Request[] memory requests_);

    /**********************************************************************************************/
    /*** View functions                                                                         ***/
    /**********************************************************************************************/

    /**
     * @notice Returns the status of `account_`.
     * @param  account_ The address to query
     * @return status_  The account status (`NONE`, `REGISTERED`, or `FROZEN`)
     */
    function accountStatusOf(address account_) external view returns (AccountStatus status_);

    /**
     * @notice Returns the value of the shares of `owner_`, calculated up to the current block
     *         timestamp.
     * @param  owner_  The address of the share owner
     * @return assets_ The value of the shares. [asset units]
     */
    function assetsOf(address owner_) external view returns (uint256 assets_);

    /**
     * @notice Returns the amount of shares that can still be minted before reaching the maximum
     *         capacity. [share units]
     */
    function availableCapacity() external view returns (uint256);

    /**
     * @notice Returns the amount of assets the vault can currently withdraw from the savings vault.
     *         [asset units]
     */
    function availableLiquidAssets() external view returns (uint256);

    /**
     * @notice Returns the assets of `account_` that are claimable via `claim()`.
     * @param  account_ The address of the owner
     * @return assets_  The amount of claimable assets [asset units]
     */
    function claimableAssetsOf(address account_) external view returns (uint256 assets_);

    /**
     * @notice Returns the value of `shares_`, calculated up to the current block timestamp.
     * @dev    Rounds down.
     * @param  shares_ The amount of shares [share units]
     * @return assets_ The value of the shares [asset units]
     */
    function convertToAssets(uint256 shares_) external view returns (uint256 assets_);

    /**
     * @notice Returns the amount of shares worth `assets_`, calculated up to the current block
     *         timestamp.
     * @dev    Rounds down.
     * @param  assets_ The amount of assets [asset units]
     * @return shares_ The amount of shares [share units]
     */
    function convertToShares(uint256 assets_) external view returns (uint256 shares_);

    /**
     * @notice Returns the current rate accumulator calculated up to the current block timestamp.
     *         [ray]
     */
    function nowChi() external view returns (uint192);

    /**
     * @notice Returns whether the contract implements the interface `interfaceId`.
     * @param  interfaceId_ The interface ID to check
     * @return implemented_ Whether the contract implements the interface
     */
    function supportsInterface(bytes4 interfaceId_) external view returns (bool implemented_);

    /**
     * @notice Returns the value of the total supply of shares, calculated up to the current block
     *         timestamp. [asset units]
     */
    function totalAssets() external view returns (uint256);

}
