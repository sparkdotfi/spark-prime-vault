// SPDX-License-Identifier: AGPL-3.0-or-later
pragma solidity ^0.8.34;

import { IERC20 } from "../lib/oz/contracts/token/ERC20/IERC20.sol";

import { ISparkPrimeVault } from "../src/ISparkPrimeVault.sol";

import { TestBase, ISparkVaultLike } from "./TestBase.t.sol";

abstract contract ProcessPendingTests is TestBase {

    function setUp() public override virtual {
        super.setUp();

        skip(365 days);

        vaultState.availableCapacityValue = spPrime.convertToAssets(VAULT_CAPACITY);
    }

}

contract ProcessPendingDepositsTests is ProcessPendingTests {

    address internal ali = makeAddr("ali");
    address internal bob = makeAddr("bob");
    address internal cam = makeAddr("cam");

    AccountBalances internal aliBalances;
    AccountBalances internal bobBalances;
    AccountBalances internal camBalances;
    AccountBalances internal vaultBalances;

    function setUp() public override {
        super.setUp();

        vm.label(ali, "ali");
        vm.label(bob, "bob");
        vm.label(cam, "cam");

        _setAccountStatus(ali, ISparkPrimeVault.AccountStatus.REGISTERED);
        _setAccountStatus(bob, ISparkPrimeVault.AccountStatus.REGISTERED);
        _setAccountStatus(cam, ISparkPrimeVault.AccountStatus.REGISTERED);

        _setCapacity(0);

        _requestDeposit(ali, 100_000e6);    // Will be cancelled
        _requestDeposit(bob, 200_000e6);    // Will be cancelled
        _requestDeposit(cam, 300_000e6);    // Will be cancelled
        _requestDeposit(ali, 400_000e6);    // Will be filled
        _requestDeposit(bob, 500_000e6);    // Will be filled
        _requestDeposit(cam, 600_000e6);    // Will be cancelled
        _requestDeposit(ali, 700_000e6);    // Will be filled
        _requestDeposit(bob, 800_000e6);    // Will be filled
        _requestDeposit(cam, 900_000e6);    // Will be cancelled
        _requestDeposit(ali, 1_000_000e6);  // Will be partially filled

        _requestDepositCancellation(ali, 0, spUSDC.convertToShares(100_000e6));
        _requestDepositCancellation(bob, 1, spUSDC.convertToShares(200_000e6));
        _requestDepositCancellation(cam, 2, spUSDC.convertToShares(300_000e6));
        _requestDepositCancellation(cam, 5, spUSDC.convertToShares(600_000e6));
        _requestDepositCancellation(cam, 8, spUSDC.convertToShares(900_000e6));

        uint256 depositedAssets = 5_500_000e6;

        uint256 pendingDepositAssets = 400_000e6 + 500_000e6 + 700_000e6 + 800_000e6 + 1_000_000e6;

        uint256 pendingDepositCancellationAssets = 100_000e6 + 200_000e6 + 300_000e6 + 600_000e6 + 900_000e6;

        uint256 targetAssets = 400_000e6 + 500_000e6 + 700_000e6 + 800_000e6 + 200_000e6;  // Only 200k of the last 1MM deposit

        _setCapacity(spPrime.convertToShares(targetAssets));

        vaultState.rho                    = vm.getBlockTimestamp();
        vaultState.chi                    = 1.049999999999999999961070145e27;
        vaultState.totalAssets            = 0;
        vaultState.totalClaimable         = 0;
        vaultState.availableCapacityValue = targetAssets - 1;
        vaultState.availableLiquidAssets  = depositedAssets - 5;

        vaultState.depositRequests.pendingShareValue = pendingDepositAssets - 3;
        vaultState.depositRequests.length            = 10;
        vaultState.depositRequests.processedCount    = 0;

        vaultState.depositCancellationRequests.pendingShareValue = pendingDepositCancellationAssets - 3;
        vaultState.depositCancellationRequests.length            = 5;
        vaultState.depositCancellationRequests.processedCount    = 0;

        aliBalances = AccountBalances({
            account           : ali,
            assets            : 0,
            shareValue        : 0,
            savingsShareValue : 0,
            claimableAssetsOf : 0
        });

        bobBalances = AccountBalances({
            account           : bob,
            assets            : 0,
            shareValue        : 0,
            savingsShareValue : 0,
            claimableAssetsOf : 0
        });

        camBalances = AccountBalances({
            account           : cam,
            assets            : 0,
            shareValue        : 0,
            savingsShareValue : 0,
            claimableAssetsOf : 0
        });

        vaultBalances = AccountBalances({
            account           : address(spPrime),
            assets            : 0,
            shareValue        : 0,
            savingsShareValue : depositedAssets - 5,
            claimableAssetsOf : 0
        });

        _assertVaultState();

        _assertAccountBalances(aliBalances);
        _assertAccountBalances(bobBalances);
        _assertAccountBalances(camBalances);
        _assertAccountBalances(vaultBalances);

        for (uint256 i = 0; i < 3; i++) {
            _assertEmptyDepositRequest(i);
        }

        _assertDepositRequest(3, ali, 400_000e6 - 1);
        _assertDepositRequest(4, bob, 500_000e6 - 1);

        _assertEmptyDepositRequest(5);

        _assertDepositRequest(6, ali, 700_000e6 - 1);
        _assertDepositRequest(7, bob, 800_000e6 - 1);

        _assertEmptyDepositRequest(8);

        _assertDepositRequest(9, ali, 1_000_000e6 - 1);
    }

    // Failure tests

    function test_processPendingDeposits_isPaused() external {
        _pause();

        vm.expectRevert(ISparkPrimeVault.IsPaused.selector);
        vm.prank(operator);
        spPrime.processPendingDeposits(type(uint256).max, type(uint256).max);
    }

    function test_processPendingDeposits_accountNotRegistered() external {
        _setAccountStatus(bob, ISparkPrimeVault.AccountStatus.NONE);

        vm.expectRevert(ISparkPrimeVault.AccountNotRegistered.selector);
        vm.prank(operator);
        spPrime.processPendingDeposits(type(uint256).max, type(uint256).max);

        _setAccountStatus(bob, ISparkPrimeVault.AccountStatus.FROZEN);

        vm.expectRevert(ISparkPrimeVault.AccountNotRegistered.selector);
        vm.prank(operator);
        spPrime.processPendingDeposits(type(uint256).max, type(uint256).max);
    }

    // Success tests

    function test_processPendingDeposits_infiniteMaxSavingsShares_infiniteMaxRequests() external {
        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.ProcessPendingDeposits(operator, type(uint256).max, type(uint256).max);

        // Deposit Request 3

        vm.expectEmit(address(spPrime));
        emit IERC20.Transfer(address(0), ali, spPrime.convertToShares(400_000e6) - 1);

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.Deposit(3, ali, spUSDC.convertToShares(400_000e6), 400_000e6 - 1, spPrime.convertToShares(400_000e6) - 1);

        // Deposit Request 4

        vm.expectEmit(address(spPrime));
        emit IERC20.Transfer(address(0), bob, spPrime.convertToShares(500_000e6) - 1);

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.Deposit(4, bob, spUSDC.convertToShares(500_000e6), 500_000e6 - 1, spPrime.convertToShares(500_000e6) - 1);

        // Deposit Request 6

        vm.expectEmit(address(spPrime));
        emit IERC20.Transfer(address(0), ali, spPrime.convertToShares(700_000e6) - 1);

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.Deposit(6, ali, spUSDC.convertToShares(700_000e6), 700_000e6 - 1, spPrime.convertToShares(700_000e6) - 1);

        // Deposit Request 7

        vm.expectEmit(address(spPrime));
        emit IERC20.Transfer(address(0), bob, spPrime.convertToShares(800_000e6) - 1);

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.Deposit(7, bob, spUSDC.convertToShares(800_000e6), 800_000e6 - 1, spPrime.convertToShares(800_000e6) - 1);

        // Deposit Request 9 (Partial)

        vm.expectEmit(address(spPrime));
        emit IERC20.Transfer(address(0), ali, spPrime.convertToShares(200_000e6));

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.Deposit(9, ali, spUSDC.convertToShares(200_000e6) + 1, 200_000e6, spPrime.convertToShares(200_000e6));

        vm.prank(operator);
        spPrime.processPendingDeposits(type(uint256).max, type(uint256).max);

        uint256 assetsDeposited = 400_000e6 + 500_000e6 + 700_000e6 + 800_000e6 + 200_000e6;  // Only ~200k of the last 1MM deposit

        vaultState.totalAssets            += assetsDeposited - 7;
        vaultState.availableCapacityValue -= assetsDeposited - 7;

        vaultState.depositRequests.pendingShareValue -= assetsDeposited - 1;
        vaultState.depositRequests.length             = 1;
        vaultState.depositRequests.processedCount     = 9;

        aliBalances.shareValue += 400_000e6 + 700_000e6 + 200_000e6 - 4;
        bobBalances.shareValue += 500_000e6 + 800_000e6 - 4;

        _assertVaultState();
        _assertAccountBalances(aliBalances);
        _assertAccountBalances(bobBalances);
        _assertAccountBalances(camBalances);
        _assertAccountBalances(vaultBalances);

        for (uint256 i = 0; i < 9; i++) {
            vm.expectRevert(ISparkPrimeVault.InvalidRequestId.selector);
            spPrime.getPendingDepositRequest(i);
        }

        _assertDepositRequest(9, ali, 800_000e6 - 2);
    }

    function test_processPendingDeposits_infiniteMaxSavingsShares_limitedMaxRequests() external {
        uint256 maxRequests = 6;

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.ProcessPendingDeposits(operator, type(uint256).max, maxRequests);

        // Deposit Request 3

        vm.expectEmit(address(spPrime));
        emit IERC20.Transfer(address(0), ali, spPrime.convertToShares(400_000e6) - 1);

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.Deposit(3, ali, spUSDC.convertToShares(400_000e6), 400_000e6 - 1, spPrime.convertToShares(400_000e6) - 1);

        // Deposit Request 4

        vm.expectEmit(address(spPrime));
        emit IERC20.Transfer(address(0), bob, spPrime.convertToShares(500_000e6) - 1);

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.Deposit(4, bob, spUSDC.convertToShares(500_000e6), 500_000e6 - 1, spPrime.convertToShares(500_000e6) - 1);

        // First 3 are cancelled/empty deposits, so this fills 2 deposits, then skips 1 cancelled deposit.
        vm.prank(operator);
        spPrime.processPendingDeposits(type(uint256).max, maxRequests);

        uint256 assetsDeposited = 400_000e6 + 500_000e6;  // Only first 2 uncancelled deposits

        vaultState.totalAssets            += assetsDeposited - 4;
        vaultState.availableCapacityValue -= assetsDeposited - 3;

        vaultState.depositRequests.pendingShareValue -= assetsDeposited - 1;
        vaultState.depositRequests.length             = 4;
        vaultState.depositRequests.processedCount     = 6;

        aliBalances.shareValue += 400_000e6 - 2;
        bobBalances.shareValue += 500_000e6 - 2;

        _assertVaultState();
        _assertAccountBalances(aliBalances);
        _assertAccountBalances(bobBalances);
        _assertAccountBalances(camBalances);
        _assertAccountBalances(vaultBalances);

        for (uint256 i = 0; i < 6; i++) {
            vm.expectRevert(ISparkPrimeVault.InvalidRequestId.selector);
            spPrime.getPendingDepositRequest(i);
        }

        _assertDepositRequest(6, ali, 700_000e6 - 1);
        _assertDepositRequest(7, bob, 800_000e6 - 1);

        _assertEmptyDepositRequest(8);

        _assertDepositRequest(9, ali, 1_000_000e6 - 1);
    }

    function test_processPendingDeposits_limitedMaxSavingsShares_infiniteMaxRequests() external {
        uint256 maxSavingsShares = spUSDC.convertToShares(1_200_000e6);

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.ProcessPendingDeposits(operator, maxSavingsShares, type(uint256).max);

        // Deposit Request 3

        vm.expectEmit(address(spPrime));
        emit IERC20.Transfer(address(0), ali, spPrime.convertToShares(400_000e6) - 1);

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.Deposit(3, ali, spUSDC.convertToShares(400_000e6), 400_000e6 - 1, spPrime.convertToShares(400_000e6) - 1);

        // Deposit Request 4

        vm.expectEmit(address(spPrime));
        emit IERC20.Transfer(address(0), bob, spPrime.convertToShares(500_000e6) - 1);

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.Deposit(4, bob, spUSDC.convertToShares(500_000e6), 500_000e6 - 1, spPrime.convertToShares(500_000e6) - 1);

        // Deposit Request 6 (Partial)

        vm.expectEmit(address(spPrime));
        emit IERC20.Transfer(address(0), ali, spPrime.convertToShares(300_000e6));

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.Deposit(6, ali, spUSDC.convertToShares(300_000e6) + 1, 300_000e6, spPrime.convertToShares(300_000e6));

        vm.prank(operator);
        spPrime.processPendingDeposits(maxSavingsShares, type(uint256).max);

        uint256 assetsDeposited = 400_000e6 + 500_000e6 + 300_000e6;  // Only ~300k of the third uncancelled 700k deposit

        vaultState.totalAssets            += assetsDeposited - 4;
        vaultState.availableCapacityValue -= assetsDeposited - 3;

        vaultState.depositRequests.pendingShareValue -= assetsDeposited - 1;
        vaultState.depositRequests.length             = 4;
        vaultState.depositRequests.processedCount     = 6;

        aliBalances.shareValue += 400_000e6 + 300_000e6 - 2;
        bobBalances.shareValue += 500_000e6 - 2;

        _assertVaultState();
        _assertAccountBalances(aliBalances);
        _assertAccountBalances(bobBalances);
        _assertAccountBalances(camBalances);
        _assertAccountBalances(vaultBalances);

        for (uint256 i = 0; i < 6; i++) {
            vm.expectRevert(ISparkPrimeVault.InvalidRequestId.selector);
            spPrime.getPendingDepositRequest(i);
        }

        _assertDepositRequest(6, ali, 400_000e6 - 2);  // Partial fill
        _assertDepositRequest(7, bob, 800_000e6 - 1);

        _assertEmptyDepositRequest(8);

        _assertDepositRequest(9, ali, 1_000_000e6 - 1);
    }

    function _getMaxDepositableAmount(uint256 requestAmount, uint256 maxSavingsShareValue, uint256 assetsDeposited) internal pure returns (uint256) {
        return assetsDeposited + requestAmount > maxSavingsShareValue
            ? maxSavingsShareValue - assetsDeposited
            : requestAmount;
    }

    function testFuzz_processPendingDeposits(uint256 maxSavingsShareValue, uint256 maxRequests) external {
        maxSavingsShareValue = _bound(maxSavingsShareValue, 0, 2 * vaultState.depositRequests.pendingShareValue);
        maxRequests          = _bound(maxRequests,          0, 2 * vaultState.depositRequests.length);

        vm.startPrank(operator);
        spPrime.processPendingDeposits(spUSDC.convertToShares(maxSavingsShareValue), maxRequests);
        vm.stopPrank();

        uint256 assetsDeposited;

        for (uint256 i = 0; i < maxRequests; ++i) {
            if (i == 3) {
                uint256 depositAmount = _getMaxDepositableAmount(400_000e6, maxSavingsShareValue, 0);

                aliBalances.shareValue += depositAmount;
                assetsDeposited        += depositAmount;

                if (depositAmount < 400_000e6) break;
            }

            if (i == 4) {
                uint256 depositAmount = _getMaxDepositableAmount(500_000e6, maxSavingsShareValue, assetsDeposited);

                bobBalances.shareValue += depositAmount;
                assetsDeposited        += depositAmount;

                if (depositAmount < 500_000e6) break;
            }

            if (i == 6) {
                uint256 depositAmount = _getMaxDepositableAmount(700_000e6, maxSavingsShareValue, assetsDeposited);

                aliBalances.shareValue += depositAmount;
                assetsDeposited        += depositAmount;

                if (depositAmount < 700_000e6) break;
            }

            if (i == 7) {
                uint256 depositAmount = _getMaxDepositableAmount(800_000e6, maxSavingsShareValue, assetsDeposited);

                bobBalances.shareValue += depositAmount;
                assetsDeposited        += depositAmount;

                if (depositAmount < 800_000e6) break;
            }

            if (i == 9) {
                uint256 depositAmount = _getMaxDepositableAmount(200_000e6, maxSavingsShareValue, assetsDeposited);

                aliBalances.shareValue += depositAmount;
                assetsDeposited        += depositAmount;

                break;  // Last deposit request can never be entirely fulfilled.
            }

            --vaultState.depositRequests.length;
            ++vaultState.depositRequests.processedCount;

            if (vaultState.depositRequests.length == 0) break;
        }

        vaultState.totalAssets += assetsDeposited;

        if (vaultState.availableCapacityValue < assetsDeposited) {
            vaultState.availableCapacityValue = 0;
        } else {
            vaultState.availableCapacityValue -= assetsDeposited;
        }

        if (vaultState.depositRequests.pendingShareValue < assetsDeposited) {
            vaultState.depositRequests.pendingShareValue = 0;
        } else {
            vaultState.depositRequests.pendingShareValue -= assetsDeposited;
        }

        _assertVaultState(10);
        _assertAccountBalances(aliBalances,   10);
        _assertAccountBalances(bobBalances,   10);
        _assertAccountBalances(camBalances,   10);
        _assertAccountBalances(vaultBalances, 10);
    }

    function test_processPendingDeposits_multipleCalls() external {
        uint256 maxSavingsShares = spUSDC.convertToShares(1_200_000e6);

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.ProcessPendingDeposits(operator, maxSavingsShares, type(uint256).max);

        // Deposit Request 3

        vm.expectEmit(address(spPrime));
        emit IERC20.Transfer(address(0), ali, spPrime.convertToShares(400_000e6) - 1);

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.Deposit(3, ali, spUSDC.convertToShares(400_000e6), 400_000e6 - 1, spPrime.convertToShares(400_000e6) - 1);

        // Deposit Request 4

        vm.expectEmit(address(spPrime));
        emit IERC20.Transfer(address(0), bob, spPrime.convertToShares(500_000e6) - 1);

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.Deposit(4, bob, spUSDC.convertToShares(500_000e6), 500_000e6 - 1, spPrime.convertToShares(500_000e6) - 1);

        // Deposit Request 6 (Partial)

        vm.expectEmit(address(spPrime));
        emit IERC20.Transfer(address(0), ali, spPrime.convertToShares(300_000e6));

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.Deposit(6, ali, spUSDC.convertToShares(300_000e6) + 1, 300_000e6, spPrime.convertToShares(300_000e6));

        vm.prank(operator);
        spPrime.processPendingDeposits(maxSavingsShares, type(uint256).max);

        uint256 assetsDeposited = 400_000e6 + 500_000e6 + 300_000e6;  // Only ~300k of the Request 6 700k deposit

        vaultState.totalAssets            += assetsDeposited - 4;
        vaultState.availableCapacityValue -= assetsDeposited - 3;

        vaultState.depositRequests.pendingShareValue -= assetsDeposited - 1;
        vaultState.depositRequests.length             = 4;
        vaultState.depositRequests.processedCount     = 6;

        aliBalances.shareValue += 400_000e6 + 300_000e6 - 2;
        bobBalances.shareValue += 500_000e6 - 2;

        _assertVaultState();
        _assertAccountBalances(aliBalances);
        _assertAccountBalances(bobBalances);
        _assertAccountBalances(camBalances);
        _assertAccountBalances(vaultBalances);

        for (uint256 i = 0; i < 6; i++) {
            vm.expectRevert(ISparkPrimeVault.InvalidRequestId.selector);
            spPrime.getPendingDepositRequest(i);
        }

        _assertDepositRequest(6, ali, 400_000e6 - 2);  // Partial fill
        _assertDepositRequest(7, bob, 800_000e6 - 1);

        _assertEmptyDepositRequest(8);

        _assertDepositRequest(9, ali, 1_000_000e6 - 1);

        // Deposit Request 6 (Remainder)

        vm.expectEmit(address(spPrime));
        emit IERC20.Transfer(address(0), ali, spPrime.convertToShares(400_000e6) - 2);

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.Deposit(6, ali, spUSDC.convertToShares(400_000e6) - 1, 400_000e6 - 2, spPrime.convertToShares(400_000e6) - 2);

        // Deposit Request 7

        vm.expectEmit(address(spPrime));
        emit IERC20.Transfer(address(0), bob, spPrime.convertToShares(800_000e6) - 1);

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.Deposit(7, bob, spUSDC.convertToShares(800_000e6), 800_000e6 - 1, spPrime.convertToShares(800_000e6) - 1);

        // Deposit Request 9 (Partial)

        vm.expectEmit(address(spPrime));
        emit IERC20.Transfer(address(0), ali, spPrime.convertToShares(200_000e6) + 3);

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.Deposit(9, ali, spUSDC.convertToShares(200_000e6) + 3, 200_000e6 + 3, spPrime.convertToShares(200_000e6) + 3);

        vm.prank(operator);
        spPrime.processPendingDeposits(type(uint256).max, type(uint256).max);

        assetsDeposited = 400_000e6 + 800_000e6 + 200_000e6;  // Remaining ~400k of request 6, then only ~200k of the last 1MM deposit

        vaultState.totalAssets            += assetsDeposited - 1;
        vaultState.availableCapacityValue -= assetsDeposited - 2;

        vaultState.depositRequests.pendingShareValue -= assetsDeposited + 2;
        vaultState.depositRequests.length             = 1;
        vaultState.depositRequests.processedCount     = 9;

        aliBalances.shareValue += 400_000e6 + 200_000e6;
        bobBalances.shareValue += 800_000e6 - 2;

        _assertVaultState();
        _assertAccountBalances(aliBalances);
        _assertAccountBalances(bobBalances);
        _assertAccountBalances(camBalances);
        _assertAccountBalances(vaultBalances);

        for (uint256 i = 0; i < 9; i++) {
            vm.expectRevert(ISparkPrimeVault.InvalidRequestId.selector);
            spPrime.getPendingDepositRequest(i);
        }

        _assertDepositRequest(9, ali, 800_000e6 - 4);
    }

}

contract ProcessPendingDepositsCancellationsTests is ProcessPendingTests {

    address internal ali = makeAddr("ali");
    address internal bob = makeAddr("bob");
    address internal cam = makeAddr("cam");
    address internal dan = makeAddr("dan");

    AccountBalances internal aliBalances;
    AccountBalances internal bobBalances;
    AccountBalances internal camBalances;
    AccountBalances internal danBalances;
    AccountBalances internal vaultBalances;

    function setUp() public override {
        super.setUp();

        vm.label(ali, "ali");
        vm.label(bob, "bob");
        vm.label(cam, "cam");
        vm.label(dan, "dan");

        _setAccountStatus(ali, ISparkPrimeVault.AccountStatus.REGISTERED);
        _setAccountStatus(bob, ISparkPrimeVault.AccountStatus.REGISTERED);
        _setAccountStatus(cam, ISparkPrimeVault.AccountStatus.REGISTERED);
        _setAccountStatus(dan, ISparkPrimeVault.AccountStatus.REGISTERED);

        _setCapacity(0);

        _requestDeposit(ali, 100_000e6);
        _requestDeposit(bob, 200_000e6);
        _requestDeposit(cam, 300_000e6);
        _requestDeposit(dan, 400_000e6);
        _requestDeposit(bob, 500_000e6);
        _requestDeposit(cam, 600_000e6);
        _requestDeposit(ali, 700_000e6);
        _requestDeposit(dan, 800_000e6);
        _requestDeposit(cam, 900_000e6);
        _requestDeposit(ali, 1_000_000e6);

        _requestDepositCancellation(ali, 0, spUSDC.convertToShares(100_000e6));  // Will fail
        _requestDepositCancellation(bob, 1, spUSDC.convertToShares(200_000e6));
        _requestDepositCancellation(cam, 2, spUSDC.convertToShares(300_000e6));
        _requestDepositCancellation(dan, 3, spUSDC.convertToShares(400_000e6));  // Will fail
        _requestDepositCancellation(bob, 4, spUSDC.convertToShares(500_000e6));  // Will fail
        _requestDepositCancellation(cam, 5, spUSDC.convertToShares(600_000e6));
        _requestDepositCancellation(ali, 6, spUSDC.convertToShares(700_000e6));  // Will fail
        _requestDepositCancellation(dan, 7, spUSDC.convertToShares(800_000e6));  // Will fail
        _requestDepositCancellation(cam, 8, spUSDC.convertToShares(900_000e6));
        _requestDepositCancellation(ali, 9, spUSDC.convertToShares(1_000_000e6));

        uint256 depositedAssets = 5_500_000e6;

        vaultState.rho                    = vm.getBlockTimestamp();
        vaultState.chi                    = 1.049999999999999999961070145e27;
        vaultState.totalAssets            = 0;
        vaultState.totalClaimable         = 0;
        vaultState.availableCapacityValue = 0;
        vaultState.availableLiquidAssets  = depositedAssets - 5;

        vaultState.depositRequests.pendingShareValue = 0;
        vaultState.depositRequests.length            = 10;
        vaultState.depositRequests.processedCount    = 0;

        vaultState.depositCancellationRequests.pendingShareValue = depositedAssets - 5;
        vaultState.depositCancellationRequests.length            = 10;
        vaultState.depositCancellationRequests.processedCount    = 0;

        aliBalances = AccountBalances({
            account           : ali,
            assets            : 0,
            shareValue        : 0,
            savingsShareValue : 0,
            claimableAssetsOf : 0
        });

        bobBalances = AccountBalances({
            account           : bob,
            assets            : 0,
            shareValue        : 0,
            savingsShareValue : 0,
            claimableAssetsOf : 0
        });

        camBalances = AccountBalances({
            account           : cam,
            assets            : 0,
            shareValue        : 0,
            savingsShareValue : 0,
            claimableAssetsOf : 0
        });

        danBalances = AccountBalances({
            account           : dan,
            assets            : 0,
            shareValue        : 0,
            savingsShareValue : 0,
            claimableAssetsOf : 0
        });

        vaultBalances = AccountBalances({
            account           : address(spPrime),
            assets            : 0,
            shareValue        : 0,
            savingsShareValue : depositedAssets - 5,
            claimableAssetsOf : 0
        });

        _assertVaultState();

        _assertAccountBalances(aliBalances);
        _assertAccountBalances(bobBalances);
        _assertAccountBalances(camBalances);
        _assertAccountBalances(danBalances);
        _assertAccountBalances(vaultBalances);

        for (uint256 i = 0; i < 10; i++) {
            _assertEmptyDepositRequest(i);
        }

        _assertDepositCancellationRequest(0, ali, 100_000e6 - 1);
        _assertDepositCancellationRequest(1, bob, 200_000e6 - 1);
        _assertDepositCancellationRequest(2, cam, 300_000e6 - 1);
        _assertDepositCancellationRequest(3, dan, 400_000e6 - 1);
        _assertDepositCancellationRequest(4, bob, 500_000e6 - 1);
        _assertDepositCancellationRequest(5, cam, 600_000e6 - 1);
        _assertDepositCancellationRequest(6, ali, 700_000e6 - 1);
        _assertDepositCancellationRequest(7, dan, 800_000e6 - 1);
        _assertDepositCancellationRequest(8, cam, 900_000e6 - 1);
        _assertDepositCancellationRequest(9, ali, 1_000_000e6 - 1);
    }

    function test_processPendingDepositCancellations_fallbackRedeemReverts() external {
        vm.mockCallRevert(
            address(spUSDC),
            abi.encodeWithSelector(ISparkVaultLike.redeem.selector, spUSDC.convertToShares(100_000e6), ali, address(spPrime)),
            ""
        );

        vm.mockCallRevert(
            address(spUSDC),
            abi.encodeWithSelector(ISparkVaultLike.redeem.selector, spUSDC.convertToShares(100_000e6), address(spPrime), address(spPrime)),
            "redeem-to-vault-reverts"
        );

        vm.expectRevert(bytes("redeem-to-vault-reverts"));
        vm.prank(operator);
        spPrime.processPendingDepositCancellations(type(uint256).max, type(uint256).max);
    }

    function test_processPendingDepositCancellations_whilePaused() external {
        _pause();

        vm.prank(operator);
        spPrime.processPendingDepositCancellations(type(uint256).max, type(uint256).max);
    }

    function test_processPendingDepositCancellations_skipsDirectRedeemForUnregisteredOwner() external {
        // Set ali to NONE and bob to FROZEN without any mockCallRevert:
        // _redeemSavings must skip direct redeem to owner and credit claimableAssetsOf.
        _setAccountStatus(ali, ISparkPrimeVault.AccountStatus.NONE);
        _setAccountStatus(bob, ISparkPrimeVault.AccountStatus.FROZEN);

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.ClaimableAssetsIncreased(ali, 100_000e6 - 1);

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.DepositCancellation(0, ali, spUSDC.convertToShares(100_000e6), 100_000e6 - 1);

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.ClaimableAssetsIncreased(bob, 200_000e6 - 1);

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.DepositCancellation(1, bob, spUSDC.convertToShares(200_000e6), 200_000e6 - 1);

        _processPendingDepositCancellations(2);

        vaultState.totalClaimable        += 100_000e6 + 200_000e6 - 2;
        vaultState.availableLiquidAssets -= 100_000e6 + 200_000e6;

        vaultState.depositCancellationRequests.pendingShareValue -= 100_000e6 + 200_000e6;
        vaultState.depositCancellationRequests.length            -= 2;
        vaultState.depositCancellationRequests.processedCount    += 2;

        aliBalances.claimableAssetsOf += 100_000e6 - 1;

        bobBalances.claimableAssetsOf += 200_000e6 - 1;

        vaultBalances.assets            += 100_000e6 + 200_000e6 - 2;
        vaultBalances.savingsShareValue -= 100_000e6 + 200_000e6;

        _assertVaultState();

        _assertAccountBalances(aliBalances);
        _assertAccountBalances(bobBalances);
        _assertAccountBalances(camBalances);
        _assertAccountBalances(danBalances);
        _assertAccountBalances(vaultBalances);

        vm.expectRevert(ISparkPrimeVault.InvalidRequestId.selector);
        spPrime.getPendingDepositCancellationRequest(0);

        vm.expectRevert(ISparkPrimeVault.InvalidRequestId.selector);
        spPrime.getPendingDepositCancellationRequest(1);
    }

    function _setupMockCallReverts() internal {
        vm.mockCallRevert(
            address(spUSDC),
            abi.encodeWithSelector(ISparkVaultLike.redeem.selector, spUSDC.convertToShares(100_000e6), ali, address(spPrime)),
            ""
        );

        vm.mockCallRevert(
            address(spUSDC),
            abi.encodeWithSelector(ISparkVaultLike.redeem.selector, spUSDC.convertToShares(400_000e6), dan, address(spPrime)),
            ""
        );

        vm.mockCallRevert(
            address(spUSDC),
            abi.encodeWithSelector(ISparkVaultLike.redeem.selector, spUSDC.convertToShares(500_000e6), bob, address(spPrime)),
            ""
        );

        vm.mockCallRevert(
            address(spUSDC),
            abi.encodeWithSelector(ISparkVaultLike.redeem.selector, spUSDC.convertToShares(700_000e6), ali, address(spPrime)),
            ""
        );

        vm.mockCallRevert(
            address(spUSDC),
            abi.encodeWithSelector(ISparkVaultLike.redeem.selector, spUSDC.convertToShares(800_000e6), dan, address(spPrime)),
            ""
        );
    }

    function test_processPendingDepositCancellations_infiniteMaxSavingsShares_infiniteMaxRequests() external {
        _setupMockCallReverts();

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.ProcessPendingDepositCancellations(operator, type(uint256).max, type(uint256).max);

        // Deposit Request 0

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.ClaimableAssetsIncreased(ali, 100_000e6 - 1);

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.DepositCancellation(0, ali, spUSDC.convertToShares(100_000e6), 100_000e6 - 1);

        // Deposit Request 1

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.DepositCancellation(1, bob, spUSDC.convertToShares(200_000e6), 200_000e6 - 1);

        // Deposit Request 2

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.DepositCancellation(2, cam, spUSDC.convertToShares(300_000e6), 300_000e6 - 1);

        // Deposit Request 3

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.ClaimableAssetsIncreased(dan, 400_000e6 - 1);

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.DepositCancellation(3, dan, spUSDC.convertToShares(400_000e6), 400_000e6 - 1);

        // Deposit Request 4

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.ClaimableAssetsIncreased(bob, 500_000e6 - 1);

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.DepositCancellation(4, bob, spUSDC.convertToShares(500_000e6), 500_000e6 - 1);

        // Deposit Request 5

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.DepositCancellation(5, cam, spUSDC.convertToShares(600_000e6), 600_000e6 - 1);

        // Deposit Request 6

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.ClaimableAssetsIncreased(ali, 700_000e6 - 1);

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.DepositCancellation(6, ali, spUSDC.convertToShares(700_000e6), 700_000e6 - 1);

        // Deposit Request 7

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.ClaimableAssetsIncreased(dan, 800_000e6 - 1);

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.DepositCancellation(7, dan, spUSDC.convertToShares(800_000e6), 800_000e6 - 1);

        // Deposit Request 8

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.DepositCancellation(8, cam, spUSDC.convertToShares(900_000e6), 900_000e6 - 1);

        // Deposit Request 9

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.DepositCancellation(9, ali, spUSDC.convertToShares(1_000_000e6), 1_000_000e6 - 1);

        vm.prank(operator);
        spPrime.processPendingDepositCancellations(type(uint256).max, type(uint256).max);

        uint256 totalClaimable = 100_000e6 + 400_000e6 + 500_000e6 + 700_000e6 + 800_000e6;

        vaultState.totalClaimable        += totalClaimable - 5;
        vaultState.availableLiquidAssets  = 0;

        vaultState.depositCancellationRequests.pendingShareValue = 0;
        vaultState.depositCancellationRequests.length            = 0;
        vaultState.depositCancellationRequests.processedCount    = 10;

        aliBalances.assets            += 1_000_000e6 - 1;
        aliBalances.claimableAssetsOf += 100_000e6 + 700_000e6 - 2;

        bobBalances.assets            += 200_000e6 - 1;
        bobBalances.claimableAssetsOf += 500_000e6 - 1;

        camBalances.assets += 300_000e6 + 600_000e6 + 900_000e6 - 3;

        danBalances.claimableAssetsOf += 400_000e6 + 800_000e6 - 2;

        vaultBalances.assets            += totalClaimable - 5;
        vaultBalances.savingsShareValue  = 0;

        _assertVaultState();
        _assertAccountBalances(aliBalances);
        _assertAccountBalances(bobBalances);
        _assertAccountBalances(camBalances);
        _assertAccountBalances(danBalances);
        _assertAccountBalances(vaultBalances);

        for (uint256 i = 0; i < 10; i++) {
            vm.expectRevert(ISparkPrimeVault.InvalidRequestId.selector);
            spPrime.getPendingDepositCancellationRequest(i);
        }
    }

    function test_processPendingDepositCancellations_infiniteMaxSavingsShares_limitedMaxRequests() external {
        _setupMockCallReverts();

        uint256 maxRequests = 6;

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.ProcessPendingDepositCancellations(operator, type(uint256).max, maxRequests);

        // Deposit Request 0

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.ClaimableAssetsIncreased(ali, 100_000e6 - 1);

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.DepositCancellation(0, ali, spUSDC.convertToShares(100_000e6), 100_000e6 - 1);

        // Deposit Request 1

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.DepositCancellation(1, bob, spUSDC.convertToShares(200_000e6), 200_000e6 - 1);

        // Deposit Request 2

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.DepositCancellation(2, cam, spUSDC.convertToShares(300_000e6), 300_000e6 - 1);

        // Deposit Request 3

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.ClaimableAssetsIncreased(dan, 400_000e6 - 1);

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.DepositCancellation(3, dan, spUSDC.convertToShares(400_000e6), 400_000e6 - 1);

        // Deposit Request 4

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.ClaimableAssetsIncreased(bob, 500_000e6 - 1);

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.DepositCancellation(4, bob, spUSDC.convertToShares(500_000e6), 500_000e6 - 1);

        // Deposit Request 5

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.DepositCancellation(5, cam, spUSDC.convertToShares(600_000e6), 600_000e6 - 1);

        vm.prank(operator);
        spPrime.processPendingDepositCancellations(type(uint256).max, maxRequests);

        uint256 assetsWithdrawn = 100_000e6 + 200_000e6 + 300_000e6 + 400_000e6 + 500_000e6 + 600_000e6;
        uint256 totalClaimable  = 100_000e6 + 400_000e6 + 500_000e6;

        vaultState.totalClaimable        += totalClaimable - 3;
        vaultState.availableLiquidAssets -= assetsWithdrawn - 2;

        vaultState.depositCancellationRequests.pendingShareValue -= assetsWithdrawn - 2;
        vaultState.depositCancellationRequests.length            = 4;
        vaultState.depositCancellationRequests.processedCount    = 6;

        aliBalances.claimableAssetsOf += 100_000e6 - 1;

        bobBalances.assets            += 200_000e6 - 1;
        bobBalances.claimableAssetsOf += 500_000e6 - 1;

        camBalances.assets += 300_000e6 + 600_000e6 - 2;

        danBalances.claimableAssetsOf += 400_000e6 - 1;

        vaultBalances.assets            += totalClaimable - 3;
        vaultBalances.savingsShareValue -= assetsWithdrawn - 2;

        _assertVaultState();
        _assertAccountBalances(aliBalances);
        _assertAccountBalances(bobBalances);
        _assertAccountBalances(camBalances);
        _assertAccountBalances(danBalances);
        _assertAccountBalances(vaultBalances);

        for (uint256 i = 0; i < 6; i++) {
            vm.expectRevert(ISparkPrimeVault.InvalidRequestId.selector);
            spPrime.getPendingDepositCancellationRequest(i);
        }

        _assertDepositCancellationRequest(6, ali, 700_000e6 - 1);
        _assertDepositCancellationRequest(7, dan, 800_000e6 - 1);
        _assertDepositCancellationRequest(8, cam, 900_000e6 - 1);
        _assertDepositCancellationRequest(9, ali, 1_000_000e6 - 1);
    }

    function test_processPendingDepositCancellations_limitedMaxSavingsShares_infiniteMaxRequests() external {
        _setupMockCallReverts();

        uint256 maxSavingsShares = spUSDC.convertToShares(2_000_000e6);

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.ProcessPendingDepositCancellations(operator, maxSavingsShares, type(uint256).max);

        // Deposit Request 0

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.ClaimableAssetsIncreased(ali, 100_000e6 - 1);

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.DepositCancellation(0, ali, spUSDC.convertToShares(100_000e6), 100_000e6 - 1);

        // Deposit Request 1

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.DepositCancellation(1, bob, spUSDC.convertToShares(200_000e6), 200_000e6 - 1);

        // Deposit Request 2

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.DepositCancellation(2, cam, spUSDC.convertToShares(300_000e6), 300_000e6 - 1);

        // Deposit Request 3

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.ClaimableAssetsIncreased(dan, 400_000e6 - 1);

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.DepositCancellation(3, dan, spUSDC.convertToShares(400_000e6), 400_000e6 - 1);

        // Deposit Request 4

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.ClaimableAssetsIncreased(bob, 500_000e6 - 1);

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.DepositCancellation(4, bob, spUSDC.convertToShares(500_000e6), 500_000e6 - 1);

        // Deposit Request 5

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.DepositCancellation(5, cam, spUSDC.convertToShares(500_000e6) + 2, 500_000e6 + 1);  // Only 500k of the 600k is processed

        vm.prank(operator);
        spPrime.processPendingDepositCancellations(maxSavingsShares, type(uint256).max);

        uint256 assetsWithdrawn = 100_000e6 + 200_000e6 + 300_000e6 + 400_000e6 + 500_000e6 + 500_000e6;  // Only 500k of the last request is processed
        uint256 totalClaimable  = 100_000e6 + 400_000e6 + 500_000e6;

        vaultState.totalClaimable        += totalClaimable - 3;
        vaultState.availableLiquidAssets -= assetsWithdrawn;

        vaultState.depositCancellationRequests.pendingShareValue -= assetsWithdrawn;
        vaultState.depositCancellationRequests.length            = 5;
        vaultState.depositCancellationRequests.processedCount    = 5;

        aliBalances.claimableAssetsOf += 100_000e6 - 1;

        bobBalances.assets            += 200_000e6 - 1;
        bobBalances.claimableAssetsOf += 500_000e6 - 1;

        camBalances.assets += 300_000e6 + 500_000e6;

        danBalances.claimableAssetsOf += 400_000e6 - 1;

        vaultBalances.assets            += totalClaimable - 3;
        vaultBalances.savingsShareValue -= assetsWithdrawn;

        _assertVaultState();
        _assertAccountBalances(aliBalances);
        _assertAccountBalances(bobBalances);
        _assertAccountBalances(camBalances);
        _assertAccountBalances(danBalances);
        _assertAccountBalances(vaultBalances);

        for (uint256 i = 0; i < 5; i++) {
            vm.expectRevert(ISparkPrimeVault.InvalidRequestId.selector);
            spPrime.getPendingDepositCancellationRequest(i);
        }

        _assertDepositCancellationRequest(5, cam, 100_000e6 - 2);
        _assertDepositCancellationRequest(6, ali, 700_000e6 - 1);
        _assertDepositCancellationRequest(7, dan, 800_000e6 - 1);
        _assertDepositCancellationRequest(8, cam, 900_000e6 - 1);
        _assertDepositCancellationRequest(9, ali, 1_000_000e6 - 1);
    }

    function test_processPendingDepositCancellations_multipleCalls() external {
        _setupMockCallReverts();

        uint256 maxSavingsShares = spUSDC.convertToShares(2_000_000e6);

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.ProcessPendingDepositCancellations(operator, maxSavingsShares, type(uint256).max);

        // Deposit Request 0

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.ClaimableAssetsIncreased(ali, 100_000e6 - 1);

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.DepositCancellation(0, ali, spUSDC.convertToShares(100_000e6), 100_000e6 - 1);

        // Deposit Request 1

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.DepositCancellation(1, bob, spUSDC.convertToShares(200_000e6), 200_000e6 - 1);

        // Deposit Request 2

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.DepositCancellation(2, cam, spUSDC.convertToShares(300_000e6), 300_000e6 - 1);

        // Deposit Request 3

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.ClaimableAssetsIncreased(dan, 400_000e6 - 1);

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.DepositCancellation(3, dan, spUSDC.convertToShares(400_000e6), 400_000e6 - 1);

        // Deposit Request 4

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.ClaimableAssetsIncreased(bob, 500_000e6 - 1);

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.DepositCancellation(4, bob, spUSDC.convertToShares(500_000e6), 500_000e6 - 1);

        // Deposit Request 5 (Partial)

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.DepositCancellation(5, cam, spUSDC.convertToShares(500_000e6) + 2, 500_000e6 + 1);  // Only 500k of the 600k is processed

        vm.prank(operator);
        spPrime.processPendingDepositCancellations(maxSavingsShares, type(uint256).max);

        uint256 assetsWithdrawn = 100_000e6 + 200_000e6 + 300_000e6 + 400_000e6 + 500_000e6 + 500_000e6;  // Only 500k of the last request is processed
        uint256 totalClaimable  = 100_000e6 + 400_000e6 + 500_000e6;

        vaultState.totalClaimable        += totalClaimable - 3;
        vaultState.availableLiquidAssets -= assetsWithdrawn;

        vaultState.depositCancellationRequests.pendingShareValue -= assetsWithdrawn;
        vaultState.depositCancellationRequests.length             = 5;
        vaultState.depositCancellationRequests.processedCount     = 5;

        aliBalances.claimableAssetsOf += 100_000e6 - 1;

        bobBalances.assets            += 200_000e6 - 1;
        bobBalances.claimableAssetsOf += 500_000e6 - 1;

        camBalances.assets += 300_000e6 + 500_000e6;

        danBalances.claimableAssetsOf += 400_000e6 - 1;

        vaultBalances.assets            += totalClaimable - 3;
        vaultBalances.savingsShareValue -= assetsWithdrawn;

        _assertVaultState();
        _assertAccountBalances(aliBalances);
        _assertAccountBalances(bobBalances);
        _assertAccountBalances(camBalances);
        _assertAccountBalances(danBalances);
        _assertAccountBalances(vaultBalances);

        for (uint256 i = 0; i < 5; i++) {
            vm.expectRevert(ISparkPrimeVault.InvalidRequestId.selector);
            spPrime.getPendingDepositCancellationRequest(i);
        }

        _assertDepositCancellationRequest(5, cam, 100_000e6 - 2);  // Partial fill
        _assertDepositCancellationRequest(6, ali, 700_000e6 - 1);
        _assertDepositCancellationRequest(7, dan, 800_000e6 - 1);
        _assertDepositCancellationRequest(8, cam, 900_000e6 - 1);
        _assertDepositCancellationRequest(9, ali, 1_000_000e6 - 1);

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.ProcessPendingDepositCancellations(operator, type(uint256).max, type(uint256).max);

        // Deposit Request 5 (Remainder)

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.DepositCancellation(5, cam, spUSDC.convertToShares(100_000e6) - 1, 100_000e6 - 2);

        // Deposit Request 6

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.ClaimableAssetsIncreased(ali, 700_000e6 - 1);

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.DepositCancellation(6, ali, spUSDC.convertToShares(700_000e6), 700_000e6 - 1);

        // Deposit Request 7

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.ClaimableAssetsIncreased(dan, 800_000e6 - 1);

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.DepositCancellation(7, dan, spUSDC.convertToShares(800_000e6), 800_000e6 - 1);

        // Deposit Request 8

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.DepositCancellation(8, cam, spUSDC.convertToShares(900_000e6), 900_000e6 - 1);

        // Deposit Request 9

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.DepositCancellation(9, ali, spUSDC.convertToShares(1_000_000e6), 1_000_000e6 - 1);

        vm.prank(operator);
        spPrime.processPendingDepositCancellations(type(uint256).max, type(uint256).max);

        totalClaimable = 700_000e6 + 800_000e6;

        vaultState.totalClaimable        += totalClaimable - 2;
        vaultState.availableLiquidAssets  = 0;

        vaultState.depositCancellationRequests.pendingShareValue = 0;
        vaultState.depositCancellationRequests.length            = 0;
        vaultState.depositCancellationRequests.processedCount    = 10;

        aliBalances.assets            += 1_000_000e6 - 1;
        aliBalances.claimableAssetsOf += 700_000e6 - 1;

        camBalances.assets += 100_000e6 + 900_000e6 - 3;

        danBalances.claimableAssetsOf += 800_000e6 - 1;

        vaultBalances.assets            += totalClaimable - 2;
        vaultBalances.savingsShareValue  = 0;

        _assertVaultState();
        _assertAccountBalances(aliBalances);
        _assertAccountBalances(bobBalances);
        _assertAccountBalances(camBalances);
        _assertAccountBalances(danBalances);
        _assertAccountBalances(vaultBalances);

        for (uint256 i = 0; i < 10; i++) {
            vm.expectRevert(ISparkPrimeVault.InvalidRequestId.selector);
            spPrime.getPendingDepositCancellationRequest(i);
        }
    }

    function _getMaxCancellableAmount(uint256 requestAmount, uint256 maxSavingsShares, uint256 savingsSharesWithdrawn)
        internal view returns (uint256 savingsShares, uint256 assets, bool isPartial)
    {
        uint256 requestShares = spUSDC.convertToShares(requestAmount);

        savingsShares = savingsSharesWithdrawn + requestShares > maxSavingsShares
            ? maxSavingsShares - savingsSharesWithdrawn
            : requestShares;

        assets    = spUSDC.convertToAssets(savingsShares);
        isPartial = savingsShares < requestShares;
    }

    function _mockRedeemRevert(uint256 savingsShares, address recipient) internal {
        vm.mockCallRevert(
            address(spUSDC),
            abi.encodeWithSelector(ISparkVaultLike.redeem.selector, savingsShares, recipient, address(spPrime)),
            ""
        );
    }

    function testFuzz_processPendingDepositCancellations(uint256 maxSavingsShareValue, uint256 maxRequests) external {
        maxSavingsShareValue = _bound(maxSavingsShareValue, 0, 2 * vaultState.depositCancellationRequests.pendingShareValue);
        maxRequests          = _bound(maxRequests,          0, 2 * vaultState.depositCancellationRequests.length);

        uint256 maxSavingsShares = spUSDC.convertToShares(maxSavingsShareValue);

        uint256 savingsSharesWithdrawn;
        uint256 totalClaimable;

        for (uint256 i = 0; i < maxRequests; ++i) {
            if (i == 0) {
                ( uint256 savingsShares, uint256 assets, bool isPartial ) = _getMaxCancellableAmount(100_000e6, maxSavingsShares, savingsSharesWithdrawn);

                _mockRedeemRevert(savingsShares, ali);

                aliBalances.claimableAssetsOf += assets;
                totalClaimable                += assets;
                savingsSharesWithdrawn        += savingsShares;

                if (isPartial) break;
            }

            if (i == 1) {
                ( uint256 savingsShares, uint256 assets, bool isPartial ) = _getMaxCancellableAmount(200_000e6, maxSavingsShares, savingsSharesWithdrawn);

                bobBalances.assets     += assets;
                savingsSharesWithdrawn += savingsShares;

                if (isPartial) break;
            }

            if (i == 2) {
                ( uint256 savingsShares, uint256 assets, bool isPartial ) = _getMaxCancellableAmount(300_000e6, maxSavingsShares, savingsSharesWithdrawn);

                camBalances.assets     += assets;
                savingsSharesWithdrawn += savingsShares;

                if (isPartial) break;
            }

            if (i == 3) {
                ( uint256 savingsShares, uint256 assets, bool isPartial ) = _getMaxCancellableAmount(400_000e6, maxSavingsShares, savingsSharesWithdrawn);

                _mockRedeemRevert(savingsShares, dan);

                danBalances.claimableAssetsOf += assets;
                totalClaimable                += assets;
                savingsSharesWithdrawn        += savingsShares;

                if (isPartial) break;
            }

            if (i == 4) {
                ( uint256 savingsShares, uint256 assets, bool isPartial ) = _getMaxCancellableAmount(500_000e6, maxSavingsShares, savingsSharesWithdrawn);

                _mockRedeemRevert(savingsShares, bob);

                bobBalances.claimableAssetsOf += assets;
                totalClaimable                += assets;
                savingsSharesWithdrawn        += savingsShares;

                if (isPartial) break;
            }

            if (i == 5) {
                ( uint256 savingsShares, uint256 assets, bool isPartial ) = _getMaxCancellableAmount(600_000e6, maxSavingsShares, savingsSharesWithdrawn);

                camBalances.assets     += assets;
                savingsSharesWithdrawn += savingsShares;

                if (isPartial) break;
            }

            if (i == 6) {
                ( uint256 savingsShares, uint256 assets, bool isPartial ) = _getMaxCancellableAmount(700_000e6, maxSavingsShares, savingsSharesWithdrawn);

                _mockRedeemRevert(savingsShares, ali);

                aliBalances.claimableAssetsOf += assets;
                totalClaimable                += assets;
                savingsSharesWithdrawn        += savingsShares;

                if (isPartial) break;
            }

            if (i == 7) {
                ( uint256 savingsShares, uint256 assets, bool isPartial ) = _getMaxCancellableAmount(800_000e6, maxSavingsShares, savingsSharesWithdrawn);

                _mockRedeemRevert(savingsShares, dan);

                danBalances.claimableAssetsOf += assets;
                totalClaimable                += assets;
                savingsSharesWithdrawn        += savingsShares;

                if (isPartial) break;
            }

            if (i == 8) {
                ( uint256 savingsShares, uint256 assets, bool isPartial ) = _getMaxCancellableAmount(900_000e6, maxSavingsShares, savingsSharesWithdrawn);

                camBalances.assets     += assets;
                savingsSharesWithdrawn += savingsShares;

                if (isPartial) break;
            }

            if (i == 9) {
                ( uint256 savingsShares, uint256 assets, bool isPartial ) = _getMaxCancellableAmount(1_000_000e6, maxSavingsShares, savingsSharesWithdrawn);

                aliBalances.assets     += assets;
                savingsSharesWithdrawn += savingsShares;

                if (isPartial) break;
            }
            --vaultState.depositCancellationRequests.length;
            ++vaultState.depositCancellationRequests.processedCount;

            if (vaultState.depositCancellationRequests.length == 0) break;
        }

        uint256 assetsWithdrawn = spUSDC.convertToAssets(savingsSharesWithdrawn);

        vaultState.totalClaimable                                += totalClaimable;
        vaultState.availableLiquidAssets                         -= assetsWithdrawn;
        vaultState.depositCancellationRequests.pendingShareValue -= assetsWithdrawn;

        vaultBalances.assets            += totalClaimable;
        vaultBalances.savingsShareValue -= assetsWithdrawn;

        vm.prank(operator);
        spPrime.processPendingDepositCancellations(maxSavingsShares, maxRequests);

        _assertVaultState(10);
        _assertAccountBalances(aliBalances,   10);
        _assertAccountBalances(bobBalances,   10);
        _assertAccountBalances(camBalances,   10);
        _assertAccountBalances(danBalances,   10);
        _assertAccountBalances(vaultBalances, 10);
    }

}

contract ProcessPendingRedeemsTests is ProcessPendingTests {

    address internal ali = makeAddr("ali");
    address internal bob = makeAddr("bob");
    address internal cam = makeAddr("cam");
    address internal dan = makeAddr("dan");

    AccountBalances internal aliBalances;
    AccountBalances internal bobBalances;
    AccountBalances internal camBalances;
    AccountBalances internal danBalances;
    AccountBalances internal vaultBalances;

    function setUp() public override {
        super.setUp();

        vm.label(ali, "ali");
        vm.label(bob, "bob");
        vm.label(cam, "cam");
        vm.label(dan, "dan");

        _setAccountStatus(ali, ISparkPrimeVault.AccountStatus.REGISTERED);
        _setAccountStatus(bob, ISparkPrimeVault.AccountStatus.REGISTERED);
        _setAccountStatus(cam, ISparkPrimeVault.AccountStatus.REGISTERED);
        _setAccountStatus(dan, ISparkPrimeVault.AccountStatus.REGISTERED);

        // All deposits will be filled instantly

        _requestDeposit(ali, 100_000e6 + 700_000e6 + 1_000_000e6);
        _requestDeposit(bob, 200_000e6 + 500_000e6 + 1);
        _requestDeposit(cam, 300_000e6 + 600_000e6 + 900_000e6);
        _requestDeposit(dan, 400_000e6 + 800_000e6);

        _requestRedeem(ali, spPrime.convertToShares(100_000e6));  // Will fail
        _requestRedeem(bob, spPrime.convertToShares(200_000e6));
        _requestRedeem(cam, spPrime.convertToShares(300_000e6));
        _requestRedeem(dan, spPrime.convertToShares(400_000e6));  // Will fail
        _requestRedeem(bob, spPrime.convertToShares(500_000e6));  // Will fail
        _requestRedeem(cam, spPrime.convertToShares(600_000e6));
        _requestRedeem(ali, spPrime.convertToShares(700_000e6));  // Will fail
        _requestRedeem(dan, spPrime.convertToShares(800_000e6));  // Will fail
        _requestRedeem(cam, spPrime.convertToShares(900_000e6));
        _requestRedeem(ali, spPrime.convertToShares(1_000_000e6));

        uint256 depositedAssets = 5_500_000e6;

        _take(spUSDC.convertToShares(800_000e6));  // 800k so the last redeem cannot be fully fulfilled

        vaultState.rho                     = vm.getBlockTimestamp();
        vaultState.chi                     = 1.049999999999999999961070145e27;
        vaultState.totalAssets             = depositedAssets - 6;
        vaultState.availableCapacityValue -= depositedAssets - 6;
        vaultState.availableLiquidAssets   = depositedAssets - 800_000e6 - 2;

        vaultState.depositRequests.pendingShareValue = 0;
        vaultState.depositRequests.length            = 0;
        vaultState.depositRequests.processedCount    = 4;

        vaultState.redeemRequests.pendingShareValue = depositedAssets - 6;
        vaultState.redeemRequests.length            = 10;
        vaultState.redeemRequests.processedCount    = 0;

        aliBalances = AccountBalances({
            account           : ali,
            assets            : 0,
            shareValue        : 0,
            savingsShareValue : 0,
            claimableAssetsOf : 0
        });

        bobBalances = AccountBalances({
            account           : bob,
            assets            : 0,
            shareValue        : 0,
            savingsShareValue : 0,
            claimableAssetsOf : 0
        });

        camBalances = AccountBalances({
            account           : cam,
            assets            : 0,
            shareValue        : 0,
            savingsShareValue : 0,
            claimableAssetsOf : 0
        });

        danBalances = AccountBalances({
            account           : dan,
            assets            : 0,
            shareValue        : 0,
            savingsShareValue : 0,
            claimableAssetsOf : 0
        });

        vaultBalances = AccountBalances({
            account           : address(spPrime),
            assets            : 0,
            shareValue        : depositedAssets - 6,
            savingsShareValue : depositedAssets - 800_000e6 - 2,
            claimableAssetsOf : 0
        });

        _assertVaultState();

        _assertAccountBalances(aliBalances);
        _assertAccountBalances(bobBalances);
        _assertAccountBalances(camBalances);
        _assertAccountBalances(danBalances);
        _assertAccountBalances(vaultBalances);

        for (uint256 i = 0; i < 4; i++) {
            vm.expectRevert(ISparkPrimeVault.InvalidRequestId.selector);
            spPrime.getPendingDepositRequest(i);
        }

        _assertRedeemRequest(0, ali, 100_000e6 - 1);
        _assertRedeemRequest(1, bob, 200_000e6 - 1);
        _assertRedeemRequest(2, cam, 300_000e6 - 1);
        _assertRedeemRequest(3, dan, 400_000e6 - 1);
        _assertRedeemRequest(4, bob, 500_000e6 - 1);
        _assertRedeemRequest(5, cam, 600_000e6 - 1);
        _assertRedeemRequest(6, ali, 700_000e6 - 1);
        _assertRedeemRequest(7, dan, 800_000e6 - 1);
        _assertRedeemRequest(8, cam, 900_000e6 - 1);
        _assertRedeemRequest(9, ali, 1_000_000e6 - 2);
    }

    function test_processPendingRedeems_fallbackRedeemReverts() external {
        vm.mockCallRevert(
            address(spUSDC),
            abi.encodeWithSelector(ISparkVaultLike.redeem.selector, spUSDC.convertToShares(100_000e6) - 1, ali, address(spPrime)),
            ""
        );

        vm.mockCallRevert(
            address(spUSDC),
            abi.encodeWithSelector(ISparkVaultLike.redeem.selector, spUSDC.convertToShares(100_000e6) - 1, address(spPrime), address(spPrime)),
            "redeem-to-vault-reverts"
        );

        vm.expectRevert(bytes("redeem-to-vault-reverts"));
        vm.prank(operator);
        spPrime.processPendingRedeems(type(uint256).max, type(uint256).max);
    }

    function test_processPendingRedeems_skipsDirectRedeemForUnregisteredOwner() external {
        // Set ali to NONE and bob to FROZEN without any mockCallRevert:
        // _redeemSavings must skip direct redeem to owner and credit claimableAssetsOf.
        _setAccountStatus(ali, ISparkPrimeVault.AccountStatus.NONE);
        _setAccountStatus(bob, ISparkPrimeVault.AccountStatus.FROZEN);

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.ClaimableAssetsIncreased(ali, 100_000e6 - 2);

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.Redeem(0, ali, spPrime.convertToShares(100_000e6), spUSDC.convertToShares(100_000e6) - 1, 100_000e6 - 2);

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.ClaimableAssetsIncreased(bob, 200_000e6 - 2);

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.Redeem(1, bob, spPrime.convertToShares(200_000e6), spUSDC.convertToShares(200_000e6) - 1, 200_000e6 - 2);

        _processPendingRedeems(2);

        vaultState.totalAssets            -= 100_000e6 + 200_000e6;
        vaultState.totalClaimable         += 100_000e6 + 200_000e6 - 4;
        vaultState.availableCapacityValue += 100_000e6 + 200_000e6;
        vaultState.availableLiquidAssets  -= 100_000e6 + 200_000e6 - 3;

        vaultState.redeemRequests.pendingShareValue -= 100_000e6 + 200_000e6;
        vaultState.redeemRequests.length            -= 2;
        vaultState.redeemRequests.processedCount    += 2;

        aliBalances.claimableAssetsOf += 100_000e6 - 2;

        bobBalances.claimableAssetsOf += 200_000e6 - 2;

        vaultBalances.assets            += 100_000e6 + 200_000e6 - 4;
        vaultBalances.savingsShareValue -= 100_000e6 + 200_000e6 - 3;
        vaultBalances.shareValue        -= 100_000e6 + 200_000e6;

        _assertVaultState();

        _assertAccountBalances(aliBalances);
        _assertAccountBalances(bobBalances);
        _assertAccountBalances(camBalances);
        _assertAccountBalances(danBalances);
        _assertAccountBalances(vaultBalances);

        vm.expectRevert(ISparkPrimeVault.InvalidRequestId.selector);
        spPrime.getPendingRedeemRequest(0);

        vm.expectRevert(ISparkPrimeVault.InvalidRequestId.selector);
        spPrime.getPendingRedeemRequest(1);
    }

    function _setupMockCallReverts() internal {
        vm.mockCallRevert(
            address(spUSDC),
            abi.encodeWithSelector(ISparkVaultLike.redeem.selector, spUSDC.convertToShares(100_000e6) - 1, ali, address(spPrime)),
            ""
        );

        vm.mockCallRevert(
            address(spUSDC),
            abi.encodeWithSelector(ISparkVaultLike.redeem.selector, spUSDC.convertToShares(400_000e6) - 1, dan, address(spPrime)),
            ""
        );

        vm.mockCallRevert(
            address(spUSDC),
            abi.encodeWithSelector(ISparkVaultLike.redeem.selector, spUSDC.convertToShares(500_000e6) - 1, bob, address(spPrime)),
            ""
        );

        vm.mockCallRevert(
            address(spUSDC),
            abi.encodeWithSelector(ISparkVaultLike.redeem.selector, spUSDC.convertToShares(700_000e6) - 1, ali, address(spPrime)),
            ""
        );

        vm.mockCallRevert(
            address(spUSDC),
            abi.encodeWithSelector(ISparkVaultLike.redeem.selector, spUSDC.convertToShares(800_000e6) - 1, dan, address(spPrime)),
            ""
        );
    }

    function test_processPendingRedeems_infiniteMaxShares_infiniteMaxRequests() external {
        _setupMockCallReverts();

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.ProcessPendingRedeems(operator, type(uint256).max, type(uint256).max);

        // Redeem Request 0

        vm.expectEmit(address(spPrime));
        emit IERC20.Transfer(address(spPrime), address(0), spPrime.convertToShares(100_000e6));

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.ClaimableAssetsIncreased(ali, 100_000e6 - 2);

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.Redeem(0, ali, spPrime.convertToShares(100_000e6), spUSDC.convertToShares(100_000e6) - 1, 100_000e6 - 2);

        // Redeem Request 1

        vm.expectEmit(address(spPrime));
        emit IERC20.Transfer(address(spPrime), address(0), spPrime.convertToShares(200_000e6));

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.Redeem(1, bob, spPrime.convertToShares(200_000e6), spUSDC.convertToShares(200_000e6) - 1, 200_000e6 - 2);

        // Redeem Request 2

        vm.expectEmit(address(spPrime));
        emit IERC20.Transfer(address(spPrime), address(0), spPrime.convertToShares(300_000e6));

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.Redeem(2, cam, spPrime.convertToShares(300_000e6), spUSDC.convertToShares(300_000e6) - 1, 300_000e6 - 2);

        // Redeem Request 3

        vm.expectEmit(address(spPrime));
        emit IERC20.Transfer(address(spPrime), address(0), spPrime.convertToShares(400_000e6));

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.ClaimableAssetsIncreased(dan, 400_000e6 - 2);

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.Redeem(3, dan, spPrime.convertToShares(400_000e6), spUSDC.convertToShares(400_000e6) - 1, 400_000e6 - 2);

        // Redeem Request 4

        vm.expectEmit(address(spPrime));
        emit IERC20.Transfer(address(spPrime), address(0), spPrime.convertToShares(500_000e6));

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.ClaimableAssetsIncreased(bob, 500_000e6 - 2);

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.Redeem(4, bob, spPrime.convertToShares(500_000e6), spUSDC.convertToShares(500_000e6) - 1, 500_000e6 - 2);

        // Redeem Request 5

        vm.expectEmit(address(spPrime));
        emit IERC20.Transfer(address(spPrime), address(0), spPrime.convertToShares(600_000e6));

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.Redeem(5, cam, spPrime.convertToShares(600_000e6), spUSDC.convertToShares(600_000e6) - 1, 600_000e6 - 2);

        // Redeem Request 6

        vm.expectEmit(address(spPrime));
        emit IERC20.Transfer(address(spPrime), address(0), spPrime.convertToShares(700_000e6));

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.ClaimableAssetsIncreased(ali, 700_000e6 - 2);

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.Redeem(6, ali, spPrime.convertToShares(700_000e6), spUSDC.convertToShares(700_000e6) - 1, 700_000e6 - 2);

        // Redeem Request 7

        vm.expectEmit(address(spPrime));
        emit IERC20.Transfer(address(spPrime), address(0), spPrime.convertToShares(800_000e6));

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.ClaimableAssetsIncreased(dan, 800_000e6 - 2);

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.Redeem(7, dan, spPrime.convertToShares(800_000e6), spUSDC.convertToShares(800_000e6) - 1, 800_000e6 - 2);

        // Redeem Request 8

        vm.expectEmit(address(spPrime));
        emit IERC20.Transfer(address(spPrime), address(0), spPrime.convertToShares(900_000e6));

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.Redeem(8, cam, spPrime.convertToShares(900_000e6), spUSDC.convertToShares(900_000e6) - 1, 900_000e6 - 2);

        // Redeem Request 9

        vm.expectEmit(address(spPrime));
        emit IERC20.Transfer(address(spPrime), address(0), spPrime.convertToShares(200_000e6) + 11);  // Only ~200k of the last 1MM deposit

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.Redeem(9, ali, spPrime.convertToShares(200_000e6) + 11, spUSDC.convertToShares(200_000e6) + 10, 200_000e6 + 10);

        vm.prank(operator);
        spPrime.processPendingRedeems(type(uint256).max, type(uint256).max);

        uint256 assetsRedeemed = 5_500_000e6 - 800_000e6;
        uint256 totalClaimable = 100_000e6 + 400_000e6 + 500_000e6 + 700_000e6 + 800_000e6;

        vaultState.totalAssets             = 800_000e6 - 13;
        vaultState.totalClaimable         += totalClaimable - 10;
        vaultState.availableCapacityValue += assetsRedeemed + 7;
        vaultState.availableLiquidAssets   = 2;

        vaultState.redeemRequests.pendingShareValue -= assetsRedeemed + 7;
        vaultState.redeemRequests.length             = 1;
        vaultState.redeemRequests.processedCount     = 9;

        aliBalances.assets            += 200_000e6 + 10;
        aliBalances.claimableAssetsOf += 100_000e6 + 700_000e6 - 4;

        bobBalances.assets          += 200_000e6 - 2;
        bobBalances.claimableAssetsOf += 500_000e6 - 2;

        camBalances.assets += 300_000e6 + 600_000e6 + 900_000e6 - 6;

        danBalances.claimableAssetsOf += 400_000e6 + 800_000e6 - 4;

        vaultBalances.assets            += totalClaimable - 10;
        vaultBalances.shareValue        -= assetsRedeemed + 7;
        vaultBalances.savingsShareValue  = 2;

        _assertVaultState();
        _assertAccountBalances(aliBalances);
        _assertAccountBalances(bobBalances);
        _assertAccountBalances(camBalances);
        _assertAccountBalances(danBalances);
        _assertAccountBalances(vaultBalances);

        for (uint256 i = 0; i < 9; i++) {
            vm.expectRevert(ISparkPrimeVault.InvalidRequestId.selector);
            spPrime.getPendingRedeemRequest(i);
        }

        _assertRedeemRequest(9, ali, 800_000e6 - 13);  // Partial fill
    }

    function test_processPendingRedeems_infiniteMaxShares_limitedMaxRequests() external {
        _setupMockCallReverts();

        uint256 maxRequests = 6;

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.ProcessPendingRedeems(operator, type(uint256).max, maxRequests);

        // Redeem Request 0

        vm.expectEmit(address(spPrime));
        emit IERC20.Transfer(address(spPrime), address(0), spPrime.convertToShares(100_000e6));

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.ClaimableAssetsIncreased(ali, 100_000e6 - 2);

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.Redeem(0, ali, spPrime.convertToShares(100_000e6), spUSDC.convertToShares(100_000e6) - 1, 100_000e6 - 2);

        // Redeem Request 1

        vm.expectEmit(address(spPrime));
        emit IERC20.Transfer(address(spPrime), address(0), spPrime.convertToShares(200_000e6));

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.Redeem(1, bob, spPrime.convertToShares(200_000e6), spUSDC.convertToShares(200_000e6) - 1, 200_000e6 - 2);

        // Redeem Request 2

        vm.expectEmit(address(spPrime));
        emit IERC20.Transfer(address(spPrime), address(0), spPrime.convertToShares(300_000e6));

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.Redeem(2, cam, spPrime.convertToShares(300_000e6), spUSDC.convertToShares(300_000e6) - 1, 300_000e6 - 2);

        // Redeem Request 3

        vm.expectEmit(address(spPrime));
        emit IERC20.Transfer(address(spPrime), address(0), spPrime.convertToShares(400_000e6));

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.ClaimableAssetsIncreased(dan, 400_000e6 - 2);

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.Redeem(3, dan, spPrime.convertToShares(400_000e6), spUSDC.convertToShares(400_000e6) - 1, 400_000e6 - 2);

        // Redeem Request 4

        vm.expectEmit(address(spPrime));
        emit IERC20.Transfer(address(spPrime), address(0), spPrime.convertToShares(500_000e6));

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.ClaimableAssetsIncreased(bob, 500_000e6 - 2);

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.Redeem(4, bob, spPrime.convertToShares(500_000e6), spUSDC.convertToShares(500_000e6) - 1, 500_000e6 - 2);

        // Redeem Request 5

        vm.expectEmit(address(spPrime));
        emit IERC20.Transfer(address(spPrime), address(0), spPrime.convertToShares(600_000e6));

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.Redeem(5, cam, spPrime.convertToShares(600_000e6), spUSDC.convertToShares(600_000e6) - 1, 600_000e6 - 2);

        vm.prank(operator);
        spPrime.processPendingRedeems(type(uint256).max, maxRequests);

        uint256 assetsRedeemed = 100_000e6 + 200_000e6 + 300_000e6 + 400_000e6 + 500_000e6 + 600_000e6;
        uint256 totalClaimable = 100_000e6 + 400_000e6 + 500_000e6;

        vaultState.totalAssets            -= assetsRedeemed - 2;
        vaultState.totalClaimable         += totalClaimable - 6;
        vaultState.availableCapacityValue += assetsRedeemed - 2;
        vaultState.availableLiquidAssets  -= assetsRedeemed - 9;

        vaultState.redeemRequests.pendingShareValue -= assetsRedeemed - 2;
        vaultState.redeemRequests.length             = 4;
        vaultState.redeemRequests.processedCount     = 6;

        aliBalances.claimableAssetsOf += 100_000e6 - 2;

        bobBalances.assets            += 200_000e6 - 2;
        bobBalances.claimableAssetsOf += 500_000e6 - 2;

        camBalances.assets += 300_000e6 + 600_000e6 - 4;

        danBalances.claimableAssetsOf += 400_000e6 - 2;

        vaultBalances.assets            += totalClaimable - 6;
        vaultBalances.shareValue        -= assetsRedeemed - 2;
        vaultBalances.savingsShareValue -= assetsRedeemed - 9;

        _assertVaultState();
        _assertAccountBalances(aliBalances);
        _assertAccountBalances(bobBalances);
        _assertAccountBalances(camBalances);
        _assertAccountBalances(danBalances);
        _assertAccountBalances(vaultBalances);

        for (uint256 i = 0; i < 6; i++) {
            vm.expectRevert(ISparkPrimeVault.InvalidRequestId.selector);
            spPrime.getPendingRedeemRequest(i);
        }

        _assertRedeemRequest(6, ali, 700_000e6 - 1);
        _assertRedeemRequest(7, dan, 800_000e6 - 1);
        _assertRedeemRequest(8, cam, 900_000e6 - 1);
        _assertRedeemRequest(9, ali, 1_000_000e6 - 2);
    }

    function test_processPendingRedeems_limitedMaxShares_infiniteMaxRequests() external {
        _setupMockCallReverts();

        uint256 maxShares = spPrime.convertToShares(2_000_000e6);

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.ProcessPendingRedeems(operator, maxShares, type(uint256).max);

        // Redeem Request 0

        vm.expectEmit(address(spPrime));
        emit IERC20.Transfer(address(spPrime), address(0), spPrime.convertToShares(100_000e6));

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.ClaimableAssetsIncreased(ali, 100_000e6 - 2);

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.Redeem(0, ali, spPrime.convertToShares(100_000e6), spUSDC.convertToShares(100_000e6) - 1, 100_000e6 - 2);

        // Redeem Request 1

        vm.expectEmit(address(spPrime));
        emit IERC20.Transfer(address(spPrime), address(0), spPrime.convertToShares(200_000e6));

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.Redeem(1, bob, spPrime.convertToShares(200_000e6), spUSDC.convertToShares(200_000e6) - 1, 200_000e6 - 2);

        // Redeem Request 2

        vm.expectEmit(address(spPrime));
        emit IERC20.Transfer(address(spPrime), address(0), spPrime.convertToShares(300_000e6));

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.Redeem(2, cam, spPrime.convertToShares(300_000e6), spUSDC.convertToShares(300_000e6) - 1, 300_000e6 - 2);

        // Redeem Request 3

        vm.expectEmit(address(spPrime));
        emit IERC20.Transfer(address(spPrime), address(0), spPrime.convertToShares(400_000e6));

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.ClaimableAssetsIncreased(dan, 400_000e6 - 2);

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.Redeem(3, dan, spPrime.convertToShares(400_000e6), spUSDC.convertToShares(400_000e6) - 1, 400_000e6 - 2);

        // Redeem Request 4

        vm.expectEmit(address(spPrime));
        emit IERC20.Transfer(address(spPrime), address(0), spPrime.convertToShares(500_000e6));

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.ClaimableAssetsIncreased(bob, 500_000e6 - 2);

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.Redeem(4, bob, spPrime.convertToShares(500_000e6), spUSDC.convertToShares(500_000e6) - 1, 500_000e6 - 2);

        // Redeem Request 5

        vm.expectEmit(address(spPrime));
        emit IERC20.Transfer(address(spPrime), address(0), spPrime.convertToShares(500_000e6) + 1);

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.Redeem(5, cam, spPrime.convertToShares(500_000e6) + 1, spUSDC.convertToShares(500_000e6), 500_000e6 - 1);

        vm.prank(operator);
        spPrime.processPendingRedeems(maxShares, type(uint256).max);

        uint256 assetsRedeemed = 2_000_000e6;
        uint256 totalClaimable = 100_000e6 + 400_000e6 + 500_000e6;

        vaultState.totalAssets            -= assetsRedeemed - 1;
        vaultState.totalClaimable         += totalClaimable - 6;
        vaultState.availableCapacityValue += assetsRedeemed - 1;
        vaultState.availableLiquidAssets  -= assetsRedeemed - 8;

        vaultState.redeemRequests.pendingShareValue -= assetsRedeemed - 1;
        vaultState.redeemRequests.length             = 5;
        vaultState.redeemRequests.processedCount     = 5;

        aliBalances.claimableAssetsOf += 100_000e6 - 2;

        bobBalances.assets            += 200_000e6 - 2;
        bobBalances.claimableAssetsOf += 500_000e6 - 2;

        camBalances.assets += 300_000e6 + 500_000e6 - 3;

        danBalances.claimableAssetsOf += 400_000e6 - 2;

        vaultBalances.assets            += totalClaimable - 6;
        vaultBalances.shareValue        -= assetsRedeemed - 1;
        vaultBalances.savingsShareValue -= assetsRedeemed - 8;

        _assertVaultState();
        _assertAccountBalances(aliBalances);
        _assertAccountBalances(bobBalances);
        _assertAccountBalances(camBalances);
        _assertAccountBalances(danBalances);
        _assertAccountBalances(vaultBalances);

        for (uint256 i = 0; i < 5; i++) {
            vm.expectRevert(ISparkPrimeVault.InvalidRequestId.selector);
            spPrime.getPendingRedeemRequest(i);
        }

        _assertRedeemRequest(5, cam, 100_000e6 - 2);  // 500k out of 600k redeemed
        _assertRedeemRequest(6, ali, 700_000e6 - 1);
        _assertRedeemRequest(7, dan, 800_000e6 - 1);
        _assertRedeemRequest(8, cam, 900_000e6 - 1);
        _assertRedeemRequest(9, ali, 1_000_000e6 - 2);
    }

    function test_processPendingRedeems_multipleCalls() external {
        _setupMockCallReverts();

        uint256 maxShares = spPrime.convertToShares(2_000_000e6);

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.ProcessPendingRedeems(operator, maxShares, type(uint256).max);

        // Redeem Request 0

        vm.expectEmit(address(spPrime));
        emit IERC20.Transfer(address(spPrime), address(0), spPrime.convertToShares(100_000e6));

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.ClaimableAssetsIncreased(ali, 100_000e6 - 2);

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.Redeem(0, ali, spPrime.convertToShares(100_000e6), spUSDC.convertToShares(100_000e6) - 1, 100_000e6 - 2);

        // Redeem Request 1

        vm.expectEmit(address(spPrime));
        emit IERC20.Transfer(address(spPrime), address(0), spPrime.convertToShares(200_000e6));

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.Redeem(1, bob, spPrime.convertToShares(200_000e6), spUSDC.convertToShares(200_000e6) - 1, 200_000e6 - 2);

        // Redeem Request 2

        vm.expectEmit(address(spPrime));
        emit IERC20.Transfer(address(spPrime), address(0), spPrime.convertToShares(300_000e6));

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.Redeem(2, cam, spPrime.convertToShares(300_000e6), spUSDC.convertToShares(300_000e6) - 1, 300_000e6 - 2);

        // Redeem Request 3

        vm.expectEmit(address(spPrime));
        emit IERC20.Transfer(address(spPrime), address(0), spPrime.convertToShares(400_000e6));

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.ClaimableAssetsIncreased(dan, 400_000e6 - 2);

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.Redeem(3, dan, spPrime.convertToShares(400_000e6), spUSDC.convertToShares(400_000e6) - 1, 400_000e6 - 2);

        // Redeem Request 4

        vm.expectEmit(address(spPrime));
        emit IERC20.Transfer(address(spPrime), address(0), spPrime.convertToShares(500_000e6));

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.ClaimableAssetsIncreased(bob, 500_000e6 - 2);

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.Redeem(4, bob, spPrime.convertToShares(500_000e6), spUSDC.convertToShares(500_000e6) - 1, 500_000e6 - 2);

        // Redeem Request 5 (Partial)

        vm.expectEmit(address(spPrime));
        emit IERC20.Transfer(address(spPrime), address(0), spPrime.convertToShares(500_000e6) + 1);

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.Redeem(5, cam, spPrime.convertToShares(500_000e6) + 1, spUSDC.convertToShares(500_000e6), 500_000e6 - 1);  // Only 500k of the 600k is processed

        vm.prank(operator);
        spPrime.processPendingRedeems(maxShares, type(uint256).max);

        uint256 assetsRedeemed = 100_000e6 + 200_000e6 + 300_000e6 + 400_000e6 + 500_000e6 + 500_000e6;  // Only 500k of the last request is processed
        uint256 totalClaimable = 100_000e6 + 400_000e6 + 500_000e6;

        vaultState.totalAssets            -= assetsRedeemed - 1;
        vaultState.totalClaimable         += totalClaimable - 6;
        vaultState.availableCapacityValue += assetsRedeemed - 1;
        vaultState.availableLiquidAssets  -= assetsRedeemed - 8;

        vaultState.redeemRequests.pendingShareValue -= assetsRedeemed - 1;
        vaultState.redeemRequests.length             = 5;
        vaultState.redeemRequests.processedCount     = 5;

        aliBalances.claimableAssetsOf += 100_000e6 - 2;

        bobBalances.assets            += 200_000e6 - 2;
        bobBalances.claimableAssetsOf += 500_000e6 - 2;

        camBalances.assets += 300_000e6 + 500_000e6 - 3;

        danBalances.claimableAssetsOf += 400_000e6 - 2;

        vaultBalances.assets            += totalClaimable - 6;
        vaultBalances.shareValue        -= assetsRedeemed - 1;
        vaultBalances.savingsShareValue -= assetsRedeemed - 8;

        _assertVaultState();
        _assertAccountBalances(aliBalances);
        _assertAccountBalances(bobBalances);
        _assertAccountBalances(camBalances);
        _assertAccountBalances(danBalances);
        _assertAccountBalances(vaultBalances);

        for (uint256 i = 0; i < 5; i++) {
            vm.expectRevert(ISparkPrimeVault.InvalidRequestId.selector);
            spPrime.getPendingRedeemRequest(i);
        }

        _assertRedeemRequest(5, cam, 100_000e6 - 2);  // Partial fill
        _assertRedeemRequest(6, ali, 700_000e6 - 1);
        _assertRedeemRequest(7, dan, 800_000e6 - 1);
        _assertRedeemRequest(8, cam, 900_000e6 - 1);
        _assertRedeemRequest(9, ali, 1_000_000e6 - 2);

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.ProcessPendingRedeems(operator, type(uint256).max, type(uint256).max);

        // Redeem Request 5 (Remainder)

        vm.expectEmit(address(spPrime));
        emit IERC20.Transfer(address(spPrime), address(0), spPrime.convertToShares(100_000e6) - 1);

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.Redeem(5, cam, spPrime.convertToShares(100_000e6) - 1, spUSDC.convertToShares(100_000e6) - 2, 100_000e6 - 3);

        // Redeem Request 6

        vm.expectEmit(address(spPrime));
        emit IERC20.Transfer(address(spPrime), address(0), spPrime.convertToShares(700_000e6));

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.ClaimableAssetsIncreased(ali, 700_000e6 - 2);

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.Redeem(6, ali, spPrime.convertToShares(700_000e6), spUSDC.convertToShares(700_000e6) - 1, 700_000e6 - 2);

        // Redeem Request 7

        vm.expectEmit(address(spPrime));
        emit IERC20.Transfer(address(spPrime), address(0), spPrime.convertToShares(800_000e6));

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.ClaimableAssetsIncreased(dan, 800_000e6 - 2);

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.Redeem(7, dan, spPrime.convertToShares(800_000e6), spUSDC.convertToShares(800_000e6) - 1, 800_000e6 - 2);

        // Redeem Request 8

        vm.expectEmit(address(spPrime));
        emit IERC20.Transfer(address(spPrime), address(0), spPrime.convertToShares(900_000e6));

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.Redeem(8, cam, spPrime.convertToShares(900_000e6), spUSDC.convertToShares(900_000e6) - 1, 900_000e6 - 2);

        // Redeem Request 9 (Partial)

        vm.expectEmit(address(spPrime));
        emit IERC20.Transfer(address(spPrime), address(0), spPrime.convertToShares(200_000e6) + 13);  // Only ~200k of the last 1MM deposit

        vm.expectEmit(address(spPrime));
        emit ISparkPrimeVault.Redeem(9, ali, spPrime.convertToShares(200_000e6) + 13, spUSDC.convertToShares(200_000e6) + 12, 200_000e6 + 12);

        vm.prank(operator);
        spPrime.processPendingRedeems(type(uint256).max, type(uint256).max);

        assetsRedeemed = 100_000e6 + 700_000e6 + 800_000e6 + 900_000e6 + 200_000e6;  // Remaining ~100k of request 5, then only ~200k of the last 1MM deposit
        totalClaimable = 700_000e6 + 800_000e6;

        vaultState.totalAssets             = 800_000e6 - 15;
        vaultState.totalClaimable         += totalClaimable - 4;
        vaultState.availableCapacityValue += assetsRedeemed + 10;
        vaultState.availableLiquidAssets   = 2;

        vaultState.redeemRequests.pendingShareValue -= assetsRedeemed + 10;
        vaultState.redeemRequests.length             = 1;
        vaultState.redeemRequests.processedCount     = 9;

        aliBalances.assets            += 200_000e6 + 12;
        aliBalances.claimableAssetsOf += 700_000e6 - 2;

        camBalances.assets += 100_000e6 + 900_000e6 - 5;

        danBalances.claimableAssetsOf += 800_000e6 - 2;

        vaultBalances.assets            += totalClaimable - 4;
        vaultBalances.shareValue        -= assetsRedeemed + 10;
        vaultBalances.savingsShareValue  = 2;

        _assertVaultState();
        _assertAccountBalances(aliBalances);
        _assertAccountBalances(bobBalances);
        _assertAccountBalances(camBalances);
        _assertAccountBalances(danBalances);
        _assertAccountBalances(vaultBalances);

        for (uint256 i = 0; i < 9; i++) {
            vm.expectRevert(ISparkPrimeVault.InvalidRequestId.selector);
            spPrime.getPendingRedeemRequest(i);
        }

        _assertRedeemRequest(9, ali, 800_000e6 - 15);  // Partial fill
    }

    function _getMaxRedeemableAmount(uint256 requestAmount, uint256 maxShares, uint256 sharesRedeemed)
        internal view returns (uint256 shares, uint256 assets, bool isPartial)
    {
        uint256 requestShares = spPrime.convertToShares(requestAmount);

        shares    = sharesRedeemed + requestShares > maxShares ? maxShares - sharesRedeemed : requestShares;
        isPartial = shares < requestShares;

        // USDC received by the recipient: savings shares are rounded down in the vault's favour.
        assets = spUSDC.convertToAssets(spUSDC.convertToShares(spPrime.convertToAssets(shares)));
    }

    function _mockRedeemRevert(uint256 shares, address recipient) internal {
        uint256 savingsShares = spUSDC.convertToShares(spPrime.convertToAssets(shares));

        vm.mockCallRevert(
            address(spUSDC),
            abi.encodeWithSelector(ISparkVaultLike.redeem.selector, savingsShares, recipient, address(spPrime)),
            ""
        );
    }

    function testFuzz_processPendingRedeems(uint256 maxShareValue, uint256 maxRequests) external {
        maxShareValue = _bound(maxShareValue, 0, 2 * vaultState.redeemRequests.pendingShareValue);
        maxRequests   = _bound(maxRequests,   0, 2 * vaultState.redeemRequests.length);

        uint256 maxShares = spPrime.convertToShares(maxShareValue);

        uint256 sharesRedeemed;  // spPrime shares burned
        uint256 assetsRedeemed;  // USDC received by recipients (directly or as claimable)
        uint256 totalClaimable;

        for (uint256 i = 0; i < maxRequests; ++i) {
            if (i == 0) {
                ( uint256 shares, uint256 assets, bool isPartial ) = _getMaxRedeemableAmount(100_000e6, maxShares, sharesRedeemed);

                _mockRedeemRevert(shares, ali);

                aliBalances.claimableAssetsOf += assets;
                totalClaimable                += assets;
                sharesRedeemed                += shares;
                assetsRedeemed                += assets;

                if (isPartial) break;
            }

            if (i == 1) {
                ( uint256 shares, uint256 assets, bool isPartial ) = _getMaxRedeemableAmount(200_000e6, maxShares, sharesRedeemed);

                bobBalances.assets += assets;
                sharesRedeemed     += shares;
                assetsRedeemed     += assets;

                if (isPartial) break;
            }

            if (i == 2) {
                ( uint256 shares, uint256 assets, bool isPartial ) = _getMaxRedeemableAmount(300_000e6, maxShares, sharesRedeemed);

                camBalances.assets += assets;
                sharesRedeemed     += shares;
                assetsRedeemed     += assets;

                if (isPartial) break;
            }

            if (i == 3) {
                ( uint256 shares, uint256 assets, bool isPartial ) = _getMaxRedeemableAmount(400_000e6, maxShares, sharesRedeemed);

                _mockRedeemRevert(shares, dan);

                danBalances.claimableAssetsOf += assets;
                totalClaimable                += assets;
                sharesRedeemed                += shares;
                assetsRedeemed                += assets;

                if (isPartial) break;
            }

            if (i == 4) {
                ( uint256 shares, uint256 assets, bool isPartial ) = _getMaxRedeemableAmount(500_000e6, maxShares, sharesRedeemed);

                _mockRedeemRevert(shares, bob);

                bobBalances.claimableAssetsOf += assets;
                totalClaimable                += assets;
                sharesRedeemed                += shares;
                assetsRedeemed                += assets;

                if (isPartial) break;
            }

            if (i == 5) {
                ( uint256 shares, uint256 assets, bool isPartial ) = _getMaxRedeemableAmount(600_000e6, maxShares, sharesRedeemed);

                camBalances.assets += assets;
                sharesRedeemed     += shares;
                assetsRedeemed     += assets;

                if (isPartial) break;
            }

            if (i == 6) {
                ( uint256 shares, uint256 assets, bool isPartial ) = _getMaxRedeemableAmount(700_000e6, maxShares, sharesRedeemed);

                _mockRedeemRevert(shares, ali);

                aliBalances.claimableAssetsOf += assets;
                totalClaimable                += assets;
                sharesRedeemed                += shares;
                assetsRedeemed                += assets;

                if (isPartial) break;
            }

            if (i == 7) {
                ( uint256 shares, uint256 assets, bool isPartial ) = _getMaxRedeemableAmount(800_000e6, maxShares, sharesRedeemed);

                _mockRedeemRevert(shares, dan);

                danBalances.claimableAssetsOf += assets;
                totalClaimable                += assets;
                sharesRedeemed                += shares;
                assetsRedeemed                += assets;

                if (isPartial) break;
            }

            if (i == 8) {
                ( uint256 shares, uint256 assets, bool isPartial ) = _getMaxRedeemableAmount(900_000e6, maxShares, sharesRedeemed);

                camBalances.assets += assets;
                sharesRedeemed     += shares;
                assetsRedeemed     += assets;

                if (isPartial) break;
            }
            if (i == 9) {
                // Only the last request can run into the vault's liquid assets (800k was taken in
                // `setUp`), so it can never be entirely fulfilled.
                uint256 liquidShares = sharesRedeemed + spPrime.convertToShares(vaultState.availableLiquidAssets - assetsRedeemed);
                uint256 fillable     = maxShares < liquidShares ? maxShares : liquidShares;

                ( uint256 shares, uint256 assets, ) = _getMaxRedeemableAmount(1_000_000e6, fillable, sharesRedeemed);

                aliBalances.assets += assets;
                sharesRedeemed     += shares;
                assetsRedeemed     += assets;

                break;
            }

            --vaultState.redeemRequests.length;
            ++vaultState.redeemRequests.processedCount;

            if (vaultState.redeemRequests.length == 0) break;
        }

        uint256 shareValueRedeemed = spPrime.convertToAssets(sharesRedeemed);

        vaultState.totalAssets                      -= shareValueRedeemed;
        vaultState.totalClaimable                   += totalClaimable;
        vaultState.availableCapacityValue           += shareValueRedeemed;
        vaultState.availableLiquidAssets            -= assetsRedeemed;
        vaultState.redeemRequests.pendingShareValue -= shareValueRedeemed;

        vaultBalances.assets            += totalClaimable;
        vaultBalances.shareValue        -= shareValueRedeemed;
        vaultBalances.savingsShareValue -= assetsRedeemed;

        vm.prank(operator);
        spPrime.processPendingRedeems(maxShares, maxRequests);

        _assertVaultState(10);
        _assertAccountBalances(aliBalances,   10);
        _assertAccountBalances(bobBalances,   10);
        _assertAccountBalances(camBalances,   10);
        _assertAccountBalances(danBalances,   10);
        _assertAccountBalances(vaultBalances, 10);
    }

}
