// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Script, console2} from "forge-std/Script.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

import {BurnLotto} from "../src/BurnLotto.sol";
import {IRandomnessProvider} from "../src/interfaces/IRandomnessProvider.sol";
import {ChainlinkVRFV25Provider} from "../src/randomness/ChainlinkVRFV25Provider.sol";
import {GasPoolSwapper} from "../src/gas/GasPoolSwapper.sol";
import {IUniswapV2RouterLike, IWrappedNative} from "../src/interfaces/IUniswapV2RouterLike.sol";
import {MockSHIB} from "../src/mocks/MockSHIB.sol";
import {MockRandomnessProvider} from "../src/mocks/MockRandomnessProvider.sol";

/// @notice Deploys the system from a JSON config in script/config/.
///
///   CONFIG=sepolia VRF_SUBSCRIPTION_ID=<id> forge script script/Deploy.s.sol \
///     --rpc-url sepolia --broadcast --verify -vvvv
///
/// Supported configs: `ethereum-mainnet`, `sepolia`, `local`.
///
/// Env overrides (optional):
///   CONFIG               config file name without .json (default: "local")
///   OWNER                final owner of lotto/provider/swapper (default: deployer)
///   VRF_SUBSCRIPTION_ID  overrides randomness.subscriptionId (VRF v2.5 ids are uint256)
///   FIRST_ROUND_END      unix time the first round ends (overrides firstRoundEnd)
///   TOKEN                overrides token address
contract Deploy is Script {
    struct Deployed {
        address token;
        address randomness;
        address gasPoolReceiver;
        address lotto;
    }

    string internal json;

    function run() external returns (Deployed memory d) {
        string memory name = vm.envOr("CONFIG", string("local"));
        json = vm.readFile(string.concat(vm.projectRoot(), "/script/config/", name, ".json"));

        uint256 expectedChain = _uint(".chainId", block.chainid);
        if (expectedChain != 0) require(expectedChain == block.chainid, "config chainId != RPC chainId");

        vm.startBroadcast();
        (, address deployer,) = vm.readCallers();
        address owner = vm.envOr("OWNER", deployer);

        // ---- token -------------------------------------------------------------------
        d.token = vm.envOr("TOKEN", _addr(".token", address(0)));
        if (d.token == address(0)) {
            require(_bool(".deployMockToken", false), "token not set (set .token or deployMockToken)");
            d.token = address(new MockSHIB());
            console2.log("MockSHIB deployed:", d.token);
        }

        // ---- randomness --------------------------------------------------------------
        string memory rtype = _str(".randomness.type", "chainlink");
        if (_eq(rtype, "chainlink")) {
            uint256 subId = vm.envOr("VRF_SUBSCRIPTION_ID", _uint(".randomness.subscriptionId", 0));
            require(subId != 0, "VRF subscription id missing (VRF_SUBSCRIPTION_ID)");
            ChainlinkVRFV25Provider p = new ChainlinkVRFV25Provider(
                _addr(".randomness.coordinator", address(0)),
                vm.parseJsonBytes32(json, ".randomness.keyHash"),
                subId,
                uint32(_uint(".randomness.callbackGasLimit", 500_000)),
                uint16(_uint(".randomness.requestConfirmations", 3)),
                _bool(".randomness.nativePayment", false),
                deployer
            );
            d.randomness = address(p);
        } else if (_eq(rtype, "mock")) {
            require(block.chainid == 31337, "mock randomness is local-only (chain 31337)");
            MockRandomnessProvider p = new MockRandomnessProvider();
            d.randomness = address(p);
        } else if (_eq(rtype, "existing")) {
            d.randomness = _addr(".randomness.address", address(0));
            require(d.randomness != address(0), "randomness.address");
        } else {
            revert("unknown randomness.type (use chainlink, mock, or existing)");
        }

        // ---- gas pool ----------------------------------------------------------------
        uint16 gasPoolBps = uint16(_uint(".split.gasPoolBps", 0));
        if (gasPoolBps > 0) {
            if (_bool(".gasPool.deploySwapper", false)) {
                address[] memory path = new address[](2);
                path[0] = d.token;
                path[1] = _addr(".gasPool.wrappedNative", address(0));
                address refill = _addr(".gasPool.refillRecipient", address(0));
                if (refill == address(0)) refill = deployer;
                GasPoolSwapper s = new GasPoolSwapper(
                    IERC20(d.token),
                    IWrappedNative(path[1]),
                    IUniswapV2RouterLike(_addr(".gasPool.router", address(0))),
                    path,
                    payable(refill),
                    deployer
                );
                address keeper = _addr(".gasPool.keeper", address(0));
                if (keeper != address(0)) s.setKeeper(keeper, true);
                if (owner != deployer) s.transferOwnership(owner);
                d.gasPoolReceiver = address(s);
            } else {
                d.gasPoolReceiver = _addr(".gasPool.receiver", address(0));
            }
        }

        // ---- lotto -------------------------------------------------------------------
        BurnLotto.Config memory c;
        c.token = IERC20(d.token);
        c.ticketPrice = _uint(".ticketPrice", 0);
        c.roundDuration = uint64(_uint(".roundDurationSeconds", 7 days));
        c.firstRoundEnd = uint64(vm.envOr("FIRST_ROUND_END", _uint(".firstRoundEnd", 0)));
        c.claimWindow = uint64(_uint(".claimWindowSeconds", 30 days));
        c.randomnessTimeout = uint64(_uint(".randomnessTimeoutSeconds", 1 days));
        c.minTicketsPerEntry = uint32(_uint(".minTicketsPerEntry", 1));
        c.maxTicketsPerWallet = uint32(_uint(".maxTicketsPerWallet", 0));
        c.winnerBps = uint16(_uint(".split.winnerBps", 5000));
        c.burnBps = uint16(_uint(".split.burnBps", 5000));
        c.gasPoolBps = gasPoolBps;
        c.feeBps = uint16(_uint(".split.feeBps", 0));
        c.burnAddress = _addr(".burnAddress", 0x000000000000000000000000000000000000dEaD);
        c.useTokenBurn = _bool(".useTokenBurn", true); // SHIB has public burn(uint256); set false to send to burnAddress
        c.gasPoolReceiver = d.gasPoolReceiver;
        c.feeRecipient = _addr(".feeRecipient", address(0));
        c.unclaimedPolicy = _eq(_str(".unclaimedPolicy", "burn"), "rollover")
            ? BurnLotto.UnclaimedPolicy.Rollover
            : BurnLotto.UnclaimedPolicy.Burn;
        c.relayedEntriesEnabled = _bool(".relayedEntriesEnabled", false);
        c.randomness = IRandomnessProvider(d.randomness);
        c.owner = owner;
        BurnLotto lotto = new BurnLotto(c);
        d.lotto = address(lotto);

        // ---- wire provider -----------------------------------------------------------
        if (_eq(rtype, "chainlink")) {
            ChainlinkVRFV25Provider(d.randomness).setConsumer(d.lotto);
            if (owner != deployer) ChainlinkVRFV25Provider(d.randomness).transferOwnership(owner);
        } else if (_eq(rtype, "mock")) {
            MockRandomnessProvider(d.randomness).setConsumer(d.lotto);
        }
        vm.stopBroadcast();

        console2.log("=== Burn Lotto deployed on chain", block.chainid, "===");
        console2.log("token          ", d.token);
        console2.log("randomness     ", d.randomness, rtype);
        console2.log("gasPoolReceiver", d.gasPoolReceiver);
        console2.log("BurnLotto      ", d.lotto);
        console2.log("deployBlock    ", block.number);
        if (owner != deployer) console2.log("NOTE: owner must call acceptOwnership() on provider/swapper:", owner);
        if (_eq(rtype, "chainlink")) {
            console2.log("NEXT: add the provider as a consumer of your VRF subscription:", d.randomness);
        }
        if (_eq(rtype, "mock")) {
            console2.log("NEXT: fulfill draws with MockRandomnessProvider.fulfill(requestId, word)");
        }
        console2.log("NEXT: copy these addresses into web/src/config/deployments.ts");
    }

    // ---- JSON helpers with defaults ------------------------------------------------
    function _has(string memory key) internal view returns (bool) {
        return vm.keyExistsJson(json, key);
    }

    function _uint(string memory key, uint256 def) internal view returns (uint256) {
        return _has(key) ? vm.parseJsonUint(json, key) : def;
    }

    function _addr(string memory key, address def) internal view returns (address) {
        return _has(key) ? vm.parseJsonAddress(json, key) : def;
    }

    function _bool(string memory key, bool def) internal view returns (bool) {
        return _has(key) ? vm.parseJsonBool(json, key) : def;
    }

    function _str(string memory key, string memory def) internal view returns (string memory) {
        return _has(key) ? vm.parseJsonString(json, key) : def;
    }

    function _eq(string memory a, string memory b) internal pure returns (bool) {
        return keccak256(bytes(a)) == keccak256(bytes(b));
    }
}
