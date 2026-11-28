// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {BaseTest} from "../test/Base.t.sol";
import {BurnLotto} from "../src/BurnLotto.sol";
import {BlockhashRandomnessProvider} from "./BlockhashRandomnessProvider.sol";
import {IRandomnessProvider} from "../src/interfaces/IRandomnessProvider.sol";

contract BlockhashProviderTest is BaseTest {
    BlockhashRandomnessProvider bp;
    BurnLotto blotto;
    address operator = makeAddr("operator");

    function _deploy(address op) internal {
        bp = new BlockhashRandomnessProvider(5, op, owner);
        BurnLotto.Config memory c = defaultConfig();
        c.randomness = IRandomnessProvider(address(bp));
        blotto = new BurnLotto(c);
        vm.prank(owner);
        bp.setConsumer(address(blotto));
        vm.prank(alice);
        token.approve(address(blotto), type(uint256).max);
        vm.prank(bob);
        token.approve(address(blotto), type(uint256).max);
        vm.prank(alice);
        blotto.enter(5);
        vm.prank(bob);
        blotto.enter(5);
        vm.warp(blotto.getRound(1).endTime);
    }

    function test_BlockhashMode_EndToEnd() public {
        _deploy(address(0));
        vm.roll(100);
        blotto.closeRound();
        uint256 id = blotto.getRound(1).requestId;
        assertEq(id, 1);
        vm.expectRevert(BlockhashRandomnessProvider.TooEarly.selector);
        bp.fulfill(id, 0);
        vm.roll(106);
        assertTrue(bp.isFulfillable(id));
        vm.prank(carol); // anyone
        bp.fulfill(id, 0);
        BurnLotto.Round memory r = blotto.getRound(1);
        assertEq(uint8(r.status), uint8(BurnLotto.RoundStatus.Settled));
        bytes32 expected = keccak256(abi.encode(blockhash(105), id, block.chainid, address(bp)));
        assertEq(r.randomWord, uint256(expected));
        vm.expectRevert(BlockhashRandomnessProvider.AlreadyFulfilled.selector);
        bp.fulfill(id, 0);
    }

    function test_BlockhashMode_MissedWindow_RetryViaLotto() public {
        _deploy(address(0));
        vm.roll(100);
        blotto.closeRound();
        vm.roll(100 + 5 + 300);
        vm.expectRevert(BlockhashRandomnessProvider.BlockhashUnavailable.selector);
        bp.fulfill(1, 0);
        vm.warp(block.timestamp + 1 days);
        blotto.retryDraw();
        uint256 id2 = blotto.getRound(1).requestId;
        assertEq(id2, 2);
        vm.roll(block.number + 6);
        bp.fulfill(id2, 0);
        assertEq(uint8(blotto.getRound(1).status), uint8(BurnLotto.RoundStatus.Settled));
    }

    function test_CommitReveal_EndToEnd() public {
        _deploy(operator);
        bytes32 secret = keccak256("operator secret");
        // no commitment -> request fails (caught), retry after commit
        blotto.closeRound();
        assertEq(blotto.getRound(1).requestId, 0);
        vm.prank(operator);
        bp.commit(keccak256(abi.encode(secret)));
        blotto.retryDraw();
        uint256 id = blotto.getRound(1).requestId;
        vm.roll(block.number + 6);
        vm.expectRevert(BlockhashRandomnessProvider.BadSecret.selector);
        bp.fulfill(id, bytes32("wrong"));
        bp.fulfill(id, secret);
        assertEq(uint8(blotto.getRound(1).status), uint8(BurnLotto.RoundStatus.Settled));
        assertEq(bp.nextCommitment(), bytes32(0));
    }

    function test_OnlyOperatorCommits() public {
        _deploy(operator);
        vm.expectRevert(BlockhashRandomnessProvider.OnlyOperator.selector);
        bp.commit(bytes32("x"));
    }

    function test_InvalidDelay() public {
        vm.expectRevert(BlockhashRandomnessProvider.InvalidDelay.selector);
        new BlockhashRandomnessProvider(0, address(0), owner);
    }

    function test_OnlyConsumerRequests() public {
        _deploy(address(0));
        vm.expectRevert(BlockhashRandomnessProvider.OnlyConsumer.selector);
        bp.requestRandomness();
    }
}
