// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {GasPoolSwapper} from "../src/gas/GasPoolSwapper.sol";
import {IUniswapV2RouterLike, IWrappedNative} from "../src/interfaces/IUniswapV2RouterLike.sol";
import {MockToken, MockWETH, MockV2Router} from "./mocks/Mocks.sol";

contract GasPoolSwapperTest is Test {
    MockToken token;
    MockWETH weth;
    MockV2Router router;
    GasPoolSwapper swapper;
    address owner = makeAddr("owner");
    address keeper = makeAddr("keeper");
    address payable relayer = payable(makeAddr("relayer"));

    function setUp() public {
        token = new MockToken();
        weth = new MockWETH();
        router = new MockV2Router(1, 1_000_000); // 1M token = 1 wei native... scaled below
        vm.deal(address(router), 1_000 ether);
        address[] memory path = new address[](2);
        path[0] = address(token);
        path[1] = address(weth);
        swapper = new GasPoolSwapper(
            IERC20(address(token)),
            IWrappedNative(address(weth)),
            IUniswapV2RouterLike(address(router)),
            path,
            relayer,
            owner
        );
        vm.prank(owner);
        swapper.setKeeper(keeper, true);
        token.mint(address(swapper), 10_000_000 ether); // -> 10 ether native at rate
    }

    function test_Swap_SendsNativeToRelayer() public {
        uint256 q = swapper.quote(10_000_000 ether);
        assertEq(q, 10 ether);
        vm.prank(keeper);
        uint256 out = swapper.swap(0, q * 99 / 100, block.timestamp);
        assertEq(out, 10 ether);
        assertEq(relayer.balance, 10 ether);
        assertEq(token.balanceOf(address(swapper)), 0);
        assertEq(token.allowance(address(swapper), address(router)), 0);
    }

    function test_Swap_OnlyKeeper() public {
        vm.expectRevert(GasPoolSwapper.NotKeeper.selector);
        swapper.swap(0, 1, block.timestamp);
    }

    function test_Swap_Permissionless() public {
        vm.prank(owner);
        swapper.setSwapPolicy(true, 300, 0);
        swapper.swap(0, 9.8 ether, block.timestamp);
        assertEq(relayer.balance, 10 ether);
    }

    function test_Swap_ZeroMinOutRejected() public {
        vm.prank(keeper);
        vm.expectRevert(GasPoolSwapper.ZeroMinOut.selector);
        swapper.swap(0, 0, block.timestamp);
    }

    function test_Swap_MinOutBelowSlippageFloorRejected() public {
        vm.prank(keeper);
        vm.expectRevert(abi.encodeWithSelector(GasPoolSwapper.MinOutTooLow.selector, 1 ether, 9.7 ether));
        swapper.swap(0, 1 ether, block.timestamp);
    }

    function test_Swap_WorseExecutionReverts() public {
        router.setActualOutBps(9_000); // sandwich-like 10% worse execution
        vm.prank(keeper);
        vm.expectRevert();
        swapper.swap(0, 9.8 ether, block.timestamp);
    }

    function test_Swap_MaxSwapAmountCaps() public {
        vm.prank(owner);
        swapper.setSwapPolicy(false, 300, 1_000_000 ether);
        vm.prank(keeper);
        uint256 out = swapper.swap(0, 0.99 ether, block.timestamp);
        assertEq(out, 1 ether);
        assertEq(token.balanceOf(address(swapper)), 9_000_000 ether);
    }

    function test_Swap_NothingToSwap() public {
        GasPoolSwapper empty;
        address[] memory path = swapper.path();
        empty = new GasPoolSwapper(
            IERC20(address(token)),
            IWrappedNative(address(weth)),
            IUniswapV2RouterLike(address(router)),
            path,
            relayer,
            owner
        );
        vm.prank(owner);
        vm.expectRevert(GasPoolSwapper.NothingToSwap.selector);
        empty.swap(0, 1, block.timestamp);
    }

    function test_BadPathRejected() public {
        address[] memory path = new address[](2);
        path[0] = address(weth);
        path[1] = address(token);
        vm.prank(owner);
        vm.expectRevert(GasPoolSwapper.BadPath.selector);
        swapper.setRouter(IUniswapV2RouterLike(address(router)), path);
    }

    function test_RejectsStrayNative() public {
        (bool ok,) = address(swapper).call{value: 1}("");
        assertFalse(ok);
    }

    function test_SlippageBound() public {
        vm.prank(owner);
        vm.expectRevert(GasPoolSwapper.BadSlippage.selector);
        swapper.setSwapPolicy(false, 6_000, 0);
    }
}
