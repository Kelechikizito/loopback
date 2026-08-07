// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

// import { IFtsoV2 } from "@flare-network/flare-periphery/src/coston2/IFtsoV2.sol";
// import { IFdcHub } from "flare-periphery/src/flare/IFdcHub.sol";
// import { IFdcVerification } from "flare-periphery/src/flare/IFdcVerification.sol";
// import { IAssetManager } from "flare-periphery/src/flare/IAssetManager.sol";
// import { IFAsset } from "flare-periphery/src/flare/IFAsset.sol";
// import { ContractRegistry } from "flare-periphery/src/flare/ContractRegistry.sol";
// import {FtsoV2Interface} from "@flarenetwork/flare-periphery-contracts/coston2/TestFtsoV2Interface.sol";

// IMPORT INGTERFACES TOO.

contract Counter {
    uint256 public number;

    function setNumber(uint256 newNumber) public {
        number = newNumber;
    }

    function increment() public {
        number++;
    }
}
