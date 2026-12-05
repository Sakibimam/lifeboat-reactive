// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {Script} from "forge-std/Script.sol";
import {IMorpho, MarketParams} from "../src/IMorpho.sol";
import {TestToken} from "../src/TestToken.sol";
import {FixedPriceOracle} from "../src/FixedPriceOracle.sol";
import {LifeboatFactory} from "../src/LifeboatFactory.sol";

interface IUniV3Factory { function createPool(address, address, uint24) external returns (address); }
interface IUniV3Pool { function initialize(uint160) external; function token0() external view returns (address); }
interface INPM {
    struct MintParams { address token0; address token1; uint24 fee; int24 tickLower; int24 tickUpper; uint256 amount0Desired; uint256 amount1Desired; uint256 amount0Min; uint256 amount1Min; address recipient; uint256 deadline; }
    function mint(MintParams calldata) external payable returns (uint256, uint128, uint256, uint256);
}

/// Base Sepolia side, before the reactive contract exists: tokens, a hardcoded-oracle Morpho market,
/// the real Uniswap v3 pool the collateral trades in, and the vault factory. No market supply yet, so the
/// reactive contract sees every Supply from the start.
contract DeployBase is Script {
    IMorpho constant MORPHO = IMorpho(0xBBBBBbbBBb9cC5e90e3b3Af64bdAF62C37EEFFCb);
    address constant IRM = 0x46415998764C29aB2a25CbeA6254146D50D22687;
    address constant CALLBACK_PROXY = 0x476F44b11F5C942c58f4c8E3d0300E5710743585;
    IUniV3Factory constant V3 = IUniV3Factory(0x4752ba5DBc23f44D87826276BF6Fd6b1C372aD24);
    INPM constant NPM = INPM(0x27F971cb582BF9E50F397e4d29a5C7A34f11faA2);

    function run() external {
        uint256 pk = vm.envUint("PRIVATE_KEY");
        address rx = vm.envAddress("RX_ADDR");
        address me = vm.addr(pk);
        vm.startBroadcast(pk);
        TestToken usd = new TestToken("Lifeboat Test USD", "tUSD");
        TestToken usr = new TestToken("Lifeboat Test USR", "tUSR");
        FixedPriceOracle oracle = new FixedPriceOracle(1e36);
        MarketParams memory params = MarketParams(address(usd), address(usr), address(oracle), IRM, 0.86e18);
        MORPHO.createMarket(params);
        address pool = V3.createPool(address(usd), address(usr), 3000);
        IUniV3Pool(pool).initialize(uint160(1 << 96));
        bool usrIs0 = IUniV3Pool(pool).token0() == address(usr);
        usd.mint(me, 100_000e18);
        usr.mint(me, 100_000e18);
        usd.approve(address(NPM), type(uint256).max);
        usr.approve(address(NPM), type(uint256).max);
        (address t0, address t1) = usrIs0 ? (address(usr), address(usd)) : (address(usd), address(usr));
        NPM.mint(INPM.MintParams(t0, t1, 3000, -887220, 887220, 100_000e18, 100_000e18, 0, 0, me, block.timestamp + 600));
        LifeboatFactory factory = new LifeboatFactory(MORPHO, CALLBACK_PROXY, rx);
        vm.stopBroadcast();

        string memory o = "base";
        vm.serializeAddress(o, "tUSD", address(usd));
        vm.serializeAddress(o, "tUSR", address(usr));
        vm.serializeAddress(o, "oracle", address(oracle));
        vm.serializeAddress(o, "pool", pool);
        vm.serializeBool(o, "usrIsToken0", usrIs0);
        vm.serializeAddress(o, "factory", address(factory));
        vm.serializeAddress(o, "reactive", rx);
        vm.serializeAddress(o, "morpho", address(MORPHO));
        string memory json = vm.serializeBytes32(o, "marketId", keccak256(abi.encode(params)));
        vm.writeJson(json, "./deployments/base-sepolia.json");
    }
}
