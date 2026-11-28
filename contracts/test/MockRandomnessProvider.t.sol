// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {BaseTest} from "./Base.t.sol";
import {BurnLotto} from "../src/BurnLotto.sol";
import {IRandomnessProvider} from "../src/interfaces/IRandomnessProvider.sol";
import {MockRandomnessProvider} from "../src/mocks/MockRandomnessProvider.sol";

contract MockRandomnessProviderTest is BaseTest {
    MockRandomnessProvider mock;
    BurnLotto mlotto;

    function setUp() public override {
        super.setUp();
        mock = new MockRandomnessProvider();
        BurnLotto.Config memory c = defaultConfig();
        c.randomness = IRandomnessProvider(address(mock));
        mlotto = new BurnLotto(c);
        mock.setConsumer(address(mlotto));
        vm.prank(alice);
        token.approve(address(mlotto), type(uint256).max);
        vm.prank(bob);
        token.approve(address(mlotto), type(uint256).max);
    }

    function test_EndToEnd_AnyoneCanFulfill() public {
        vm.prank(alice);
        mlotto.enter(4);
        vm.prank(bob);
        mlotto.enter(6);
        vm.warp(mlotto.getRound(1).endTime);
        mlotto.closeRound();
        uint256 id = mock.requestCount();
        assertEq(id, 1);
        assertTrue(mock.pending(id));
        vm.prank(carol); // anyone
        mock.fulfill(id, 5);
        BurnLotto.Round memory r = mlotto.getRound(1);
        assertEq(r.winningTicket, 5);
        assertEq(r.winner, bob);
        assertEq(uint8(r.status), uint8(BurnLotto.RoundStatus.Settled));
        assertEq(mock.providerName(), "Mock (local/testing only)");
    }

    function test_OnlyConsumerRequests_AndConsumerSetOnce() public {
        vm.expectRevert(MockRandomnessProvider.OnlyConsumer.selector);
        mock.requestRandomness();
        vm.expectRevert(MockRandomnessProvider.ConsumerAlreadySet.selector);
        mock.setConsumer(alice);
    }

    function test_UnknownRequestReverts() public {
        vm.expectRevert(MockRandomnessProvider.UnknownRequest.selector);
        mock.fulfill(1, 0);
    }
}
