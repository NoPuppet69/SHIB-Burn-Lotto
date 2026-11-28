// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {VRFCoordinatorV2_5Mock} from "@chainlink/contracts/src/v0.8/vrf/mocks/VRFCoordinatorV2_5Mock.sol";
import {BaseTest} from "./Base.t.sol";
import {BurnLotto} from "../src/BurnLotto.sol";
import {ChainlinkVRFV25Provider} from "../src/randomness/ChainlinkVRFV25Provider.sol";
import {IRandomnessProvider} from "../src/interfaces/IRandomnessProvider.sol";

/// End-to-end tests against Chainlink's own VRFCoordinatorV2_5Mock.
contract ChainlinkVRFProviderTest is BaseTest {
    VRFCoordinatorV2_5Mock coord;
    ChainlinkVRFV25Provider vrf;
    BurnLotto vlotto;
    uint256 subId;
    bytes32 constant KEY_HASH = 0x787d74caea10b2b357790d5b5247c2f63d1d91572a9846f780606e4d953677ae;

    function setUp() public override {
        super.setUp();
        coord = new VRFCoordinatorV2_5Mock(0.1 ether, 1e9, 4e15);
        subId = coord.createSubscription();
        coord.fundSubscription(subId, 100 ether);
        vrf = new ChainlinkVRFV25Provider(address(coord), KEY_HASH, subId, 500_000, 3, false, owner);
        coord.addConsumer(subId, address(vrf));

        BurnLotto.Config memory c = defaultConfig();
        c.randomness = IRandomnessProvider(address(vrf));
        vlotto = new BurnLotto(c);
        vm.prank(owner);
        vrf.setConsumer(address(vlotto));
        for (uint256 i; i < 3; ++i) {
            address p = [alice, bob, carol][i];
            vm.prank(p);
            token.approve(address(vlotto), type(uint256).max);
        }
    }

    function _closeV() internal returns (uint256 reqId) {
        vm.warp(vlotto.getRound(vlotto.currentRoundId()).endTime);
        vlotto.closeRound();
        reqId = vlotto.getRound(vlotto.pendingDrawRound()).requestId;
    }

    function test_EndToEnd_LinkPayment() public {
        vm.prank(alice);
        vlotto.enter(10);
        vm.prank(bob);
        vlotto.enter(10);
        uint256 reqId = _closeV();
        assertGt(reqId, 0);
        coord.fulfillRandomWords(reqId, address(vrf));
        BurnLotto.Round memory r = vlotto.getRound(1);
        assertEq(uint8(r.status), uint8(BurnLotto.RoundStatus.Settled)); // settled in callback
        uint256 expectedWord = uint256(keccak256(abi.encode(reqId, uint256(0))));
        assertEq(r.randomWord, expectedWord);
        assertEq(r.winningTicket, expectedWord % 20);
        assertEq(r.winner, r.winningTicket < 10 ? alice : bob);
        assertEq(token.balanceOf(DEAD), r.burned);
        vlotto.claim(1);
    }

    function test_EndToEnd_NativePayment() public {
        vm.prank(owner);
        vrf.setParams(KEY_HASH, subId, 500_000, 3, true);
        coord.fundSubscriptionWithNative{value: 10 ether}(subId);
        vm.prank(alice);
        vlotto.enter(3);
        uint256 reqId = _closeV();
        uint256[] memory words = new uint256[](1);
        words[0] = 2;
        coord.fulfillRandomWordsWithOverride(reqId, address(vrf), words);
        assertEq(vlotto.getRound(1).winner, alice);
        assertEq(vlotto.getRound(1).winningTicket, 2);
    }

    function test_LowCallbackGas_DrawRecorded_SettleLater() public {
        // Many ranges + low gas: Drawn may be recorded but settlement deferred, or the
        // callback fails entirely; either way funds are safe and the flow can continue.
        vm.prank(owner);
        vrf.setParams(KEY_HASH, subId, 120_000, 3, false);
        for (uint256 i; i < 40; ++i) {
            vm.prank([alice, bob, carol][i % 3]);
            vlotto.enter(1);
        }
        uint256 reqId = _closeV();
        coord.fulfillRandomWords(reqId, address(vrf));
        BurnLotto.Round memory r = vlotto.getRound(1);
        if (r.status == BurnLotto.RoundStatus.Drawn) {
            vlotto.settle(1);
        } else {
            assertEq(uint8(r.status), uint8(BurnLotto.RoundStatus.Drawing));
            vm.prank(owner);
            vrf.setParams(KEY_HASH, subId, 500_000, 3, false);
            vm.warp(block.timestamp + 1 days);
            vlotto.retryDraw();
            coord.fulfillRandomWords(vlotto.getRound(1).requestId, address(vrf));
        }
        assertEq(uint8(vlotto.getRound(1).status), uint8(BurnLotto.RoundStatus.Settled));
        assertEq(token.balanceOf(address(vlotto)), vlotto.getRound(1).prize);
    }

    function test_CoordinatorRevert_IsCaught_RetryWorks() public {
        // A coordinator revert (e.g. consumer removed) is caught by the lotto.
        coord.removeConsumer(subId, address(vrf));
        vm.prank(alice);
        vlotto.enter(1);
        vm.warp(vlotto.getRound(1).endTime);
        vlotto.closeRound();
        assertEq(vlotto.getRound(1).requestId, 0);
        coord.addConsumer(subId, address(vrf));
        vlotto.retryDraw();
        uint256 reqId = vlotto.getRound(1).requestId;
        assertGt(reqId, 0);
        coord.fulfillRandomWords(reqId, address(vrf));
        assertEq(vlotto.getRound(1).winner, alice);
    }

    function test_OnlyCoordinatorCanFulfill() public {
        uint256[] memory w = new uint256[](1);
        vm.expectRevert(
            abi.encodeWithSelector(ChainlinkVRFV25Provider.OnlyCoordinator.selector, address(this), address(coord))
        );
        vrf.rawFulfillRandomWords(1, w);
    }

    function test_OnlyConsumerCanRequest() public {
        vm.expectRevert(ChainlinkVRFV25Provider.OnlyConsumer.selector);
        vrf.requestRandomness();
    }

    function test_ConsumerSetOnce() public {
        vm.prank(owner);
        vm.expectRevert(ChainlinkVRFV25Provider.ConsumerAlreadySet.selector);
        vrf.setConsumer(alice);
    }

    function test_ParamsOnlyOwner() public {
        vm.expectRevert();
        vrf.setParams(KEY_HASH, subId, 1, 1, false);
        assertEq(vrf.providerName(), "Chainlink VRF v2.5");
    }
}
