// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

/// @notice Tokens with a self-burn function (OpenZeppelin ERC20Burnable style).
/// @dev Mainnet SHIB implements `burn(uint256)` (selector 0x42966c68): a public self-burn
///      that reduces totalSupply and emits Transfer(from, address(0), amount). The shipped
///      Ethereum-mainnet / Sepolia / local configs set `useTokenBurn = true`. Set it false
///      to transfer the burn share to `burnAddress` instead (tokens with no burn(), or if
///      you prefer dead-address accounting).
interface IBurnableToken {
    function burn(uint256 amount) external;
}
