// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {BurnLotto} from "../../src/BurnLotto.sol";
import {GasPoolSwapper} from "../../src/gas/GasPoolSwapper.sol";
import {IRandomnessProvider} from "../../src/interfaces/IRandomnessProvider.sol";
import {IUniswapV2RouterLike, IWrappedNative} from "../../src/interfaces/IUniswapV2RouterLike.sol";
import {MockRandomness} from "../mocks/Mocks.sol";

/// Fork tests against the REAL SHIB token and a real V2 router.
/// Skipped unless the RPC env var is set, e.g.
///   MAINNET_RPC_URL=https://ethereum-rpc.publicnode.com forge test --match-path test/fork/*
abstract contract ForkBase is Test {
    address constant DEAD = 0x000000000000000000000000000000000000dEaD;
    IERC20 shib;
    BurnLotto lotto;
    GasPoolSwapper swapper;
    MockRandomness rng;
    address alice = makeAddr("alice");
    address bob = makeAddr("bob");
    address payable relayer = payable(makeAddr("relayer"));
    bool active;

    function _setup(string memory rpcEnv, address token, address router, address wnative) internal {
        string memory rpc = vm.envOr(rpcEnv, string(""));
        if (bytes(rpc).length == 0) return;
        vm.createSelectFork(rpc);
        active = true;
        shib = IERC20(token);
        rng = new MockRandomness();
        address[] memory path = new address[](2);
        path[0] = token;
        path[1] = wnative;
        swapper = new GasPoolSwapper(
            shib, IWrappedNative(wnative), IUniswapV2RouterLike(router), path, relayer, address(this)
        );
        BurnLotto.Config memory c;
        c.token = shib;
        c.ticketPrice = 100_000 ether;
        c.roundDuration = 7 days;
        c.claimWindow = 30 days;
        c.randomnessTimeout = 1 days;
        c.minTicketsPerEntry = 1;
        c.winnerBps = 5000;
        c.burnBps = 4500;
        c.gasPoolBps = 500;
        c.burnAddress = DEAD;
        c.useTokenBurn = true; // real SHIB.burn(uint256); totalSupply must drop
        c.gasPoolReceiver = address(swapper);
        c.randomness = IRandomnessProvider(address(rng));
        c.owner = address(this);
        lotto = new BurnLotto(c);
        rng.setConsumer(address(lotto));
        // adjust=true keeps SHIB.totalSupply in sync with dealt balances so a later
        // burn() (totalSupply -= amount) cannot underflow.
        deal(token, alice, 100_000_000 ether, true);
        deal(token, bob, 100_000_000 ether, true);
    }

    function _run() internal {
        if (!active) {
            vm.skip(true); // RPC env var not set
            return;
        }
        vm.prank(alice);
        shib.approve(address(lotto), type(uint256).max);
        vm.prank(bob);
        shib.approve(address(lotto), type(uint256).max);
        vm.prank(alice);
        lotto.enter(200); // 20M SHIB
        vm.prank(bob);
        lotto.enter(800); // 80M SHIB
        uint256 deadBefore = shib.balanceOf(DEAD);
        uint256 supplyBefore = shib.totalSupply();
        vm.warp(lotto.getRound(1).endTime);
        lotto.closeRound();
        rng.fulfill(rng.lastRequestId(), 123_456_789);
        BurnLotto.Round memory r = lotto.getRound(1);
        uint256 supplyAfter = shib.totalSupply();
        emit log_named_decimal_uint("SHIB totalSupply before settle", supplyBefore, 18);
        emit log_named_decimal_uint("SHIB totalSupply after settle", supplyAfter, 18);
        emit log_named_decimal_uint("totalSupply drop", supplyBefore - supplyAfter, 18);
        // Token-burn mode: SHIB.burn() reduces totalSupply and does not credit 0x…dEaD.
        assertEq(r.burned, 45_000_000 ether);
        assertEq(supplyBefore - supplyAfter, r.burned);
        assertEq(shib.balanceOf(DEAD), deadBefore);
        assertEq(shib.balanceOf(address(swapper)), 5_000_000 ether);
        lotto.claim(1);
        assertEq(shib.balanceOf(r.winner) >= 50_000_000 ether, true);

        uint256 q = swapper.quote(0 + 5_000_000 ether);
        emit log_named_decimal_uint("quote for 5M SHIB", q, 18);
        if (q == 0) return; // no liquidity on this fork
        swapper.swap(0, q * 98 / 100, block.timestamp + 600);
        assertGt(relayer.balance, 0);
        emit log_named_decimal_uint("native received by relayer", relayer.balance, 18);
    }
}

contract MainnetForkTest is ForkBase {
    function setUp() public {
        _setup(
            "MAINNET_RPC_URL",
            0x95aD61b0a150d79219dCF64E1E6Cc01f0B64C4cE, // SHIB
            0x7a250d5630B4cF539739dF2C5dAcb4c659F2488D, // Uniswap V2 router
            0xC02aaA39b223FE8D0A0e5C4F27eAD9083C756Cc2 // WETH
        );
    }

    function test_Fork_RealSHIB_TokenBurnReducesTotalSupplyAndGasPoolSwap() public {
        _run();
    }
}
