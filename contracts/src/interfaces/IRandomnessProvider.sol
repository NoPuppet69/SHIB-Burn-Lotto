// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

/// @title IRandomnessProvider
/// @notice Pluggable randomness source for BurnLotto.
/// @dev Contract for implementers:
///  * `requestRandomness()` is called by the consumer (the lotto) only. It MUST return a
///    non-zero id that is unique for the provider's lifetime.
///  * Delivery MUST be asynchronous: the provider later calls
///    `IRandomnessConsumer(consumer).onRandomness(id, word)` in a *separate* transaction.
///  * Providers may revert from `requestRandomness()` (e.g. unfunded subscription); the
///    lotto catches that and lets anyone retry.
interface IRandomnessProvider {
    function requestRandomness() external returns (uint256 requestId);

    /// @notice Human-readable name, shown in the UI (e.g. "Chainlink VRF v2.5").
    function providerName() external view returns (string memory);
}

/// @notice Implemented by the lotto; called by the provider with the random word.
interface IRandomnessConsumer {
    function onRandomness(uint256 requestId, uint256 randomWord) external;
}
