// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

/// @notice Subset of the Uniswap V2 Router02 interface. The supported deployment uses
/// Uniswap V2 on Ethereum. Only token->token swaps are used, so V2 forks that rename the
/// `...ForETH` functions still work if a fork retargets the router address.
interface IUniswapV2RouterLike {
    function getAmountsOut(uint256 amountIn, address[] calldata path) external view returns (uint256[] memory amounts);

    function swapExactTokensForTokensSupportingFeeOnTransferTokens(
        uint256 amountIn,
        uint256 amountOutMin,
        address[] calldata path,
        address to,
        uint256 deadline
    ) external;
}

/// @notice Wrapped native token (WETH9 / WBNB / WPOL / WAVAX / WBONE ...).
interface IWrappedNative {
    function deposit() external payable;
    function withdraw(uint256 amount) external;
}
