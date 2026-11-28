// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {IRandomnessProvider, IRandomnessConsumer} from "../interfaces/IRandomnessProvider.sol";

/// @title MockRandomnessProvider
/// @notice Local/testnet stand-in for Chainlink VRF. Anyone can fulfill a request with a
///         chosen word (or a derived one). **Not for production.** The deploy script will
///         only deploy this on chain id 31337 (anvil).
contract MockRandomnessProvider is IRandomnessProvider {
    address public consumer;
    uint256 public requestCount;
    mapping(uint256 => bool) public pending;

    event ConsumerSet(address consumer);
    event RandomnessRequested(uint256 indexed requestId);
    event RandomnessFulfilled(uint256 indexed requestId, uint256 randomWord);

    error OnlyConsumer();
    error ConsumerAlreadySet();
    error UnknownRequest();
    error AlreadyFulfilled();
    error ZeroAddress();

    function setConsumer(address consumer_) external {
        if (consumer != address(0)) revert ConsumerAlreadySet();
        if (consumer_ == address(0)) revert ZeroAddress();
        consumer = consumer_;
        emit ConsumerSet(consumer_);
    }

    /// @inheritdoc IRandomnessProvider
    function requestRandomness() external override returns (uint256 requestId) {
        if (msg.sender != consumer) revert OnlyConsumer();
        requestId = ++requestCount;
        pending[requestId] = true;
        emit RandomnessRequested(requestId);
    }

    /// @notice Deliver `word` for `requestId`. Anyone may call this (local testing only).
    function fulfill(uint256 requestId, uint256 word) public {
        if (!pending[requestId]) revert UnknownRequest();
        pending[requestId] = false;
        emit RandomnessFulfilled(requestId, word);
        IRandomnessConsumer(consumer).onRandomness(requestId, word);
    }

    /// @notice Fulfil the latest pending request with `word`.
    function fulfillLatest(uint256 word) external {
        uint256 id = requestCount;
        if (id == 0 || !pending[id]) revert UnknownRequest();
        fulfill(id, word);
    }

    function providerName() external pure override returns (string memory) {
        return "Mock (local/testing only)";
    }
}
