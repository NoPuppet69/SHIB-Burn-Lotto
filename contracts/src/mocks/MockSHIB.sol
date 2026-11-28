// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";

/// @notice Testnet stand-in for mainnet SHIB: 18 decimals, public `burn(uint256)`
///         (self-burn; reduces totalSupply; emits Transfer to address(0)), no permit,
///         no pause, no owner, no blacklist. Open faucet for testing only.
contract MockSHIB is ERC20 {
    uint256 public constant FAUCET_AMOUNT = 100_000_000 ether;

    constructor() ERC20("Mock SHIBA INU", "mSHIB") {
        _mint(msg.sender, 1_000_000_000_000 ether);
    }

    /// @notice Anyone can mint 100M mSHIB to themselves (testnets only!).
    function faucet() external {
        _mint(msg.sender, FAUCET_AMOUNT);
    }

    /// @notice Destroy `amount` of the caller's tokens and reduce totalSupply.
    function burn(uint256 amount) external {
        _burn(msg.sender, amount);
    }
}
