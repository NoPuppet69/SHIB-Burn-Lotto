// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {Ownable2Step} from "@openzeppelin/contracts/access/Ownable2Step.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";

import {IUniswapV2RouterLike, IWrappedNative} from "../interfaces/IUniswapV2RouterLike.sol";

/// @title GasPoolSwapper (optional module)
/// @notice Receives the lotto's gasPoolBps share in the ticket token and swaps it to the
///         chain's native gas coin (ETH/BNB/POL/AVAX/BONE...) via any Uniswap-V2-style
///         router, then sends it to the relayer/keeper wallet that pays gas for gasless
///         entries and draws.
/// @dev    Swap path: token -> ... -> wrappedNative (token->token swap), then unwrap.
///         This works on V2 forks that rename the ETH functions (e.g. "...AVAX").
///
///         MEV WARNING: a swap is sandwichable. Defences here:
///         * `minNativeOut` must be > 0 and within `maxSlippageBps` of the router's spot
///           quote (the quote itself can be manipulated in the same block, so this only
///           protects against careless keepers, not determined searchers);
///         * `maxSwapAmount` caps each swap so large pools are sold in slices;
///         * swaps are keeper-only unless `permissionless` is enabled.
///         Run the keeper through a private mempool (e.g. Flashbots Protect / MEV Blocker on
///         Ethereum) where available, and compute minNativeOut off-chain from a TWAP/oracle.
///
///         The owner controls where the native coin goes (that is the point of the gas
///         pool) but has no access to the lotto's pot or prizes.
contract GasPoolSwapper is Ownable2Step, ReentrancyGuard {
    using SafeERC20 for IERC20;

    uint256 public constant BPS = 10_000;
    uint16 public constant DEFAULT_MAX_SLIPPAGE_BPS = 300; // 3%
    uint16 public constant MAX_SLIPPAGE_BPS = 5_000; // 50% cap on the owner-set policy

    IERC20 public immutable token;
    IWrappedNative public immutable wrappedNative;

    IUniswapV2RouterLike public router;
    address[] internal _path;
    address payable public refillRecipient;
    bool public permissionless;
    uint16 public maxSlippageBps; // vs router spot quote
    uint256 public maxSwapAmount; // 0 = no cap
    mapping(address => bool) public isKeeper;

    event Swapped(address indexed caller, uint256 amountIn, uint256 nativeOut, address indexed recipient);
    event RouterSet(address indexed router, address[] path);
    event RefillRecipientSet(address indexed recipient);
    event KeeperSet(address indexed keeper, bool allowed);
    event SwapPolicySet(bool permissionless, uint16 maxSlippageBps, uint256 maxSwapAmount);

    error NotKeeper();
    error BadPath();
    error ZeroAddress();
    error ZeroMinOut();
    error MinOutTooLow(uint256 minOut, uint256 floor);
    error InsufficientOutput(uint256 got, uint256 minOut);
    error NothingToSwap();
    error NativeSendFailed();
    error BadSlippage();

    constructor(
        IERC20 token_,
        IWrappedNative wrappedNative_,
        IUniswapV2RouterLike router_,
        address[] memory path_,
        address payable refillRecipient_,
        address owner_
    ) Ownable(owner_) {
        if (address(token_) == address(0) || address(wrappedNative_) == address(0)) {
            revert ZeroAddress();
        }
        token = token_;
        wrappedNative = wrappedNative_;
        _setRouter(router_, path_);
        _setRefill(refillRecipient_);
        maxSlippageBps = DEFAULT_MAX_SLIPPAGE_BPS;
        emit SwapPolicySet(false, DEFAULT_MAX_SLIPPAGE_BPS, 0);
    }

    receive() external payable {
        // only accept native coin from unwrapping
        if (msg.sender != address(wrappedNative)) revert ZeroAddress();
    }

    /// @notice Swap up to `amountIn` (0 = whole balance, capped by maxSwapAmount) of the
    ///         ticket token into native coin and forward it to `refillRecipient`.
    // slither-disable-start reentrancy-balance
    // The WETH balance is read before the router call and subtracted after it (standard
    // balance-delta). The function is nonReentrant, so the post-swap check cannot observe
    // a stale balance from a reentrant swap.
    function swap(uint256 amountIn, uint256 minNativeOut, uint256 deadline)
        external
        nonReentrant
        returns (uint256 nativeOut)
    {
        if (!permissionless && !isKeeper[msg.sender] && msg.sender != owner()) revert NotKeeper();
        if (minNativeOut == 0) revert ZeroMinOut();
        uint256 bal = token.balanceOf(address(this));
        if (amountIn == 0 || amountIn > bal) amountIn = bal;
        if (maxSwapAmount != 0 && amountIn > maxSwapAmount) amountIn = maxSwapAmount;
        if (amountIn == 0) revert NothingToSwap();

        address[] memory p = _path;
        uint256[] memory q = router.getAmountsOut(amountIn, p);
        uint256 floor = (q[q.length - 1] * (BPS - maxSlippageBps)) / BPS;
        if (minNativeOut < floor) revert MinOutTooLow(minNativeOut, floor);

        token.forceApprove(address(router), amountIn);
        uint256 before = IERC20(address(wrappedNative)).balanceOf(address(this));
        router.swapExactTokensForTokensSupportingFeeOnTransferTokens(amountIn, minNativeOut, p, address(this), deadline);
        nativeOut = IERC20(address(wrappedNative)).balanceOf(address(this)) - before;
        if (nativeOut < minNativeOut) revert InsufficientOutput(nativeOut, minNativeOut);
        token.forceApprove(address(router), 0);

        emit Swapped(msg.sender, amountIn, nativeOut, refillRecipient);
        wrappedNative.withdraw(nativeOut);
        // Sending ETH requires a low-level call; a recipient revert rolls the whole swap back.
        // slither-disable-next-line low-level-calls
        (bool ok,) = refillRecipient.call{value: nativeOut}("");
        if (!ok) revert NativeSendFailed();
    }

    // slither-disable-end reentrancy-balance

    /// @notice Quote helper for keepers (spot price; manipulable - see MEV warning).
    function quote(uint256 amountIn) external view returns (uint256) {
        uint256[] memory q = router.getAmountsOut(amountIn, _path);
        return q[q.length - 1];
    }

    function path() external view returns (address[] memory) {
        return _path;
    }

    // ---- owner ----------------------------------------------------------------------

    function setRouter(IUniswapV2RouterLike router_, address[] calldata path_) external onlyOwner {
        _setRouter(router_, path_);
    }

    function setRefillRecipient(address payable r) external onlyOwner {
        _setRefill(r);
    }

    function setKeeper(address keeper, bool allowed) external onlyOwner {
        isKeeper[keeper] = allowed;
        emit KeeperSet(keeper, allowed);
    }

    function setSwapPolicy(bool permissionless_, uint16 maxSlippageBps_, uint256 maxSwapAmount_) external onlyOwner {
        if (maxSlippageBps_ > MAX_SLIPPAGE_BPS) revert BadSlippage();
        permissionless = permissionless_;
        maxSlippageBps = maxSlippageBps_;
        maxSwapAmount = maxSwapAmount_;
        emit SwapPolicySet(permissionless_, maxSlippageBps_, maxSwapAmount_);
    }

    function _setRouter(IUniswapV2RouterLike router_, address[] memory path_) internal {
        if (address(router_) == address(0)) revert ZeroAddress();
        if (path_.length < 2 || path_[0] != address(token) || path_[path_.length - 1] != address(wrappedNative)) {
            revert BadPath();
        }
        router = router_;
        _path = path_;
        emit RouterSet(address(router_), path_);
    }

    function _setRefill(address payable r) internal {
        if (r == address(0)) revert ZeroAddress();
        refillRecipient = r;
        emit RefillRecipientSet(r);
    }
}
