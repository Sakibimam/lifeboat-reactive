// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {IMorpho, MarketParams} from "./IMorpho.sol";
import {LifeboatVault} from "./LifeboatVault.sol";

/// @notice Lenders open their Lifeboat here; the reactive contract learns about each vault from VaultCreated.
contract LifeboatFactory {
    IMorpho public immutable morpho;
    address public immutable callbackProxy;
    address public immutable reactive;

    event VaultCreated(address indexed vault, address indexed owner, bytes32 indexed marketId, uint256 toleranceBps);

    constructor(IMorpho morpho_, address callbackProxy_, address reactive_) {
        morpho = morpho_;
        callbackProxy = callbackProxy_;
        reactive = reactive_;
    }

    /// @param toleranceBps How far above the real market price the oracle may value the collateral before you leave.
    /// @dev msg.value funds the callbacks this vault will receive.
    function createVault(MarketParams calldata params, uint256 toleranceBps) external payable returns (LifeboatVault vault) {
        require(toleranceBps >= 100 && toleranceBps <= 5_000, "tolerance 1%-50%");
        vault = new LifeboatVault{value: msg.value}(msg.sender, morpho, params, toleranceBps, callbackProxy, reactive);
        emit VaultCreated(address(vault), msg.sender, keccak256(abi.encode(params)), toleranceBps);
    }
}
