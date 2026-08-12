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
import { IERC4626 } from "@openzeppelin-contracts/interfaces/IERC4626.sol";

// IMPORT INGTERFACES TOO.

contract Loopback {
    FtsoV2Interface ftsoV2 = ContractRegistry.getFtsoV2(); 
}
