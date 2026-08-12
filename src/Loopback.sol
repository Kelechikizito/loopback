// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

// import { IFtsoV2 } from "@flare-network/flare-periphery/src/coston2/IFtsoV2.sol";
// import { IFdcHub } from "flare-periphery/src/flare/IFdcHub.sol";
// import { IFdcVerification } from "flare-periphery/src/flare/IFdcVerification.sol";
// import { IAssetManager } from "flare-periphery/src/flare/IAssetManager.sol";
// import { IFAsset } from "flare-periphery/src/flare/IFAsset.sol";
// import { ContractRegistry } from "flare-periphery/src/flare/ContractRegistry.sol";
// import {FtsoV2Interface} from "@flarenetwork/flare-periphery-contracts/coston2/FtsoV2Interface.sol"; // primary interface for interacting with the ftsov2


import { IERC20 } from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import { SafeERC20 } from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import { ReentrancyGuard } from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import { FtsoV2Interface } from "@flarenetwork/flare-periphery-contracts/coston2/FtsoV2Interface.sol";
import { ContractRegistry } from "@flarenetwork/flare-periphery-contracts/coston2/ContractRegistry.sol";

import { IFirelightVault } from "./interfaces/IFirelightVault.sol";
import { ILendingMarket } from "./interfaces/ILendingMarket.sol";

/**
 * @title Loopback
 * @author Kaykay
 * @notice Loopback is a self-repaying loan product on Flare. Users deposit FXRP into a
 * Firelight yield vault and borrow USDT0 against it in one transaction. The yield their
 * FXRP earns is periodically harvested and applied to the debt automatically, until it
 * reaches zero, at which point the user can withdraw their original FXRP.
 * @notice Each user's position tracks collateral shares, original deposit amount, and
 * outstanding debt, identified by their address.
 */
contract Loopback is ReentrancyGuard {
    /*//////////////////////////////////////////////////////////////
                              ERRORS
    //////////////////////////////////////////////////////////////*/
    /// @dev This error is thrown when a zero address is provided.
    error Loopback__NoneZeroAddress();
    /// @dev This error is thrown when a zero amount is provided for deposit or borrow.
    error Loopback__InvalidAmount();
    /// @dev This error is thrown when the caller already has an open position.
    error Loopback__PositionAlreadyOpen();
    /// @dev This error is thrown when the caller has no open position.
    error Loopback__NoPosition();
    /// @dev This error is thrown when a harvest is attempted on a position with no outstanding debt.
    error Loopback__DebtAlreadyRepaid();
    /// @dev This error is thrown when a harvest is attempted but no yield has accrued.
    error Loopback__NoYieldToHarvest();
    /// @dev This error is thrown when a withdrawal is requested before the debt is fully repaid.
    error Loopback__DebtNotRepaid();
    /// @dev This error is thrown when a withdrawal is requested more than once for the same position.
    error Loopback__WithdrawAlreadyRequested();
    /// @dev This error is thrown when a claim is attempted without a prior withdrawal request.
    error Loopback__WithdrawNotRequested();

    /*//////////////////////////////////////////////////////////////
                            TYPE DECLARATIONS
    //////////////////////////////////////////////////////////////*/
    /**
     * @dev The SafeERC20 library is used to safely handle ERC20 operations to prevent issues with non-standard ERC20 tokens.
     * @notice This means for every IERC20 token, we can now call the safeTransfer, safeTransferFrom, and safeApprove functions provided by the SafeERC20 library.
     */
    using SafeERC20 for IERC20;

    /// @dev The Position struct represents a single user's Loopback position — how much
    /// FXRP collateral they deposited, how many Firelight shares that produced, how much
    /// USDT0 debt remains, and the state of any pending withdrawal.
    struct Position {
        uint256 collateralShares; // Firelight shares held on the user's behalf
        uint256 collateralAssets; // FXRP amount originally deposited, used for yield calc
        uint256 debt; // USDT0 owed
        uint256 lastHarvestTs;
        uint256 pendingWithdrawPeriod; // 0 if no withdrawal requested
        bool withdrawRequested;
    }

    /*//////////////////////////////////////////////////////////////
                            STATE VARIABLES
    //////////////////////////////////////////////////////////////*/
    /// @dev The mapping tracking each user's Loopback position, keyed by their address.
    mapping(address user => Position) private s_positions;

    /// @dev The FXRP token accepted as collateral.
    IERC20 private immutable i_fxrp;
    /// @dev The Firelight vault FXRP is deposited into to earn yield.
    IFirelightVault private immutable i_firelight;
    /// @dev The lending market (Kinetic) used to borrow USDT0 against Firelight shares.
    ILendingMarket private immutable i_lendingMarket;
    /// @dev The USDT0 token borrowed against FXRP collateral.
    IERC20 private immutable i_usdt0;
    /// @dev The FTSOv2 price feed reader used to convert harvested yield into USDT0 terms.
    FtsoV2Interface private immutable i_ftsoV2;

    /// @dev TODO: confirm exact feed ID bytes for USDT0/USD on Coston2 from Flare docs.
    bytes21 public constant USDT0_USD_FEED_ID = hex"0155534454300000000000000000000000000000";

    /*/////////////////////////////////////////////////////////
                            EVENTS
    /////////////////////////////////////////////////////////*/
    /// @dev Emitted when a user opens a new Loopback position. Includes the user, the FXRP deposited, and the USDT0 borrowed.
    event Opened(address indexed user, uint256 indexed fxrpAmount, uint256 usdt0Borrowed);
    /// @dev Emitted when yield is harvested and applied to a user's debt. Includes the yield applied and the remaining debt.
    event Harvested(address indexed user, uint256 yieldApplied, uint256 remainingDebt);
    /// @dev Emitted when a user requests a delayed Firelight withdrawal. Includes the withdrawal period.
    event WithdrawRequested(address indexed user, uint256 indexed period);
    /// @dev Emitted when a user claims their FXRP back after the withdrawal period completes.
    event Claimed(address indexed user, uint256 indexed fxrpReturned);

    /*/////////////////////////////////////////////////////////
                            MODIFIERS
    /////////////////////////////////////////////////////////*/
    modifier hasPosition(address user) {
        if (s_positions[user].collateralAssets == 0) {
            revert Loopback__NoPosition();
        }
        _;
    }

    /*/////////////////////////////////////////////////////////
                            CONSTRUCTOR
    /////////////////////////////////////////////////////////*/
    constructor(address fxrpAddress, address firelightAddress, address lendingMarketAddress, address usdt0Address) {
        if (
            fxrpAddress == address(0) || firelightAddress == address(0) || lendingMarketAddress == address(0)
                || usdt0Address == address(0)
        ) {
            revert Loopback__NoneZeroAddress();
        }

        i_fxrp = IERC20(fxrpAddress);
        i_firelight = IFirelightVault(firelightAddress);
        i_lendingMarket = ILendingMarket(lendingMarketAddress);
        i_usdt0 = IERC20(usdt0Address);
        i_ftsoV2 = ContractRegistry.getFtsoV2();
    }

    /*//////////////////////////////////////////////////////////////
                        EXTERNAL FUNCTIONS
    //////////////////////////////////////////////////////////////*/
    /**
     * @dev External implementation of _openLoopback function.
     * @param amount The amount of FXRP to deposit as collateral.
     * @param borrowAmount The amount of USDT0 to borrow against the deposited collateral.
     */
    function openLoopback(uint256 amount, uint256 borrowAmount) external nonReentrant {
        _openLoopback(amount, borrowAmount);
    }

    /**
     * @dev External implementation of _harvestAndRepay function.
     * @param user The address of the position to harvest yield for and repay debt on.
     * @notice Intended to be called by a keeper — a script for now, a TEE-verified trigger later.
     */
    function harvestAndRepay(address user) external nonReentrant hasPosition(user) {
        _harvestAndRepay(user);
    }

    /**
     * @dev External implementation of _requestWithdraw function.
     * @notice Step 1 of exit: requests a delayed Firelight withdrawal once debt is cleared.
     */
    function requestWithdraw() external nonReentrant hasPosition(msg.sender) {
        _requestWithdraw();
    }

    /**
     * @dev External implementation of _claimAndSend function.
     * @notice Step 2 of exit: claims FXRP once the withdrawal period has completed.
     */
    function claimAndSend() external nonReentrant hasPosition(msg.sender) {
        _claimAndSend();
    }

    /*////////////////////////////////////////////////////////////////
                        INTERNAL FUNCTIONS
    ////////////////////////////////////////////////////////////////*/
    /**
     * @dev This function deposits FXRP into Firelight, posts the resulting shares as
     * collateral on the lending market, and borrows USDT0 against it — all atomically.
     * It performs checks to ensure a valid amount was provided and that the caller does
     * not already have an open position. If all checks pass, it records the new Position
     * and emits an Opened event.
     * @param amount The amount of FXRP to deposit as collateral.
     * @param borrowAmount The amount of USDT0 to borrow against the deposited collateral.
     */
    function _openLoopback(uint256 amount, uint256 borrowAmount) internal {
        // CHECKS
        if (amount == 0) {
            revert Loopback__InvalidAmount();
        }
        if (s_positions[msg.sender].collateralAssets != 0) {
            revert Loopback__PositionAlreadyOpen();
        }

        // EFFECTS & INTERACTIONS
        i_fxrp.safeTransferFrom(msg.sender, address(this), amount);
        i_fxrp.safeApprove(address(i_firelight), amount);
        uint256 shares = i_firelight.deposit(amount, address(this));

        // TODO: confirm exact collateral-posting call once real Kinetic ABI is sourced
        i_lendingMarket.supplyCollateral(address(i_firelight), shares, msg.sender);
        uint256 borrowed = i_lendingMarket.borrow(address(i_usdt0), borrowAmount, msg.sender, msg.sender);

        s_positions[msg.sender] = Position({
            collateralShares: shares,
            collateralAssets: amount,
            debt: borrowed,
            lastHarvestTs: block.timestamp,
            pendingWithdrawPeriod: 0,
            withdrawRequested: false
        });

        emit Opened(msg.sender, amount, borrowed);
    }

    /**
     * @dev This function reads the accrued Firelight yield for a position, converts it
     * to USDT0 terms via the FTSOv2 price feed, and applies it against the outstanding
     * debt. It performs checks to ensure debt remains and yield has actually accrued
     * before proceeding. Finally, it emits a Harvested event.
     * @param user The address of the position to harvest yield for and repay debt on.
     */
    function _harvestAndRepay(address user) internal {
        Position storage pos = s_positions[user];

        // CHECKS
        if (pos.debt == 0) {
            revert Loopback__DebtAlreadyRepaid();
        }

        uint256 yieldValue = _computeYieldValue(user);
        if (yieldValue == 0) {
            revert Loopback__NoYieldToHarvest();
        }

        // EFFECTS
        uint256 usdt0Value = _convertToUsdt0(yieldValue);
        uint256 repayAmount = usdt0Value > pos.debt ? pos.debt : usdt0Value;

        pos.debt -= repayAmount;
        pos.lastHarvestTs = block.timestamp;

        // INTERACTIONS
        i_usdt0.safeApprove(address(i_lendingMarket), repayAmount);
        i_lendingMarket.repay(address(i_usdt0), repayAmount, user);

        emit Harvested(user, repayAmount, pos.debt);
    }

    /**
     * @dev This function withdraws the caller's collateral from the lending market and
     * initiates a delayed Firelight withdrawal request. It performs checks to ensure the
     * debt has been fully repaid and that a withdrawal has not already been requested.
     * Finally, it emits a WithdrawRequested event.
     */
    function _requestWithdraw() internal {
        Position storage pos = s_positions[msg.sender];

        // CHECKS
        if (pos.debt != 0) {
            revert Loopback__DebtNotRepaid();
        }
        if (pos.withdrawRequested) {
            revert Loopback__WithdrawAlreadyRequested();
        }

        // EFFECTS
        uint256 period = i_firelight.currentPeriod();
        pos.pendingWithdrawPeriod = period;
        pos.withdrawRequested = true;

        // INTERACTIONS
        i_lendingMarket.withdrawCollateral(address(i_firelight), pos.collateralShares, msg.sender, address(this));
        i_firelight.withdraw(pos.collateralAssets, address(this), address(this));

        emit WithdrawRequested(msg.sender, period);
    }

    /**
     * @dev This function claims the caller's FXRP from Firelight once their withdrawal
     * period has completed and sends it back to them. It performs a check to ensure a
     * withdrawal was actually requested, then deletes the position and emits a Claimed
     * event.
     */
    function _claimAndSend() internal {
        Position storage pos = s_positions[msg.sender];

        // CHECKS
        if (!pos.withdrawRequested) {
            revert Loopback__WithdrawNotRequested();
        }

        // INTERACTIONS
        uint256 assets = i_firelight.claimWithdraw(pos.pendingWithdrawPeriod);
        i_fxrp.safeTransfer(msg.sender, assets);

        // EFFECTS
        delete s_positions[msg.sender];

        emit Claimed(msg.sender, assets);
    }

    /**
     * @dev Internal helper to compute the yield accrued on a user's Firelight position
     * since their original deposit.
     * @param user The address of the position to compute accrued yield for.
     * @return The yield accrued, denominated in FXRP.
     */
    function _computeYieldValue(address user) internal view returns (uint256) {
        Position memory pos = s_positions[user];
        uint256 currentValue = i_firelight.convertToAssets(pos.collateralShares);
        return currentValue > pos.collateralAssets ? currentValue - pos.collateralAssets : 0;
    }

    /**
     * @dev Internal helper to convert an FXRP amount into USDT0 terms using the FTSOv2
     * price feed.
     * @dev TODO: confirm actual FtsoV2Interface function name/signature and whether this
     * feed requires a fee — this assumes a getFeedById-style call returning
     * (value, decimals, timestamp).
     * @param fxrpAmount The FXRP-denominated amount to convert.
     * @return The equivalent amount in USDT0.
     */
    function _convertToUsdt0(uint256 fxrpAmount) internal returns (uint256) {
        (uint256 price, int8 decimals,) = i_ftsoV2.getFeedById(USDT0_USD_FEED_ID);
        return (fxrpAmount * price) / (10 ** uint8(decimals));
    }

    /*//////////////////////////////////////////////////////////////
                    EXTERNAL VIEW & PURE FUNCTIONS
    //////////////////////////////////////////////////////////////*/
    /**
     * @dev Getter function to return a user's current collateral value and outstanding debt.
     * @param user The address of the position to query.
     * @return collateral The current FXRP value of the user's Firelight shares.
     * @return debt The user's outstanding USDT0 debt.
     */
    function getPosition(address user) external view returns (uint256 collateral, uint256 debt) {
        Position memory pos = s_positions[user];
        collateral = i_firelight.convertToAssets(pos.collateralShares);
        debt = pos.debt;
    }

    /**
     * @dev Getter function to return the full Position struct for a user.
     * @param user The address of the position to query.
     * @return The Position struct for the specified user.
     */
    function getUserPosition(address user) external view returns (Position memory) {
        return s_positions[user];
    }
}