// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {Pausable} from "@openzeppelin/contracts/utils/Pausable.sol";
import {Nonces} from "@openzeppelin/contracts/utils/Nonces.sol";
import {BaseTest} from "./Base.t.sol";
import {BurnLotto} from "../src/BurnLotto.sol";
import {IRandomnessProvider} from "../src/interfaces/IRandomnessProvider.sol";
import {
    MockRandomness,
    PermitToken,
    BurnableToken,
    FeeOnTransferToken,
    BlocklistToken,
    MockSmartWallet
} from "./mocks/Mocks.sol";

contract BurnLottoTest is BaseTest {
    // ------------------------------------------------------------------ config

    function test_Constructor_SetsConfig() public view {
        assertEq(address(lotto.token()), address(token));
        assertEq(lotto.ticketPrice(), PRICE);
        assertEq(lotto.winnerBps(), 5000);
        assertEq(lotto.burnBps(), 4500);
        assertEq(lotto.gasPoolBps(), 500);
        assertEq(lotto.burnAddress(), DEAD);
        assertEq(lotto.currentRoundId(), 1);
        assertEq(lotto.owner(), owner);
        (uint256 id, BurnLotto.Round memory r) = lotto.currentRound();
        assertEq(id, 1);
        assertEq(r.endTime, block.timestamp + WEEK);
        assertEq(uint8(r.status), uint8(BurnLotto.RoundStatus.Open));
    }

    function test_Constructor_RevertsOnBadBpsSum() public {
        BurnLotto.Config memory c = defaultConfig();
        c.burnBps = 4000;
        vm.expectRevert(abi.encodeWithSelector(BurnLotto.InvalidConfig.selector, "bps sum"));
        new BurnLotto(c);
    }

    function test_Constructor_RevertsOnMissingReceivers() public {
        BurnLotto.Config memory c = defaultConfig();
        c.gasPoolReceiver = address(0);
        vm.expectRevert(abi.encodeWithSelector(BurnLotto.InvalidConfig.selector, "gasPoolReceiver"));
        new BurnLotto(c);

        c = defaultConfig();
        c.feeBps = 100;
        c.burnBps = 4400;
        vm.expectRevert(abi.encodeWithSelector(BurnLotto.InvalidConfig.selector, "feeRecipient"));
        new BurnLotto(c);

        c = defaultConfig();
        c.burnAddress = address(0);
        vm.expectRevert(abi.encodeWithSelector(BurnLotto.InvalidConfig.selector, "burnAddress"));
        new BurnLotto(c);
    }

    function test_Constructor_RevertsOnBadTimings() public {
        BurnLotto.Config memory c = defaultConfig();
        c.roundDuration = 30;
        vm.expectRevert(abi.encodeWithSelector(BurnLotto.InvalidConfig.selector, "roundDuration"));
        new BurnLotto(c);
        c = defaultConfig();
        c.claimWindow = 10;
        vm.expectRevert(abi.encodeWithSelector(BurnLotto.InvalidConfig.selector, "claimWindow"));
        new BurnLotto(c);
        c = defaultConfig();
        c.firstRoundEnd = uint64(block.timestamp);
        vm.expectRevert(abi.encodeWithSelector(BurnLotto.InvalidConfig.selector, "firstRoundEnd"));
        new BurnLotto(c);
        c = defaultConfig();
        c.ticketPrice = 0;
        vm.expectRevert(abi.encodeWithSelector(BurnLotto.InvalidConfig.selector, "ticketPrice"));
        new BurnLotto(c);
        c = defaultConfig();
        c.minTicketsPerEntry = 10;
        c.maxTicketsPerWallet = 5;
        vm.expectRevert(abi.encodeWithSelector(BurnLotto.InvalidConfig.selector, "ticket limits"));
        new BurnLotto(c);
    }

    function test_Constructor_CustomFirstRoundEnd() public {
        BurnLotto.Config memory c = defaultConfig();
        c.firstRoundEnd = uint64(block.timestamp + 3 days);
        BurnLotto l = new BurnLotto(c);
        assertEq(l.getRound(1).endTime, block.timestamp + 3 days);
    }

    // ------------------------------------------------------------------ entering

    function test_Enter_AssignsConsecutiveRanges() public {
        vm.expectEmit(true, true, false, true);
        emit BurnLotto.Entered(1, alice, 0, 9, 10 * PRICE);
        _enter(alice, 10);
        _enter(bob, 5);
        _enter(alice, 3);

        BurnLotto.Round memory r = lotto.getRound(1);
        assertEq(r.totalTickets, 18);
        assertEq(r.entered, 18 * PRICE);
        assertEq(lotto.ticketsOf(1, alice), 13);
        assertEq(lotto.ticketsOf(1, bob), 5);
        assertEq(lotto.rangeCount(1), 3);

        (uint256[] memory f, uint256[] memory l) = lotto.getPlayerRanges(1, alice);
        assertEq(f.length, 2);
        assertEq(f[0], 0);
        assertEq(l[0], 9);
        assertEq(f[1], 15);
        assertEq(l[1], 17);

        assertEq(lotto.ownerOfTicket(1, 0), alice);
        assertEq(lotto.ownerOfTicket(1, 9), alice);
        assertEq(lotto.ownerOfTicket(1, 10), bob);
        assertEq(lotto.ownerOfTicket(1, 14), bob);
        assertEq(lotto.ownerOfTicket(1, 15), alice);
        assertEq(lotto.ownerOfTicket(1, 17), alice);
        assertEq(lotto.ownerOfTicket(1, 18), address(0));

        (address[] memory o, uint256[] memory ff, uint256[] memory ll) = lotto.getRanges(1, 1, 10);
        assertEq(o.length, 2);
        assertEq(o[0], bob);
        assertEq(ff[0], 10);
        assertEq(ll[0], 14);
        assertEq(ll[1], 17);
        (o,,) = lotto.getRanges(1, 5, 10);
        assertEq(o.length, 0);

        assertEq(token.balanceOf(address(lotto)), 18 * PRICE);
        assertEq(lotto.liabilities(), 18 * PRICE);
        assertEq(lotto.potOf(1), 18 * PRICE);
    }

    function test_Enter_RevertsZeroAndMin() public {
        vm.expectRevert(BurnLotto.InvalidTickets.selector);
        _enter(alice, 0);

        BurnLotto.Config memory c = defaultConfig();
        c.minTicketsPerEntry = 5;
        BurnLotto l = new BurnLotto(c);
        vm.startPrank(alice);
        token.approve(address(l), type(uint256).max);
        vm.expectRevert(BurnLotto.InvalidTickets.selector);
        l.enter(4);
        l.enter(5);
        vm.stopPrank();
    }

    function test_Enter_WalletCap() public {
        BurnLotto.Config memory c = defaultConfig();
        c.maxTicketsPerWallet = 10;
        BurnLotto l = new BurnLotto(c);
        vm.startPrank(alice);
        token.approve(address(l), type(uint256).max);
        l.enter(6);
        vm.expectRevert(BurnLotto.WalletCapExceeded.selector);
        l.enter(5);
        l.enter(4);
        vm.stopPrank();
        assertEq(l.ticketsOf(1, alice), 10);
    }

    function test_Enter_RevertsAfterEndTime() public {
        _endRound();
        vm.expectRevert(BurnLotto.RoundNotOpen.selector);
        _enter(alice, 1);
    }

    function test_Enter_RevertsWithoutAllowance() public {
        vm.prank(alice);
        token.approve(address(lotto), 0);
        vm.expectRevert();
        _enter(alice, 1);
    }

    function test_Pause_BlocksOnlyEntries() public {
        _enter(alice, 2);
        vm.prank(owner);
        lotto.pause();
        vm.expectRevert(Pausable.EnforcedPause.selector);
        _enter(bob, 1);
        // draws still work while paused
        uint256 id = _closeAndDraw(1);
        assertEq(uint8(lotto.getRound(id).status), uint8(BurnLotto.RoundStatus.Settled));
        lotto.claim(id);
        vm.prank(owner);
        lotto.unpause();
        _enter(bob, 1);
    }

    function test_Pause_OnlyOwner() public {
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, alice));
        vm.prank(alice);
        lotto.pause();
    }

    function test_RenounceBlockedWhilePaused() public {
        vm.startPrank(owner);
        lotto.pause();
        vm.expectRevert(BurnLotto.RenounceWhilePaused.selector);
        lotto.renounceOwnership();
        lotto.unpause();
        lotto.renounceOwnership();
        vm.stopPrank();
        assertEq(lotto.owner(), address(0));
    }

    function test_Ownable2Step() public {
        vm.prank(owner);
        lotto.transferOwnership(alice);
        assertEq(lotto.owner(), owner);
        vm.prank(alice);
        lotto.acceptOwnership();
        assertEq(lotto.owner(), alice);
    }

    function test_Donate_AddsToPot() public {
        vm.prank(bob);
        lotto.donate(5 * PRICE);
        assertEq(lotto.potOf(1), 5 * PRICE);
        assertEq(lotto.totalDonated(), 5 * PRICE);
    }

    // ------------------------------------------------------------------ draw

    function test_CloseRound_RevertsBeforeEnd() public {
        vm.expectRevert(BurnLotto.RoundNotEnded.selector);
        lotto.closeRound();
    }

    function test_FullCycle_WinnerBurnGasPool() public {
        _enter(alice, 10); // 0..9
        _enter(bob, 30); // 10..39
        uint256 pot = 40 * PRICE;

        _endRound();
        vm.expectEmit(true, true, false, false);
        emit BurnLotto.DrawRequested(1, 1001);
        lotto.closeRound();
        assertEq(lotto.currentRoundId(), 2);
        assertEq(lotto.pendingDrawRound(), 1);
        assertEq(uint8(lotto.getRound(1).status), uint8(BurnLotto.RoundStatus.Drawing));

        // word 45 -> ticket 45 % 40 = 5 -> alice
        uint256 burnAmt = pot - pot / 2 - pot * 500 / 10_000;
        vm.expectEmit(true, false, false, true);
        emit BurnLotto.Burned(1, burnAmt, burnAmt);
        rng.fulfill(1001, 45);

        BurnLotto.Round memory r = lotto.getRound(1);
        assertEq(r.winningTicket, 5);
        assertEq(r.winner, alice);
        assertEq(uint8(r.status), uint8(BurnLotto.RoundStatus.Settled));
        assertEq(r.prize, pot / 2);
        assertEq(r.gasPool, pot * 500 / 10_000);
        assertEq(r.burned, burnAmt);
        assertEq(token.balanceOf(DEAD), burnAmt);
        assertEq(token.balanceOf(gasPool), r.gasPool);
        assertEq(lotto.totalBurned(), burnAmt);
        assertEq(lotto.pendingDrawRound(), 0);
        assertTrue(lotto.isClaimable(1));

        uint256 before = token.balanceOf(alice);
        vm.prank(carol); // anyone can trigger; funds go to winner
        lotto.claim(1);
        assertEq(token.balanceOf(alice) - before, pot / 2);
        assertEq(token.balanceOf(address(lotto)), 0);
        assertEq(lotto.liabilities(), 0);

        vm.expectRevert(BurnLotto.NotClaimable.selector);
        lotto.claim(1);
    }

    function test_WinnerSelection_LastTicket() public {
        _enter(alice, 10);
        _enter(bob, 30);
        uint256 id = _closeAndDraw(39);
        assertEq(lotto.getRound(id).winner, bob);
        assertEq(lotto.getRound(id).winningTicket, 39);
    }

    function test_SingleEntrantAlwaysWins(uint256 word) public {
        _enter(carol, 3);
        uint256 id = _closeAndDraw(word);
        assertEq(lotto.getRound(id).winner, carol);
    }

    function test_ZeroEntryRound_SkipsAndCarriesBonus() public {
        vm.prank(bob);
        lotto.donate(7 * PRICE);
        _endRound();
        vm.expectEmit(true, false, false, true);
        emit BurnLotto.RoundSkipped(1, 7 * PRICE);
        lotto.closeRound();
        assertEq(uint8(lotto.getRound(1).status), uint8(BurnLotto.RoundStatus.Settled));
        assertEq(lotto.pendingDrawRound(), 0);
        assertEq(rng.requestCount(), 0);
        assertEq(lotto.getRound(2).bonus, 7 * PRICE);
        assertEq(lotto.potOf(2), 7 * PRICE);
    }

    function test_ZeroEntryRound_NoBonus() public {
        _endRound();
        lotto.closeRound();
        assertEq(lotto.currentRoundId(), 2);
        assertEq(lotto.potOf(2), 0);
    }

    function test_Schedule_StaysAligned_WhenClosedLate() public {
        uint64 end1 = lotto.getRound(1).endTime;
        vm.warp(end1 + 3 days); // keeper late
        lotto.closeRound();
        assertEq(lotto.getRound(2).endTime, end1 + WEEK);
        vm.warp(end1 + 3 * WEEK + 1); // very late: skip forward on the grid
        lotto.closeRound();
        assertEq(lotto.getRound(3).endTime, end1 + 4 * WEEK);
    }

    function test_OnlyOnePendingDraw() public {
        _enter(alice, 1);
        _endRound();
        lotto.closeRound();
        _enter(bob, 1);
        _endRound();
        vm.expectRevert(BurnLotto.DrawAlreadyPending.selector);
        lotto.closeRound();
        rng.fulfill(rng.lastRequestId(), 0);
        lotto.closeRound(); // now fine
        assertEq(lotto.pendingDrawRound(), 2);
    }

    function test_OnlyProviderCanFulfill() public {
        _enter(alice, 1);
        _endRound();
        lotto.closeRound();
        vm.expectRevert(BurnLotto.OnlyRandomnessProvider.selector);
        lotto.onRandomness(1001, 1);
    }

    function test_UnknownRequestIgnored() public {
        _enter(alice, 1);
        _endRound();
        lotto.closeRound();
        rng.fulfill(424242, 1); // no revert, nothing happens
        assertEq(uint8(lotto.getRound(1).status), uint8(BurnLotto.RoundStatus.Drawing));
    }

    function test_Retry_AfterTimeout_EarlierFulfillmentStillCounts() public {
        _enter(alice, 1);
        _enter(bob, 1);
        _endRound();
        lotto.closeRound();
        uint256 first = rng.lastRequestId();

        vm.expectRevert(BurnLotto.RetryTooEarly.selector);
        lotto.retryDraw();

        vm.warp(block.timestamp + 1 days);
        lotto.retryDraw();
        uint256 second = rng.lastRequestId();
        assertTrue(second != first);
        assertEq(lotto.getRound(1).requestId, second);
        // Previous request stays mapped so an in-flight callback cannot be discarded.
        assertEq(lotto.requestToRound(first), 1);
        assertEq(lotto.requestToRound(second), 1);

        // The older request arrives first and must settle the round (ticket 0 = alice).
        rng.fulfill(first, 0);
        assertEq(uint8(lotto.getRound(1).status), uint8(BurnLotto.RoundStatus.Settled));
        assertEq(lotto.getRound(1).winner, alice);

        // A later fulfillment of the retried request is ignored.
        rng.fulfill(second, 1);
        assertEq(lotto.getRound(1).winner, alice);
    }

    function test_Retry_AfterTimeout_NewRequestCanFulfillIfOldNeverArrives() public {
        _enter(alice, 1);
        _enter(bob, 1);
        _endRound();
        lotto.closeRound();
        uint256 first = rng.lastRequestId();
        vm.warp(block.timestamp + 1 days);
        lotto.retryDraw();
        uint256 second = rng.lastRequestId();
        rng.fulfill(second, 1); // bob
        assertEq(lotto.getRound(1).winner, bob);
        // Late arrival of the first request is ignored once the round is no longer Drawing.
        rng.fulfill(first, 0);
        assertEq(lotto.getRound(1).winner, bob);
    }

    /// @notice If the winner cannot receive the ticket token (e.g. a fork onto a
    ///         token with a blocklist, or a contract that reverts on transfer), claim
    ///         rolls back and expireUnclaimed can still recover the prize. Mainnet SHIB
    ///         has no blacklist, so a SHIB winner can always be paid.
    function test_RevertingRecipient_ClaimReverts_ExpireRecoversFunds() public {
        BlocklistToken bt = new BlocklistToken();
        BurnLotto.Config memory c = defaultConfig();
        c.token = IERC20(address(bt));
        MockRandomness r2 = new MockRandomness();
        c.randomness = IRandomnessProvider(address(r2));
        BurnLotto l = new BurnLotto(c);
        r2.setConsumer(address(l));
        bt.mint(alice, 10 * PRICE);
        vm.startPrank(alice);
        bt.approve(address(l), type(uint256).max);
        l.enter(4);
        vm.stopPrank();

        vm.warp(l.getRound(1).endTime);
        l.closeRound();
        r2.fulfill(r2.lastRequestId(), 0); // alice wins
        uint256 prize = l.getRound(1).prize;
        uint256 deadBefore = bt.balanceOf(DEAD);

        bt.setBlocked(alice, true);
        vm.expectRevert();
        l.claim(1);
        // Flag must not stick: a reverting transfer rolls the whole claim back.
        assertFalse(l.getRound(1).prizeClaimed);
        assertTrue(l.isClaimable(1));
        // Gas-pool and burn shares already left the contract at settle; only the prize remains.
        assertEq(bt.balanceOf(address(l)), prize);
        assertEq(l.liabilities(), prize);

        vm.warp(block.timestamp + 31 days);
        l.expireUnclaimed(1);
        assertTrue(l.getRound(1).prizeExpired);
        assertEq(bt.balanceOf(DEAD) - deadBefore, prize);
        assertEq(l.liabilities(), 0);
        assertEq(bt.balanceOf(address(l)), 0);
    }

    function test_Retry_NoPending() public {
        vm.expectRevert(BurnLotto.NoPendingDraw.selector);
        lotto.retryDraw();
    }

    function test_ProviderRevert_IsCaught_ThenRetryImmediately() public {
        _enter(alice, 1);
        rng.setShouldRevert(true);
        _endRound();
        lotto.closeRound(); // does not revert
        assertEq(lotto.currentRoundId(), 2);
        assertEq(lotto.getRound(1).requestId, 0);
        lotto.retryDraw(); // still failing, still no revert
        rng.setShouldRevert(false);
        lotto.retryDraw();
        rng.fulfill(rng.lastRequestId(), 7);
        assertEq(lotto.getRound(1).winner, alice);
    }

    function test_ProviderZeroId_TreatedAsFailure() public {
        _enter(alice, 1);
        rng.setReturnZero(true);
        _endRound();
        lotto.closeRound();
        assertEq(lotto.getRound(1).requestId, 0);
        rng.setReturnZero(false);
        lotto.retryDraw();
        assertGt(lotto.getRound(1).requestId, 0);
    }

    // ------------------------------------------------------------------ claims / expiry

    function test_Claim_AfterWindow_Reverts_ThenExpireBurns() public {
        _enter(alice, 4);
        uint256 id = _closeAndDraw(0);
        uint256 prize = lotto.getRound(id).prize;
        vm.warp(block.timestamp + 30 days + 1);
        vm.expectRevert(BurnLotto.NotClaimable.selector);
        lotto.claim(id);
        uint256 deadBefore = token.balanceOf(DEAD);
        lotto.expireUnclaimed(id);
        assertEq(token.balanceOf(DEAD) - deadBefore, prize);
        assertTrue(lotto.getRound(id).prizeExpired);
        assertEq(lotto.liabilities(), 0);
        vm.expectRevert(BurnLotto.NotExpirable.selector);
        lotto.expireUnclaimed(id);
    }

    function test_Expire_TooEarly() public {
        _enter(alice, 4);
        uint256 id = _closeAndDraw(0);
        vm.expectRevert(BurnLotto.NotExpirable.selector);
        lotto.expireUnclaimed(id);
    }

    function test_Expire_Rollover() public {
        BurnLotto.Config memory c = defaultConfig();
        c.unclaimedPolicy = BurnLotto.UnclaimedPolicy.Rollover;
        MockRandomness r2 = new MockRandomness();
        c.randomness = IRandomnessProvider(address(r2));
        BurnLotto l = new BurnLotto(c);
        r2.setConsumer(address(l));
        vm.prank(alice);
        token.approve(address(l), type(uint256).max);
        vm.prank(alice);
        l.enter(10);
        vm.warp(l.getRound(1).endTime);
        l.closeRound();
        r2.fulfill(r2.lastRequestId(), 3);
        uint256 prize = l.getRound(1).prize;
        vm.warp(block.timestamp + 31 days);
        l.expireUnclaimed(1);
        uint256 cur = l.currentRoundId();
        assertEq(l.getRound(cur).bonus, prize);
        assertEq(l.liabilities(), prize);
        assertEq(token.balanceOf(address(l)), prize);
    }

    function test_TokenBurnMode() public {
        BurnableToken bt = new BurnableToken();
        BurnLotto.Config memory c = defaultConfig();
        c.token = IERC20(address(bt));
        c.useTokenBurn = true;
        c.burnAddress = address(0);
        MockRandomness r2 = new MockRandomness();
        c.randomness = IRandomnessProvider(address(r2));
        BurnLotto l = new BurnLotto(c);
        r2.setConsumer(address(l));
        bt.mint(alice, 100 * PRICE);
        vm.startPrank(alice);
        bt.approve(address(l), type(uint256).max);
        l.enter(20);
        vm.stopPrank();
        uint256 supplyBefore = bt.totalSupply();
        vm.warp(l.getRound(1).endTime);
        l.closeRound();
        r2.fulfill(r2.lastRequestId(), 1);
        uint256 burned = l.getRound(1).burned;
        assertGt(burned, 0);
        assertEq(supplyBefore - bt.totalSupply(), burned);
    }

    function test_SettlementFallback_WhenBurnFails() public {
        // useTokenBurn on a token WITHOUT burn(): settle in the callback fails, round stays
        // Drawn, nothing is lost; manual settle also reverts (misconfiguration surfaced).
        BurnLotto.Config memory c = defaultConfig();
        c.useTokenBurn = true;
        MockRandomness r2 = new MockRandomness();
        c.randomness = IRandomnessProvider(address(r2));
        BurnLotto l = new BurnLotto(c);
        r2.setConsumer(address(l));
        vm.startPrank(alice);
        token.approve(address(l), type(uint256).max);
        l.enter(2);
        vm.stopPrank();
        vm.warp(l.getRound(1).endTime);
        l.closeRound();
        r2.fulfill(r2.lastRequestId(), 1);
        assertEq(uint8(l.getRound(1).status), uint8(BurnLotto.RoundStatus.Drawn));
        assertEq(l.unsettledRound(), 1);
        (bool need, bytes memory data) = l.checkUpkeep("");
        assertTrue(need);
        (uint8 action,) = abi.decode(data, (uint8, uint256));
        assertEq(action, l.ACTION_SETTLE());
        vm.expectRevert();
        l.settle(1);
        assertEq(token.balanceOf(address(l)), 2 * PRICE);
    }

    function test_SettleFromCallback_OnlySelf() public {
        vm.expectRevert(BurnLotto.OnlySelf.selector);
        lotto.settleFromCallback(1);
    }

    function test_FeeSplit() public {
        BurnLotto.Config memory c = defaultConfig();
        c.winnerBps = 5000;
        c.burnBps = 4000;
        c.gasPoolBps = 500;
        c.feeBps = 500;
        c.feeRecipient = feeTo;
        MockRandomness r2 = new MockRandomness();
        c.randomness = IRandomnessProvider(address(r2));
        BurnLotto l = new BurnLotto(c);
        r2.setConsumer(address(l));
        vm.startPrank(alice);
        token.approve(address(l), type(uint256).max);
        l.enter(100);
        vm.stopPrank();
        vm.warp(l.getRound(1).endTime);
        l.closeRound();
        r2.fulfill(r2.lastRequestId(), 1);
        assertEq(token.balanceOf(feeTo), 5 * PRICE);
        assertEq(token.balanceOf(gasPool), 5 * PRICE);
        assertEq(token.balanceOf(DEAD), 40 * PRICE);
        assertEq(l.totalFees(), 5 * PRICE);
    }

    function test_FeeOnTransferToken_UsesBalanceDelta() public {
        FeeOnTransferToken ft = new FeeOnTransferToken(100); // 1%
        BurnLotto.Config memory c = defaultConfig();
        c.token = IERC20(address(ft));
        MockRandomness r2 = new MockRandomness();
        c.randomness = IRandomnessProvider(address(r2));
        BurnLotto l = new BurnLotto(c);
        r2.setConsumer(address(l));
        ft.mint(alice, 100 * PRICE);
        vm.startPrank(alice);
        ft.approve(address(l), type(uint256).max);
        l.enter(10);
        vm.stopPrank();
        assertEq(l.getRound(1).entered, 10 * PRICE * 99 / 100);
        assertEq(ft.balanceOf(address(l)), l.liabilities());
        vm.warp(l.getRound(1).endTime);
        l.closeRound();
        r2.fulfill(r2.lastRequestId(), 1);
        l.claim(1);
        // contract never owes more than it holds
        assertGe(ft.balanceOf(address(l)), l.liabilities());
    }

    // ------------------------------------------------------------------ permit

    function test_EnterWithPermit() public {
        PermitToken pt = new PermitToken();
        BurnLotto.Config memory c = defaultConfig();
        c.token = IERC20(address(pt));
        BurnLotto l = new BurnLotto(c);
        (address signer, uint256 pk) = makeAddrAndKey("permitter");
        pt.mint(signer, 10 * PRICE);
        uint256 value = 3 * PRICE;
        bytes32 digest = _permitDigest(pt, signer, address(l), value, 0, block.timestamp + 1 hours);
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(pk, digest);
        vm.prank(signer);
        l.enterWithPermit(3, block.timestamp + 1 hours, v, r, s);
        assertEq(l.ticketsOf(1, signer), 3);
    }

    function test_EnterForWithPermit_FullyGasless() public {
        PermitToken pt = new PermitToken();
        BurnLotto.Config memory c = defaultConfig();
        c.token = IERC20(address(pt));
        BurnLotto l = new BurnLotto(c);
        (address signer, uint256 pk) = makeAddrAndKey("gasless");
        pt.mint(signer, 10 * PRICE);
        uint256 dl = block.timestamp + 1 hours;
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(pk, _permitDigest(pt, signer, address(l), 2 * PRICE, 0, dl));
        BurnLotto.EnterRequest memory req = BurnLotto.EnterRequest(signer, 2, 0, dl);
        bytes memory sig = _sign(pk, l.hashEnterRequest(req));
        vm.prank(carol); // relayer
        l.enterForWithPermit(req, sig, dl, v, r, s);
        assertEq(l.ticketsOf(1, signer), 2);
        assertEq(pt.balanceOf(signer), 8 * PRICE);
    }

    function test_PermitFrontrun_DoesNotBlockEntry() public {
        PermitToken pt = new PermitToken();
        BurnLotto.Config memory c = defaultConfig();
        c.token = IERC20(address(pt));
        BurnLotto l = new BurnLotto(c);
        (address signer, uint256 pk) = makeAddrAndKey("frontrun");
        pt.mint(signer, 10 * PRICE);
        uint256 dl = block.timestamp + 1 hours;
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(pk, _permitDigest(pt, signer, address(l), PRICE, 0, dl));
        pt.permit(signer, address(l), PRICE, dl, v, r, s); // attacker uses permit first
        vm.prank(signer);
        l.enterWithPermit(1, dl, v, r, s); // permit fails silently, allowance exists
        assertEq(l.ticketsOf(1, signer), 1);
    }

    // ------------------------------------------------------------------ relayed entries

    function test_EnterFor_ValidSignature() public {
        (address p, uint256 pk) = makeAddrAndKey("player");
        _fund(p);
        BurnLotto.EnterRequest memory req = BurnLotto.EnterRequest(p, 4, 0, block.timestamp + 1 hours);
        bytes memory sig = _sign(pk, lotto.hashEnterRequest(req));
        uint256 relayerBal = token.balanceOf(carol);
        vm.prank(carol);
        lotto.enterFor(req, sig);
        assertEq(lotto.ticketsOf(1, p), 4);
        assertEq(lotto.nonces(p), 1);
        assertEq(token.balanceOf(carol), relayerBal); // relayer pays no tokens
        assertEq(lotto.ownerOfTicket(1, 0), p);
    }

    function test_EnterFor_ReplayRejected() public {
        (address p, uint256 pk) = makeAddrAndKey("player");
        _fund(p);
        BurnLotto.EnterRequest memory req = BurnLotto.EnterRequest(p, 1, 0, block.timestamp + 1 hours);
        bytes memory sig = _sign(pk, lotto.hashEnterRequest(req));
        lotto.enterFor(req, sig);
        vm.expectRevert(abi.encodeWithSelector(Nonces.InvalidAccountNonce.selector, p, 1));
        lotto.enterFor(req, sig);
    }

    function test_EnterFor_WrongSigner() public {
        (address p,) = makeAddrAndKey("player");
        (, uint256 evilPk) = makeAddrAndKey("evil");
        _fund(p);
        BurnLotto.EnterRequest memory req = BurnLotto.EnterRequest(p, 1, 0, block.timestamp + 1 hours);
        bytes memory sig = _sign(evilPk, lotto.hashEnterRequest(req));
        vm.expectRevert(BurnLotto.InvalidSignature.selector);
        lotto.enterFor(req, sig);
    }

    function test_EnterFor_TamperedTickets() public {
        (address p, uint256 pk) = makeAddrAndKey("player");
        _fund(p);
        BurnLotto.EnterRequest memory req = BurnLotto.EnterRequest(p, 1, 0, block.timestamp + 1 hours);
        bytes memory sig = _sign(pk, lotto.hashEnterRequest(req));
        req.tickets = 100;
        vm.expectRevert(BurnLotto.InvalidSignature.selector);
        lotto.enterFor(req, sig);
    }

    function test_EnterFor_Expired() public {
        (address p, uint256 pk) = makeAddrAndKey("player");
        _fund(p);
        BurnLotto.EnterRequest memory req = BurnLotto.EnterRequest(p, 1, 0, block.timestamp + 1 hours);
        bytes memory sig = _sign(pk, lotto.hashEnterRequest(req));
        vm.warp(block.timestamp + 2 hours);
        vm.expectRevert(BurnLotto.RequestExpired.selector);
        lotto.enterFor(req, sig);
    }

    function test_EnterFor_OutOfOrderNonce() public {
        (address p, uint256 pk) = makeAddrAndKey("player");
        _fund(p);
        BurnLotto.EnterRequest memory req = BurnLotto.EnterRequest(p, 1, 1, block.timestamp + 1 hours);
        bytes memory sig = _sign(pk, lotto.hashEnterRequest(req));
        vm.expectRevert(abi.encodeWithSelector(Nonces.InvalidAccountNonce.selector, p, 0));
        lotto.enterFor(req, sig);
    }

    function test_EnterFor_DisabledByOwner() public {
        vm.prank(owner);
        lotto.setRelayedEntriesEnabled(false);
        (address p, uint256 pk) = makeAddrAndKey("player");
        _fund(p);
        BurnLotto.EnterRequest memory req = BurnLotto.EnterRequest(p, 1, 0, block.timestamp + 1 hours);
        bytes memory sig = _sign(pk, lotto.hashEnterRequest(req));
        vm.expectRevert(BurnLotto.RelayedEntriesDisabled.selector);
        lotto.enterFor(req, sig);
    }

    function test_EnterFor_CrossContractReplayRejected() public {
        BurnLotto other = new BurnLotto(defaultConfig());
        (address p, uint256 pk) = makeAddrAndKey("player");
        _fund(p);
        vm.prank(p);
        token.approve(address(other), type(uint256).max);
        BurnLotto.EnterRequest memory req = BurnLotto.EnterRequest(p, 1, 0, block.timestamp + 1 hours);
        bytes memory sig = _sign(pk, lotto.hashEnterRequest(req));
        vm.expectRevert(BurnLotto.InvalidSignature.selector);
        other.enterFor(req, sig);
    }

    function test_EnterFor_ERC1271SmartWallet() public {
        (address signer, uint256 pk) = makeAddrAndKey("walletOwner");
        MockSmartWallet w = new MockSmartWallet(signer);
        token.mint(address(w), 10 * PRICE);
        w.approve(IERC20(address(token)), address(lotto), type(uint256).max);
        BurnLotto.EnterRequest memory req = BurnLotto.EnterRequest(address(w), 2, 0, block.timestamp + 1 hours);
        bytes memory sig = _sign(pk, lotto.hashEnterRequest(req));
        lotto.enterFor(req, sig);
        assertEq(lotto.ticketsOf(1, address(w)), 2);
    }

    // ------------------------------------------------------------------ automation

    function test_Upkeep_FullCycle() public {
        (bool need,) = lotto.checkUpkeep("");
        assertFalse(need);
        _enter(alice, 2);
        _endRound();
        bytes memory data;
        (need, data) = lotto.checkUpkeep("");
        assertTrue(need);
        (uint8 a, uint256 rid) = abi.decode(data, (uint8, uint256));
        assertEq(a, lotto.ACTION_CLOSE());
        assertEq(rid, 1);
        lotto.performUpkeep(data);
        assertEq(lotto.pendingDrawRound(), 1);

        (need,) = lotto.checkUpkeep("");
        assertFalse(need); // waiting on VRF

        vm.warp(block.timestamp + 1 days);
        (need, data) = lotto.checkUpkeep("");
        (a,) = abi.decode(data, (uint8, uint256));
        assertEq(a, lotto.ACTION_RETRY());
        lotto.performUpkeep(data);
        rng.fulfill(rng.lastRequestId(), 1);

        vm.warp(block.timestamp + 31 days);
        (need, data) = lotto.checkUpkeep("");
        assertTrue(need);
        // round 2 (empty) ended too: close has priority over expiry
        (a,) = abi.decode(data, (uint8, uint256));
        assertEq(a, lotto.ACTION_CLOSE());
        lotto.performUpkeep(data);
        (need, data) = lotto.checkUpkeep("");
        (a, rid) = abi.decode(data, (uint8, uint256));
        assertEq(a, lotto.ACTION_EXPIRE());
        assertEq(rid, 1);
        lotto.performUpkeep(data);
        assertTrue(lotto.getRound(1).prizeExpired);
        assertGt(lotto.expiryCursor(), 1);
    }

    function test_PerformUpkeep_RevalidatesAndRejectsBadData() public {
        vm.expectRevert(BurnLotto.RoundNotEnded.selector);
        lotto.performUpkeep(abi.encode(uint8(1), uint256(1)));
        vm.expectRevert(BurnLotto.NothingToDo.selector);
        lotto.performUpkeep(abi.encode(uint8(9), uint256(1)));
        vm.expectRevert(BurnLotto.NotDrawn.selector);
        lotto.performUpkeep(abi.encode(uint8(3), uint256(1)));
    }

    // ------------------------------------------------------------------ helpers

    function _sign(uint256 pk, bytes32 digest) internal pure returns (bytes memory) {
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(pk, digest);
        return abi.encodePacked(r, s, v);
    }

    function _permitDigest(PermitToken pt, address o, address spender, uint256 value, uint256 nonce, uint256 dl)
        internal
        view
        returns (bytes32)
    {
        bytes32 structHash = keccak256(
            abi.encode(
                keccak256("Permit(address owner,address spender,uint256 value,uint256 nonce,uint256 deadline)"),
                o,
                spender,
                value,
                nonce,
                dl
            )
        );
        return keccak256(abi.encodePacked("\x19\x01", pt.DOMAIN_SEPARATOR(), structHash));
    }
}
