// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {BurnLotto} from "../../src/BurnLotto.sol";
import {IRandomnessProvider} from "../../src/interfaces/IRandomnessProvider.sol";
import {MockToken, MockRandomness} from "../mocks/Mocks.sol";

contract LottoHandler is Test {
    BurnLotto public lotto;
    MockToken public token;
    MockRandomness public rng;
    address[] public actors;

    uint256 public ghostTicketsSold;
    uint256 public ghostEnteredTokens;
    uint256 public ghostDonated;
    uint256 public ghostClaimed;
    mapping(uint256 => uint256) public ghostTicketsByRound;

    constructor(BurnLotto l, MockToken t, MockRandomness r) {
        lotto = l;
        token = t;
        rng = r;
        for (uint256 i; i < 5; ++i) {
            address a = address(uint160(0xA11CE + i));
            actors.push(a);
            t.mint(a, 1e40);
            vm.prank(a);
            t.approve(address(l), type(uint256).max);
        }
    }

    function enter(uint256 actorSeed, uint256 n) external {
        n = bound(n, 1, 50);
        address a = actors[actorSeed % actors.length];
        uint256 id = lotto.currentRoundId();
        if (block.timestamp >= lotto.getRound(id).endTime) return;
        vm.prank(a);
        lotto.enter(n);
        ghostTicketsSold += n;
        ghostTicketsByRound[id] += n;
        ghostEnteredTokens += n * lotto.ticketPrice();
    }

    function donate(uint256 actorSeed, uint256 amt) external {
        amt = bound(amt, 1, 1e30);
        vm.prank(actors[actorSeed % actors.length]);
        lotto.donate(amt);
        ghostDonated += amt;
    }

    function warp(uint256 secs) external {
        secs = bound(secs, 1, 10 days);
        vm.warp(block.timestamp + secs);
    }

    function close() external {
        uint256 id = lotto.currentRoundId();
        if (block.timestamp < lotto.getRound(id).endTime || lotto.pendingDrawRound() != 0) return;
        lotto.closeRound();
    }

    function fulfill(uint256 word) external {
        uint256 p = lotto.pendingDrawRound();
        if (p == 0) return;
        uint256 req = lotto.getRound(p).requestId;
        if (req == 0) return;
        rng.fulfill(req, word);
    }

    function retry() external {
        uint256 p = lotto.pendingDrawRound();
        if (p == 0) return;
        BurnLotto.Round memory r = lotto.getRound(p);
        if (r.requestId != 0 && block.timestamp < r.drawRequestedAt + lotto.randomnessTimeout()) return;
        lotto.retryDraw();
    }

    function claim(uint256 seed) external {
        uint256 cur = lotto.currentRoundId();
        uint256 id = bound(seed, 1, cur);
        if (!lotto.isClaimable(id)) return;
        uint256 prize = lotto.getRound(id).prize;
        lotto.claim(id);
        ghostClaimed += prize;
    }

    function expire(uint256 seed) external {
        uint256 cur = lotto.currentRoundId();
        uint256 id = bound(seed, 1, cur);
        BurnLotto.Round memory r = lotto.getRound(id);
        if (
            r.status != BurnLotto.RoundStatus.Settled || r.prize == 0 || r.prizeClaimed || r.prizeExpired
                || block.timestamp <= r.claimDeadline
        ) return;
        lotto.expireUnclaimed(id);
    }

    function upkeep() external {
        (bool need, bytes memory data) = lotto.checkUpkeep("");
        if (need) lotto.performUpkeep(data);
    }

    function actorCount() external view returns (uint256) {
        return actors.length;
    }
}

contract BurnLottoInvariantTest is Test {
    BurnLotto lotto;
    MockToken token;
    MockRandomness rng;
    LottoHandler handler;
    address constant DEAD = 0x000000000000000000000000000000000000dEaD;
    address gasPool = address(0x6A5);
    address feeTo = address(0xFEE70);

    function setUp() public {
        vm.warp(1_700_000_000);
        token = new MockToken();
        rng = new MockRandomness();
        BurnLotto.Config memory c;
        c.token = IERC20(address(token));
        c.ticketPrice = 1_000_003 ether; // odd, to exercise rounding
        c.roundDuration = 7 days;
        c.claimWindow = 14 days;
        c.randomnessTimeout = 1 days;
        c.minTicketsPerEntry = 1;
        c.winnerBps = 5000;
        c.burnBps = 4300;
        c.gasPoolBps = 500;
        c.feeBps = 200;
        c.burnAddress = DEAD;
        c.gasPoolReceiver = gasPool;
        c.feeRecipient = feeTo;
        c.unclaimedPolicy = BurnLotto.UnclaimedPolicy.Rollover;
        c.relayedEntriesEnabled = false;
        c.randomness = IRandomnessProvider(address(rng));
        c.owner = address(this);
        lotto = new BurnLotto(c);
        rng.setConsumer(address(lotto));
        handler = new LottoHandler(lotto, token, rng);
        targetContract(address(handler));
    }

    /// entered + donated == burned + prizesPaid + gasPool + fees + liabilities
    function invariant_TokenConservation() public view {
        assertEq(
            lotto.totalEntered() + lotto.totalDonated(),
            lotto.totalBurned() + lotto.totalPrizesPaid() + lotto.totalGasPool() + lotto.totalFees()
                + lotto.liabilities()
        );
    }

    /// The contract always holds exactly what it owes (no FoT token here).
    function invariant_BalanceEqualsLiabilities() public view {
        assertEq(token.balanceOf(address(lotto)), lotto.liabilities());
    }

    /// External balances match the all-time counters.
    function invariant_ExternalBalancesMatchCounters() public view {
        assertEq(token.balanceOf(DEAD), lotto.totalBurned());
        assertEq(token.balanceOf(gasPool), lotto.totalGasPool());
        assertEq(token.balanceOf(feeTo), lotto.totalFees());
        assertEq(lotto.totalPrizesPaid(), handler.ghostClaimed());
    }

    function invariant_GhostTotals() public view {
        assertEq(lotto.totalEntered(), handler.ghostEnteredTokens());
        assertEq(lotto.totalDonated(), handler.ghostDonated());
    }

    /// Ticket bookkeeping: per round, ranges are contiguous from 0 and cover totalTickets;
    /// at most one draw pending; drawn winners own the winning ticket.
    function invariant_TicketsAndDraws() public view {
        uint256 cur = lotto.currentRoundId();
        uint256 sold;
        uint256 pendingCount;
        for (uint256 id = 1; id <= cur; ++id) {
            BurnLotto.Round memory r = lotto.getRound(id);
            sold += r.totalTickets;
            assertEq(r.totalTickets, handler.ghostTicketsByRound(id));
            uint256 n = lotto.rangeCount(id);
            if (n > 0) {
                (, uint256[] memory f, uint256[] memory l) = lotto.getRanges(id, 0, n);
                assertEq(f[0], 0);
                for (uint256 k = 1; k < n; ++k) {
                    assertEq(f[k], l[k - 1] + 1);
                }
                assertEq(l[n - 1], r.totalTickets - 1);
            }
            if (r.status == BurnLotto.RoundStatus.Drawing) pendingCount++;
            if (r.status == BurnLotto.RoundStatus.Settled && r.totalTickets > 0) {
                assertEq(r.winningTicket, r.randomWord % r.totalTickets);
                assertEq(lotto.ownerOfTicket(id, r.winningTicket), r.winner);
                assertEq(r.prize + r.burned + r.gasPool + r.fee, r.entered + r.bonus);
            }
            if (id < cur) assertTrue(r.status != BurnLotto.RoundStatus.Open);
        }
        assertLe(pendingCount, 1);
        assertEq(sold, handler.ghostTicketsSold());
        if (lotto.pendingDrawRound() != 0) {
            assertEq(uint8(lotto.getRound(lotto.pendingDrawRound()).status), uint8(BurnLotto.RoundStatus.Drawing));
        }
    }
}
