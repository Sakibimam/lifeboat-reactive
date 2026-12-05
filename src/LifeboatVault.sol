// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {AbstractCallback} from "@reactive/base/AbstractCallback.sol";
import {IPayable} from "@reactive/interfaces/IPayable.sol";
import {IMorpho, IOracle, MarketParams} from "./IMorpho.sol";

/// @title LifeboatVault
/// @notice One lender's supply position in one Morpho Blue market. The lender deposits once and sets a
/// tolerance. When Reactive Network sees the collateral's real market price move, it calls `check`; the
/// vault compares that price with what the market's own oracle claims, on-chain, and if the oracle is
/// lying by more than the tolerance it withdraws every dollar the market still has free to the lender.
contract LifeboatVault is AbstractCallback {
    using SafeERC20 for IERC20;

    uint256 private constant VIRTUAL_SHARES = 1e6;
    uint256 private constant VIRTUAL_ASSETS = 1;

    IMorpho public immutable morpho;
    address public immutable owner;
    IERC20 public immutable loanToken;
    address public immutable collateralToken;
    IOracle public immutable oracle;
    address public immutable irm;
    uint256 public immutable lltv;
    bytes32 public immutable marketId;
    uint256 public immutable toleranceBps;

    event Deposited(uint256 assets, uint256 shares);
    event Checked(uint256 oraclePrice, uint256 marketPrice, uint256 deviationBps, uint256 originBlock);
    event Evacuated(uint256 assetsOut, uint256 assetsLeft, uint256 oraclePrice, uint256 marketPrice, uint256 deviationBps, uint256 originBlock);
    event Withdrawn(uint256 assets);

    constructor(
        address owner_,
        IMorpho morpho_,
        MarketParams memory params,
        uint256 toleranceBps_,
        address callbackProxy,
        address reactiveContract
    ) payable AbstractCallback(IPayable(payable(callbackProxy)), reactiveContract) {
        owner = owner_;
        morpho = morpho_;
        loanToken = IERC20(params.loanToken);
        collateralToken = params.collateralToken;
        oracle = IOracle(params.oracle);
        irm = params.irm;
        lltv = params.lltv;
        marketId = keccak256(abi.encode(params));
        toleranceBps = toleranceBps_;
        IERC20(params.loanToken).forceApprove(address(morpho_), type(uint256).max);
    }

    modifier onlyOwner() {
        require(msg.sender == owner, "owner");
        _;
    }

    function marketParams() public view returns (MarketParams memory) {
        return MarketParams(address(loanToken), collateralToken, address(oracle), irm, lltv);
    }

    function deposit(uint256 assets) external onlyOwner {
        loanToken.safeTransferFrom(msg.sender, address(this), assets);
        (, uint256 shares) = morpho.supply(marketParams(), assets, 0, address(this), "");
        emit Deposited(assets, shares);
    }

    /// @notice Lender's own exit, same liquidity limits as everyone else.
    function withdraw() external onlyOwner returns (uint256 out) {
        (out,) = _exit();
        emit Withdrawn(out);
    }

    /// @notice Supply this vault holds, in loan-token units, and what the market could pay out right now.
    function balances() public view returns (uint256 supplied, uint256 freeLiquidity) {
        (uint256 supplyShares,,) = morpho.position(marketId, address(this));
        (uint128 tsa, uint128 tss, uint128 tba,,,) = morpho.market(marketId);
        supplied = Math.mulDiv(supplyShares, uint256(tsa) + VIRTUAL_ASSETS, uint256(tss) + VIRTUAL_SHARES);
        freeLiquidity = tsa - tba;
    }

    function deviationBps(uint256 oraclePrice, uint256 marketPrice) public pure returns (uint256) {
        if (marketPrice == 0) return type(uint256).max;
        uint256 diff = oraclePrice > marketPrice ? oraclePrice - marketPrice : marketPrice - oraclePrice;
        return Math.mulDiv(diff, 10_000, marketPrice);
    }

    /// @notice Callback entry. The proxy overwrites the first argument with the reactive contract's address.
    /// @param marketPrice Collateral price observed on the reference DEX, Morpho scale (1e36).
    function check(address sender, uint256 marketPrice, uint256 originBlock)
        external
        onlyServiceProvider
        onlyCallbackSender(sender)
    {
        uint256 oraclePrice = oracle.price();
        uint256 dev = deviationBps(oraclePrice, marketPrice);
        emit Checked(oraclePrice, marketPrice, dev, originBlock);
        // Only an oracle that values the collateral ABOVE its market price lets borrowers drain lenders.
        if (oraclePrice <= marketPrice || dev < toleranceBps) return;
        (uint256 out, uint256 left) = _exit();
        // Emitted even when the market had no cash: the reactive contract then retries as cash returns.
        emit Evacuated(out, left, oraclePrice, marketPrice, dev, originBlock);
    }

    function _exit() internal returns (uint256 out, uint256 left) {
        MarketParams memory params = marketParams();
        morpho.accrueInterest(params);
        (uint256 supplied, uint256 free) = balances();
        if (supplied == 0 || free == 0) return (0, supplied);
        if (supplied <= free) {
            (uint256 supplyShares,,) = morpho.position(marketId, address(this));
            (out,) = morpho.withdraw(params, 0, supplyShares, address(this), owner);
        } else {
            (out,) = morpho.withdraw(params, free, 0, address(this), owner);
        }
        (left,) = balances();
    }
}
