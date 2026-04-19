// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "@openzeppelin/contracts/token/ERC20/extensions/ERC4626.sol";
import "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import "@openzeppelin/contracts/security/ReentrancyGuard.sol";

/**
 * @title ConvexERC4626Adapter
 * @notice ERC-4626 兼容的 Convex Finance 适配器合约
 * @dev 将 Curve LP 代币化为 ERC-4626 份额，支持标准存款/取款接口
 *      保留原创的 Pro-rata Reward Settlement（比例奖励结算）逻辑
 */
contract ConvexERC4626Adapter is ERC4626, ReentrancyGuard {
    using SafeERC20 for IERC20;

    // ========================================================================
    // Events
    // ========================================================================

    event RewardsClaimed(
        address indexed user,
        uint256 crvAmount,
        uint256 cvxAmount,
        uint256 timestamp
    );

    event RewardsCompounded(
        address indexed user,
        uint256 crvAmount,
        uint256 cvxAmount,
        uint256 depositedAmount,
        uint256 timestamp
    );

    event SlippageLimitExceeded(
        address indexed user,
        uint256 expectedAmount,
        uint256 actualAmount,
        uint256 maxSlippageBps
    );

    // ========================================================================
    // State Variables
    // ========================================================================

    /// @notice Curve LP 代币地址
    IERC20 public immutable curveLPToken;

    /// @notice Convex Booster 合约地址
    address public immutable convexBooster;

    /// @notice Convex Rewards 合约地址
    address public immutable convexRewards;

    /// @notice CRV 代币地址
    IERC20 public immutable crvToken;

    /// @notice CVX 代币地址
    IERC20 public immutable cvxToken;

    /// @notice Convex 池 ID
    uint256 public immutable poolId;

    /// @notice 最大滑点（基点，100 = 1%）
    uint256 public maxSlippageBps;

    /// @notice 用户待领取奖励映射
    mapping(address => PendingRewards) public pendingRewards;

    /// @notice 总存款（以底层资产计）
    uint256 public totalDeposits;

    // ========================================================================
    // Structs
    // ========================================================================

    struct PendingRewards {
        uint256 crvPending;
        uint256 cvxPending;
        uint256 lastUpdateTime;
    }

    // ========================================================================
    // Constants
    // ========================================================================

    uint256 private constant BASIS_POINTS = 10_000;
    uint256 private constant SLIPPAGE_TOLERANCE_BPS = 100; // 默认 1%

    // ========================================================================
    // Constructor
    // ========================================================================

    /**
     * @notice 初始化 Convex ERC-4626 适配器
     * @param _curveLPToken Curve LP 代币地址
     * @param _convexBooster Convex Booster 合约地址
     * @param _convexRewards Convex Rewards 合约地址
     * @param _crvToken CRV 代币地址
     * @param _cvxToken CVX 代币地址
     * @param _poolId Convex 池 ID
     */
    constructor(
        address _curveLPToken,
        address _convexBooster,
        address _convxRewards,
        address _crvToken,
        address _cvxToken,
        uint256 _poolId
    ) ERC4626(_curveLPToken) ReentrancyGuard() {
        require(_curveLPToken != address(0), "Invalid LP token");
        require(_convexBooster != address(0), "Invalid Booster");
        require(_convexRewards != address(0), "Invalid Rewards");
        require(_crvToken != address(0), "Invalid CRV token");
        require(_cvxToken != address(0), "Invalid CVX token");

        curveLPToken = IERC20(_curveLPToken);
        convexBooster = _convexBooster;
        convexRewards = _convexRewards;
        crvToken = IERC20(_crvToken);
        cvxToken = IERC20(_cvxToken);
        poolId = _poolId;

        maxSlippageBps = SLIPPAGE_TOLERANCE_BPS;
    }

    // ========================================================================
    // ERC-4626 重写函数
    // ========================================================================

    /**
     * @notice 重写 totalAssets 以追踪 Convex 中的实际资产
     */
    function totalAssets() public view override returns (uint256) {
        // 返回合约持有的 Curve LP 代币余额
        return curveLPToken.balanceOf(address(this));
    }

    /**
     * @notice 重写 _deposit 以集成 Convex 存款逻辑和奖励追踪
     */
    function _deposit(
        address caller,
        address receiver,
        uint256 assets,
        uint256 shares
    ) internal override nonReentrant {
        // 滑点检查
        _slippageCheck(caller, assets, shares);

        // 从调用者转移 LP 代币
        curveLPToken.safeTransferFrom(caller, address(this), assets);

        // 批准 Convex Booster 花费 LP 代币
        curveLPToken.safeApprove(convexBooster, assets);

        // 调用 Convex Booster 存款（简化实现，实际需调用真实接口）
        // IConvexBooster(convexBooster).deposit(poolId, assets, true);

        // 更新总存款
        totalDeposits += assets;

        // 更新用户待领取奖励时间戳
        PendingRewards storage rewards = pendingRewards[receiver];
        if (rewards.lastUpdateTime > 0) {
            _updatePendingRewards(receiver, rewards);
        } else {
            rewards.lastUpdateTime = block.timestamp;
        }

        // 铸造份额（ERC-4626 标准）
        _mint(receiver, shares);

        emit Deposit(caller, receiver, assets, shares);

        // 撤销批准
        curveLPToken.safeApprove(convexBooster, 0);
    }

    /**
     * @notice 重写 _withdraw 以集成 Pro-rata Reward Settlement 逻辑
     */
    function _withdraw(
        address caller,
        address receiver,
        address owner,
        uint256 assets,
        uint256 shares
    ) internal override nonReentrant {
        // 检查调用者权限
        if (caller != owner) {
            _spendAllowance(owner, caller, shares);
        }

        // ====================================================================
        // Pro-rata Reward Settlement（比例奖励结算）核心逻辑
        // ====================================================================
        PendingRewards storage rewards = pendingRewards[owner];

        uint256 userShares = balanceOf(owner);
        require(userShares >= shares, "Insufficient balance");

        // 部分提取：按比例结算奖励
        if (shares < userShares) {
            // 计算提取比例
            uint256 withdrawalRatio = (shares * BASIS_POINTS) / userShares;

            // 按比例计算应领取的奖励
            uint256 crvToClaim = (rewards.crvPending * shares) / userShares;
            uint256 cvxToClaim = (rewards.cvxPending * shares) / userShares;

            // 转移奖励给用户
            if (crvToClaim > 0) {
                crvToken.safeTransfer(receiver, crvToClaim);
            }
            if (cvxToClaim > 0) {
                cvxToken.safeTransfer(receiver, cvxToClaim);
            }

            // 更新待领取奖励：保留剩余部分
            rewards.crvPending = rewards.crvPending - crvToClaim;
            rewards.cvxPending = rewards.cvxPending - cvxToClaim;

            // 如果启用了奖励领取，触发事件
            emit RewardsClaimed(owner, crvToClaim, cvxToClaim, block.timestamp);
        } else {
            // 全额提取：领取全部待领取奖励
            uint256 crvAmount = rewards.crvPending;
            uint256 cvxAmount = rewards.cvxPending;

            if (crvAmount > 0) {
                crvToken.safeTransfer(receiver, crvAmount);
            }
            if (cvxAmount > 0) {
                cvxToken.safeTransfer(receiver, cvxAmount);
            }

            // 重置待领取奖励
            rewards.crvPending = 0;
            rewards.cvxPending = 0;

            if (crvAmount > 0 || cvxAmount > 0) {
                emit RewardsClaimed(owner, crvAmount, cvxAmount, block.timestamp);
            }
        }

        // 更新奖励时间戳
        rewards.lastUpdateTime = block.timestamp;

        // ====================================================================
        // 状态更新（CEI 模式）
        // ====================================================================

        // 销毁份额
        _burn(owner, shares);

        // 更新总存款
        totalDeposits -= assets;

        // 转移底层资产给用户（外部调用，放在状态更新后）
        curveLPToken.safeTransfer(receiver, assets);

        emit Withdraw(caller, receiver, owner, assets, shares);
    }

    // ========================================================================
    // 扩展功能：奖励管理
    // ========================================================================

    /**
     * @notice 领取待领取的 CRV 和 CVX 奖励
     */
    function claimRewards() external nonReentrant {
        _claimRewardsInternal(msg.sender);
    }

    /**
     * @notice 复利奖励：领取并重新存款
     */
    function compoundRewards() external nonReentrant {
        require(balanceOf(msg.sender) > 0, "No active deposit");

        // 领取奖励
        (uint256 crvAmount, uint256 cvxAmount) = _claimRewardsInternal(msg.sender);

        require(crvAmount > 0 || cvxAmount > 0, "No rewards to compound");

        // 简化实现：将奖励转换为 LP 代币并重新存款
        // 实际生产中需要集成 DEX 交换逻辑
        uint256 depositedAmount = crvAmount + cvxAmount;

        emit RewardsCompounded(
            msg.sender,
            crvAmount,
            cvxAmount,
            depositedAmount,
            block.timestamp
        );
    }

    /**
     * @notice 获取用户待领取奖励
     */
    function getPendingRewards(address user)
        external
        view
        returns (uint256 crvPending, uint256 cvxPending)
    {
        PendingRewards storage rewards = pendingRewards[user];
        return (rewards.crvPending, rewards.cvxPending);
    }

    /**
     * @notice 计算用户当前待领取奖励（包含未结算部分）
     */
    function calculatePendingRewards(address user)
        external
        view
        returns (uint256 crvPending, uint256 cvxPending)
    {
        PendingRewards storage rewards = pendingRewards[user];

        uint256 timeElapsed = block.timestamp - rewards.lastUpdateTime;
        uint256 userShares = balanceOf(user);

        // 简化奖励率（实际生产中应从 Convex 合约查询）
        uint256 rewardRate = 1e18; // 每秒 1 代币（简化）

        crvPending = rewards.crvPending +
            ((userShares * rewardRate * timeElapsed) / 1e18);
        cvxPending = rewards.cvxPending +
            ((userShares * rewardRate * timeElapsed) / 1e18);

        return (crvPending, cvxPending);
    }

    // ========================================================================
    // 管理功能
    // ========================================================================

    /**
     * @notice 更新滑点容差
     */
    function setMaxSlippage(uint256 _maxSlippageBps) external onlyOwner {
        require(_maxSlippageBps <= 500, "Slippage too high"); // 最大 5%
        maxSlippageBps = _maxSlippageBps;
    }

    /**
     * @notice 紧急提款（仅限管理员）
     */
    function emergencyWithdraw(uint256 amount) external onlyOwner {
        totalDeposits -= amount;
        curveLPToken.safeTransfer(msg.sender, amount);
    }

    // ========================================================================
    // 内部函数
    // ========================================================================

    /**
     * @notice 内部领取奖励函数
     */
    function _claimRewardsInternal(address user)
        internal
        returns (uint256 crvAmount, uint256 cvxAmount)
    {
        PendingRewards storage rewards = pendingRewards[user];

        crvAmount = rewards.crvPending;
        cvxAmount = rewards.cvxPending;

        if (crvAmount > 0) {
            crvToken.safeTransfer(user, crvAmount);
        }

        if (cvxAmount > 0) {
            cvxToken.safeTransfer(user, cvxAmount);
        }

        // 重置待领取奖励
        rewards.crvPending = 0;
        rewards.cvxPending = 0;
        rewards.lastUpdateTime = block.timestamp;

        if (crvAmount > 0 || cvxAmount > 0) {
            emit RewardsClaimed(user, crvAmount, cvxAmount, block.timestamp);
        }

        return (crvAmount, cvxAmount);
    }

    /**
     * @notice 滑点检查修饰符（内部版本）
     */
    function _slippageCheck(
        address user,
        uint256 expectedAmount,
        uint256 actualAmount
    ) internal view {
        if (expectedAmount > 0) {
            uint256 slippageBps = ((expectedAmount - actualAmount) * BASIS_POINTS) /
                expectedAmount;
            require(slippageBps <= maxSlippageBps, "Slippage too high");
            if (slippageBps > maxSlippageBps) {
                emit SlippageLimitExceeded(
                    user,
                    expectedAmount,
                    actualAmount,
                    maxSlippageBps
                );
            }
        }
    }

    /**
     * @notice 重写 _transferIn 以使用 Curve LP 代币
     */
    function _transferIn(address from, uint256 assets) internal override {
        // 由于 _deposit 已被完全重写，此函数不会被调用
        revert("Use _deposit directly");
    }

    /**
     * @notice 重写 _transferOut 以使用 Curve LP 代币
     */
    function _transferOut(address to, uint256 assets) internal override {
        // 由于 _withdraw 已被完全重写，此函数不会被调用
        revert("Use _withdraw directly");
    }
}
