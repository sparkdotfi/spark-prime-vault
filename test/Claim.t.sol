// SPDX-License-Identifier: AGPL-3.0-or-later
pragma solidity ^0.8.34;

import { IERC20 } from "../lib/oz/contracts/token/ERC20/IERC20.sol";

import { TestBase } from "./TestBase.t.sol";

import { ISparkPrimeVault } from "../src/ISparkPrimeVault.sol";

interface IERC4626Like {

    function redeem(uint256 shares, address receiver, address owner)
        external
        returns (uint256 assets);

}

contract ClaimTests is TestBase {

    address internal caller = makeAddr("caller");
    address internal user   = makeAddr("user");

    function setUp() public override virtual {
        super.setUp();

        vm.label(user, "user");
    }

    function _createClaimable() internal {
        _setAccountStatus(user, ISparkPrimeVault.AccountStatus.REGISTERED);

        _setCapacity(0);
        _requestDeposit(user, 1_000_000e6);
        _requestDepositCancellation(user, 0, spUSDC.convertToShares(1_000_000e6));

        _setAccountStatus(user, ISparkPrimeVault.AccountStatus.FROZEN);

        _processPendingDepositCancellations(1);

        _setAccountStatus(user, ISparkPrimeVault.AccountStatus.NONE);
    }

    function test_claim_nothingToClaim() external {
        vm.expectRevert(ISparkPrimeVault.NothingToClaim.selector);
        vm.prank(caller);
        spPrime.claim(user);
    }

    function test_claim_callerFrozen() external {
        _createClaimable();

        _setAccountStatus(caller, ISparkPrimeVault.AccountStatus.FROZEN);

        vm.expectRevert(ISparkPrimeVault.AccountFrozen.selector);
        vm.prank(caller);
        spPrime.claim(user);

        _setAccountStatus(caller, ISparkPrimeVault.AccountStatus.NONE);

        vm.prank(caller);
        spPrime.claim(user);
    }

    function test_claim_recipientFrozen() external {
        _createClaimable();

        _setAccountStatus(user, ISparkPrimeVault.AccountStatus.FROZEN);

        vm.expectRevert(ISparkPrimeVault.AccountFrozen.selector);
        vm.prank(caller);
        spPrime.claim(user);

        _setAccountStatus(user, ISparkPrimeVault.AccountStatus.NONE);

        vm.prank(caller);
        spPrime.claim(user);
    }

    function test_claim_transferAmountExceedsBalanceBoundary() external {
        _createClaimable();

        // spPrime has 1 less than claimable amount
        deal(address(usdc), address(spPrime), 1_000_000e6 - 2);

        vm.expectRevert("ERC20: transfer amount exceeds balance");
        vm.prank(caller);
        spPrime.claim(user);

        // spPrime has the full claimable amount
        deal(address(usdc), address(spPrime), 1_000_000e6 - 1);

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.Claim(user, 1_000_000e6 - 1);

        vm.prank(caller);
        spPrime.claim(user);
    }

    function test_claim_transferFails() external {
        _createClaimable();

        // Recipient is still unable to receive the asset (e.g. blacklisted)
        vm.mockCallRevert(
            address(usdc),
            abi.encodeWithSelector(IERC20.transfer.selector, user, 1_000_000e6 - 1),
            ""
        );

        vm.expectRevert(bytes(""));
        vm.prank(caller);
        spPrime.claim(user);
    }

    function test_claim_fromDepositCancellation() external {
        _setAccountStatus(user, ISparkPrimeVault.AccountStatus.REGISTERED);

        _setCapacity(0);
        _requestDeposit(user, 1_000_000e6);
        _requestDepositCancellation(user, 0, spUSDC.convertToShares(1_000_000e6));

        vaultState.availableCapacityValue  = 0;
        vaultState.availableLiquidAssets  += 1_000_000e6 - 1;

        vaultState.depositRequests.pendingShareValue = 0;
        vaultState.depositRequests.length            = 1;
        vaultState.depositRequests.processedCount    = 0;

        vaultState.depositCancellationRequests.pendingShareValue = 1_000_000e6 - 1;
        vaultState.depositCancellationRequests.length            = 1;
        vaultState.depositCancellationRequests.processedCount    = 0;

        AccountBalances memory userBalances = AccountBalances({
            account           : user,
            assets            : 0,
            shareValue        : 0,
            savingsShareValue : 0,
            claimableAssetsOf : 0
        });

        AccountBalances memory vaultBalances = AccountBalances({
            account           : address(spPrime),
            assets            : 0,
            shareValue        : 0,
            savingsShareValue : 1_000_000e6 - 1,
            claimableAssetsOf : 0
        });

        _assertVaultState();
        _assertAccountBalances(userBalances);
        _assertAccountBalances(vaultBalances);

        // Redeeming directly to the recipient fails, so assets are kept in the vault as claimable
        vm.mockCallRevert(
            address(spUSDC),
            abi.encodeWithSelector(
                IERC4626Like.redeem.selector,
                spUSDC.convertToShares(1_000_000e6),
                user,
                address(spPrime)
            ),
            ""
        );

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.ClaimableAssetsIncreased(user, 1_000_000e6 - 1);

        _processPendingDepositCancellations(1);

        vaultState.totalClaimable        += 1_000_000e6 - 1;
        vaultState.availableLiquidAssets -= 1_000_000e6 - 1;

        vaultState.depositCancellationRequests.pendingShareValue = 0;
        vaultState.depositCancellationRequests.length            = 0;
        vaultState.depositCancellationRequests.processedCount    = 1;

        userBalances.claimableAssetsOf = 1_000_000e6 - 1;

        vaultBalances.assets            = 1_000_000e6 - 1;
        vaultBalances.savingsShareValue = 0;

        _assertVaultState();
        _assertAccountBalances(userBalances);
        _assertAccountBalances(vaultBalances);

        // User claims their assets

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.Claim(user, 1_000_000e6 - 1);

        vm.prank(caller);
        spPrime.claim(user);

        vaultState.totalClaimable = 0;

        userBalances.assets            = 1_000_000e6 - 1;
        userBalances.claimableAssetsOf = 0;

        vaultBalances.assets = 0;

        _assertVaultState();
        _assertAccountBalances(userBalances);
        _assertAccountBalances(vaultBalances);
    }

    function test_claim_fromRedeem() external {
        _setAccountStatus(user, ISparkPrimeVault.AccountStatus.REGISTERED);

        _requestDeposit(user, 1_000_000e6);
        _requestRedeem(user,  spPrime.convertToShares(500_000e6));

        vaultState.availableCapacityValue -= 1_000_000e6 - 1;
        vaultState.availableLiquidAssets  += 1_000_000e6 - 1;
        vaultState.totalAssets            += 1_000_000e6 - 1;

        vaultState.depositRequests.pendingShareValue = 0;
        vaultState.depositRequests.length            = 0;
        vaultState.depositRequests.processedCount    = 1;

        vaultState.redeemRequests.pendingShareValue = 500_000e6;
        vaultState.redeemRequests.length            = 1;
        vaultState.redeemRequests.processedCount    = 0;

        AccountBalances memory userBalances = AccountBalances({
            account           : user,
            assets            : 0,
            shareValue        : 500_000e6 - 1,
            savingsShareValue : 0,
            claimableAssetsOf : 0
        });

        AccountBalances memory vaultBalances = AccountBalances({
            account           : address(spPrime),
            assets            : 0,
            shareValue        : 500_000e6,
            savingsShareValue : 1_000_000e6 - 1,
            claimableAssetsOf : 0
        });

        _assertVaultState();
        _assertAccountBalances(userBalances);
        _assertAccountBalances(vaultBalances);

        // Redeeming directly to the recipient fails, so assets are kept in the vault as claimable
        vm.mockCallRevert(
            address(spUSDC),
            abi.encodeWithSelector(
                IERC4626Like.redeem.selector,
                spUSDC.convertToShares(500_000e6),
                user,
                address(spPrime)
            ),
            ""
        );

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.ClaimableAssetsIncreased(user, 500_000e6 - 1);

        _processPendingRedeems(1);

        vaultState.availableCapacityValue += 500_000e6;
        vaultState.availableLiquidAssets  -= 500_000e6;
        vaultState.totalAssets            -= 500_000e6;
        vaultState.totalClaimable         += 500_000e6 - 1;

        vaultState.redeemRequests.pendingShareValue = 0;
        vaultState.redeemRequests.length            = 0;
        vaultState.redeemRequests.processedCount    = 1;

        userBalances.claimableAssetsOf = 500_000e6 - 1;

        vaultBalances.assets            = 500_000e6 - 1;
        vaultBalances.shareValue        = 0;
        vaultBalances.savingsShareValue = 500_000e6 - 1;

        _assertVaultState();
        _assertAccountBalances(userBalances);
        _assertAccountBalances(vaultBalances);
        // User claims their assets

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.Claim(user, 500_000e6 - 1);

        vm.prank(caller);
        spPrime.claim(user);

        vaultState.totalClaimable = 0;

        userBalances.assets            = 500_000e6 - 1;
        userBalances.claimableAssetsOf = 0;

        vaultBalances.assets = 0;

        _assertVaultState();
        _assertAccountBalances(userBalances);
        _assertAccountBalances(vaultBalances);
    }

}
