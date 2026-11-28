// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {Ownable2Step} from "@openzeppelin/contracts/access/Ownable2Step.sol";

import {IRandomnessProvider, IRandomnessConsumer} from "../src/interfaces/IRandomnessProvider.sol";

/// @title BlockhashRandomnessProvider  (UNSUPPORTED — not for production)
/// @dev   This file lives in `extras/` and is not part of the supported SHIB-on-Ethereum
///        deployment. Do not use it on mainnet. See extras/README.md and docs/SHIBARIUM-NOTES.md.
/// @notice Randomness for chains without Chainlink VRF (e.g. Shibarium, Puppynet).
///
///         Two modes:
///         1. Blockhash-only (operator == address(0)):
///            seed = keccak256(blockhash(targetBlock), requestId, chainid, this)
///            where targetBlock = request block + delayBlocks. Anyone can fulfill once
///            targetBlock is mined and while it is within the last 256 blocks.
///         2. Commit-reveal + blockhash (operator set):
///            Before a draw the operator commits keccak256(secret). The commitment is bound
///            to the next request. Fulfillment requires revealing `secret`, and
///            seed = keccak256(secret, blockhash(targetBlock), requestId, chainid, this).
///            Neither the operator (secret fixed before the block exists) nor the block
///            producer (doesn't know the secret) can compute the outcome alone.
///
///         KNOWN WEAKNESSES (why this is weaker than VRF):
///         * Block producers can influence or withhold blocks (mode 1: they can try
///           alternative blocks if a prize is worth more than a block reward).
///         * In mode 2 the operator can refuse to reveal an unfavourable result; the
///           lotto's timeout then re-requests (a "free reroll" for the operator). Use mode 2
///           only with a trusted/neutral operator, or accept the risk.
///         * If nobody fulfills within 256 blocks the blockhash is gone; the lotto times
///           out and re-requests.
///         * On Arbitrum `block.number`/`blockhash` follow L1 semantics; do NOT use this
///           provider there (VRF is available on Arbitrum anyway).
contract BlockhashRandomnessProvider is IRandomnessProvider, Ownable2Step {
    struct Request {
        uint64 targetBlock;
        bool fulfilled;
        bytes32 commitment;
    }

    uint64 public immutable delayBlocks;
    address public consumer;
    address public operator; // 0 = blockhash-only mode
    bytes32 public nextCommitment;
    uint256 public requestCount;
    mapping(uint256 => Request) public requests;

    event ConsumerSet(address consumer);
    event OperatorSet(address operator);
    event Committed(bytes32 commitment);
    event RandomnessRequested(uint256 indexed requestId, uint64 targetBlock, bytes32 commitment);
    event RandomnessFulfilled(uint256 indexed requestId, uint256 randomWord);

    error OnlyConsumer();
    error OnlyOperator();
    error ConsumerAlreadySet();
    error ZeroAddress();
    error NoCommitment();
    error AlreadyFulfilled();
    error UnknownRequest();
    error TooEarly();
    error BlockhashUnavailable();
    error BadSecret();
    error InvalidDelay();

    constructor(uint64 delayBlocks_, address operator_, address owner_) Ownable(owner_) {
        if (delayBlocks_ == 0 || delayBlocks_ > 200) revert InvalidDelay();
        delayBlocks = delayBlocks_;
        operator = operator_;
        emit OperatorSet(operator_);
    }

    function setConsumer(address consumer_) external onlyOwner {
        if (consumer != address(0)) revert ConsumerAlreadySet();
        if (consumer_ == address(0)) revert ZeroAddress();
        consumer = consumer_;
        emit ConsumerSet(consumer_);
    }

    /// @notice Switch mode / operator. Only affects future requests.
    function setOperator(address operator_) external onlyOwner {
        operator = operator_;
        nextCommitment = bytes32(0);
        emit OperatorSet(operator_);
    }

    /// @notice Operator commits keccak256(abi.encode(secret)) for the next request.
    function commit(bytes32 commitment) external {
        if (msg.sender != operator) revert OnlyOperator();
        nextCommitment = commitment;
        emit Committed(commitment);
    }

    /// @inheritdoc IRandomnessProvider
    function requestRandomness() external override returns (uint256 requestId) {
        if (msg.sender != consumer) revert OnlyConsumer();
        bytes32 c;
        if (operator != address(0)) {
            c = nextCommitment;
            if (c == bytes32(0)) revert NoCommitment(); // lotto catches; retry after commit
            nextCommitment = bytes32(0);
        }
        requestId = ++requestCount;
        uint64 target = uint64(block.number) + delayBlocks;
        requests[requestId] = Request({targetBlock: target, fulfilled: false, commitment: c});
        emit RandomnessRequested(requestId, target, c);
    }

    /// @notice Deliver randomness. Mode 1: anyone, `secret` ignored. Mode 2: needs the
    ///         secret matching the commitment (anyone holding it may submit).
    function fulfill(uint256 requestId, bytes32 secret) external {
        Request storage q = requests[requestId];
        if (q.targetBlock == 0) revert UnknownRequest();
        if (q.fulfilled) revert AlreadyFulfilled();
        if (block.number <= q.targetBlock) revert TooEarly();
        bytes32 bh = blockhash(q.targetBlock);
        if (bh == bytes32(0)) revert BlockhashUnavailable();
        bytes32 seed;
        if (q.commitment != bytes32(0)) {
            if (keccak256(abi.encode(secret)) != q.commitment) revert BadSecret();
            seed = keccak256(abi.encode(secret, bh, requestId, block.chainid, address(this)));
        } else {
            seed = keccak256(abi.encode(bh, requestId, block.chainid, address(this)));
        }
        q.fulfilled = true;
        uint256 word = uint256(seed);
        emit RandomnessFulfilled(requestId, word);
        IRandomnessConsumer(consumer).onRandomness(requestId, word);
    }

    /// @notice Whether `requestId` can be fulfilled right now.
    function isFulfillable(uint256 requestId) external view returns (bool) {
        Request storage q = requests[requestId];
        return q.targetBlock != 0 && !q.fulfilled && block.number > q.targetBlock
            && block.number - q.targetBlock <= 256;
    }

    function providerName() external view override returns (string memory) {
        return operator == address(0) ? "Blockhash (weaker fallback)" : "Commit-reveal + blockhash (weaker fallback)";
    }
}
