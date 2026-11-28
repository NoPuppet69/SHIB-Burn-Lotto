// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {BurnLotto} from "../src/BurnLotto.sol";
import {IRandomnessProvider} from "../src/interfaces/IRandomnessProvider.sol";
import {MockToken, MockRandomness} from "./mocks/Mocks.sol";

abstract contract BaseTest is Test {
    address constant DEAD = 0x000000000000000000000000000000000000dEaD;
    uint256 constant PRICE = 1_000_000 ether; // 1M tokens per ticket
    uint64 constant WEEK = 7 days;

    MockToken token;
    MockRandomness rng;
    BurnLotto lotto;

    address owner = makeAddr("owner");
    address alice = makeAddr("alice");
    address bob = makeAddr("bob");
    address carol = makeAddr("carol");
    address gasPool = makeAddr("gasPool");
    address feeTo = makeAddr("feeTo");

    function setUp() public virtual {
        vm.warp(1_700_000_000);
        token = new MockToken();
        rng = new MockRandomness();
        lotto = new BurnLotto(defaultConfig());
        rng.setConsumer(address(lotto));
        _fund(alice);
        _fund(bob);
        _fund(carol);
    }

    function defaultConfig() internal view returns (BurnLotto.Config memory c) {
        c.token = IERC20(address(token));
        c.ticketPrice = PRICE;
        c.roundDuration = WEEK;
        c.firstRoundEnd = 0;
        c.claimWindow = 30 days;
        c.randomnessTimeout = 1 days;
        c.minTicketsPerEntry = 1;
        c.maxTicketsPerWallet = 0;
        c.winnerBps = 5000;
        c.burnBps = 4500;
        c.gasPoolBps = 500;
        c.feeBps = 0;
        c.burnAddress = DEAD;
        c.useTokenBurn = false;
        c.gasPoolReceiver = gasPool;
        c.feeRecipient = address(0);
        c.unclaimedPolicy = BurnLotto.UnclaimedPolicy.Burn;
        c.relayedEntriesEnabled = true;
        c.randomness = IRandomnessProvider(address(rng));
        c.owner = owner;
    }

    function _fund(address who) internal {
        token.mint(who, 1_000_000 * PRICE);
        vm.prank(who);
        token.approve(address(lotto), type(uint256).max);
    }

    function _enter(address who, uint256 n) internal {
        vm.prank(who);
        lotto.enter(n);
    }

    function _endRound() internal {
        (, BurnLotto.Round memory r) = lotto.currentRound();
        vm.warp(r.endTime);
    }

    /// close current round and fulfill with `word`; returns drawn round id
    function _closeAndDraw(uint256 word) internal returns (uint256 id) {
        id = lotto.currentRoundId();
        _endRound();
        lotto.closeRound();
        rng.fulfill(rng.lastRequestId(), word);
    }
}
