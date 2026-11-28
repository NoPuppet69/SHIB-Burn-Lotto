// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IERC20Permit} from "@openzeppelin/contracts/token/ERC20/extensions/IERC20Permit.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {Ownable2Step} from "@openzeppelin/contracts/access/Ownable2Step.sol";
import {Pausable} from "@openzeppelin/contracts/utils/Pausable.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {EIP712} from "@openzeppelin/contracts/utils/cryptography/EIP712.sol";
import {SignatureChecker} from "@openzeppelin/contracts/utils/cryptography/SignatureChecker.sol";
import {Nonces} from "@openzeppelin/contracts/utils/Nonces.sol";

import {IRandomnessProvider, IRandomnessConsumer} from "./interfaces/IRandomnessProvider.sol";
import {IBurnableToken} from "./interfaces/IBurnableToken.sol";
import {IAutomationCompatible} from "./interfaces/IAutomationCompatible.sol";

/// @title BurnLotto
/// @notice Weekly (configurable) token burn + lottery. Holders buy tickets with an ERC-20
///         token. When a round ends a random ticket wins `winnerBps` of the pot, and the
///         rest is burned (sent to a burn address or burned via `burn()`), optionally
///         minus a gas-pool share and an operator fee.
/// @dev    Every address and parameter comes from the constructor (no hardcoded token or
///         oracle). The supported deployment is original SHIB on Ethereum mainnet with
///         Chainlink VRF v2.5. All timing uses `block.timestamp` (never `block.number`).
///
///         Trust model:
///         * The split, ticket price, token, burn target, randomness provider and timings are
///           immutable. The owner can never move pot or prize funds.
///         * The owner can only pause NEW entries (draws, settlement, claims and expiry keep
///           working) and toggle relayed (gasless) entries.
///         * Every lifecycle step (close, retry, settle, claim, expire) is permissionless.
///
///         Timing uses `block.timestamp` throughout (never `block.number`) because rounds,
///         claim windows and VRF timeouts are specified in seconds. A validator can skew a
///         timestamp by a few seconds; that does not materially affect a weekly draw or a
///         24-hour randomness timeout.
contract BurnLotto is
    Ownable2Step,
    Pausable,
    ReentrancyGuard,
    EIP712,
    Nonces,
    IRandomnessConsumer,
    IAutomationCompatible
{
    using SafeERC20 for IERC20;

    // ---------------------------------------------------------------------------------
    // Types
    // ---------------------------------------------------------------------------------

    uint256 public constant BPS = 10_000;
    uint64 public constant MIN_ROUND_DURATION = 1 minutes;
    uint64 public constant MAX_ROUND_DURATION = 365 days;
    uint64 public constant MIN_CLAIM_WINDOW = 1 hours;
    uint64 public constant MAX_CLAIM_WINDOW = 365 days;
    uint64 public constant MIN_RANDOMNESS_TIMEOUT = 10 minutes;
    uint64 public constant MAX_RANDOMNESS_TIMEOUT = 30 days;

    /// @notice What happens to a prize nobody claimed within the claim window.
    enum UnclaimedPolicy {
        Burn,
        Rollover
    }

    /// @notice Round lifecycle: Open -> Drawing -> Drawn -> Settled.
    /// A round with no tickets goes straight from Open to Settled (skipped).
    enum RoundStatus {
        None,
        Open,
        Drawing, // waiting for randomness
        Drawn, // winner known, split not executed yet
        Settled // burn/gas/fee paid out, prize claimable (or claimed/expired)
    }

    /// @notice Deployment configuration. Everything here is immutable after deployment.
    struct Config {
        IERC20 token; // ticket token (e.g. SHIB)
        uint256 ticketPrice; // token units per ticket
        uint64 roundDuration; // seconds; 7 days for a weekly draw
        uint64 firstRoundEnd; // unix time the first round ends (0 = now + roundDuration)
        uint64 claimWindow; // seconds the winner has to claim
        uint64 randomnessTimeout; // seconds before a stuck randomness request can be retried
        uint32 minTicketsPerEntry; // 0 or 1 = no minimum
        uint32 maxTicketsPerWallet; // per round; 0 = unlimited
        uint16 winnerBps;
        uint16 burnBps;
        uint16 gasPoolBps;
        uint16 feeBps;
        address burnAddress; // where burned tokens go when useTokenBurn = false
        bool useTokenBurn; // call token.burn(amount) instead of transferring to burnAddress
        address gasPoolReceiver; // receives gasPoolBps (e.g. GasPoolSwapper); required if gasPoolBps > 0
        address feeRecipient; // receives feeBps; required if feeBps > 0
        UnclaimedPolicy unclaimedPolicy;
        bool relayedEntriesEnabled; // gasless EIP-712 entries via enterFor()
        IRandomnessProvider randomness;
        address owner;
    }

    struct Round {
        uint64 startTime;
        uint64 endTime;
        uint64 drawRequestedAt;
        uint64 claimDeadline;
        RoundStatus status;
        bool prizeClaimed;
        bool prizeExpired;
        uint256 totalTickets;
        uint256 entered; // tokens actually received from ticket sales (balance delta)
        uint256 bonus; // rollovers + donations added to this round's pot
        uint256 requestId;
        uint256 randomWord;
        uint256 winningTicket;
        address winner;
        uint256 prize;
        uint256 burned;
        uint256 gasPool;
        uint256 fee;
    }

    /// @notice One purchase = one consecutive ticket range. `last` is implied by the next
    ///         range's `first` (or the round's totalTickets). Packed into one slot.
    struct TicketRange {
        address owner;
        uint96 first;
    }

    /// @notice Gasless entry request signed by the player (EIP-712).
    struct EnterRequest {
        address player;
        uint256 tickets;
        uint256 nonce;
        uint256 deadline;
    }

    bytes32 public constant ENTER_REQUEST_TYPEHASH =
        keccak256("EnterRequest(address player,uint256 tickets,uint256 nonce,uint256 deadline)");

    // Upkeep actions (encoded in performData)
    uint8 public constant ACTION_CLOSE = 1;
    uint8 public constant ACTION_RETRY = 2;
    uint8 public constant ACTION_SETTLE = 3;
    uint8 public constant ACTION_EXPIRE = 4;

    uint256 private constant EXPIRY_SCAN_LIMIT = 25;

    // ---------------------------------------------------------------------------------
    // Immutable config
    // ---------------------------------------------------------------------------------

    IERC20 public immutable token;
    uint256 public immutable ticketPrice;
    uint64 public immutable roundDuration;
    uint64 public immutable claimWindow;
    uint64 public immutable randomnessTimeout;
    uint32 public immutable minTicketsPerEntry;
    uint32 public immutable maxTicketsPerWallet;
    uint16 public immutable winnerBps;
    uint16 public immutable burnBps;
    uint16 public immutable gasPoolBps;
    uint16 public immutable feeBps;
    address public immutable burnAddress;
    bool public immutable useTokenBurn;
    address public immutable gasPoolReceiver;
    address public immutable feeRecipient;
    UnclaimedPolicy public immutable unclaimedPolicy;
    IRandomnessProvider public immutable randomness;
    uint256 public immutable deployBlock;

    // ---------------------------------------------------------------------------------
    // State
    // ---------------------------------------------------------------------------------

    bool public relayedEntriesEnabled;

    uint256 public currentRoundId;
    uint256 public pendingDrawRound; // round waiting for randomness (0 = none). Max one.
    uint256 public unsettledRound; // round drawn but not settled yet (0 = none)
    uint256 public expiryCursor; // oldest round that may still hold an unclaimed prize

    mapping(uint256 => Round) internal _rounds;
    mapping(uint256 => TicketRange[]) internal _ranges;
    mapping(uint256 => mapping(address => uint256[])) internal _playerRangeIdx;
    mapping(uint256 => mapping(address => uint256)) public ticketsOf;
    mapping(uint256 => uint256) public requestToRound;

    // Accounting (all-time). Invariant:
    // totalEntered + totalDonated == totalBurned + totalPrizesPaid + totalGasPool + totalFees + liabilities
    uint256 public totalEntered;
    uint256 public totalDonated;
    uint256 public totalBurned;
    uint256 public totalPrizesPaid;
    uint256 public totalGasPool;
    uint256 public totalFees;
    /// @notice Tokens the contract owes: open/drawing pots + unclaimed prizes.
    uint256 public liabilities;

    // ---------------------------------------------------------------------------------
    // Events
    // ---------------------------------------------------------------------------------

    event RoundOpened(uint256 indexed roundId, uint64 startTime, uint64 endTime, uint256 carriedIn);
    event Entered(
        uint256 indexed roundId, address indexed player, uint256 firstTicket, uint256 lastTicket, uint256 amount
    );
    event RelayedEntry(uint256 indexed roundId, address indexed player, address indexed relayer, uint256 nonce);
    event Donated(uint256 indexed roundId, address indexed from, uint256 amount);
    event RoundSkipped(uint256 indexed roundId, uint256 carriedToNext);
    event DrawRequested(uint256 indexed roundId, uint256 indexed requestId);
    event DrawRequestFailed(uint256 indexed roundId, bytes reason);
    event Drawn(
        uint256 indexed roundId, uint256 indexed requestId, uint256 randomWord, uint256 winningTicket, address winner
    );
    event Settled(uint256 indexed roundId, uint256 prize, uint256 burned, uint256 gasPool, uint256 fee);
    event Burned(uint256 indexed roundId, uint256 amount, uint256 totalBurnedAllTime);
    event Claimed(uint256 indexed roundId, address indexed winner, uint256 amount);
    event PrizeExpired(uint256 indexed roundId, uint256 amount, UnclaimedPolicy policy, uint256 toRound);
    event RelayedEntriesToggled(bool enabled);

    // ---------------------------------------------------------------------------------
    // Errors
    // ---------------------------------------------------------------------------------

    error InvalidConfig(string what);
    error RoundNotOpen();
    error RoundNotEnded();
    error DrawAlreadyPending();
    error NoPendingDraw();
    error RetryTooEarly();
    error NotDrawn();
    error NotClaimable();
    error NotExpirable();
    error InvalidTickets();
    error WalletCapExceeded();
    error NothingReceived();
    error OnlyRandomnessProvider();
    error RelayedEntriesDisabled();
    error RequestExpired();
    error InvalidSignature();
    error NothingToDo();
    error RenounceWhilePaused();
    error OnlySelf();
    error TicketOverflow();

    // ---------------------------------------------------------------------------------
    // Constructor
    // ---------------------------------------------------------------------------------

    constructor(Config memory c) Ownable(c.owner) EIP712("BurnLotto", "1") {
        if (address(c.token) == address(0)) revert InvalidConfig("token");
        if (c.ticketPrice == 0) revert InvalidConfig("ticketPrice");
        if (c.roundDuration < MIN_ROUND_DURATION || c.roundDuration > MAX_ROUND_DURATION) {
            revert InvalidConfig("roundDuration");
        }
        if (c.claimWindow < MIN_CLAIM_WINDOW || c.claimWindow > MAX_CLAIM_WINDOW) revert InvalidConfig("claimWindow");
        if (c.randomnessTimeout < MIN_RANDOMNESS_TIMEOUT || c.randomnessTimeout > MAX_RANDOMNESS_TIMEOUT) {
            revert InvalidConfig("randomnessTimeout");
        }
        if (uint256(c.winnerBps) + c.burnBps + c.gasPoolBps + c.feeBps != BPS) revert InvalidConfig("bps sum");
        if (c.gasPoolBps > 0 && c.gasPoolReceiver == address(0)) revert InvalidConfig("gasPoolReceiver");
        if (c.feeBps > 0 && c.feeRecipient == address(0)) revert InvalidConfig("feeRecipient");
        if (!c.useTokenBurn && c.burnAddress == address(0)) revert InvalidConfig("burnAddress");
        if (address(c.randomness) == address(0)) revert InvalidConfig("randomness");
        if (c.maxTicketsPerWallet != 0 && c.maxTicketsPerWallet < c.minTicketsPerEntry) {
            revert InvalidConfig("ticket limits");
        }
        uint64 firstEnd = c.firstRoundEnd == 0 ? uint64(block.timestamp) + c.roundDuration : c.firstRoundEnd;
        if (firstEnd <= block.timestamp) revert InvalidConfig("firstRoundEnd");

        token = c.token;
        ticketPrice = c.ticketPrice;
        roundDuration = c.roundDuration;
        claimWindow = c.claimWindow;
        randomnessTimeout = c.randomnessTimeout;
        minTicketsPerEntry = c.minTicketsPerEntry;
        maxTicketsPerWallet = c.maxTicketsPerWallet;
        winnerBps = c.winnerBps;
        burnBps = c.burnBps;
        gasPoolBps = c.gasPoolBps;
        feeBps = c.feeBps;
        burnAddress = c.burnAddress;
        useTokenBurn = c.useTokenBurn;
        gasPoolReceiver = c.gasPoolReceiver;
        feeRecipient = c.feeRecipient;
        unclaimedPolicy = c.unclaimedPolicy;
        randomness = c.randomness;
        relayedEntriesEnabled = c.relayedEntriesEnabled;
        deployBlock = block.number;

        currentRoundId = 1;
        expiryCursor = 1;
        Round storage r = _rounds[1];
        r.startTime = uint64(block.timestamp);
        r.endTime = firstEnd;
        r.status = RoundStatus.Open;
        emit RoundOpened(1, r.startTime, firstEnd, 0);
    }

    // ---------------------------------------------------------------------------------
    // Entering
    // ---------------------------------------------------------------------------------

    /// @notice Buy `numTickets` tickets in the current round. Requires a prior approve().
    function enter(uint256 numTickets) external nonReentrant whenNotPaused {
        _enter(msg.sender, numTickets);
    }

    /// @notice Same as enter() but first tries an EIP-2612 permit (for tokens that support
    ///         it; SHIB does not). A failing permit is ignored so a front-run permit can't
    ///         grief the entry; transferFrom still needs a sufficient allowance.
    // permit() then _enter is one atomic nonReentrant function; a malicious token cannot
    // re-enter the lotto mid-entry. SHIB has no permit.
    // slither-disable-next-line reentrancy-benign
    function enterWithPermit(uint256 numTickets, uint256 permitDeadline, uint8 v, bytes32 r, bytes32 s)
        external
        nonReentrant
        whenNotPaused
    {
        _tryPermit(msg.sender, numTickets * ticketPrice, permitDeadline, v, r, s);
        _enter(msg.sender, numTickets);
    }

    /// @notice Gasless entry: anyone (a relayer) submits a player's signed EnterRequest.
    ///         The player pays tokens (needs allowance); the relayer pays gas.
    function enterFor(EnterRequest calldata req, bytes calldata signature) external nonReentrant whenNotPaused {
        _verifyRequest(req, signature);
        _enter(req.player, req.tickets);
    }

    /// @notice Gasless entry plus EIP-2612 permit in one transaction (fully gasless for
    ///         permit-capable tokens).
    // slither-disable-next-line reentrancy-benign
    function enterForWithPermit(
        EnterRequest calldata req,
        bytes calldata signature,
        uint256 permitDeadline,
        uint8 v,
        bytes32 r,
        bytes32 s
    ) external nonReentrant whenNotPaused {
        _verifyRequest(req, signature);
        _tryPermit(req.player, req.tickets * ticketPrice, permitDeadline, v, r, s);
        _enter(req.player, req.tickets);
    }

    /// @notice Add tokens to the current round's pot without receiving tickets.
    function donate(uint256 amount) external nonReentrant {
        uint256 id = currentRoundId;
        uint256 received = _pull(msg.sender, amount);
        _rounds[id].bonus += received;
        totalDonated += received;
        liabilities += received;
        emit Donated(id, msg.sender, received);
    }

    // ---------------------------------------------------------------------------------
    // Draw lifecycle (all permissionless)
    // ---------------------------------------------------------------------------------

    /// @notice Close the current round once its end time has passed, open the next one
    ///         and request randomness. Anyone can call this; no keeper is required.
    function closeRound() external nonReentrant {
        _closeRound();
    }

    /// @notice Re-request randomness if the last request failed or timed out.
    function retryDraw() external nonReentrant {
        _retryDraw();
    }

    /// @notice Execute burn / gas pool / fee transfers for a drawn round. Normally done
    ///         automatically inside the randomness callback; this is the fallback.
    function settle(uint256 roundId) external nonReentrant {
        _settle(roundId);
    }

    /// @notice Pay the prize of `roundId` to its winner. Anyone may call it (the tokens
    ///         can only go to the winner), so relayers can claim on a winner's behalf.
    function claim(uint256 roundId) external nonReentrant {
        Round storage r = _rounds[roundId];
        if (
            r.status != RoundStatus.Settled || r.winner == address(0) || r.prize == 0 || r.prizeClaimed
                || r.prizeExpired || block.timestamp > r.claimDeadline
        ) revert NotClaimable();
        r.prizeClaimed = true;
        uint256 amount = r.prize;
        liabilities -= amount;
        totalPrizesPaid += amount;
        token.safeTransfer(r.winner, amount);
        emit Claimed(roundId, r.winner, amount);
    }

    /// @notice After the claim window, burn or roll over an unclaimed prize.
    function expireUnclaimed(uint256 roundId) external nonReentrant {
        _expire(roundId);
    }

    /// @inheritdoc IRandomnessConsumer
    /// @dev Unknown or already-consumed ids are ignored (no revert), so a coordinator
    ///      callback can never get stuck. The first fulfillment for a still-Drawing round
    ///      wins, even if a later retry issued a newer request id — see _retryDraw().
    ///      Settlement is attempted in the same transaction via an external self-call;
    ///      if it fails (e.g. callback gas too low) the round stays Drawn and anyone can
    ///      call settle(). This function is deliberately not nonReentrant: settleFromCallback
    ///      is a self-call that needs the guard free.
    function onRandomness(uint256 requestId, uint256 randomWord) external override {
        if (msg.sender != address(randomness)) revert OnlyRandomnessProvider();
        uint256 roundId = requestToRound[requestId];
        if (roundId == 0) return;
        Round storage r = _rounds[roundId];
        // Do not require r.requestId == requestId: an older in-flight request must still
        // be able to settle the round after a timeout retry (first fulfillment wins).
        if (r.status != RoundStatus.Drawing) return;
        delete requestToRound[requestId];

        uint256 winning = randomWord % r.totalTickets;
        address winner = _ownerOfTicket(roundId, winning);
        r.randomWord = randomWord;
        r.winningTicket = winning;
        r.winner = winner;
        r.status = RoundStatus.Drawn;
        pendingDrawRound = 0;
        unsettledRound = roundId;
        emit Drawn(roundId, requestId, randomWord, winning, winner);

        try this.settleFromCallback(roundId) {} catch {}
    }

    /// @dev External so it can be wrapped in try/catch from onRandomness. Self-only.
    function settleFromCallback(uint256 roundId) external nonReentrant {
        if (msg.sender != address(this)) revert OnlySelf();
        _settle(roundId);
    }

    // ---------------------------------------------------------------------------------
    // Automation (Chainlink Automation / Gelato / cron)
    // ---------------------------------------------------------------------------------

    /// @inheritdoc IAutomationCompatible
    function checkUpkeep(bytes calldata) external view override returns (bool, bytes memory) {
        (uint8 action, uint256 roundId) = _nextAction();
        if (action == 0) return (false, "");
        return (true, abi.encode(action, roundId));
    }

    /// @inheritdoc IAutomationCompatible
    /// @dev Re-validates everything; performData is only a hint. Permissionless.
    function performUpkeep(bytes calldata performData) external override nonReentrant {
        (uint8 action, uint256 roundId) = abi.decode(performData, (uint8, uint256));
        if (action == ACTION_CLOSE) _closeRound();
        else if (action == ACTION_RETRY) _retryDraw();
        else if (action == ACTION_SETTLE) _settle(roundId);
        else if (action == ACTION_EXPIRE) _expire(roundId);
        else revert NothingToDo();
    }

    // ---------------------------------------------------------------------------------
    // Owner (cannot touch funds)
    // ---------------------------------------------------------------------------------

    /// @notice Pause NEW entries only. Draws, settlement, claims and expiry keep working.
    function pause() external onlyOwner {
        _pause();
    }

    function unpause() external onlyOwner {
        _unpause();
    }

    function setRelayedEntriesEnabled(bool enabled) external onlyOwner {
        relayedEntriesEnabled = enabled;
        emit RelayedEntriesToggled(enabled);
    }

    /// @dev Renouncing while paused would freeze entries forever, so it is blocked.
    function renounceOwnership() public override onlyOwner {
        if (paused()) revert RenounceWhilePaused();
        super.renounceOwnership();
    }

    // ---------------------------------------------------------------------------------
    // Views
    // ---------------------------------------------------------------------------------

    function getRound(uint256 roundId) external view returns (Round memory) {
        return _rounds[roundId];
    }

    function currentRound() external view returns (uint256 id, Round memory round) {
        id = currentRoundId;
        round = _rounds[id];
    }

    /// @notice Pot = ticket sales + rollovers/donations.
    function potOf(uint256 roundId) external view returns (uint256) {
        Round storage r = _rounds[roundId];
        return r.entered + r.bonus;
    }

    function rangeCount(uint256 roundId) external view returns (uint256) {
        return _ranges[roundId].length;
    }

    /// @notice Paginated list of ticket ranges: (owner, first, last) per purchase.
    function getRanges(uint256 roundId, uint256 offset, uint256 limit)
        external
        view
        returns (address[] memory owners, uint256[] memory firsts, uint256[] memory lasts)
    {
        TicketRange[] storage rs = _ranges[roundId];
        uint256 n = rs.length;
        if (offset >= n) return (owners, firsts, lasts);
        uint256 end = offset + limit > n ? n : offset + limit;
        uint256 len = end - offset;
        owners = new address[](len);
        firsts = new uint256[](len);
        lasts = new uint256[](len);
        for (uint256 i; i < len; ++i) {
            uint256 k = offset + i;
            owners[i] = rs[k].owner;
            firsts[i] = rs[k].first;
            lasts[i] = _lastOf(roundId, k);
        }
    }

    /// @notice All ticket ranges a player holds in a round.
    function getPlayerRanges(uint256 roundId, address player)
        external
        view
        returns (uint256[] memory firsts, uint256[] memory lasts)
    {
        uint256[] storage idx = _playerRangeIdx[roundId][player];
        uint256 n = idx.length;
        firsts = new uint256[](n);
        lasts = new uint256[](n);
        for (uint256 i; i < n; ++i) {
            firsts[i] = _ranges[roundId][idx[i]].first;
            lasts[i] = _lastOf(roundId, idx[i]);
        }
    }

    /// @notice Owner of ticket number `ticket` (0-based) in `roundId`.
    function ownerOfTicket(uint256 roundId, uint256 ticket) external view returns (address) {
        if (ticket >= _rounds[roundId].totalTickets) return address(0);
        return _ownerOfTicket(roundId, ticket);
    }

    /// @notice EIP-712 digest a player signs for a gasless entry.
    function hashEnterRequest(EnterRequest calldata req) public view returns (bytes32) {
        return _hashTypedDataV4(
            keccak256(abi.encode(ENTER_REQUEST_TYPEHASH, req.player, req.tickets, req.nonce, req.deadline))
        );
    }

    function domainSeparator() external view returns (bytes32) {
        return _domainSeparatorV4();
    }

    /// @notice Whether a round's prize is still claimable right now.
    function isClaimable(uint256 roundId) external view returns (bool) {
        Round storage r = _rounds[roundId];
        return r.status == RoundStatus.Settled && r.winner != address(0) && r.prize > 0 && !r.prizeClaimed
            && !r.prizeExpired && block.timestamp <= r.claimDeadline;
    }

    // ---------------------------------------------------------------------------------
    // Internal
    // ---------------------------------------------------------------------------------

    function _enter(address player, uint256 numTickets) internal {
        if (numTickets == 0 || numTickets < minTicketsPerEntry || numTickets > type(uint64).max) {
            revert InvalidTickets();
        }
        uint256 id = currentRoundId;
        Round storage r = _rounds[id];
        if (r.status != RoundStatus.Open || block.timestamp >= r.endTime) revert RoundNotOpen();
        uint256 held = ticketsOf[id][player] + numTickets;
        if (maxTicketsPerWallet != 0 && held > maxTicketsPerWallet) revert WalletCapExceeded();

        uint256 received = _pull(player, numTickets * ticketPrice);

        uint256 first = r.totalTickets;
        // TicketRange.first is uint96. A truncated `first` would break binary search.
        if (first > type(uint96).max || numTickets > type(uint96).max - first) revert TicketOverflow();
        _playerRangeIdx[id][player].push(_ranges[id].length);
        _ranges[id].push(TicketRange({owner: player, first: uint96(first)}));
        r.totalTickets = first + numTickets;
        r.entered += received;
        ticketsOf[id][player] = held;
        totalEntered += received;
        liabilities += received;
        emit Entered(id, player, first, first + numTickets - 1, received);
    }

    /// @dev Pull tokens and return the amount actually received (fee-on-transfer safe).
    function _pull(address from, uint256 amount) internal returns (uint256 received) {
        uint256 before = token.balanceOf(address(this));
        token.safeTransferFrom(from, address(this), amount);
        received = token.balanceOf(address(this)) - before;
        // Exact zero is the failure we want (token paid us nothing). A 1-wei residual is credited.
        // slither-disable-next-line incorrect-equality
        if (received == 0) revert NothingReceived();
    }

    function _tryPermit(address owner_, uint256 value, uint256 deadline, uint8 v, bytes32 r, bytes32 s) internal {
        try IERC20Permit(address(token)).permit(owner_, address(this), value, deadline, v, r, s) {} catch {}
    }

    function _verifyRequest(EnterRequest calldata req, bytes calldata signature) internal {
        if (!relayedEntriesEnabled) revert RelayedEntriesDisabled();
        if (block.timestamp > req.deadline) revert RequestExpired();
        bytes32 digest = hashEnterRequest(req);
        if (!SignatureChecker.isValidSignatureNow(req.player, digest, signature)) revert InvalidSignature();
        _useCheckedNonce(req.player, req.nonce); // reverts on replay / out-of-order nonce
        emit RelayedEntry(currentRoundId, req.player, msg.sender, req.nonce);
    }

    function _closeRound() internal {
        uint256 id = currentRoundId;
        Round storage r = _rounds[id];
        if (block.timestamp < r.endTime) revert RoundNotEnded();
        if (pendingDrawRound != 0) revert DrawAlreadyPending();

        // Keep a fixed schedule: next end = previous end + k * duration (> now).
        uint256 nextEnd = uint256(r.endTime) + roundDuration;
        if (nextEnd <= block.timestamp) {
            nextEnd += ((block.timestamp - nextEnd) / roundDuration + 1) * roundDuration;
        }
        uint256 nextId = id + 1;
        currentRoundId = nextId;
        Round storage nr = _rounds[nextId];
        nr.startTime = uint64(block.timestamp);
        nr.endTime = uint64(nextEnd);
        nr.status = RoundStatus.Open;

        uint256 carried = 0;
        if (r.totalTickets == 0) {
            // Nothing to draw: roll any bonus (rollover/donations) forward.
            carried = r.bonus;
            nr.bonus += carried;
            r.status = RoundStatus.Settled;
            emit RoundSkipped(id, carried);
        } else {
            r.status = RoundStatus.Drawing;
            pendingDrawRound = id;
        }
        emit RoundOpened(nextId, nr.startTime, nr.endTime, carried);
        if (r.status == RoundStatus.Drawing) _requestRandomness(id);
    }

    function _retryDraw() internal {
        uint256 id = pendingDrawRound;
        if (id == 0) revert NoPendingDraw();
        Round storage r = _rounds[id];
        if (r.requestId != 0 && block.timestamp < uint256(r.drawRequestedAt) + randomnessTimeout) {
            revert RetryTooEarly();
        }
        // Keep requestToRound[oldId] so a late fulfillment of the previous request can
        // still settle the round (first fulfillment wins). Deleting it would let a
        // caller who sees an in-flight VRF callback after the timeout front-run
        // retryDraw() and discard that result.
        _requestRandomness(id);
    }

    // slither-disable-start reentrancy-no-eth,reentrancy-benign
    // requestRandomness() has to return the id before we can store it. Delivery is
    // required to be a separate transaction (IRandomnessProvider); closeRound/retryDraw
    // are already nonReentrant, so a sync callback cannot re-enter the lotto's fund flows.
    function _requestRandomness(uint256 id) internal {
        Round storage r = _rounds[id];
        r.drawRequestedAt = uint64(block.timestamp);
        try randomness.requestRandomness() returns (uint256 requestId) {
            if (requestId == 0) {
                r.requestId = 0;
                emit DrawRequestFailed(id, "zero id");
                return;
            }
            r.requestId = requestId;
            requestToRound[requestId] = id;
            emit DrawRequested(id, requestId);
        } catch (bytes memory reason) {
            r.requestId = 0; // retry allowed immediately
            emit DrawRequestFailed(id, reason);
        }
    }
    // slither-disable-end reentrancy-no-eth,reentrancy-benign

    function _settle(uint256 id) internal {
        Round storage r = _rounds[id];
        if (r.status != RoundStatus.Drawn) revert NotDrawn();

        uint256 pot = r.entered + r.bonus;
        uint256 prize = (pot * winnerBps) / BPS;
        uint256 gas = (pot * gasPoolBps) / BPS;
        uint256 fee = (pot * feeBps) / BPS;
        uint256 burnAmt = pot - prize - gas - fee; // rounding dust is burned

        r.prize = prize;
        r.gasPool = gas;
        r.fee = fee;
        r.burned = burnAmt;
        r.status = RoundStatus.Settled;
        r.claimDeadline = uint64(block.timestamp) + claimWindow;
        if (unsettledRound == id) unsettledRound = 0;

        liabilities -= (burnAmt + gas + fee); // prize stays a liability until claimed/expired
        totalGasPool += gas;
        totalFees += fee;

        if (gas > 0) token.safeTransfer(gasPoolReceiver, gas);
        if (fee > 0) token.safeTransfer(feeRecipient, fee);
        emit Settled(id, prize, burnAmt, gas, fee);
        _burn(id, burnAmt);
    }

    function _expire(uint256 id) internal {
        Round storage r = _rounds[id];
        if (
            r.status != RoundStatus.Settled || r.prize == 0 || r.prizeClaimed || r.prizeExpired
                || block.timestamp <= r.claimDeadline
        ) revert NotExpirable();
        r.prizeExpired = true;
        uint256 amount = r.prize;
        uint256 toRound = 0;
        if (unclaimedPolicy == UnclaimedPolicy.Burn) {
            liabilities -= amount;
        } else {
            toRound = currentRoundId;
            _rounds[toRound].bonus += amount; // stays a liability, moves to the open round
        }
        emit PrizeExpired(id, amount, unclaimedPolicy, toRound);
        _advanceExpiryCursor();
        if (unclaimedPolicy == UnclaimedPolicy.Burn) {
            _burn(id, amount);
        }
    }

    function _burn(uint256 id, uint256 amount) internal {
        if (amount == 0) return;
        totalBurned += amount;
        if (useTokenBurn) IBurnableToken(address(token)).burn(amount);
        else token.safeTransfer(burnAddress, amount);
        emit Burned(id, amount, totalBurned);
    }

    function _advanceExpiryCursor() internal {
        uint256 c = expiryCursor;
        uint256 cur = currentRoundId;
        for (uint256 i; i < EXPIRY_SCAN_LIMIT && c < cur; ++i) {
            if (!_isResolved(c)) break;
            ++c;
        }
        expiryCursor = c;
    }

    /// @dev A round that can never need expiry again.
    function _isResolved(uint256 id) internal view returns (bool) {
        Round storage r = _rounds[id];
        if (r.status != RoundStatus.Settled) return false;
        return r.prize == 0 || r.prizeClaimed || r.prizeExpired;
    }

    function _nextAction() internal view returns (uint8, uint256) {
        uint256 id = currentRoundId;
        uint256 pending = pendingDrawRound;
        if (unsettledRound != 0) return (ACTION_SETTLE, unsettledRound);
        if (pending == 0 && block.timestamp >= _rounds[id].endTime) return (ACTION_CLOSE, id);
        if (pending != 0) {
            Round storage p = _rounds[pending];
            if (p.requestId == 0 || block.timestamp >= uint256(p.drawRequestedAt) + randomnessTimeout) {
                return (ACTION_RETRY, pending);
            }
        }
        uint256 c = expiryCursor;
        for (uint256 i; i < EXPIRY_SCAN_LIMIT && c < id; ++i) {
            Round storage r = _rounds[c];
            if (
                r.status == RoundStatus.Settled && r.prize > 0 && !r.prizeClaimed && !r.prizeExpired
                    && block.timestamp > r.claimDeadline
            ) return (ACTION_EXPIRE, c);
            ++c;
        }
        return (0, 0);
    }

    /// @dev Binary search: last range with first <= ticket.
    function _ownerOfTicket(uint256 roundId, uint256 ticket) internal view returns (address) {
        TicketRange[] storage rs = _ranges[roundId];
        uint256 n = rs.length;
        if (n == 0) return address(0);
        uint256 lo = 0;
        uint256 hi = n; // exclusive
        while (hi - lo > 1) {
            uint256 mid = (lo + hi) >> 1;
            if (rs[mid].first <= ticket) lo = mid;
            else hi = mid;
        }
        return rs[lo].owner;
    }

    function _lastOf(uint256 roundId, uint256 k) internal view returns (uint256) {
        TicketRange[] storage rs = _ranges[roundId];
        uint256 nextFirst = k + 1 < rs.length ? rs[k + 1].first : _rounds[roundId].totalTickets;
        return nextFirst - 1;
    }
}
