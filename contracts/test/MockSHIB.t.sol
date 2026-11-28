// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {MockSHIB} from "../src/mocks/MockSHIB.sol";

contract MockSHIBTest is Test {
    event Transfer(address indexed from, address indexed to, uint256 value);

    MockSHIB internal token;
    address internal alice = address(0xA11CE);

    function setUp() public {
        token = new MockSHIB();
        token.transfer(alice, 1_000 ether);
    }

    function test_Burn_ReducesTotalSupplyAndEmitsTransferToZero() public {
        uint256 supply = token.totalSupply();
        vm.expectEmit(true, true, false, true, address(token));
        emit Transfer(alice, address(0), 40 ether);
        vm.prank(alice);
        token.burn(40 ether);
        assertEq(token.balanceOf(alice), 960 ether);
        assertEq(token.totalSupply(), supply - 40 ether);
    }

    function test_NoPermitSurface() public {
        (bool ok,) = address(token).call(abi.encodeWithSignature("nonces(address)", alice));
        assertFalse(ok);
        (ok,) = address(token)
            .call(
                abi.encodeWithSignature(
                    "permit(address,address,uint256,uint256,uint8,bytes32,bytes32)",
                    alice,
                    address(this),
                    1,
                    block.timestamp + 1,
                    uint8(0),
                    bytes32(0),
                    bytes32(0)
                )
            );
        assertFalse(ok);
    }
}
