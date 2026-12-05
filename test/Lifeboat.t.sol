// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {Test, Vm} from "forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IReactive} from "@reactive/interfaces/IReactive.sol";
import {ISystemContract} from "@reactive/interfaces/ISystemContract.sol";
import {IMorpho, MarketParams} from "../src/IMorpho.sol";
import {TestToken} from "../src/TestToken.sol";
import {FixedPriceOracle} from "../src/FixedPriceOracle.sol";
import {LifeboatVault} from "../src/LifeboatVault.sol";
import {LifeboatFactory} from "../src/LifeboatFactory.sol";
import {LifeboatReactive} from "../src/LifeboatReactive.sol";

interface IUniV3Factory { function createPool(address, address, uint24) external returns (address); }
interface IUniV3Pool { function initialize(uint160) external; function token0() external view returns (address); }
interface INPM {
    struct MintParams { address token0; address token1; uint24 fee; int24 tickLower; int24 tickUpper; uint256 amount0Desired; uint256 amount1Desired; uint256 amount0Min; uint256 amount1Min; address recipient; uint256 deadline; }
    function mint(MintParams calldata) external payable returns (uint256, uint128, uint256, uint256);
}
interface IRouter02 {
    struct ExactInputSingleParams { address tokenIn; address tokenOut; uint24 fee; address recipient; uint256 amountIn; uint256 amountOutMinimum; uint160 sqrtPriceLimitX96; }
    function exactInputSingle(ExactInputSingleParams calldata) external payable returns (uint256);
}

contract SystemRecorder {
    ISystemContract.CallbackConfiguration_V_1_0[] internal requests;
    function subscribe(uint256, address, uint256, uint256, uint256, uint256) external {}
    function requestCallbackV_1_0(ISystemContract.CallbackConfiguration_V_1_0 memory c) external { requests.push(c); }
    function requestCount() external view returns (uint256) { return requests.length; }
    function request(uint256 i) external view returns (ISystemContract.CallbackConfiguration_V_1_0 memory) { return requests[i]; }
}

contract LifeboatTest is Test {
    IMorpho constant MORPHO = IMorpho(0xBBBBBbbBBb9cC5e90e3b3Af64bdAF62C37EEFFCb);
    address constant IRM = 0x46415998764C29aB2a25CbeA6254146D50D22687;
    address constant CALLBACK_PROXY = 0x476F44b11F5C942c58f4c8E3d0300E5710743585;
    address constant SYSTEM = 0x8888888888888888888888888888888888888888;
    IUniV3Factory constant V3 = IUniV3Factory(0x4752ba5DBc23f44D87826276BF6Fd6b1C372aD24);
    INPM constant NPM = INPM(0x27F971cb582BF9E50F397e4d29a5C7A34f11faA2);
    IRouter02 constant ROUTER = IRouter02(0x94cC0AaC535CCDB3C01d6787D6413C739ae12bc4);
    uint256 constant CHAIN = 84532;

    TestToken usd;   // loan token
    TestToken usr;   // collateral, a dollar stablecoin that is about to break
    FixedPriceOracle oracle;
    MarketParams params;
    bytes32 id;
    address pool;
    LifeboatFactory factory;
    LifeboatReactive rx;
    SystemRecorder sys;
    uint256 delivered;

    address alice = makeAddr("alice"); // lender with a Lifeboat
    address bob = makeAddr("bob");     // lender without one
    address dumper = makeAddr("dumper");
    address drainer = makeAddr("drainer");

    function setUp() public {
        vm.createSelectFork("base_sepolia");
        usd = new TestToken("Test USD", "tUSD");
        usr = new TestToken("Test USR", "tUSR");
        oracle = new FixedPriceOracle(1e36); // "1 tUSR = 1 tUSD", forever
        params = MarketParams(address(usd), address(usr), address(oracle), IRM, 0.86e18);
        id = keccak256(abi.encode(params));
        MORPHO.createMarket(params);

        pool = V3.createPool(address(usd), address(usr), 3000);
        IUniV3Pool(pool).initialize(uint160(1 << 96)); // price 1
        bool usrIs0 = IUniV3Pool(pool).token0() == address(usr);
        usd.mint(address(this), 100_000e18);
        usr.mint(address(this), 100_000e18);
        usd.approve(address(NPM), type(uint256).max);
        usr.approve(address(NPM), type(uint256).max);
        (address t0, address t1) = usrIs0 ? (address(usr), address(usd)) : (address(usd), address(usr));
        NPM.mint(INPM.MintParams(t0, t1, 3000, -887220, 887220, 100_000e18, 100_000e18, 0, 0, address(this), block.timestamp));

        vm.etch(SYSTEM, address(new SystemRecorder()).code);
        sys = SystemRecorder(SYSTEM);
        address rxAddr = vm.computeCreateAddress(address(this), vm.getNonce(address(this)) + 1);
        factory = new LifeboatFactory(MORPHO, CALLBACK_PROXY, rxAddr);
        rx = new LifeboatReactive(CHAIN, address(MORPHO), id, address(factory), CHAIN, pool, usrIs0);
        assertEq(address(rx), rxAddr);
    }

    // ---- harness: deliver logs to the reactive contract, run its callbacks as the proxy would ----
    function _deliver() internal {
        Vm.Log[] memory logs = vm.getRecordedLogs();
        for (uint256 i; i < logs.length; ++i) {
            Vm.Log memory l = logs[i];
            uint256[4] memory t;
            for (uint256 j; j < l.topics.length; ++j) t[j] = uint256(l.topics[j]);
            vm.prank(SYSTEM);
            rx.react(IReactive.LogRecord(CHAIN, l.emitter, t[0], t[1], t[2], t[3], l.data, block.number, l.topics.length, 0, 0, i));
        }
        vm.recordLogs();
    }

    function _runCallbacks() internal {
        uint256 n = sys.requestCount();
        for (; delivered < n; ++delivered) {
            ISystemContract.CallbackConfiguration_V_1_0 memory c = sys.request(delivered);
            bytes memory payload = c.payload;
            address sender = address(rx);
            assembly { mstore(add(payload, 36), sender) }
            vm.prank(CALLBACK_PROXY);
            (bool ok, bytes memory ret) = c.recipient.call{gas: c.gasLimit}(payload);
            assertTrue(ok, string(ret));
        }
        _deliver();
    }

    function _lend(address who, uint256 amt, bool lifeboat) internal returns (LifeboatVault v) {
        usd.mint(who, amt);
        vm.startPrank(who);
        if (lifeboat) {
            v = factory.createVault(params, 1_000); // leave if the oracle overvalues collateral by 10%+
            usd.approve(address(v), amt);
            v.deposit(amt);
        } else {
            usd.approve(address(MORPHO), amt);
            MORPHO.supply(params, amt, 0, who, "");
        }
        vm.stopPrank();
    }

    function _dump(uint256 amt) internal {
        usr.mint(dumper, amt);
        vm.startPrank(dumper);
        usr.approve(address(ROUTER), amt);
        ROUTER.exactInputSingle(IRouter02.ExactInputSingleParams(address(usr), address(usd), 3000, dumper, amt, 0, 0));
        vm.stopPrank();
    }

    /// Resolv / Stream replay: the stablecoin breaks on the DEX, the hardcoded oracle keeps saying $1,
    /// then borrowers drain the market with near-worthless collateral.
    function test_lenderEscapesBeforeTheDrain() public {
        vm.recordLogs();
        LifeboatVault v = _lend(alice, 20_000e18, true);
        _lend(bob, 80_000e18, false);
        _dump(1_000e18); // small trade: sets a baseline price, no alarm
        _deliver();
        assertEq(sys.requestCount(), 0, "no alarm on normal trading");

        _dump(150_000e18); // tUSR breaks
        _deliver();
        assertLt(rx.refPrice(), 0.2e36, "reactive sees the real price");
        assertEq(sys.requestCount(), 1, "one check for alice's vault");
        _runCallbacks();
        assertEq(usd.balanceOf(alice), 20_000e18, "alice is out, in full");
        (uint256 supplied,) = v.balances();
        assertEq(supplied, 0);

        // The drain: buy worthless tUSR, post it at the oracle's $1, borrow every dollar left.
        usr.mint(drainer, 200_000e18);
        vm.startPrank(drainer);
        usr.approve(address(MORPHO), type(uint256).max);
        MORPHO.supplyCollateral(params, 200_000e18, drainer, "");
        (uint128 tsa,, uint128 tba,,,) = MORPHO.market(id);
        MORPHO.borrow(params, tsa - tba, 0, drainer, drainer);
        vm.stopPrank();

        (uint128 tsa2,, uint128 tba2,,,) = MORPHO.market(id);
        assertEq(tsa2 - tba2, 0, "market has no cash left");
        vm.prank(bob);
        vm.expectRevert();
        MORPHO.withdraw(params, 1e18, 0, bob, bob); // bob is stuck
    }

    function test_honestOracleMoveDoesNotEvacuate() public {
        vm.recordLogs();
        LifeboatVault v = _lend(alice, 20_000e18, true);
        _dump(1_000e18);
        _deliver();
        // The real price RISES 30%: the oracle undervalues collateral, which cannot hurt lenders.
        usd.mint(dumper, 40_000e18);
        vm.startPrank(dumper);
        usd.approve(address(ROUTER), type(uint256).max);
        ROUTER.exactInputSingle(IRouter02.ExactInputSingleParams(address(usd), address(usr), 3000, dumper, 40_000e18, 0, 0));
        vm.stopPrank();
        _deliver();
        assertEq(sys.requestCount(), 1, "price move triggers a check");
        _runCallbacks();
        (uint256 supplied,) = v.balances();
        assertGt(supplied, 19_999e18, "alice stays lent");
    }

    function test_strandedLenderIsPaidAsCashReturns() public {
        vm.recordLogs();
        LifeboatVault v = _lend(alice, 50_000e18, true);
        // Market already 90% borrowed against honest collateral before the break.
        address b = makeAddr("borrower");
        usr.mint(b, 100_000e18);
        vm.startPrank(b);
        usr.approve(address(MORPHO), type(uint256).max);
        MORPHO.supplyCollateral(params, 100_000e18, b, "");
        MORPHO.borrow(params, 45_000e18, 0, b, b);
        vm.stopPrank();
        _dump(1_000e18);
        _deliver();
        delivered = sys.requestCount(); // the borrow burst check ran before any lie: skip it
        _runCallbacks();

        _dump(150_000e18);
        _deliver();
        _runCallbacks();
        assertApproxEqAbs(usd.balanceOf(alice), 5_000e18, 1e18, "took all the free cash");
        assertGt(rx.stranded(address(v)), 0, "reactive knows the rest is stranded");

        // Borrower repays 20k: Lifeboat grabs it for alice the moment it lands.
        usd.mint(b, 20_000e18);
        vm.startPrank(b);
        usd.approve(address(MORPHO), type(uint256).max);
        MORPHO.repay(params, 20_000e18, 0, b, "");
        vm.stopPrank();
        _deliver();
        _runCallbacks();
        assertApproxEqAbs(usd.balanceOf(alice), 25_000e18, 1e18, "repaid cash went to alice");
    }

    function test_onlyOurReactiveCanTrigger() public {
        LifeboatVault v = _lend(alice, 1_000e18, true);
        vm.prank(CALLBACK_PROXY);
        vm.expectRevert();
        v.check(makeAddr("other"), 1, 1);
        vm.expectRevert();
        v.check(address(rx), 1, 1);
    }
}
