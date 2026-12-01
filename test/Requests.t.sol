// SPDX-License-Identifier: AGPL-3.0-or-later
pragma solidity ^0.8.34;

import { TestBase, ISparkVaultLike } from "./TestBase.t.sol";

import { ISparkPrimeVault } from "../src/ISparkPrimeVault.sol";

contract RequestDepositCancellationTests is TestBase {

    address internal user  = makeAddr("user");
    address internal user2 = makeAddr("user2");

    uint256 internal depositRequestId;
    uint256 internal requestShares;

    AccountBalances internal userBalances;
    AccountBalances internal vaultBalances;

    function setUp() public override {
        super.setUp();

        skip(365 days);

        vm.label(address(user),  "user");
        vm.label(address(user2), "user2");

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
            savingsShareValue : 1_000_000e6 - 1,
            claimableAssetsOf : 0
        });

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

    function test_requestDepositCancellation_notRequestOwner() external {
        _register(user2);

        // Another whitelisted user cannot cancel, only the owner can.
        vm.expectRevert(ISparkPrimeVault.NotRequestOwner.selector);
        vm.prank(user2);
        spPrime.requestDepositCancellation(depositRequestId, requestShares);

        // An account with `COMPLIANCE_ROLE` cannot cancel on behalf of an owner that is not frozen.
        vm.expectRevert(ISparkPrimeVault.NotRequestOwner.selector);
        vm.prank(compliance);
        spPrime.requestDepositCancellation(depositRequestId, requestShares);

        vm.prank(user);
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

    function test_requestDepositCancellation_full() external {
        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.DepositCancellationRequest(depositRequestId, 0, requestShares);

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
        emit ISparkPrimeVault.DepositCancellationRequest(depositRequestId, 0, cancelShares);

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
