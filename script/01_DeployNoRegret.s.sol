// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {Hooks} from "@uniswap/v4-core/src/libraries/Hooks.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {ModifyLiquidityParams} from "@uniswap/v4-core/src/types/PoolOperation.sol";
import {HookMiner} from "@uniswap/v4-periphery/src/utils/HookMiner.sol";
import {Script, console2} from "forge-std/Script.sol";
import {ISignatureTransfer} from "permit2/src/interfaces/ISignatureTransfer.sol";
import {MockERC20} from "solmate/src/test/utils/mocks/MockERC20.sol";

import {NoRegretHook} from "../src/NoRegretHook.sol";
import {INoRegretHook} from "../src/interfaces/INoRegretHook.sol";
import {IPriceOracle} from "../src/interfaces/IPriceOracle.sol";
import {MockOracle} from "../src/oracle/MockOracle.sol";
import {NoRegretLens} from "../src/periphery/NoRegretLens.sol";
import {NoRegretRouter} from "../src/periphery/NoRegretRouter.sol";

interface IPoolModifyLiquidityTest {
    function modifyLiquidity(PoolKey memory key, ModifyLiquidityParams memory params, bytes memory hookData)
        external
        payable;
}

/// @title Deploy NoRegret end to end on Unichain Sepolia (or any chain listed in deployments/<chainId>.json)
/// @notice forge script script/01_DeployNoRegret.s.sol --rpc-url unichain_sepolia --broadcast
/// @dev Uniswap addresses are read from deployments/<chainId>.json (sourced from Uniswap's official feed).
///      Test tokens are solmate MockERC20 (public mint = built-in faucet). The oracle is MockOracle with the
///      deployer as price pusher (stated in the README; mainnet would use ChainlinkOracleAdapter).
contract DeployNoRegret is Script {
    int24 constant TICK_SPACING = 60;
    uint160 constant SQRT_PRICE_1_1 = 79228162514264337593543950336;

    struct Deployed {
        address token0;
        address token1;
        address oracle;
        address hook;
        address router;
        address lens;
    }

    function config() public pure returns (INoRegretHook.Config memory c) {
        c.epochLength = 10 minutes; // short epochs so the live demo can roll several times
        c.proposalCooldown = 5 minutes;
        c.maxOracleAge = 2 hours;
        c.minWidthTicks = 120;
        c.maxCenterDeviationTicks = 1200;
        c.maxRollDeviationTicks = 200;
        c.maxDepositDeviationTicks = 200;
        c.minFee = 100;
        c.maxFee = 30_000;
        c.defaultFee = 3000;
        c.perfFeeBps = 1000;
        c.keeperFeeBps = 100;
        c.etaWad = 150e18;
        c.clipWad = 0.05e18;
        c.minWeightWad = 0.02e18;
        c.floorWad = 0.04e18;
        c.capWad = 0.7e18;
        c.minBondShares = 0;
        c.minFirstDeposit = 1e15;
    }

    IPoolManager pm;
    address permit2;
    address modifyRouter;
    uint256 pk;
    address deployer;
    MockERC20 t0;
    MockERC20 t1;
    MockOracle oracle;
    NoRegretHook hook;

    function run() external returns (Deployed memory d) {
        string memory json = vm.readFile(string.concat("deployments/", vm.toString(block.chainid), ".json"));
        pm = IPoolManager(vm.parseJsonAddress(json, ".uniswap.PoolManager"));
        permit2 = vm.parseJsonAddress(json, ".uniswap.Permit2");
        modifyRouter = vm.parseJsonAddress(json, ".uniswap.PoolModifyLiquidityTest");
        pk = vm.envUint("PRIVATE_KEY");
        deployer = vm.addr(pk);

        vm.startBroadcast(pk);
        _tokensAndOracle();
        _hook();
        NoRegretRouter router = new NoRegretRouter(ISignatureTransfer(permit2), hook);
        NoRegretLens lens = new NoRegretLens();
        _liquidityAndSeed();
        _fundAgents(vm.envOr("AGENT_FUND_WEI", uint256(0.002 ether)));
        vm.stopBroadcast();

        // curators register themselves (their keys can only ever submit ranges)
        _registerAgent("AGENT_MOMENTUM_KEY", -1800, 1800, 3000, "agent:momentum-wide");
        _registerAgent("AGENT_MEANREV_KEY", -420, 420, 2500, "agent:mean-reversion-narrow");
        _registerAgent("AGENT_LLM_KEY", -600, 600, 3000, "agent:llm");

        // bootstrap roll
        vm.broadcast(pk);
        hook.rollEpoch();

        d = Deployed(address(t0), address(t1), address(oracle), address(hook), address(router), address(lens));
        _write(d);
        console2.log("NoRegretHook", address(hook));
    }

    /// @dev Test tokens (sorted) + push oracle at price 1.0.
    function _tokensAndOracle() internal {
        MockERC20 a = new MockERC20("NoRegret Test ETH", "nrETH", 18);
        MockERC20 b = new MockERC20("NoRegret Test USD", "nrUSD", 18);
        (t0, t1) = address(a) < address(b) ? (a, b) : (b, a);
        oracle = new MockOracle(SQRT_PRICE_1_1);
    }

    /// @dev Hook at a CREATE2 address whose low bits encode exactly BEFORE_INITIALIZE | BEFORE_SWAP; then the pool.
    function _hook() internal {
        uint160 flags = uint160(Hooks.BEFORE_INITIALIZE_FLAG | Hooks.BEFORE_SWAP_FLAG);
        bytes memory args = abi.encode(pm, IPriceOracle(address(oracle)), deployer, config());
        (address predicted, bytes32 salt) =
            HookMiner.find(CREATE2_FACTORY, flags, type(NoRegretHook).creationCode, args);
        hook = new NoRegretHook{salt: salt}(pm, IPriceOracle(address(oracle)), deployer, config());
        require(address(hook) == predicted, "hook address mismatch");
        hook.initializePool(Currency.wrap(address(t0)), Currency.wrap(address(t1)), TICK_SPACING, SQRT_PRICE_1_1);
    }

    /// @dev Third-party concentrated liquidity around the price (market depth) + the vault's seed deposit.
    function _liquidityAndSeed() internal {
        t0.mint(deployer, 10_000_000 ether);
        t1.mint(deployer, 10_000_000 ether);
        t0.approve(modifyRouter, type(uint256).max);
        t1.approve(modifyRouter, type(uint256).max);
        IPoolModifyLiquidityTest(modifyRouter)
            .modifyLiquidity(hook.poolKey(), ModifyLiquidityParams(-3000, 3000, 50_000 ether, 0), "");
        t0.approve(address(hook), type(uint256).max);
        t1.approve(address(hook), type(uint256).max);
        hook.deposit(1000 ether, 1000 ether, 0, deployer);
    }

    function _fundAgents(uint256 amount) internal {
        address[3] memory agents = _agents();
        for (uint256 i; i < 3; ++i) {
            if (agents[i].balance < amount) payable(agents[i]).transfer(amount - agents[i].balance);
        }
    }

    function _agents() internal view returns (address[3] memory r) {
        r[0] = vm.addr(vm.envUint("AGENT_MOMENTUM_KEY"));
        r[1] = vm.addr(vm.envUint("AGENT_MEANREV_KEY"));
        r[2] = vm.addr(vm.envUint("AGENT_LLM_KEY"));
    }

    function _registerAgent(string memory keyVar, int24 lo, int24 hi, uint24 fee, string memory uri) internal {
        vm.broadcast(vm.envUint(keyVar));
        hook.registerCurator(0, uri, lo, hi, fee);
    }

    function _write(Deployed memory d) internal {
        string memory o = "noregret";
        vm.serializeAddress(o, "token0", d.token0);
        vm.serializeAddress(o, "token1", d.token1);
        vm.serializeAddress(o, "oracle", d.oracle);
        vm.serializeAddress(o, "router", d.router);
        vm.serializeAddress(o, "lens", d.lens);
        vm.serializeAddress(o, "poolManager", address(pm));
        vm.serializeBytes32(o, "poolId", bytes32(uint256(keccak256(abi.encode(NoRegretHook(d.hook).poolKey())))));
        vm.serializeUint(o, "deployBlock", block.number);
        string memory out = vm.serializeAddress(o, "hook", d.hook);
        vm.writeJson(out, string.concat("deployments/", vm.toString(block.chainid), ".noregret.json"));
    }
}
