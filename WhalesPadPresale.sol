// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import "@openzeppelin/contracts/access/Ownable.sol";
import "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import "@openzeppelin/contracts/utils/Pausable.sol";

/**
 * @title WhalesPad Token Presale Contract
 * @dev Presale contract that accepts USDT and returns WPT tokens
 * @notice This contract allows users to purchase WPT tokens using USDT at a fixed rate
 */
contract WhalesPadPresale is Ownable, ReentrancyGuard, Pausable {
    
    // Token contracts
    IERC20 public immutable USDT; // BSC USDT contract
    IERC20 public immutable WPT;  // WhalesPad token contract
    
    // Presale parameters
    uint256 public presaleRate;           // How many WPT tokens per 1 USDT (with decimals)
    uint256 public minPurchaseAmount;     // Minimum USDT amount to purchase
    uint256 public maxPurchaseAmount;     // Maximum USDT amount to purchase
    uint256 public totalUSDTRaised;      // Total USDT raised
    uint256 public totalWPTSold;         // Total WPT tokens sold
    uint256 public presaleStartTime;     // When presale starts
    uint256 public presaleEndTime;       // When presale ends
    
    // User purchase tracking
    mapping(address => uint256) public userPurchases; // Track USDT spent per user
    mapping(address => uint256) public userTokens;    // Track WPT received per user
    
    // Events
    event TokensPurchased(
        address indexed buyer,
        uint256 usdtAmount,
        uint256 wptAmount,
        uint256 timestamp
    );
    event PresaleRateUpdated(uint256 oldRate, uint256 newRate);
    event PurchaseLimitsUpdated(uint256 minAmount, uint256 maxAmount);
    event PresaleTimeUpdated(uint256 startTime, uint256 endTime);
    event USDTWithdrawn(address indexed owner, uint256 amount);
    event WPTWithdrawn(address indexed owner, uint256 amount);
    event EmergencyWithdrawal(address indexed token, uint256 amount);
    
    /**
     * @dev Constructor to initialize the presale contract
     * @param _wptToken Address of the WhalesPad token contract
     * @param _presaleRate Initial rate (WPT tokens per 1 USDT, considering decimals)
     * @param _minPurchase Minimum USDT purchase amount (in wei, 18 decimals)
     * @param _maxPurchase Maximum USDT purchase amount (in wei, 18 decimals)
     * @param _startTime Presale start timestamp
     * @param _endTime Presale end timestamp
     */
    constructor(
        address _wptToken,
        uint256 _presaleRate,
        uint256 _minPurchase,
        uint256 _maxPurchase,
        uint256 _startTime,
        uint256 _endTime
    ) Ownable(msg.sender) {
        require(_wptToken != address(0), "Invalid WPT token address");
        require(_presaleRate > 0, "Presale rate must be greater than 0");
        require(_minPurchase > 0, "Min purchase must be greater than 0");
        require(_maxPurchase > _minPurchase, "Max purchase must be greater than min");
        require(_startTime > block.timestamp, "Start time must be in future");
        require(_endTime > _startTime, "End time must be after start time");
        
        // BSC USDT contract address (Tether USD)
        USDT = IERC20(0x55d398326f99059fF775485246999027B3197955);
        WPT = IERC20(_wptToken);
        
        presaleRate = _presaleRate;
        minPurchaseAmount = _minPurchase;
        maxPurchaseAmount = _maxPurchase;
        presaleStartTime = _startTime;
        presaleEndTime = _endTime;
    }
    
    /**
     * @dev Purchase WPT tokens with USDT
     * @param usdtAmount Amount of USDT to spend (in wei, 18 decimals)
     */
    function purchaseTokens(uint256 usdtAmount) external nonReentrant whenNotPaused {
        require(block.timestamp >= presaleStartTime, "Presale not started yet");
        require(block.timestamp <= presaleEndTime, "Presale has ended");
        require(usdtAmount >= minPurchaseAmount, "Amount below minimum purchase");
        require(usdtAmount <= maxPurchaseAmount, "Amount exceeds maximum purchase");
        require(userPurchases[msg.sender] + usdtAmount <= maxPurchaseAmount, "Total purchase exceeds limit");
        
        // Calculate WPT tokens to give
        uint256 wptAmount = calculateWPTAmount(usdtAmount);
        require(wptAmount > 0, "WPT amount must be greater than 0");
        
        // Check if contract has enough WPT tokens
        require(WPT.balanceOf(address(this)) >= wptAmount, "Insufficient WPT tokens in contract");
        
        // Transfer USDT from user to contract
        require(USDT.transferFrom(msg.sender, address(this), usdtAmount), "USDT transfer failed");
        
        // Transfer WPT tokens to user
        require(WPT.transfer(msg.sender, wptAmount), "WPT transfer failed");
        
        // Update tracking
        userPurchases[msg.sender] += usdtAmount;
        userTokens[msg.sender] += wptAmount;
        totalUSDTRaised += usdtAmount;
        totalWPTSold += wptAmount;
        
        emit TokensPurchased(msg.sender, usdtAmount, wptAmount, block.timestamp);
    }
    
    /**
     * @dev Calculate how many WPT tokens user gets for USDT amount
     * @param usdtAmount Amount of USDT being spent
     * @return Amount of WPT tokens to receive
     */
    function calculateWPTAmount(uint256 usdtAmount) public view returns (uint256) {
        // Both USDT and WPT have 18 decimals
        // presaleRate = WPT tokens per 1 USDT (with 18 decimals consideration)
        return (usdtAmount * presaleRate) / 1e18;
    }
    
    /**
     * @dev Update presale rate (only owner)
     * @param newRate New rate (WPT tokens per 1 USDT)
     */
    function updatePresaleRate(uint256 newRate) external onlyOwner {
        require(newRate > 0, "Rate must be greater than 0");
        uint256 oldRate = presaleRate;
        presaleRate = newRate;
        emit PresaleRateUpdated(oldRate, newRate);
    }
    
    /**
     * @dev Update purchase limits (only owner)
     * @param newMinAmount New minimum purchase amount
     * @param newMaxAmount New maximum purchase amount
     */
    function updatePurchaseLimits(uint256 newMinAmount, uint256 newMaxAmount) external onlyOwner {
        require(newMinAmount > 0, "Min amount must be greater than 0");
        require(newMaxAmount > newMinAmount, "Max amount must be greater than min");
        
        minPurchaseAmount = newMinAmount;
        maxPurchaseAmount = newMaxAmount;
        
        emit PurchaseLimitsUpdated(newMinAmount, newMaxAmount);
    }
    
    /**
     * @dev Update presale time period (only owner)
     * @param newStartTime New start timestamp
     * @param newEndTime New end timestamp
     */
    function updatePresaleTime(uint256 newStartTime, uint256 newEndTime) external onlyOwner {
        require(newStartTime > block.timestamp, "Start time must be in future");
        require(newEndTime > newStartTime, "End time must be after start time");
        
        presaleStartTime = newStartTime;
        presaleEndTime = newEndTime;
        
        emit PresaleTimeUpdated(newStartTime, newEndTime);
    }
    
    /**
     * @dev Withdraw USDT from contract (only owner)
     * @param amount Amount of USDT to withdraw
     */
    function withdrawUSDT(uint256 amount) external onlyOwner {
        require(amount > 0, "Amount must be greater than 0");
        require(USDT.balanceOf(address(this)) >= amount, "Insufficient USDT balance");
        
        require(USDT.transfer(owner(), amount), "USDT withdrawal failed");
        emit USDTWithdrawn(owner(), amount);
    }
    
    /**
     * @dev Withdraw unsold WPT tokens (only owner)
     * @param amount Amount of WPT to withdraw
     */
    function withdrawWPT(uint256 amount) external onlyOwner {
        require(amount > 0, "Amount must be greater than 0");
        require(WPT.balanceOf(address(this)) >= amount, "Insufficient WPT balance");
        
        require(WPT.transfer(owner(), amount), "WPT withdrawal failed");
        emit WPTWithdrawn(owner(), amount);
    }
    
    /**
     * @dev Emergency withdrawal of any token (only owner)
     * @param token Address of token to withdraw
     * @param amount Amount to withdraw
     */
    function emergencyWithdraw(address token, uint256 amount) external onlyOwner {
        require(token != address(0), "Invalid token address");
        require(amount > 0, "Amount must be greater than 0");
        
        IERC20(token).transfer(owner(), amount);
        emit EmergencyWithdrawal(token, amount);
    }
    
    /**
     * @dev Pause the presale (only owner)
     */
    function pausePresale() external onlyOwner {
        _pause();
    }
    
    /**
     * @dev Unpause the presale (only owner)
     */
    function unpausePresale() external onlyOwner {
        _unpause();
    }
    
    /**
     * @dev Check if presale is currently active
     */
    function isPresaleActive() external view returns (bool) {
        return block.timestamp >= presaleStartTime && 
               block.timestamp <= presaleEndTime && 
               !paused();
    }
    
    /**
     * @dev Get presale statistics
     */
    function getPresaleStats() external view returns (
        uint256 _totalUSDTRaised,
        uint256 _totalWPTSold,
        uint256 _presaleRate,
        uint256 _startTime,
        uint256 _endTime,
        bool _isActive
    ) {
        return (
            totalUSDTRaised,
            totalWPTSold,
            presaleRate,
            presaleStartTime,
            presaleEndTime,
            this.isPresaleActive()
        );
    }
    
    /**
     * @dev Get user purchase information
     * @param user Address of the user
     */
    function getUserInfo(address user) external view returns (
        uint256 _usdtSpent,
        uint256 _wptReceived,
        uint256 _remainingAllowance
    ) {
        uint256 spent = userPurchases[user];
        uint256 received = userTokens[user];
        uint256 remaining = maxPurchaseAmount > spent ? maxPurchaseAmount - spent : 0;
        
        return (spent, received, remaining);
    }
    
    /**
     * @dev Get contract token balances
     */
    function getContractBalances() external view returns (
        uint256 _usdtBalance,
        uint256 _wptBalance
    ) {
        return (
            USDT.balanceOf(address(this)),
            WPT.balanceOf(address(this))
        );
    }
} 