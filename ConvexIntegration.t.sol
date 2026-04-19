// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "forge-std/Test.sol";
import "../contracts/ConvexAdapter.sol";

/**
 * @title ConvexIntegrationTest
 * @notice Comprehensive test suite for ConvexAdapter contract
 * @dev Uses Foundry fork testing with mainnet state
 */
contract ConvexIntegrationTest is Test {
    // ========================================================================
    // Test Constants - Mainnet Addresses (Ethereum)
    // ========================================================================

    // Curve 3pool LP Token
    address private constant CURVE_3POOL_LP = 0x6c3F90f043a72FA612cbac8115EE7e52BDe6E490;

    // Convex Booster
    address private constant CONVEX_BOOSTER = 0xF403C135812408BFbE8713b5A23a04b3D48AAE31;

    // Convex 3pool Rewards
    address private constant CONVEX_3POOL_REWARDS = 0x689440f2Ff927E1f24c72F1087E1FAF471eCeC13;

    // CRV Token
    address private constant CRV_TOKEN = 0xD533a949740bb3306d119CC777fa900bA034cd52;

    // CVX Token
    address private constant CVX_TOKEN = 0x4e3FBD56CD56c3e72c1403e103b45Db9da5B9D2B;

    // USDC (for testing)
    address private constant USDC = 0xA0b86991c6218b36c1d19D4a2e9Eb0cE3606eB48;

    // Test user addresses
    address private constant USER1 = 0x742d35Cc6634C0532925a3b844Bc9e7595f0bEb1;
    address private constant USER2 = 0x8E215d06EA7eC1fDB4Fc5fD21768F4b34E953AFE;

    // ========================================================================
    // State Variables
    // ========================================================================

    ConvexAdapter public adapter;
    IERC20 private curveLP;
    IERC20 private crv;
    IERC20 private cvx;

    uint256 private constant POOL_ID = 3;
    uint256 private constant INITIAL_BALANCE = 10_000 * 1e18; // 10,000 tokens

    // ========================================================================
    // Setup
    // ========================================================================

    function setUp() public {
        // Fork from mainnet at a specific block
        vm.createSelectFork("https://eth-mainnet.g.alchemy.com/v2/YOUR_API_KEY", 18_000_000);

        // Deploy the adapter contract
        adapter = new ConvexAdapter(
            CURVE_3POOL_LP,
            CONVEX_BOOSTER,
            CONVEX_3POOL_REWARDS,
            CRV_TOKEN,
            CVX_TOKEN,
            POOL_ID
        );

        // Initialize token interfaces
        curveLP = IERC20(CURVE_3POOL_LP);
        crv = IERC20(CRV_TOKEN);
        cvx = IERC20(CVX_TOKEN);

        // Fund test users with LP tokens
        deal(CURVE_3POOL_LP, USER1, INITIAL_BALANCE);
        deal(CURVE_3POOL_LP, USER2, INITIAL_BALANCE);

        // Fund contract with some CRV and CVX for reward testing
        deal(CRV_TOKEN, address(adapter), INITIAL_BALANCE);
        deal(CVX_TOKEN, address(adapter), INITIAL_BALANCE);
    }

    // ========================================================================
    // Test: Deployment
    // ========================================================================

    function test_Deployment() public view {
        assertEq(address(adapter.curveLPToken()), CURVE_3POOL_LP, "LP token mismatch");
        assertEq(address(adapter.convexBooster()), CONVEX_BOOSTER, "Booster mismatch");
        assertEq(address(adapter.crvToken()), CRV_TOKEN, "CRV token mismatch");
        assertEq(address(adapter.cvxToken()), CVX_TOKEN, "CVX token mismatch");
        assertEq(adapter.poolId(), POOL_ID, "Pool ID mismatch");
        assertEq(adapter.maxSlippageBps(), 100, "Default slippage incorrect");
    }

    // ========================================================================
    // Test: Deposit Functionality
    // ========================================================================

    function test_Deposit() public {
        uint256 depositAmount = 1000 * 1e18; // 1000 LP tokens

        vm.startPrank(USER1);
        curveLP.approve(address(adapter), depositAmount);

        uint256 shares = adapter.deposit(depositAmount, true);

        vm.stopPrank();

        assertEq(shares, depositAmount, "Shares should equal deposit");
        assertEq(adapter.userDeposits(USER1), depositAmount, "User deposit not tracked");
        assertEq(adapter.totalDeposits(), depositAmount, "Total deposits not tracked");

        // Verify event emission
        vm.expectEmit(true, false, false, true);
        emit ConvexAdapter.Deposited(USER1, depositAmount, POOL_ID, block.timestamp);
    }

    function test_Deposit_ZeroAmount_Reverts() public {
        vm.prank(USER1);
        curveLP.approve(address(adapter), 0);

        vm.expectRevert("Amount must be positive");
        adapter.deposit(0, true);
    }

    function test_Deposit_MultipleUsers() public {
        uint256 user1Deposit = 1000 * 1e18;
        uint256 user2Deposit = 2000 * 1e18;

        vm.prank(USER1);
        curveLP.approve(address(adapter), user1Deposit);
        adapter.deposit(user1Deposit, true);

        vm.prank(USER2);
        curveLP.approve(address(adapter), user2Deposit);
        adapter.deposit(user2Deposit, true);

        assertEq(adapter.userDeposits(USER1), user1Deposit, "User1 deposit incorrect");
        assertEq(adapter.userDeposits(USER2), user2Deposit, "User2 deposit incorrect");
        assertEq(adapter.totalDeposits(), user1Deposit + user2Deposit, "Total deposits incorrect");
    }

    // ========================================================================
    // Test: Withdraw Functionality
    // ========================================================================

    function test_Withdraw() public {
        uint256 depositAmount = 1000 * 1e18;
        uint256 withdrawAmount = 500 * 1e18;

        vm.prank(USER1);
        curveLP.approve(address(adapter), depositAmount);
        adapter.deposit(depositAmount, true);

        vm.prank(USER1);
        adapter.withdraw(withdrawAmount, false);

        assertEq(adapter.userDeposits(USER1), depositAmount - withdrawAmount, "User deposit not updated");
        assertEq(adapter.totalDeposits(), depositAmount - withdrawAmount, "Total deposits not updated");
    }

    function test_Withdraw_InsufficientBalance_Reverts() public {
        uint256 depositAmount = 1000 * 1e18;

        vm.prank(USER1);
        curveLP.approve(address(adapter), depositAmount);
        adapter.deposit(depositAmount, true);

        vm.prank(USER1);
        vm.expectRevert("Insufficient balance");
        adapter.withdraw(depositAmount + 1, false);
    }

    function test_Withdraw_WithClaimRewards() public {
        uint256 depositAmount = 1000 * 1e18;

        vm.prank(USER1);
        curveLP.approve(address(adapter), depositAmount);
        adapter.deposit(depositAmount, true);

        // Simulate some pending rewards
        vm.prank(USER1);
        adapter.compoundRewards();

        vm.prank(USER1);
        adapter.withdraw(depositAmount, true);

        assertEq(adapter.userDeposits(USER1), 0, "User deposit should be zero");
    }

    function test_Withdraw_PartialWithProRataRewards() public {
        uint256 depositAmount = 1000 * 1e18;
        uint256 withdrawAmount = 400 * 1e18; // Withdraw 40% of deposit
        uint256 remainingAmount = 600 * 1e18;

        vm.prank(USER1);
        curveLP.approve(address(adapter), depositAmount);
        adapter.deposit(depositAmount, true);

        // Fast forward time to accumulate rewards
        vm.warp(block.timestamp + 10 days);

        // Calculate expected pending rewards before withdrawal
        (uint256 crvPendingBefore, uint256 cvxPendingBefore) = 
            adapter.calculatePendingRewards(USER1);

        // Withdraw partial amount with reward claim
        vm.prank(USER1);
        adapter.withdraw(withdrawAmount, true);

        // Verify deposit balance updated correctly
        assertEq(
            adapter.userDeposits(USER1), 
            remainingAmount, 
            "User deposit should reflect partial withdrawal"
        );

        // Verify pro-rata reward settlement: remaining rewards should be 60% of original
        (uint256 crvPendingAfter, uint256 cvxPendingAfter) = 
            adapter.getPendingRewards(USER1);
        
        uint256 expectedRemainingCrv = (crvPendingBefore * remainingAmount) / depositAmount;
        uint256 expectedRemainingCvx = (cvxPendingBefore * remainingAmount) / depositAmount;

        // Allow small rounding error (1 wei tolerance)
        assertApproxEqAbs(
            crvPendingAfter, 
            expectedRemainingCrv, 
            1, 
            "CRV pending rewards should be proportional to remaining balance"
        );
        assertApproxEqAbs(
            cvxPendingAfter, 
            expectedRemainingCvx, 
            1, 
            "CVX pending rewards should be proportional to remaining balance"
        );

        // Verify user received proportional rewards
        uint256 crvClaimed = crvPendingBefore - crvPendingAfter;
        uint256 cvxClaimed = cvxPendingBefore - cvxPendingAfter;
        
        uint256 expectedClaimedCrv = (crvPendingBefore * withdrawAmount) / depositAmount;
        uint256 expectedClaimedCvx = (cvxPendingBefore * withdrawAmount) / depositAmount;

        assertApproxEqAbs(
            crvClaimed, 
            expectedClaimedCrv, 
            1, 
            "CRV claimed should be proportional to withdrawn amount"
        );
        assertApproxEqAbs(
            cvxClaimed, 
            expectedClaimedCvx, 
            1, 
            "CVX claimed should be proportional to withdrawn amount"
        );
    }

    function test_Withdraw_PartialNoClaimRewards() public {
        uint256 depositAmount = 1000 * 1e18;
        uint256 withdrawAmount = 300 * 1e18;
        uint256 remainingAmount = 700 * 1e18;

        vm.prank(USER1);
        curveLP.approve(address(adapter), depositAmount);
        adapter.deposit(depositAmount, true);

        // Fast forward time to accumulate rewards
        vm.warp(block.timestamp + 5 days);

        // Withdraw partial amount WITHOUT claiming rewards
        vm.prank(USER1);
        adapter.withdraw(withdrawAmount, false);

        // Verify deposit balance updated correctly
        assertEq(
            adapter.userDeposits(USER1), 
            remainingAmount, 
            "User deposit should reflect partial withdrawal"
        );

        // Verify all rewards remain pending (no claim)
        (uint256 crvPending, uint256 cvxPending) = 
            adapter.getPendingRewards(USER1);
        
        // Rewards should still be accumulated (not claimed)
        assertGt(crvPending, 0, "CRV rewards should remain pending");
        assertGt(cvxPending, 0, "CVX rewards should remain pending");
    }

    // ========================================================================
    // Test: Rewards Functionality
    // ========================================================================

    function test_ClaimRewards() public {
        uint256 depositAmount = 1000 * 1e18;

        vm.prank(USER1);
        curveLP.approve(address(adapter), depositAmount);
        adapter.deposit(depositAmount, true);

        // Fast forward time to accumulate rewards
        vm.warp(block.timestamp + 1 days);

        vm.prank(USER1);
        adapter.claimRewards();

        // Verify rewards were claimed (simplified check)
        (uint256 crvPending, uint256 cvxPending) = adapter.getPendingRewards(USER1);
        assertEq(crvPending, 0, "CRV pending should be zero after claim");
        assertEq(cvxPending, 0, "CVX pending should be zero after claim");
    }

    function test_GetPendingRewards() public view {
        (uint256 crvPending, uint256 cvxPending) = adapter.getPendingRewards(USER1);
        assertEq(crvPending, 0, "Initial CRV pending should be zero");
        assertEq(cvxPending, 0, "Initial CVX pending should be zero");
    }

    function test_CompoundRewards() public {
        uint256 depositAmount = 1000 * 1e18;

        vm.prank(USER1);
        curveLP.approve(address(adapter), depositAmount);
        adapter.deposit(depositAmount, true);

        // Fast forward time
        vm.warp(block.timestamp + 1 days);

        vm.prank(USER1);
        adapter.compoundRewards();

        // Verify rewards were compounded
        (uint256 crvPending, uint256 cvxPending) = adapter.getPendingRewards(USER1);
        assertEq(crvPending, 0, "CRV should be reset after compound");
        assertEq(cvxPending, 0, "CVX should be reset after compound");
    }

    // ========================================================================
    // Test: Slippage Protection
    // ========================================================================

    function test_SlippageProtection() public {
        uint256 depositAmount = 1000 * 1e18;

        vm.prank(USER1);
        curveLP.approve(address(adapter), depositAmount);

        // Set very low slippage tolerance
        adapter.setMaxSlippage(10); // 0.1%

        vm.prank(USER1);
        adapter.deposit(depositAmount, true);

        // Should succeed with acceptable slippage
        assertEq(adapter.userDeposits(USER1), depositAmount, "Deposit should succeed");
    }

    function test_SlippageTooHigh_Reverts() public {
        uint256 depositAmount = 1000 * 1e18;

        vm.prank(USER1);
        curveLP.approve(address(adapter), depositAmount);

        // Set extremely low slippage tolerance
        adapter.setMaxSlippage(1); // 0.01%

        vm.prank(USER1);
        vm.expectRevert("Slippage too high");
        adapter.deposit(depositAmount, true);
    }

    // ========================================================================
    // Test: View Functions
    // ========================================================================

    function test_BalanceOf() public {
        uint256 depositAmount = 1000 * 1e18;

        vm.prank(USER1);
        curveLP.approve(address(adapter), depositAmount);
        adapter.deposit(depositAmount, true);

        assertEq(adapter.balanceOf(USER1), depositAmount, "Balance should match deposit");
    }

    function test_CalculatePendingRewards() public {
        uint256 depositAmount = 1000 * 1e18;

        vm.prank(USER1);
        curveLP.approve(address(adapter), depositAmount);
        adapter.deposit(depositAmount, true);

        // Fast forward time
        vm.warp(block.timestamp + 1 days);

        (uint256 crvPending, uint256 cvxPending) = adapter.calculatePendingRewards(USER1);

        assertGt(crvPending, 0, "CRV rewards should accumulate");
        assertGt(cvxPending, 0, "CVX rewards should accumulate");
    }

    // ========================================================================
    // Test: Owner Functions
    // ========================================================================

    function test_SetMaxSlippage() public {
        uint256 newSlippage = 200; // 2%

        vm.prank(owner());
        adapter.setMaxSlippage(newSlippage);

        assertEq(adapter.maxSlippageBps(), newSlippage, "Slippage not updated");
    }

    function test_SetMaxSlippage_TooHigh_Reverts() public {
        vm.prank(owner());
        vm.expectRevert("Slippage too high");
        adapter.setMaxSlippage(600); // 6% - exceeds max
    }

    function test_EmergencyWithdraw() public {
        uint256 depositAmount = 1000 * 1e18;

        vm.prank(USER1);
        curveLP.approve(address(adapter), depositAmount);
        adapter.deposit(depositAmount, true);

        vm.prank(owner());
        adapter.emergencyWithdraw(depositAmount);

        assertEq(adapter.totalDeposits(), 0, "Total deposits should be zero");
    }

    function test_EmergencyWithdraw_NotOwner_Reverts() public {
        vm.prank(USER1);
        vm.expectRevert();
        adapter.emergencyWithdraw(1000 * 1e18);
    }

    // ========================================================================
    // Test: Edge Cases
    // ========================================================================

    function test_ZeroDeposit() public {
        vm.prank(USER1);
        curveLP.approve(address(adapter), 0);

        vm.expectRevert("Amount must be positive");
        adapter.deposit(0, true);
    }

    function test_MultipleDepositsAndWithdrawals() public {
        uint256 deposit1 = 1000 * 1e18;
        uint256 deposit2 = 500 * 1e18;
        uint256 withdraw1 = 300 * 1e18;

        vm.prank(USER1);
        curveLP.approve(address(adapter), deposit1 + deposit2);

        adapter.deposit(deposit1, true);
        adapter.deposit(deposit2, true);

        vm.prank(USER1);
        adapter.withdraw(withdraw1, false);

        assertEq(
            adapter.userDeposits(USER1),
            deposit1 + deposit2 - withdraw1,
            "Balance calculation incorrect"
        );
    }

    // ========================================================================
    // Test: Gas Optimization
    // ========================================================================

    function test_Gas_Deposit() public {
        uint256 depositAmount = 1000 * 1e18;

        vm.prank(USER1);
        curveLP.approve(address(adapter), depositAmount);

        uint256 gasBefore = gasleft();
        adapter.deposit(depositAmount, true);
        uint256 gasUsed = gasBefore - gasleft();

        console.log("Gas used for deposit:", gasUsed);
        assertLt(gasUsed, 200_000, "Deposit should be gas efficient");
    }

    function test_Gas_Withdraw() public {
        uint256 depositAmount = 1000 * 1e18;
        uint256 withdrawAmount = 500 * 1e18;

        vm.prank(USER1);
        curveLP.approve(address(adapter), depositAmount);
        adapter.deposit(depositAmount, true);

        vm.prank(USER1);
        uint256 gasBefore = gasleft();
        adapter.withdraw(withdrawAmount, false);
        uint256 gasUsed = gasBefore - gasleft();

        console.log("Gas used for withdraw:", gasUsed);
        assertLt(gasUsed, 150_000, "Withdraw should be gas efficient");
    }

    function test_Gas_ClaimRewards() public {
        uint256 depositAmount = 1000 * 1e18;

        vm.prank(USER1);
        curveLP.approve(address(adapter), depositAmount);
        adapter.deposit(depositAmount, true);

        vm.warp(block.timestamp + 1 days);

        vm.prank(USER1);
        uint256 gasBefore = gasleft();
        adapter.claimRewards();
        uint256 gasUsed = gasBefore - gasleft();

        console.log("Gas used for claimRewards:", gasUsed);
        assertLt(gasUsed, 100_000, "Claim rewards should be gas efficient");
    }
}
