// SPDX-License-Identifier: AGPL-3.0-or-later
pragma solidity ^0.8.34;

import { IAccessControl } from "../lib/oz/contracts/access/IAccessControl.sol";

import { TestBase } from "./TestBase.t.sol";

import { ISparkPrimeVault } from "../src/ISparkPrimeVault.sol";

contract ComplianceTests is TestBase {

    address internal user  = makeAddr("user");
    address internal user2 = makeAddr("user2");

    function setUp() public override {
        super.setUp();

        vm.label(user,  "user");
        vm.label(user2, "user2");
    }

    function _notAuthorized(address account, bytes32 role) internal pure returns (bytes memory) {
        return abi.encodeWithSelector(
            IAccessControl.AccessControlUnauthorizedAccount.selector,
            account,
            role
        );
    }

    function _assertStatus(address account, ISparkPrimeVault.UserStatus status) internal view {
        assertEq(uint8(spPrime.userStatus(account)), uint8(status));
    }

    /**********************************************************************************************/
    /*** setUserRegistered and freezeUser                                                       ***/
    /**********************************************************************************************/

    function test_setUserRegistered_notCompliance() external {
        vm.expectRevert(_notAuthorized(operator, COMPLIANCE_ROLE));
        vm.prank(operator);
        spPrime.setUserRegistered(user);
    }

    function test_freezeUser_notCompliance() external {
        vm.expectRevert(_notAuthorized(operator, COMPLIANCE_ROLE));
        vm.prank(operator);
        spPrime.freezeUser(user);
    }

    function test_setUserRegistered_freezeUser() external {
        _assertStatus(user, ISparkPrimeVault.UserStatus.NONE);

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.UserStatusSet(compliance, user, ISparkPrimeVault.UserStatus.WHITELISTED);

        _register(user);

        _assertStatus(user, ISparkPrimeVault.UserStatus.WHITELISTED);

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.UserStatusSet(compliance, user, ISparkPrimeVault.UserStatus.BLACKLISTED);

        _freeze(user);

        _assertStatus(user, ISparkPrimeVault.UserStatus.BLACKLISTED);

        // Registering a frozen user unfreezes it.

        _register(user);

        _assertStatus(user, ISparkPrimeVault.UserStatus.WHITELISTED);
    }

    function test_freezeUser_notRegistered() external {
        _freeze(user);

        _assertStatus(user, ISparkPrimeVault.UserStatus.BLACKLISTED);
    }

    /**********************************************************************************************/
    /*** Requests                                                                               ***/
    /**********************************************************************************************/

    function test_requestDeposit_notRegistered() external {
        vm.prank(user);
        vm.expectRevert(ISparkPrimeVault.NotWhitelisted.selector);
        spPrime.requestDeposit(1_000_000e6, 0);
    }

    function test_requestDeposit_frozen() external {
        _register(user);
        _freeze(user);

        vm.prank(user);
        vm.expectRevert(ISparkPrimeVault.NotWhitelisted.selector);
        spPrime.requestDeposit(1_000_000e6, 0);
    }

    function test_requestRedeem_notRegistered() external {
        _requestDeposit(user, 1_000_000e6);

        // A user that is not registered can receive shares, but cannot redeem them.
        vm.prank(user);
        spPrime.transfer(user2, 1_000_000e6 - 1);

        assertEq(spPrime.balanceOf(user2), 1_000_000e6 - 1);

        vm.prank(user2);
        vm.expectRevert(ISparkPrimeVault.NotWhitelisted.selector);
        spPrime.requestRedeem(1_000_000e6 - 1);

        _register(user2);

        vm.prank(user2);
        spPrime.requestRedeem(1_000_000e6 - 1);
    }

    function test_requestRedeem_frozen() external {
        _requestDeposit(user, 1_000_000e6);
        _freeze(user);

        vm.prank(user);
        vm.expectRevert(ISparkPrimeVault.NotWhitelisted.selector);
        spPrime.requestRedeem(1_000_000e6 - 1);
    }

    function test_requestDepositCancellation_frozenOwner() external {
        _setCapacity(0);

        uint256 savingsShares = spUSDC.convertToShares(1_000_000e6);

        _requestDeposit(user, 1_000_000e6);
        _freeze(user);

        // The frozen owner cannot cancel its own request.
        vm.prank(user);
        vm.expectRevert(_notAuthorized(user, COMPLIANCE_ROLE));
        spPrime.requestDepositCancellation(0, savingsShares);

        // Only an account with `COMPLIANCE_ROLE` can cancel on its behalf.
        vm.prank(operator);
        vm.expectRevert(_notAuthorized(operator, COMPLIANCE_ROLE));
        spPrime.requestDepositCancellation(0, savingsShares);

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.DepositCancellationRequest(0, 0, savingsShares);

        vm.prank(compliance);
        spPrime.requestDepositCancellation(0, savingsShares);

        // The cancellation request belongs to the frozen owner.
        ( address owner, , uint256 shares ) = spPrime.getPendingDepositCancellationRequest(0);

        assertEq(owner,  user);
        assertEq(shares, savingsShares);
    }

    /**********************************************************************************************/
    /*** Transfers                                                                              ***/
    /**********************************************************************************************/

    function test_transfer_toNotRegistered() external {
        _requestDeposit(user, 1_000_000e6);

        vm.prank(user);
        spPrime.transfer(user2, 1);

        assertEq(spPrime.balanceOf(user2), 1);
    }

    function test_transfer_frozenSender() external {
        _requestDeposit(user, 1_000_000e6);
        _freeze(user);

        vm.prank(user);
        vm.expectRevert(ISparkPrimeVault.Frozen.selector);
        spPrime.transfer(user2, 1);
    }

    function test_transfer_frozenRecipient() external {
        _requestDeposit(user, 1_000_000e6);
        _freeze(user2);

        vm.prank(user);
        vm.expectRevert(ISparkPrimeVault.Frozen.selector);
        spPrime.transfer(user2, 1);
    }

    function test_transferFrom_frozenSpender() external {
        _requestDeposit(user, 1_000_000e6);

        vm.prank(user);
        spPrime.approve(user2, 1);

        _freeze(user2);

        vm.prank(user2);
        vm.expectRevert(ISparkPrimeVault.Frozen.selector);
        spPrime.transferFrom(user, user, 1);
    }

    function test_transferFrom_frozenFrom() external {
        _requestDeposit(user, 1_000_000e6);

        vm.prank(user);
        spPrime.approve(user2, 1);

        _freeze(user);

        vm.prank(user2);
        vm.expectRevert(ISparkPrimeVault.Frozen.selector);
        spPrime.transferFrom(user, user2, 1);
    }

    /**********************************************************************************************/
    /*** Processing and claims                                                                  ***/
    /**********************************************************************************************/

    function test_freezeUser_sharesQueuedForRedemption() external {
        // A redeem fee is set, but the redemption of a frozen user is not charged.
        _setMaxRedeemFeeRate(0.01e18);
        _setRedeemFeeRate(0.01e18);

        _requestDeposit(user, 1_000_000e6);

        uint256 shares = spPrime.balanceOf(user);

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.RedeemRequest(0, user, shares, 0);

        _freeze(user);

        // All shares are escrowed and queued without a fee.
        assertEq(spPrime.balanceOf(user),             0);
        assertEq(spPrime.balanceOf(address(spPrime)), shares);
        assertEq(spPrime.pendingRedeemShares(),       shares);

        ( address owner, , uint256 queuedShares ) = spPrime.getPendingRedeemRequest(0);

        assertEq(owner,        user);
        assertEq(queuedShares, shares);

        // Processing credits the assets as claimable, which can only be claimed once unfrozen.
        _processPendingRedeems(1);

        assertEq(spPrime.totalSupply(),           0);
        assertEq(usdc.balanceOf(user),            0);
        assertEq(spPrime.claimableAssetsOf(user), 1_000_000e6 - 2);

        vm.expectRevert(ISparkPrimeVault.Frozen.selector);
        spPrime.claim(user);

        _register(user);

        spPrime.claim(user);

        assertEq(usdc.balanceOf(user),            1_000_000e6 - 2);
        assertEq(spPrime.claimableAssetsOf(user), 0);
    }

    function test_freezeUser_noShares() external {
        _freeze(user);

        assertEq(spPrime.pendingRedeemRequestsLength(), 0);
    }

    function test_processPendingDeposits_frozenRequestCancelled() external {
        _setCapacity(0);

        uint256 savingsShares = spUSDC.convertToShares(1_000_000e6);

        _requestDeposit(user,  1_000_000e6);
        _requestDeposit(user2, 1_000_000e6);

        _freeze(user);
        _setCapacity(VAULT_CAPACITY);

        // The frozen request is not filled, it is moved to the deposit cancellation queue and the
        // requests behind it are filled.
        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.DepositCancellationRequest(0, 0, savingsShares);

        _processPendingDeposits();

        assertEq(spPrime.balanceOf(user),                        0);
        assertEq(spPrime.balanceOf(user2),                       1_000_000e6 - 1);
        assertEq(spPrime.processedDepositCount(),                2);
        assertEq(spPrime.pendingDepositSavingsShares(),          0);
        assertEq(spPrime.pendingCancelledDepositSavingsShares(), savingsShares);

        ( address owner, , uint256 shares ) = spPrime.getPendingDepositCancellationRequest(0);

        assertEq(owner,  user);
        assertEq(shares, savingsShares);

        // The assets of the cancelled request are held as claimable assets of the frozen owner.
        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.ClaimableAssetsIncreased(user, 1_000_000e6 - 1);

        _processPendingDepositCancellations(1);

        assertEq(usdc.balanceOf(user),            0);
        assertEq(spPrime.claimableAssetsOf(user), 1_000_000e6 - 1);
        assertEq(spPrime.totalClaimable(),        1_000_000e6 - 1);

        vm.expectRevert(ISparkPrimeVault.Frozen.selector);
        spPrime.claim(user);

        _register(user);

        spPrime.claim(user);

        assertEq(usdc.balanceOf(user),            1_000_000e6 - 1);
        assertEq(spPrime.claimableAssetsOf(user), 0);
        assertEq(spPrime.totalClaimable(),        0);
    }

    function test_processPendingDepositCancellations_ownerFrozenAfterRequest() external {
        _setCapacity(0);

        uint256 savingsShares = spUSDC.convertToShares(1_000_000e6);

        _requestDeposit(user, 1_000_000e6);
        _requestDepositCancellation(user, 0, savingsShares);

        _freeze(user);

        _processPendingDepositCancellations(1);

        assertEq(usdc.balanceOf(user),            0);
        assertEq(spPrime.claimableAssetsOf(user), 1_000_000e6 - 1);
    }

    function test_processPendingRedeems_frozenOwnerAssetsHeld() external {
        _requestDeposit(user, 1_000_000e6);
        _requestRedeem(user, 1_000_000e6 - 1);

        _freeze(user);

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.ClaimableAssetsIncreased(user, 1_000_000e6 - 2);

        _processPendingRedeems(1);

        // The assets are processed, but held as claimable assets of the frozen owner.
        assertEq(usdc.balanceOf(user),            0);
        assertEq(spPrime.claimableAssetsOf(user), 1_000_000e6 - 2);
        assertEq(spPrime.totalClaimable(),        1_000_000e6 - 2);

        vm.expectRevert(ISparkPrimeVault.Frozen.selector);
        spPrime.claim(user);

        _register(user);

        spPrime.claim(user);

        assertEq(usdc.balanceOf(user),            1_000_000e6 - 2);
        assertEq(spPrime.claimableAssetsOf(user), 0);
    }

}
