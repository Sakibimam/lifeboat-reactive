// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {IOracle} from "./IMorpho.sol";

/// @notice A hardcoded Morpho oracle, the pattern behind the 2025-2026 zombie markets: it prices the
/// collateral at a constant no matter where the collateral trades, and emits nothing.
contract FixedPriceOracle is IOracle {
    uint256 public immutable price;

    constructor(uint256 price_) {
        price = price_;
    }
}
