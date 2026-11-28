// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {BaseTest} from "./Base.t.sol";
import {BurnLotto} from "../src/BurnLotto.sol";
import {IRandomnessProvider} from "../src/interfaces/IRandomnessProvider.sol";
import {MockRandomness} from "./mocks/Mocks.sol";

contract BurnLottoFuzzTest is BaseTest {
    /// Random purchases by 4 players; every ticket must map to the buyer computed by a
    /// naive linear model, and the winner must be the owner of word % total.
    function testFuzz_TicketMappingMatchesLinearModel(uint8[24] memory buys, uint256 word, uint256 probe) public {
        address[4] memory players = [alice, bob, carol, makeAddr("dave")];
        _fund(players[3]);
        address[] memory model = new address[](24 * 20);
        uint256 total;
        for (uint256 i; i < buys.length; ++i) {
            uint256 n = uint256(buys[i]) % 20; // 0..19
            if (n == 0) continue;
            address p = players[uint256(buys[i]) % 4];
            _enter(p, n);
            for (uint256 k; k < n; ++k) {
                model[total + k] = p;
            }
            total += n;
        }
        vm.assume(total > 0);
        assertEq(lotto.getRound(1).totalTickets, total);

        uint256 t = probe % total;
        assertEq(lotto.ownerOfTicket(1, t), model[t]);
        assertEq(lotto.ownerOfTicket(1, 0), model[0]);
        assertEq(lotto.ownerOfTicket(1, total - 1), model[total - 1]);

        // per-player ranges cover exactly their ticket count
        for (uint256 j; j < 4; ++j) {
            (uint256[] memory f, uint256[] memory l) = lotto.getPlayerRanges(1, players[j]);
            uint256 sum;
            for (uint256 k; k < f.length; ++k) {
                sum += l[k] - f[k] + 1;
                assertEq(lotto.ownerOfTicket(1, f[k]), players[j]);
                assertEq(lotto.ownerOfTicket(1, l[k]), players[j]);
            }
            assertEq(sum, lotto.ticketsOf(1, players[j]));
        }

        uint256 id = _closeAndDraw(word);
        BurnLotto.Round memory r = lotto.getRound(id);
        assertEq(r.winningTicket, word % total);
        assertEq(r.winner, model[word % total]);
    }

    /// Any valid split: prize + burn + gas + fee == pot, and the contract keeps exactly the prize.
    function testFuzz_SplitConservesPot(uint16 w, uint16 g, uint16 f, uint32 tickets, uint96 donation) public {
        w = uint16(bound(w, 0, 10_000));
        g = uint16(bound(g, 0, 10_000 - w));
        f = uint16(bound(f, 0, 10_000 - w - g));
        uint16 b = 10_000 - w - g - f;
        tickets = uint32(bound(tickets, 1, 5_000));

        BurnLotto.Config memory c = defaultConfig();
        c.winnerBps = w;
        c.gasPoolBps = g;
        c.feeBps = f;
        c.burnBps = b;
        c.feeRecipient = feeTo;
        c.ticketPrice = 1e18 + 7; // odd price to exercise rounding
        MockRandomness r2 = new MockRandomness();
        c.randomness = IRandomnessProvider(address(r2));
        BurnLotto l = new BurnLotto(c);
        r2.setConsumer(address(l));
        token.mint(alice, uint256(tickets) * c.ticketPrice + donation + 1);
        vm.startPrank(alice);
        token.approve(address(l), type(uint256).max);
        l.enter(tickets);
        if (donation > 0) l.donate(donation);
        vm.stopPrank();

        uint256 pot = l.potOf(1);
        vm.warp(l.getRound(1).endTime);
        l.closeRound();
        r2.fulfill(r2.lastRequestId(), uint256(keccak256(abi.encode(w, g, f))));
        BurnLotto.Round memory r = l.getRound(1);
        assertEq(r.prize + r.burned + r.gasPool + r.fee, pot);
        assertEq(token.balanceOf(address(l)), r.prize);
        assertEq(token.balanceOf(DEAD), r.burned);
        assertEq(l.liabilities(), r.prize);
    }

    /// Late closes always produce an end time on the original weekly grid, in the future.
    function testFuzz_ScheduleGrid(uint32 lateBy) public {
        uint64 end1 = lotto.getRound(1).endTime;
        vm.warp(uint256(end1) + lateBy);
        lotto.closeRound();
        uint64 end2 = lotto.getRound(2).endTime;
        assertGt(end2, block.timestamp);
        assertEq((end2 - end1) % WEEK, 0);
        assertLe(end2 - block.timestamp, WEEK);
    }
}
