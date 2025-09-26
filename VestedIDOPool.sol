// SPDX-License-Identifier: MIT
pragma solidity ^0.8.17;

/**
 * @title IERC20Like
 * @dev Minimal ERC20 interface
 */
interface IERC20Like {
    function totalSupply() external view returns (uint256);
    function balanceOf(address account) external view returns (uint256);
    function transfer(address recipient, uint256 amount) external returns (bool);
    function allowance(address owner, address spender) external view returns (uint256);
    function approve(address spender, uint256 amount) external returns (bool);
    function transferFrom(address sender, address recipient, uint256 amount) external returns (bool);
}

/**
 * @title VestedIDOPool
 * @dev IDO pool with tranche-based token vesting for investors
 */
contract VestedIDOPool {
    enum PoolStatus { Pending, Active, Completed, Cancelled, Failed }

    // Events
    event Contributed(address indexed user, uint256 amount);
    event TokensClaimed(address indexed user, uint256 amount);
    event PoolStatusChanged(PoolStatus status);

    // Core pool variables
    address public factory;
    address public owner;
    IERC20Like public token;
    uint256 public tokenPrice; // price of 1 token in native currency (wei)
    uint256 public hardCap;
    uint256 public softCap;
    uint256 public minContribution;
    uint256 public maxContribution;
    uint256 public startTime;
    uint256 public endTime;
    uint8 public liquidityPercentage;
    uint256 public liquidityLockTime;
    PoolStatus public status;

    uint256 public totalRaised;
    uint256 public totalTokensSold;
    mapping(address => uint256) public contributions;

    // Vesting state
    uint256 public tgeTime; // Token Generation Event (first claim time)
    uint256[] public vestingTimestamps; // ascending order
    uint16[] public vestingBps;         // basis points per tranche (sum = 10000)

    // Tracks how many tokens each user has already claimed
    mapping(address => uint256) public claimedTokens;

    // Constructor
    constructor(
        address _owner,
        address _tokenAddress,
        uint256 _tokenPrice,
        uint256 _hardCap,
        uint256 _softCap,
        uint256 _minContribution,
        uint256 _maxContribution,
        uint256 _startTime,
        uint256 _endTime,
        uint8 _liquidityPercentage,
        uint256 _liquidityLockTime,
        uint256 _tgeTime,
        uint256[] memory _vestingTimestamps,
        uint16[] memory _vestingBps
    ) {
        require(_tokenAddress != address(0), "Invalid token");
        require(_startTime > block.timestamp, "Invalid start time");
        require(_endTime > _startTime, "Invalid end time");
        require(_hardCap > _softCap, "Hard cap must be > soft cap");
        require(_liquidityPercentage >= 51 && _liquidityPercentage <= 100, "Invalid liquidity %");
        require(_vestingTimestamps.length == _vestingBps.length, "Vesting length mismatch");
        require(_vestingTimestamps.length > 0, "No vesting tranches");

        // Validate vesting schedule
        uint256 lastTs = 0;
        uint256 totalBps = 0;
        for (uint256 i = 0; i < _vestingTimestamps.length; i++) {
            require(_vestingTimestamps[i] >= _tgeTime, "Tranche before TGE");
            require(_vestingTimestamps[i] > lastTs, "Timestamps not ascending");
            lastTs = _vestingTimestamps[i];
            totalBps += _vestingBps[i];
        }
        require(totalBps == 10000, "Vesting BPS must equal 10000");

        factory = msg.sender;
        owner = _owner;
        token = IERC20Like(_tokenAddress);
        tokenPrice = _tokenPrice;
        hardCap = _hardCap;
        softCap = _softCap;
        minContribution = _minContribution;
        maxContribution = _maxContribution;
        startTime = _startTime;
        endTime = _endTime;
        liquidityPercentage = _liquidityPercentage;
        liquidityLockTime = _liquidityLockTime;
        status = PoolStatus.Pending;

        tgeTime = _tgeTime;
        vestingTimestamps = _vestingTimestamps;
        vestingBps = _vestingBps;
    }

    // Modifiers
    modifier onlyOwner() {
        require(msg.sender == owner, "Not authorized");
        _;
    }

    modifier onlyFactoryOrOwner() {
        require(msg.sender == factory || msg.sender == owner, "Not authorized");
        _;
    }

    modifier poolActive() {
        require(block.timestamp >= startTime && block.timestamp <= endTime, "Pool not active");
        require(status == PoolStatus.Active, "Pool not in active status");
        _;
    }

    // --- View helpers ---
    function isVestingEnabled() external pure returns (bool) { return true; }

    function getVestingSchedule() external view returns (uint256 _tgeTime, uint256[] memory _timestamps, uint16[] memory _bps) {
        return (tgeTime, vestingTimestamps, vestingBps);
    }

    function getUserContribution(address _user) external view returns (uint256) {
        return contributions[_user];
    }

    function getTokenPrice() external view returns (uint256) {
        return tokenPrice;
    }

    function totalVestedBpsAt(uint256 timestamp) public view returns (uint256 vestedBps) {
        if (timestamp < tgeTime) {
            return 0;
        }
        uint256 len = vestingTimestamps.length;
        for (uint256 i = 0; i < len; i++) {
            if (timestamp >= vestingTimestamps[i]) {
                vestedBps += vestingBps[i];
            } else {
                break;
            }
        }
    }

    function totalTokensFor(address user) public view returns (uint256) {
        if (contributions[user] == 0) return 0;
        // Assuming token has 18 decimals
        return (contributions[user] * 10**18) / tokenPrice;
    }

    function claimableTokens(address user) public view returns (uint256) {
        if (status != PoolStatus.Completed) return 0;
        if (block.timestamp < tgeTime) return 0;

        uint256 vestedBps = totalVestedBpsAt(block.timestamp);
        uint256 entitled = (totalTokensFor(user) * vestedBps) / 10000;
        if (entitled <= claimedTokens[user]) return 0;
        return entitled - claimedTokens[user];
    }

    // --- Lifecycle ---
    function startPool() external onlyOwner {
        require(status == PoolStatus.Pending, "Pool not pending");
        require(block.timestamp >= startTime, "Start time not reached");
        status = PoolStatus.Active;
        emit PoolStatusChanged(PoolStatus.Active);
    }

    function contribute() external payable poolActive {
        require(msg.value >= minContribution, "Below min contribution");
        require(contributions[msg.sender] + msg.value <= maxContribution, "Exceeds max contribution");
        require(totalRaised + msg.value <= hardCap, "Hard cap reached");

        contributions[msg.sender] += msg.value;
        totalRaised += msg.value;

        // Calculate tokens to sell for statistics
        uint256 tokenAmount = (msg.value * 10**18) / tokenPrice;
        totalTokensSold += tokenAmount;

        emit Contributed(msg.sender, msg.value);
    }

    function finishPool() external onlyFactoryOrOwner {
        require(block.timestamp > endTime || totalRaised >= hardCap, "Pool still active");

        if (totalRaised >= softCap) {
            status = PoolStatus.Completed;
            uint256 liquidityAmount = (totalRaised * liquidityPercentage) / 100;
            uint256 ownerAmount = totalRaised - liquidityAmount;
            payable(owner).transfer(ownerAmount);
        } else {
            status = PoolStatus.Failed;
        }

        emit PoolStatusChanged(status);
    }

    function claimTokens() external {
        require(status == PoolStatus.Completed, "Pool not completed");
        require(contributions[msg.sender] > 0, "No contribution");

        uint256 amount = claimableTokens(msg.sender);
        require(amount > 0, "Nothing to claim");

        claimedTokens[msg.sender] += amount;
        require(token.transfer(msg.sender, amount), "Token transfer failed");

        emit TokensClaimed(msg.sender, amount);
    }

    function claimRefund() external {
        require(status == PoolStatus.Failed, "Pool not failed");
        uint256 refundAmount = contributions[msg.sender];
        require(refundAmount > 0, "No contribution");
        contributions[msg.sender] = 0;
        payable(msg.sender).transfer(refundAmount);
    }

    function cancelPool() external onlyFactoryOrOwner {
        require(status == PoolStatus.Pending || status == PoolStatus.Active, "Cannot cancel");
        status = PoolStatus.Cancelled;
        emit PoolStatusChanged(PoolStatus.Cancelled);
    }
}