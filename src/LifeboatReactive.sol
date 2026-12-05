// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {AbstractReactive} from "@reactive/base/AbstractReactive.sol";
import {ISystemContract} from "@reactive/interfaces/ISystemContract.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {MorphoEvents} from "./IMorpho.sol";

/// @title LifeboatReactive
/// @notice Runs on Reactive Network. Watches where a Morpho market's collateral really trades (a Uniswap
/// v3 pool) and how fast the market's cash is being borrowed. When the real price moves past the
/// tightest lender tolerance, or a borrow burst eats the market's free cash, it asks every Lifeboat vault
/// to check its oracle against the real price; vaults whose oracle is lying leave. Vaults that could not
/// get all their money out are retried each time cash comes back into the market.
contract LifeboatReactive is AbstractReactive {
    uint64 private constant CALLBACK_GAS = 900_000;
    uint256 public constant BURST_BPS = 800; // utilization jump in one borrow that counts as a drain
    uint256 public constant MAX_VAULTS = 32;

    bytes32 private constant SWAP_V3 = keccak256("Swap(address,address,int256,int256,uint160,uint128,int24)");
    bytes32 private constant VAULT_CREATED = keccak256("VaultCreated(address,address,bytes32,uint256)");
    bytes32 private constant EVACUATED = keccak256("Evacuated(uint256,uint256,uint256,uint256,uint256,uint256)");

    uint256 public immutable marketChainId;
    address public immutable morpho;
    bytes32 public immutable marketId;
    address public immutable factory;
    uint256 public immutable refChainId;
    address public immutable refPool;
    bool public immutable collateralIsToken0;

    uint256 public refPrice;
    uint256 public lastCheckedPrice;
    uint256 public totalSupplyAssets;
    uint256 public totalBorrowAssets;
    uint256 public minToleranceBps = type(uint256).max;
    address[] public vaults;
    mapping(address => bool) public isVault;
    mapping(address => uint256) public stranded;

    event PriceSeen(uint256 price, uint256 originBlock);
    event CheckRequested(address indexed vault, uint8 indexed reason, uint256 price, uint256 originBlock);

    uint8 public constant REASON_PRICE = 1;
    uint8 public constant REASON_BURST = 2;
    uint8 public constant REASON_CASH_BACK = 3;

    constructor(
        uint256 marketChainId_,
        address morpho_,
        bytes32 marketId_,
        address factory_,
        uint256 refChainId_,
        address refPool_,
        bool collateralIsToken0_
    ) payable {
        marketChainId = marketChainId_;
        morpho = morpho_;
        marketId = marketId_;
        factory = factory_;
        refChainId = refChainId_;
        refPool = refPool_;
        collateralIsToken0 = collateralIsToken0_;

        uint256 id = uint256(marketId_);
        SYSTEM.subscribe(refChainId_, refPool_, uint256(SWAP_V3), REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE);
        SYSTEM.subscribe(marketChainId_, factory_, uint256(VAULT_CREATED), REACTIVE_IGNORE, REACTIVE_IGNORE, id);
        // Any contract: filtered to our own vaults in react().
        SYSTEM.subscribe(marketChainId_, address(0), uint256(EVACUATED), REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE);
        bytes32[5] memory topics = [
            MorphoEvents.SUPPLY, MorphoEvents.WITHDRAW, MorphoEvents.BORROW, MorphoEvents.REPAY, MorphoEvents.ACCRUE_INTEREST
        ];
        for (uint256 i; i < topics.length; ++i) {
            SYSTEM.subscribe(marketChainId_, morpho_, uint256(topics[i]), id, REACTIVE_IGNORE, REACTIVE_IGNORE);
        }
    }

    function vaultCount() external view returns (uint256) {
        return vaults.length;
    }

    function utilizationBps() public view returns (uint256) {
        return totalSupplyAssets == 0 ? 0 : Math.mulDiv(totalBorrowAssets, 10_000, totalSupplyAssets);
    }

    /// @notice Collateral price in loan-token units at Morpho's 1e36 scale, from a v3 sqrtPriceX96 (equal decimals).
    function priceFromSqrt(uint160 sqrtPriceX96) public view returns (uint256) {
        uint256 p128 = Math.mulDiv(sqrtPriceX96, sqrtPriceX96, 1 << 64); // token1 per token0, Q128
        return collateralIsToken0 ? Math.mulDiv(p128, 1e36, 1 << 128) : Math.mulDiv(1e36, 1 << 128, p128);
    }

    function react(LogRecord calldata log) external onlySystem {
        bytes32 t0 = bytes32(log.topic0);

        if (log.chainId == refChainId && log.contractAddress == refPool && t0 == SWAP_V3) {
            (,, uint160 sqrtPriceX96,,) = abi.decode(log.data, (int256, int256, uint160, uint128, int24));
            refPrice = priceFromSqrt(sqrtPriceX96);
            emit PriceSeen(refPrice, log.blockNumber);
            if (lastCheckedPrice == 0) {
                lastCheckedPrice = refPrice;
            } else if (_movedBps(refPrice, lastCheckedPrice) >= minToleranceBps) {
                lastCheckedPrice = refPrice;
                _checkAll(REASON_PRICE, log.blockNumber);
            }
            return;
        }
        if (log.chainId != marketChainId) return;

        if (t0 == VAULT_CREATED && log.contractAddress == factory) {
            address vault = address(uint160(log.topic1));
            uint256 tolerance = abi.decode(log.data, (uint256));
            if (!isVault[vault] && vaults.length < MAX_VAULTS) {
                isVault[vault] = true;
                vaults.push(vault);
                if (tolerance < minToleranceBps) minToleranceBps = tolerance;
            }
            return;
        }
        if (t0 == EVACUATED) {
            if (isVault[log.contractAddress]) {
                (, uint256 left,,,,) = abi.decode(log.data, (uint256, uint256, uint256, uint256, uint256, uint256));
                stranded[log.contractAddress] = left;
            }
            return;
        }
        if (log.contractAddress != morpho || bytes32(log.topic1) != marketId) return;

        if (t0 == MorphoEvents.SUPPLY) {
            (uint256 assets,) = abi.decode(log.data, (uint256, uint256));
            totalSupplyAssets += assets;
            _retryStranded(log.blockNumber);
        } else if (t0 == MorphoEvents.WITHDRAW) {
            (, uint256 assets,) = abi.decode(log.data, (address, uint256, uint256));
            totalSupplyAssets = _sub(totalSupplyAssets, assets);
        } else if (t0 == MorphoEvents.BORROW) {
            (, uint256 assets,) = abi.decode(log.data, (address, uint256, uint256));
            uint256 before = utilizationBps();
            totalBorrowAssets += assets;
            if (utilizationBps() >= before + BURST_BPS && refPrice != 0) _checkAll(REASON_BURST, log.blockNumber);
        } else if (t0 == MorphoEvents.REPAY) {
            (uint256 assets,) = abi.decode(log.data, (uint256, uint256));
            totalBorrowAssets = _sub(totalBorrowAssets, assets);
            _retryStranded(log.blockNumber);
        } else if (t0 == MorphoEvents.ACCRUE_INTEREST) {
            (, uint256 interest, ) = abi.decode(log.data, (uint256, uint256, uint256));
            totalSupplyAssets += interest;
            totalBorrowAssets += interest;
        }
    }

    function _checkAll(uint8 reason, uint256 originBlock) internal {
        for (uint256 i; i < vaults.length; ++i) _request(vaults[i], reason, originBlock);
    }

    function _retryStranded(uint256 originBlock) internal {
        if (refPrice == 0) return;
        for (uint256 i; i < vaults.length; ++i) {
            if (stranded[vaults[i]] > 0) _request(vaults[i], REASON_CASH_BACK, originBlock);
        }
    }

    function _request(address vault, uint8 reason, uint256 originBlock) internal {
        SYSTEM.requestCallbackV_1_0(
            ISystemContract.CallbackConfiguration_V_1_0({
                chainId: marketChainId,
                recipient: vault,
                gasLimit: CALLBACK_GAS,
                payload: abi.encodeWithSignature("check(address,uint256,uint256)", address(0), refPrice, originBlock)
            })
        );
        emit CheckRequested(vault, reason, refPrice, originBlock);
    }

    function _movedBps(uint256 a, uint256 b) internal pure returns (uint256) {
        uint256 d = a > b ? a - b : b - a;
        return Math.mulDiv(d, 10_000, b);
    }

    function _sub(uint256 a, uint256 b) internal pure returns (uint256) {
        return a > b ? a - b : 0;
    }
}
