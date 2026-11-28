// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {ERC20Permit} from "@openzeppelin/contracts/token/ERC20/extensions/ERC20Permit.sol";
import {ERC20Burnable} from "@openzeppelin/contracts/token/ERC20/extensions/ERC20Burnable.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IERC1271} from "@openzeppelin/contracts/interfaces/IERC1271.sol";
import {ECDSA} from "@openzeppelin/contracts/utils/cryptography/ECDSA.sol";
import {IRandomnessProvider, IRandomnessConsumer} from "../../src/interfaces/IRandomnessProvider.sol";

contract MockToken is ERC20 {
    constructor() ERC20("Mock", "MOCK") {}

    function mint(address to, uint256 a) external {
        _mint(to, a);
    }
}

contract PermitToken is ERC20Permit {
    constructor() ERC20("Permit", "PRMT") ERC20Permit("Permit") {}

    function mint(address to, uint256 a) external {
        _mint(to, a);
    }
}

contract BurnableToken is ERC20Burnable {
    constructor() ERC20("Burnable", "BURN") {}

    function mint(address to, uint256 a) external {
        _mint(to, a);
    }
}

/// @notice Takes `feeBps` of every transfer (sent to address(0xFEE)).
contract FeeOnTransferToken is ERC20 {
    uint256 public immutable feeBps;

    constructor(uint256 feeBps_) ERC20("Fee", "FEE") {
        feeBps = feeBps_;
    }

    function mint(address to, uint256 a) external {
        _mint(to, a);
    }

    function _update(address from, address to, uint256 value) internal override {
        if (from != address(0) && to != address(0) && feeBps > 0) {
            uint256 fee = (value * feeBps) / 10_000;
            super._update(from, address(0xFEE), fee);
            super._update(from, to, value - fee);
        } else {
            super._update(from, to, value);
        }
    }
}

/// @notice Test randomness provider: records requests, test calls fulfill().
contract MockRandomness is IRandomnessProvider {
    address public consumer;
    uint256 public lastRequestId;
    uint256 public requestCount;
    bool public shouldRevert;
    bool public returnZero;

    function setConsumer(address c) external {
        consumer = c;
    }

    function setShouldRevert(bool v) external {
        shouldRevert = v;
    }

    function setReturnZero(bool v) external {
        returnZero = v;
    }

    function requestRandomness() external returns (uint256) {
        require(!shouldRevert, "provider down");
        if (returnZero) return 0;
        requestCount++;
        lastRequestId = 1000 + requestCount;
        return lastRequestId;
    }

    function fulfill(uint256 id, uint256 word) external {
        IRandomnessConsumer(consumer).onRandomness(id, word);
    }

    function providerName() external pure returns (string memory) {
        return "mock";
    }
}

/// @notice ERC-20 that can refuse transfers to or from an address (reverting recipient).
///         Used to test forks onto tokens with blocklists. Mainnet SHIB has no blacklist.
contract BlocklistToken is ERC20 {
    mapping(address => bool) public blocked;

    constructor() ERC20("Blocked", "BLK") {}

    function mint(address to, uint256 a) external {
        _mint(to, a);
    }

    function setBlocked(address a, bool v) external {
        blocked[a] = v;
    }

    function _update(address from, address to, uint256 value) internal override {
        require(!blocked[from] && !blocked[to], "blocked");
        super._update(from, to, value);
    }
}

/// @notice Minimal WETH9.
contract MockWETH is ERC20 {
    constructor() ERC20("Wrapped Native", "WNATIVE") {}

    function deposit() external payable {
        _mint(msg.sender, msg.value);
    }

    function withdraw(uint256 a) external {
        _burn(msg.sender, a);
        (bool ok,) = msg.sender.call{value: a}("");
        require(ok, "send");
    }

    receive() external payable {
        _mint(msg.sender, msg.value);
    }
}

/// @notice Fixed-rate V2-style router: out = in * rateNum / rateDen (of path end token).
contract MockV2Router {
    uint256 public rateNum;
    uint256 public rateDen;
    uint256 public actualOutBps = 10_000; // simulate worse execution than quote

    constructor(uint256 n, uint256 d) {
        rateNum = n;
        rateDen = d;
    }

    function setActualOutBps(uint256 b) external {
        actualOutBps = b;
    }

    function getAmountsOut(uint256 amountIn, address[] calldata path) external view returns (uint256[] memory a) {
        a = new uint256[](path.length);
        a[0] = amountIn;
        a[path.length - 1] = (amountIn * rateNum) / rateDen;
    }

    function swapExactTokensForTokensSupportingFeeOnTransferTokens(
        uint256 amountIn,
        uint256 amountOutMin,
        address[] calldata path,
        address to,
        uint256
    ) external {
        IERC20(path[0]).transferFrom(msg.sender, address(this), amountIn);
        uint256 out = (amountIn * rateNum) / rateDen * actualOutBps / 10_000;
        require(out >= amountOutMin, "UniswapV2Router: INSUFFICIENT_OUTPUT_AMOUNT");
        MockWETH weth = MockWETH(payable(path[path.length - 1]));
        weth.deposit{value: out}();
        weth.transfer(to, out);
    }

    receive() external payable {}
}

/// @notice ERC-1271 smart wallet controlled by an EOA signer.
contract MockSmartWallet is IERC1271 {
    address public signer;

    constructor(address s) {
        signer = s;
    }

    function isValidSignature(bytes32 h, bytes calldata sig) external view returns (bytes4) {
        return ECDSA.recover(h, sig) == signer ? IERC1271.isValidSignature.selector : bytes4(0);
    }

    function approve(IERC20 t, address spender, uint256 a) external {
        t.approve(spender, a);
    }
}
