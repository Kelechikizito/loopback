// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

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