// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

// import { IFtsoV2 } from "@flare-network/flare-periphery/src/coston2/IFtsoV2.sol";
// import { IFdcHub } from "flare-periphery/src/flare/IFdcHub.sol";
// import { IFdcVerification } from "flare-periphery/src/flare/IFdcVerification.sol";
// import { IAssetManager } from "flare-periphery/src/flare/IAssetManager.sol";
// import { IFAsset } from "flare-periphery/src/flare/IFAsset.sol";
// import { ContractRegistry } from "flare-periphery/src/flare/ContractRegistry.sol";
// import {FtsoV2Interface} from "@flarenetwork/flare-periphery-contracts/coston2/FtsoV2Interface.sol"; // primary interface for interacting with the ftsov2

import { IERC20 } from "@openzeppelin-contracts/token/ERC20/IERC20.sol";
import { ReentrancyGuard } from "@openzeppelin-contracts/utils/ReentrancyGuard.sol";
import { FtsoV2Interface } from "@flarenetwork/flare-periphery-contracts/coston2/FtsoV2Interface.sol";
import { ContractRegistry } from "@flarenetwork/flare-periphery-contracts/coston2/ContractRegistry.sol";

import { IFirelightVault } from "./interfaces/IFirelightVault.sol";

/**
 * @title ILendingMarket
 * @notice PLACEHOLDER — swap for the real Kinetic or Morpho Blue interface
 *         before deploying. Function names/params here are guesses based
 *         on common lending-market shapes, not a verified ABI.
 */
interface ILendingMarket {
    function supplyCollateral(address asset, uint256 amount, address onBehalf) external;
    function borrow(address asset, uint256 amount, address onBehalf, address receiver) external returns (uint256);
    function repay(address asset, uint256 amount, address onBehalf) external returns (uint256);
    function withdrawCollateral(address asset, uint256 amount, address onBehalf, address receiver) external;
    function debtOf(address onBehalf) external view returns (uint256);
}

contract Loopback is ReentrancyGuard {
    // --- State ---

    struct Position {
        uint256 collateralShares;   // Firelight shares held on user's behalf
        uint256 collateralAssets;   // FXRP amount originally deposited (for yield calc)
        uint256 debt;                // USDT0 owed
        uint256 lastHarvestTs;
        uint256 pendingWithdrawPeriod; // 0 if no withdrawal requested
        bool withdrawRequested;
    }

    mapping(address => Position) public positions;

    IERC20 public immutable fxrp;
    IFirelightVault public immutable firelight;
    ILendingMarket public immutable lendingMarket;
    IERC20 public immutable usdt0;
    FtsoV2Interface public immutable ftsoV2;

    // TODO: confirm exact feed ID bytes for USDT0/USD on Coston2 from Flare docs
    bytes21 public constant USDT0_USD_FEED_ID = 0x0155534454300000000000000000000000000000; // placeholder

    // --- Events ---

    event Opened(address indexed user, uint256 fxrpAmount, uint256 usdt0Borrowed);
    event Harvested(address indexed user, uint256 yieldApplied, uint256 remainingDebt);
    event WithdrawRequested(address indexed user, uint256 period);
    event Claimed(address indexed user, uint256 fxrpReturned);

    constructor(address _fxrp, address _firelight, address _lendingMarket, address _usdt0) {
        fxrp = IERC20(_fxrp);
        firelight = IFirelightVault(_firelight);
        lendingMarket = ILendingMarket(_lendingMarket);
        usdt0 = IERC20(_usdt0);
        ftsoV2 = ContractRegistry.getFtsoV2();
    }

    // --- Core flow ---

    /// @notice One-click: deposit FXRP, post as collateral, borrow USDT0 — atomic.
    function openLoopback(uint256 amount, uint256 borrowAmount) external nonReentrant {
        require(amount > 0, "zero amount");
        require(positions[msg.sender].collateralAssets == 0, "position already open");

        fxrp.transferFrom(msg.sender, address(this), amount);
        fxrp.approve(address(firelight), amount);
        uint256 shares = firelight.deposit(amount, address(this));

        // TODO: confirm exact collateral-posting call once real ABI is sourced
        lendingMarket.supplyCollateral(address(firelight), shares, msg.sender);
        uint256 borrowed = lendingMarket.borrow(address(usdt0), borrowAmount, msg.sender, msg.sender);

        positions[msg.sender] = Position({
            collateralShares: shares,
            collateralAssets: amount,
            debt: borrowed,
            lastHarvestTs: block.timestamp,
            pendingWithdrawPeriod: 0,
            withdrawRequested: false
        });

        emit Opened(msg.sender, amount, borrowed);
    }

    /// @notice Harvests accrued Firelight yield and applies it to the user's debt.
    /// @dev Intended to be called by a keeper (script now, TEE-verified trigger later).
    function harvestAndRepay(address user) external nonReentrant {
        Position storage pos = positions[user];
        require(pos.collateralAssets > 0, "no position");
        require(pos.debt > 0, "debt already repaid");

        uint256 yieldValue = _computeYieldValue(user);
        require(yieldValue > 0, "no yield to harvest");

        uint256 usdt0Value = _convertToUsdt0(yieldValue);
        uint256 repayAmount = usdt0Value > pos.debt ? pos.debt : usdt0Value;

        usdt0.approve(address(lendingMarket), repayAmount);
        lendingMarket.repay(address(usdt0), repayAmount, user);

        pos.debt -= repayAmount;
        pos.lastHarvestTs = block.timestamp;

        emit Harvested(user, repayAmount, pos.debt);
    }

    /// @notice Step 1 of exit: request a delayed Firelight withdrawal once debt is cleared.
    function requestWithdraw() external nonReentrant {
        Position storage pos = positions[msg.sender];
        require(pos.debt == 0, "debt not repaid");
        require(!pos.withdrawRequested, "withdrawal already requested");

        lendingMarket.withdrawCollateral(address(firelight), pos.collateralShares, msg.sender, address(this));

        uint256 period = firelight.currentPeriod();
        firelight.withdraw(pos.collateralAssets, address(this), address(this));

        pos.pendingWithdrawPeriod = period;
        pos.withdrawRequested = true;

        emit WithdrawRequested(msg.sender, period);
    }

    /// @notice Step 2 of exit: claim FXRP once the withdrawal period has completed.
    function claimAndSend() external nonReentrant {
        Position storage pos = positions[msg.sender];
        require(pos.withdrawRequested, "no withdrawal requested");

        uint256 assets = firelight.claimWithdraw(pos.pendingWithdrawPeriod);
        fxrp.transfer(msg.sender, assets);

        delete positions[msg.sender];

        emit Claimed(msg.sender, assets);
    }

    // --- Views ---

    function getPosition(address user) external view returns (uint256 collateral, uint256 debt) {
        Position memory pos = positions[user];
        collateral = firelight.convertToAssets(pos.collateralShares);
        debt = pos.debt;
    }

    // --- Internal ---

    function _computeYieldValue(address user) internal view returns (uint256) {
        Position memory pos = positions[user];
        uint256 currentValue = firelight.convertToAssets(pos.collateralShares);
        return currentValue > pos.collateralAssets ? currentValue - pos.collateralAssets : 0;
    }

    /// @dev TODO: confirm actual FtsoV2Interface function name/signature — this assumes
    ///      a getFeedById-style call returning (value, decimals, timestamp).
    function _convertToUsdt0(uint256 fxrpAmount) internal view returns (uint256) {
        (uint256 price, int8 decimals, ) = ftsoV2.getFeedById(USDT0_USD_FEED_ID);
        // placeholder conversion logic — verify decimals handling against real feed
        return (fxrpAmount * price) / (10 ** uint8(decimals));
    }
}