// SPDX-License-Identifier: AGPL-3.0-or-later
pragma solidity ^0.8.34;

import { IAccessControl } from "../lib/oz/contracts/access/IAccessControl.sol";

import { TestBase, ISparkVaultLike } from "./TestBase.t.sol";

import { ISparkPrimeVault } from "../src/ISparkPrimeVault.sol";

contract RequestRegistrationTests is TestBase {

    function test_requestRegistration() external {
        address user = makeAddr("user");

        emit ISparkPrimeVault.RegistrationRequest(user);

        vm.prank(user);
        spPrime.requestRegistration();
    }

}

abstract contract RequestsTests is TestBase {

    uint16 internal constant REFERRAL = type(uint16).max;

    AccountBalances internal userBalances;
    AccountBalances internal vaultBalances;

    address internal user = makeAddr("user");

    function setUp() public override virtual {
        super.setUp();

        vm.label(user, "user");

        _setAccountStatus(user, ISparkPrimeVault.AccountStatus.REGISTERED);

        skip(365 days);

        vaultState.availableCapacityValue = spPrime.convertToAssets(VAULT_CAPACITY);

        userBalances = AccountBalances({
            account           : user,
            assets            : 0,
            shareValue        : 0,
            savingsShareValue : 0,
            claimableAssetsOf : 0
        });

        vaultBalances = AccountBalances({
            account           : address(spPrime),
            assets            : 0,
            shareValue        : 0,
            savingsShareValue : 0,
            claimableAssetsOf : 0
        });

        _assertVaultState();

        _assertAccountBalances(userBalances);
        _assertAccountBalances(vaultBalances);
    }

}

contract RequestDepositTests is RequestsTests {

    // Failure tests

    function test_requestDeposit_isPaused() external {
        _pause();

        vm.expectRevert(ISparkPrimeVault.IsPaused.selector);
        vm.prank(user);
        spPrime.requestDeposit(100e6, 0);
    }

    function test_requestDeposit_accountNotRegistered() external {
        deal(address(usdc), user, 100e6);

        _setAccountStatus(user, ISparkPrimeVault.AccountStatus.NONE);

        vm.expectRevert(ISparkPrimeVault.AccountNotRegistered.selector);
        vm.prank(user);
        spPrime.requestDeposit(100e6, 0);

        _setAccountStatus(user, ISparkPrimeVault.AccountStatus.FROZEN);

        vm.expectRevert(ISparkPrimeVault.AccountNotRegistered.selector);
        vm.prank(user);
        spPrime.requestDeposit(100e6, 0);

        _setAccountStatus(user, ISparkPrimeVault.AccountStatus.REGISTERED);

        vm.startPrank(user);
        usdc.approve(address(spPrime), 100e6);
        spPrime.requestDeposit(100e6, 0);
        vm.stopPrank();
    }

    function test_requestDeposit_belowMinDepositBoundary() external {
        deal(address(usdc), user, MINIMUM_DEPOSIT);

        vm.prank(user);
        usdc.approve(address(spPrime), type(uint256).max);

        vm.expectRevert(ISparkPrimeVault.BelowMinDeposit.selector);
        vm.prank(user);
        spPrime.requestDeposit(MINIMUM_DEPOSIT - 1, 0);

        vm.prank(user);
        spPrime.requestDeposit(MINIMUM_DEPOSIT, 0);
    }

    function test_requestDeposit_insufficientAllowanceBoundary() external {
        deal(address(usdc), user, 1_000_000e6);

        vm.prank(user);
        usdc.approve(address(spPrime), 1_000_000e6);

        vm.prank(user);
        vm.expectRevert("ERC20: transfer amount exceeds allowance");
        spPrime.requestDeposit(1_000_000e6 + 1, 0);

        vm.prank(user);
        spPrime.requestDeposit(1_000_000e6, 0);
    }

    function test_requestDeposit_insufficientBalanceBoundary() external {
        deal(address(usdc), user, 1_000_000e6);

        vm.prank(user);
        usdc.approve(address(spPrime), type(uint256).max);

        vm.prank(user);
        vm.expectRevert("ERC20: transfer amount exceeds balance");
        spPrime.requestDeposit(1_000_000e6 + 1, 0);

        vm.prank(user);
        spPrime.requestDeposit(1_000_000e6, 0);
    }

    // Success tests

    function test_requestDeposit_partialFill() external {
        _requestDeposit(user, 1_000_000e6);  // Deposit Request 0 (Filled instantly)

        _setCapacity(spPrime.convertToShares(1_500_000e6));

        vaultState.rho                    = vm.getBlockTimestamp();
        vaultState.chi                    = 1.049999999999999999961070145e27;
        vaultState.totalAssets            = 1_000_000e6 - 2;
        vaultState.availableCapacityValue = 500_000e6;
        vaultState.availableLiquidAssets  = 1_000_000e6 - 1;

        vaultState.depositRequests.pendingShareValue = 0;
        vaultState.depositRequests.length            = 0;
        vaultState.depositRequests.processedCount    = 1;

        userBalances.shareValue += 1_000_000e6 - 2;

        vaultBalances.savingsShareValue += 1_000_000e6 - 1;

        _assertVaultState();

        _assertAccountBalances(userBalances);
        _assertAccountBalances(vaultBalances);

        deal(address(usdc), user, 1_000_000e6);

        userBalances.assets += 1_000_000e6;

        vm.prank(user);
        usdc.approve(address(spPrime), type(uint256).max);

        uint256 expectedConvertedAssets       = 500_000e6 - 1;
        uint256 expectedSavingsSharesMinted   = spUSDC.convertToShares(800_000e6);
        uint256 expectedSavingsSharesConsumed = spUSDC.convertToShares(expectedConvertedAssets) + 1;
        uint256 expectedSharesMinted          = spPrime.convertToShares(expectedConvertedAssets);

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.Referral(REFERRAL, 1, user, 800_000e6);

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.DepositRequest(1, user, 800_000e6, expectedSavingsSharesMinted);

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.Deposit(1, user, expectedSavingsSharesConsumed, expectedConvertedAssets, expectedSharesMinted);

        vm.prank(user);
        uint256 requestId = spPrime.requestDeposit(800_000e6, REFERRAL);

        assertEq(requestId, 1);

        _assertDepositRequest(1, user, 300_000e6);

        vaultState.totalAssets            += 500_000e6 - 1;
        vaultState.availableCapacityValue  = 2;
        vaultState.availableLiquidAssets  += 800_000e6;

        vaultState.depositRequests.pendingShareValue += 300_000e6;
        vaultState.depositRequests.length             = 1;
        vaultState.depositRequests.processedCount     = 1;

        userBalances.assets     -= 800_000e6;
        userBalances.shareValue += 500_000e6 - 1;

        vaultBalances.savingsShareValue += 800_000e6;

        _assertVaultState();
        _assertAccountBalances(userBalances);
        _assertAccountBalances(vaultBalances);
    }

    function test_requestDeposit_queued() external {
        _requestDeposit(user, 1_000_000e6);  // Deposit Request 0 (Filled instantly)

        _setCapacity(spPrime.convertToShares(1_000_000e6));

        vaultState.rho                    = vm.getBlockTimestamp();
        vaultState.chi                    = 1.049999999999999999961070145e27;
        vaultState.totalAssets            = 1_000_000e6 - 2;
        vaultState.availableCapacityValue = 0;
        vaultState.availableLiquidAssets  = 1_000_000e6 - 1;

        vaultState.depositRequests.pendingShareValue = 0;
        vaultState.depositRequests.length            = 0;
        vaultState.depositRequests.processedCount    = 1;

        userBalances.shareValue         += 1_000_000e6 - 2;
        vaultBalances.savingsShareValue += 1_000_000e6 - 1;

        _assertVaultState();

        _assertAccountBalances(userBalances);
        _assertAccountBalances(vaultBalances);

        deal(address(usdc), user, 1_000_000e6);

        userBalances.assets += 1_000_000e6;

        vm.prank(user);
        usdc.approve(address(spPrime), type(uint256).max);

        uint256 expectedSavingsSharesMinted = spUSDC.convertToShares(800_000e6);

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.Referral(REFERRAL, 1, user, 800_000e6);

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.DepositRequest(1, user, 800_000e6, expectedSavingsSharesMinted);

        vm.prank(user);
        uint256 requestId = spPrime.requestDeposit(800_000e6, REFERRAL);

        assertEq(requestId, 1);

        _assertDepositRequest(1, user, 800_000e6 - 1);

        vaultState.availableLiquidAssets += 800_000e6;

        vaultState.depositRequests.pendingShareValue = 800_000e6 - 1;
        vaultState.depositRequests.length            = 1;
        vaultState.depositRequests.processedCount    = 1;

        userBalances.assets -= 800_000e6;

        vaultBalances.savingsShareValue += 800_000e6;

        _assertVaultState();
        _assertAccountBalances(userBalances);
        _assertAccountBalances(vaultBalances);
    }

    function test_requestDeposit_afterTombstones() external {
        _setCapacity(0);

        _requestDeposit(user, 1_000e6);
        _requestDeposit(user, 1_000e6);
        _requestDeposit(user, 1_000e6);

        _requestDepositCancellation(user, 0, spUSDC.convertToShares(1_000e6));
        _requestDepositCancellation(user, 1, spUSDC.convertToShares(1_000e6));
        _requestDepositCancellation(user, 2, spUSDC.convertToShares(1_000e6));

        _setCapacity(VAULT_CAPACITY);

        deal(address(usdc), user, 200_000e6);

        vaultState.rho                   = vm.getBlockTimestamp();
        vaultState.chi                   = 1.049999999999999999961070145e27;
        vaultState.availableLiquidAssets = 3_000e6 - 1;

        vaultState.depositRequests.pendingShareValue = 0;
        vaultState.depositRequests.length            = 3;
        vaultState.depositRequests.processedCount    = 0;

        vaultState.depositCancellationRequests.pendingShareValue = 3_000e6 - 1;
        vaultState.depositCancellationRequests.length            = 3;
        vaultState.depositCancellationRequests.processedCount    = 0;

        userBalances.assets             += 200_000e6;
        vaultBalances.savingsShareValue += 3_000e6 - 1;

        _assertVaultState();

        _assertAccountBalances(userBalances);
        _assertAccountBalances(vaultBalances);

        _assertEmptyDepositRequest(0);
        _assertEmptyDepositRequest(1);
        _assertEmptyDepositRequest(2);

        vm.prank(user);
        usdc.approve(address(spPrime), 200_000e6);

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.Referral(REFERRAL, 3, user, 200_000e6);

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.DepositRequest(3, user, 200_000e6, spUSDC.convertToShares(200_000e6));

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.Deposit(3, user, spUSDC.convertToShares(200_000e6), 200_000e6 - 1, spPrime.convertToShares(200_000e6) - 1);

        vm.prank(user);
        uint256 requestId = spPrime.requestDeposit(200_000e6, REFERRAL);

        assertEq(requestId, 3);

        for (uint256 i = 0; i < 4; i++) {
            vm.expectRevert(ISparkPrimeVault.InvalidRequestId.selector);
            spPrime.getPendingDepositRequest(i);
        }

        vaultState.availableCapacityValue -= 200_000e6 - 2;
        vaultState.availableLiquidAssets  += 200_000e6;
        vaultState.totalAssets            += 200_000e6 - 2;

        vaultState.depositRequests.pendingShareValue = 0;
        vaultState.depositRequests.length            = 0;
        vaultState.depositRequests.processedCount    = 4;

        userBalances.assets     -= 200_000e6;
        userBalances.shareValue += 200_000e6 - 2;

        vaultBalances.savingsShareValue += 200_000e6;

        _assertVaultState();

        _assertAccountBalances(userBalances);
        _assertAccountBalances(vaultBalances);
    }

}

contract RequestDepositCancellationTests is RequestsTests {

    uint256 internal depositRequestId;
    uint256 internal requestShares;

    function setUp() public override {
        super.setUp();

        _setAccountStatus(user, ISparkPrimeVault.AccountStatus.REGISTERED);
        _setCapacity(0);

        depositRequestId = _requestDeposit(user, 1_000_000e6);  // Deposit Request 0 (Queued)

        ( , , requestShares ) = spPrime.getPendingDepositRequest(depositRequestId);

        vaultState.rho                    = vm.getBlockTimestamp();
        vaultState.chi                    = 1.049999999999999999961070145e27;
        vaultState.totalAssets            = 0;
        vaultState.availableCapacityValue = 0;
        vaultState.availableLiquidAssets  = 1_000_000e6 - 1;

        vaultState.depositRequests.pendingShareValue = 1_000_000e6 - 1;
        vaultState.depositRequests.length            = 1;
        vaultState.depositRequests.processedCount    = 0;

        vaultBalances.savingsShareValue += 1_000_000e6 - 1;

        _assertVaultState();
        _assertDepositRequest(depositRequestId, user, 1_000_000e6 - 1);

        _assertAccountBalances(userBalances);
        _assertAccountBalances(vaultBalances);
    }

    // Failure tests

    function test_requestDepositCancellation_invalidRequestIdBoundary() external {
        vm.expectRevert(ISparkPrimeVault.InvalidRequestId.selector);
        vm.prank(user);
        spPrime.requestDepositCancellation(1, requestShares);

        vm.prank(user);
        spPrime.requestDepositCancellation(0, requestShares);
    }

    function test_requestDepositCancellation_noRequest() external {
        _setCapacity(VAULT_CAPACITY);

        _processPendingDeposits(type(uint256).max);

        vm.expectRevert(ISparkPrimeVault.NoRequest.selector);
        vm.prank(user);
        spPrime.requestDepositCancellation(depositRequestId, requestShares);
    }

    function test_requestDepositCancellation_notOwner() external {
        // When the owner is registered, only the owner can cancel.
        vm.expectRevert(ISparkPrimeVault.NotRequestOwner.selector);
        vm.prank(operator);
        spPrime.requestDepositCancellation(depositRequestId, requestShares);

        vm.prank(user);
        spPrime.requestDepositCancellation(depositRequestId, requestShares);
    }

    function test_requestDepositCancellation_notOperator() external {
        _setAccountStatus(user, ISparkPrimeVault.AccountStatus.NONE);

        bytes memory expectedRevertUser = abi.encodeWithSelector(
            IAccessControl.AccessControlUnauthorizedAccount.selector,
            user,
            OPERATOR_ROLE
        );

        vm.expectRevert(expectedRevertUser);
        vm.prank(user);
        spPrime.requestDepositCancellation(depositRequestId, requestShares);

        vm.prank(operator);
        spPrime.requestDepositCancellation(depositRequestId, requestShares);
    }

    function test_requestDepositCancellation_belowMinDepositCancellationBoundary() external {
        vm.expectRevert(ISparkPrimeVault.BelowMinDepositCancellation.selector);
        vm.prank(user);
        spPrime.requestDepositCancellation(depositRequestId, MINIMUM_DEPOSIT_CANCELLATION - 1);

        vm.prank(user);
        spPrime.requestDepositCancellation(depositRequestId, MINIMUM_DEPOSIT_CANCELLATION);
    }

    function test_requestDepositCancellation_savingsSharesTooHighBoundary() external {
        vm.expectRevert(ISparkPrimeVault.SavingsSharesTooHigh.selector);
        vm.prank(user);
        spPrime.requestDepositCancellation(depositRequestId, requestShares + 1);

        vm.prank(user);
        spPrime.requestDepositCancellation(depositRequestId, requestShares);
    }

    // Success tests

    function test_requestDepositCancellation_whilePaused() external {
        _pause();

        vm.prank(user);
        spPrime.requestDepositCancellation(depositRequestId, requestShares);
    }

    function test_requestDepositCancellation_registeredOwner() external {
        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.DepositCancellationRequest(depositRequestId, 0, user, requestShares);

        vm.prank(user);
        uint256 cancelRequestId = spPrime.requestDepositCancellation(depositRequestId, requestShares);

        assertEq(cancelRequestId, 0);

        _assertEmptyDepositRequest(depositRequestId);
        _assertDepositCancellationRequest(cancelRequestId, user, 1_000_000e6 - 1);
    }

    function test_requestDepositCancellation_operatorForUnregisteredOwner() external {
        _setAccountStatus(user, ISparkPrimeVault.AccountStatus.NONE);

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.DepositCancellationRequest(depositRequestId, 0, user, requestShares);

        vm.prank(operator);
        uint256 cancelRequestId = spPrime.requestDepositCancellation(depositRequestId, requestShares);

        assertEq(cancelRequestId, 0);

        _assertEmptyDepositRequest(depositRequestId);
        _assertDepositCancellationRequest(cancelRequestId, user, 1_000_000e6 - 1);
    }

    function test_requestDepositCancellation_full() external {
        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.DepositCancellationRequest(depositRequestId, 0, user, requestShares);

        vm.prank(user);
        uint256 cancelRequestId = spPrime.requestDepositCancellation(depositRequestId, requestShares);

        assertEq(cancelRequestId, 0);

        _assertEmptyDepositRequest(0);

        vaultState.depositRequests.pendingShareValue = 0;
        vaultState.depositRequests.length            = 1;
        vaultState.depositRequests.processedCount    = 0;

        vaultState.depositCancellationRequests.pendingShareValue = 1_000_000e6 - 1;
        vaultState.depositCancellationRequests.length            = 1;
        vaultState.depositCancellationRequests.processedCount    = 0;

        _assertVaultState();
        _assertDepositCancellationRequest(cancelRequestId, user, 1_000_000e6 - 1);

        // No funds move until the cancellation is processed.

        _assertAccountBalances(userBalances);
        _assertAccountBalances(vaultBalances);
    }

    function test_requestDepositCancellation_partial() external {
        uint256 cancelShares = spUSDC.convertToShares(400_000e6);

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.DepositCancellationRequest(depositRequestId, 0, user, cancelShares);

        vm.prank(user);
        uint256 cancelRequestId = spPrime.requestDepositCancellation(depositRequestId, cancelShares);

        assertEq(cancelRequestId, 0);

        // The remainder of the deposit request stays queued.

        vaultState.depositRequests.pendingShareValue = 600_000e6 - 1;

        vaultState.depositCancellationRequests.pendingShareValue = 400_000e6 - 1;
        vaultState.depositCancellationRequests.length            = 1;
        vaultState.depositCancellationRequests.processedCount    = 0;

        _assertVaultState();
        _assertDepositRequest(depositRequestId, user, 600_000e6 - 1);
        _assertDepositCancellationRequest(cancelRequestId, user, 400_000e6 - 1);

        // No funds move until the cancellation is processed.

        _assertAccountBalances(userBalances);
        _assertAccountBalances(vaultBalances);
    }

}

contract RequestRedeemTests is RequestsTests {

    function setUp() public override {
        super.setUp();

        _setAccountStatus(user, ISparkPrimeVault.AccountStatus.REGISTERED);

        _requestDeposit(user, 1_000_000e6);  // Deposit Request 0 (Filled instantly)

        vaultState.rho                    = vm.getBlockTimestamp();
        vaultState.chi                    = 1.049999999999999999961070145e27;
        vaultState.totalAssets            += 1_000_000e6 - 2;
        vaultState.availableCapacityValue -= 1_000_000e6 - 1;
        vaultState.availableLiquidAssets  += 1_000_000e6 - 1;

        vaultState.depositRequests.pendingShareValue = 0;
        vaultState.depositRequests.length            = 0;
        vaultState.depositRequests.processedCount    = 1;

        userBalances.shareValue += 1_000_000e6 - 2;

        vaultBalances.savingsShareValue += 1_000_000e6 - 1;

        _assertVaultState();

        _assertAccountBalances(userBalances);
        _assertAccountBalances(vaultBalances);
    }

    // Failure tests

    function test_requestRedeem_isPaused() external {
        _pause();

        vm.expectRevert(ISparkPrimeVault.IsPaused.selector);
        vm.prank(user);
        spPrime.requestRedeem(100e6);
    }

    function test_requestRedeem_accountNotRegistered() external {
        _setAccountStatus(user, ISparkPrimeVault.AccountStatus.NONE);

        vm.expectRevert(ISparkPrimeVault.AccountNotRegistered.selector);
        vm.prank(user);
        spPrime.requestRedeem(100e6);

        _setAccountStatus(user, ISparkPrimeVault.AccountStatus.FROZEN);

        vm.expectRevert(ISparkPrimeVault.AccountNotRegistered.selector);
        vm.prank(user);
        spPrime.requestRedeem(100e6);

        _setAccountStatus(user, ISparkPrimeVault.AccountStatus.REGISTERED);

        vm.prank(user);
        spPrime.requestRedeem(100e6);
    }

    function test_requestRedeem_belowMinRedeemBoundary() external {
        vm.expectRevert(ISparkPrimeVault.BelowMinRedeem.selector);
        vm.prank(user);
        spPrime.requestRedeem(MINIMUM_REDEEM - 1);

        vm.prank(user);
        spPrime.requestRedeem(MINIMUM_REDEEM);
    }

    function test_requestRedeem_insufficientBalanceBoundary() external {
        uint256 spPrimeShares = spPrime.balanceOf(user);

        vm.expectRevert("SparkPrimeVault/insufficient-balance");
        vm.prank(user);
        spPrime.requestRedeem(spPrimeShares + 1);

        vm.prank(user);
        spPrime.requestRedeem(spPrimeShares);
    }

    // Success tests

    function test_requestRedeem() external {
        uint256 redeemValue = spPrime.convertToAssets(500_000e6);

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.RedeemRequest(0, user, 500_000e6, 0);

        vm.prank(user);
        uint256 requestId = spPrime.requestRedeem(500_000e6);

        assertEq(requestId, 0);

        vaultState.redeemRequests.pendingShareValue += redeemValue;  // 500k spPrime == 525k USD because of current exchange rate
        vaultState.redeemRequests.length            += 1;

        userBalances.shareValue -= redeemValue + 1;

        vaultBalances.shareValue += redeemValue;

        _assertRedeemRequest(0, user, redeemValue);

        _assertVaultState();
        _assertAccountBalances(userBalances);
        _assertAccountBalances(vaultBalances);
    }

    function test_requestRedeem_withFee() external {
        _setMaxRedeemFeeRate(0.01e18);  // 1%
        _setRedeemFeeRate(0.005e18);    // 0.5%

        uint256 redeemValue = spPrime.convertToAssets(500_000e6);
        uint256 feeValue    = redeemValue * 50 / 10_000;

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.RedeemRequest(0, user, 500_000e6, 2_500e6);

        vm.prank(user);
        uint256 requestId = spPrime.requestRedeem(500_000e6);

        assertEq(requestId, 0);

        // Fee shares are burned, so supply and assets drop and capacity frees up
        vaultState.totalAssets            -= feeValue + 1;
        vaultState.availableCapacityValue += feeValue + 1;

        vaultState.redeemRequests.pendingShareValue += redeemValue - feeValue - 1;
        vaultState.redeemRequests.length            += 1;

        userBalances.shareValue -= redeemValue + 1;

        vaultBalances.shareValue += redeemValue - feeValue - 1;

        _assertRedeemRequest(0, user, redeemValue - feeValue - 1);

        _assertVaultState();
        _assertAccountBalances(userBalances);
        _assertAccountBalances(vaultBalances);

        // Assets held are unchanged but assets owed dropped by the burned fee, the difference is Spark's profit
        assertEq(spPrime.availableLiquidAssets() - spPrime.totalAssets(), feeValue + 2);
    }

}
