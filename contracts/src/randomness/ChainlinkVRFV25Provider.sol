// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {Ownable2Step} from "@openzeppelin/contracts/access/Ownable2Step.sol";
import {IVRFCoordinatorV2Plus} from "@chainlink/contracts/src/v0.8/vrf/dev/interfaces/IVRFCoordinatorV2Plus.sol";
import {VRFV2PlusClient} from "@chainlink/contracts/src/v0.8/vrf/dev/libraries/VRFV2PlusClient.sol";

import {IRandomnessProvider, IRandomnessConsumer} from "../interfaces/IRandomnessProvider.sol";

/// @title ChainlinkVRFV25Provider
/// @notice IRandomnessProvider backed by Chainlink VRF v2.5 (subscription method).
/// @dev Setup: create a VRF v2.5 subscription at vrf.chain.link, fund it (LINK or native),
///      add THIS contract as a consumer, then `setConsumer(lotto)` once.
///      The owner can tune operational parameters (key hash, gas limit, confirmations,
///      payment mode, subscription id). None of these let the owner choose the random
///      value: VRF output is verified on-chain by the coordinator.
contract ChainlinkVRFV25Provider is IRandomnessProvider, Ownable2Step {
    IVRFCoordinatorV2Plus public immutable coordinator;

    bytes32 public keyHash;
    uint256 public subscriptionId;
    uint32 public callbackGasLimit;
    uint16 public requestConfirmations;
    bool public nativePayment;

    address public consumer;

    event ConsumerSet(address indexed consumer);
    event ParamsUpdated(
        bytes32 keyHash,
        uint256 subscriptionId,
        uint32 callbackGasLimit,
        uint16 requestConfirmations,
        bool nativePayment
    );
    event RandomnessRequested(uint256 indexed requestId);
    event RandomnessFulfilled(uint256 indexed requestId, uint256 randomWord);

    error OnlyConsumer();
    error OnlyCoordinator(address have, address want);
    error ConsumerAlreadySet();
    error ZeroAddress();

    constructor(
        address coordinator_,
        bytes32 keyHash_,
        uint256 subscriptionId_,
        uint32 callbackGasLimit_,
        uint16 requestConfirmations_,
        bool nativePayment_,
        address owner_
    ) Ownable(owner_) {
        if (coordinator_ == address(0)) revert ZeroAddress();
        coordinator = IVRFCoordinatorV2Plus(coordinator_);
        _setParams(keyHash_, subscriptionId_, callbackGasLimit_, requestConfirmations_, nativePayment_);
    }

    /// @notice One-time link to the lotto (needed because the lotto takes the provider
    ///         address in its constructor).
    function setConsumer(address consumer_) external onlyOwner {
        if (consumer != address(0)) revert ConsumerAlreadySet();
        if (consumer_ == address(0)) revert ZeroAddress();
        consumer = consumer_;
        emit ConsumerSet(consumer_);
    }

    function setParams(
        bytes32 keyHash_,
        uint256 subscriptionId_,
        uint32 callbackGasLimit_,
        uint16 requestConfirmations_,
        bool nativePayment_
    ) external onlyOwner {
        _setParams(keyHash_, subscriptionId_, callbackGasLimit_, requestConfirmations_, nativePayment_);
    }

    /// @inheritdoc IRandomnessProvider
    // The coordinator returns the request id; the event must follow. Callbacks arrive
    // in a later transaction, not during this call.
    // slither-disable-next-line reentrancy-events
    function requestRandomness() external override returns (uint256 requestId) {
        if (msg.sender != consumer) revert OnlyConsumer();
        requestId = coordinator.requestRandomWords(
            VRFV2PlusClient.RandomWordsRequest({
                keyHash: keyHash,
                subId: subscriptionId,
                requestConfirmations: requestConfirmations,
                callbackGasLimit: callbackGasLimit,
                numWords: 1,
                extraArgs: VRFV2PlusClient._argsToBytes(VRFV2PlusClient.ExtraArgsV1({nativePayment: nativePayment}))
            })
        );
        emit RandomnessRequested(requestId);
    }

    /// @notice Called by the VRF coordinator (same selector as VRFConsumerBaseV2Plus).
    function rawFulfillRandomWords(uint256 requestId, uint256[] calldata randomWords) external {
        if (msg.sender != address(coordinator)) revert OnlyCoordinator(msg.sender, address(coordinator));
        emit RandomnessFulfilled(requestId, randomWords[0]);
        IRandomnessConsumer(consumer).onRandomness(requestId, randomWords[0]);
    }

    function providerName() external pure override returns (string memory) {
        return "Chainlink VRF v2.5";
    }

    function _setParams(bytes32 kh, uint256 sub, uint32 gasLimit, uint16 confs, bool native_) internal {
        keyHash = kh;
        subscriptionId = sub;
        callbackGasLimit = gasLimit;
        requestConfirmations = confs;
        nativePayment = native_;
        emit ParamsUpdated(kh, sub, gasLimit, confs, native_);
    }
}
