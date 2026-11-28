# 🔥 SHIB Burn Lotto (Ethereum mainnet)

A **base system** for a weekly SHIB burn + lottery that any developer can fork, rebrand and
launch. The supported target is **original SHIB on Ethereum mainnet**
(`0x95aD61b0a150d79219dCF64E1E6Cc01f0B64C4cE`), with **Sepolia** (MockSHIB + Chainlink VRF)
and **local anvil** for testing.

Holders buy tickets with SHIB. When the round ends, Chainlink VRF v2.5 picks a winning
ticket, and the rest of the pot is **burned in the same transaction**. The default is to
call SHIB's public `burn(uint256)`, which emits `Transfer(from, address(0), amount)` and
reduces `totalSupply`. Transferring the burn share to `0x…dEaD` is an optional mode that
many SHIB burn trackers also count.

* **Contracts** (Foundry, Solidity 0.8.28, evm_version `cancun`): `BurnLotto` +
  `ChainlinkVRFV25Provider` + an optional `GasPoolSwapper` (Uniswap V2, SHIB → WETH → ETH).
* **Web dapp** (Vite + React + TypeScript + wagmi v2 + viem + RainbowKit): MetaMask,
  Trust Wallet, Phantom (EVM), Coinbase Wallet, WalletConnect, Rabby.
* **Relayer** (optional, Node/TS): gasless entries, a keeper loop (backup for Automation),
  and a gas-pool swap cron.

> **Legal note:** this is neutral infrastructure. A game where people pay for a chance to
> win a prize is regulated as a lottery or gambling in many jurisdictions. Whoever deploys
> and operates an instance is responsible for checking and complying with local lottery,
> gaming, consumer-protection and tax law (licensing, age and geo restrictions, free
> entry routes, and so on).

---

## Contents
- [How it works](#how-it-works)
- [Architecture](#architecture)
- [Repository layout](#repository-layout)
- [Quick start (local)](#quick-start-local)
- [Configuration reference](#configuration-reference)
- [Deploying](#deploying)
- [Chainlink VRF + Automation setup](#chainlink-vrf--automation-setup)
- [Gas modes](#gas-modes)
- [Other EVM chains](#other-evm-chains)
- [Security notes and known limitations](#security-notes-and-known-limitations)
- [docs/SECURITY.md](docs/SECURITY.md) — how to rerun Slither / Aderyn, counts, pointers to `audit/`
- [Fork and customize](#fork-and-customize)
- [Testing](#testing)

## How it works

1. **Enter.** A holder approves SHIB once, then calls `enter(n)`. The contract pulls
   `n × ticketPrice` with `SafeERC20` and credits the amount it *actually received*
   (balance delta, so fee-on-transfer tokens are safe). The buyer gets the next `n`
   consecutive ticket numbers, stored as one range `{owner, first}` per purchase, and an
   `Entered(round, player, firstTicket, lastTicket, amount)` event is emitted. No NFTs, just
   a permanent public record.
2. **Close.** Once `endTime` has passed, **anyone** can call `closeRound()` (or Chainlink
   Automation calls `performUpkeep`). The next round opens immediately on a fixed schedule
   (e.g. every Sunday 20:00 UTC, even if the close happens late) and randomness is requested
   from Chainlink VRF v2.5.
3. **Draw.** The VRF provider calls back `onRandomness(requestId, word)`:
   `winningTicket = word % totalTickets`, and the owner is found by binary search over the
   ranges. `Drawn` is emitted.
4. **Settle, in the same transaction.** The pot (ticket sales + rollovers + donations) is
   split by immutable basis points: the winner's share stays in the contract for claiming,
   the burn share is destroyed with `token.burn(amount)` (the default for SHIB) or sent to
   `burnAddress` if `useTokenBurn` is false, and the gas-pool and fee shares (both optional)
   are transferred. Emits `Settled` and `Burned(round, amount, totalBurnedAllTime)`.
5. **Claim.** `claim(round)` pays the winner. Anyone can call it, but funds only go to the
   winner, so relayers can claim for gasless users. After `claimWindow`,
   `expireUnclaimed(round)` burns the prize or rolls it into the current round (config).

Rounds with **zero entries** are skipped: no randomness is requested, and any
rollover/donations carry into the next round.

### How SHIB burns work

Mainnet SHIB (`0x95aD…C4cE`) has a public self-burn `burn(uint256)` (selector `0x42966c68`).
It has **no `permit`**, **no `pause`**, **no `owner`**, and **no blacklist or deny list**,
so a SHIB winner can always be paid.

The shipped Ethereum-mainnet (and Sepolia / local MockSHIB) default is
`useTokenBurn = true`: `BurnLotto` holds the burn share and calls `SHIB.burn(amount)`. That
reduces `totalSupply` and emits `Transfer(from, address(0), amount)` — the event
@shibburn-style trackers see.

The alternative, `useTokenBurn = false`, transfers the burn share to a configured dead
address such as `0x000000000000000000000000000000000000dEaD`. Many SHIB burn trackers also
count those transfers. Both modes are supported; the default for SHIB is token `burn()`.

## Architecture

```mermaid
flowchart LR
    subgraph Users
      P[Player wallet<br/>MetaMask · Trust · Phantom · Coinbase · WC]
    end
    subgraph Offchain["Off-chain (optional)"]
      W[Web dapp<br/>Vite + wagmi]
      R[Relayer<br/>gasless enterFor]
      K[Keeper / cron<br/>backup performUpkeep, swap]
    end
    subgraph Eth["Ethereum mainnet"]
      L[BurnLotto]
      T[(SHIB<br/>0x95aD…C4cE)]
      VRF[ChainlinkVRFV25Provider]
      CL[Chainlink VRF v2.5<br/>Coordinator]
      AU[Chainlink Automation]
      GS[GasPoolSwapper]
      DEX[(Uniswap V2 router<br/>SHIB → WETH)]
    end

    P -- approve / enter / claim --> L
    P -- sign EIP-712 EnterRequest --> W --> R -- enterFor --> L
    W -- reads rounds, ranges, events --> L
    L -- transferFrom --> T
    AU -- checkUpkeep / performUpkeep --> L
    K -- performUpkeep --> L
    L -- requestRandomness --> VRF
    VRF <--> CL
    VRF -- onRandomness --> L
    L -- SHIB.burn\(\) --> T
    L -- gas pool share --> GS -- swap SHIB→WETH→ETH --> DEX
    GS -- ETH --> R
```

Round state machine: `Open → Drawing → Drawn → Settled` (empty rounds go `Open → Settled`).
Only one round can be waiting for randomness at a time.

The lotto talks to randomness through `IRandomnessProvider`, so a fork could swap in a
different source. The supported provider is Chainlink VRF v2.5.

## Repository layout

```
contracts/                 Foundry project
  src/BurnLotto.sol                      core lottery
  src/randomness/ChainlinkVRFV25Provider.sol
  src/gas/GasPoolSwapper.sol             optional gas-pool module (Uniswap V2)
  src/interfaces/…                       IRandomnessProvider, IAutomationCompatible, router, burnable
  src/mocks/MockSHIB.sol                 Sepolia/local SHIB stand-in (public burn(), no permit, faucet)
  src/mocks/MockRandomnessProvider.sol   local-only randomness (anvil)
  script/Deploy.s.sol                    JSON-driven deploy script
  script/config/                         local.json, sepolia.json, ethereum-mainnet.json
  test/                                  unit, fuzz, invariant, Chainlink-mock and mainnet fork tests
  extras/                                UNSUPPORTED reference (blockhash provider) — not compiled by default
  vendor/chainlink/                      the few MIT Chainlink files used (+ VRF mock for tests)
web/                       Vite + React dapp (Ethereum, Sepolia, local)
relayer/                   optional relayer, keeper and swap cron (mainnet / Sepolia / local)
scripts/export-abis.mjs    copies ABIs from contracts/out into web/ and relayer/
scripts/analyze.sh         re-runs Slither + Aderyn into audit/ (`npm run analyze --prefix contracts`)
docs/SECURITY.md           static-analysis index, tool versions, how to rerun
docs/SHIBARIUM-NOTES.md    Shibarium/Puppynet findings; not a supported target
audit/                     raw Slither/Aderyn reports, TRIAGE.md, THREAT-MODEL.md
```

## Quick start (local)

Requirements: [Foundry](https://getfoundry.sh), Node ≥ 20.6.

```bash
# contracts
cd contracts
npm install                                     # OpenZeppelin
npm run setup                                   # forge-std
forge test

# local chain + deploy (MockSHIB + MockRandomnessProvider, 1-hour rounds)
anvil &
CONFIG=local forge script script/Deploy.s.sol --rpc-url localhost --broadcast \
  --private-key 0xac0974bec39a17e36ba4a6b4d238ff944bacb478cbed5efcae784d7bf4f2ff80  # anvil test key #0

# web
cd ../web && cp .env.example .env && npm install && npm run dev   # http://localhost:5173
```

The default `web/src/config/deployments.ts` already points chain 31337 at the address the
local deploy produces on a fresh anvil. Get test tokens with `MockSHIB.faucet()`, e.g.
`cast send <token> "faucet()" --private-key <anvil key> --rpc-url localhost`. To finish a
local draw, either run `relayer/` → `npm run keeper` or call
`MockRandomnessProvider.fulfill(requestId, word)` yourself.

## Configuration reference

All of these are set once at deploy time (`BurnLotto.Config`) and are **immutable**
unless noted. JSON keys are the ones in `contracts/script/config/*.json`.

| JSON key | Contract field | Default (examples) | Notes |
|---|---|---|---|
| `token` / `deployMockToken` | `token` | mainnet SHIB / MockSHIB on test nets | SHIB has public `burn(uint256)`, no `permit`. `TOKEN` env overrides |
| `ticketPrice` | `ticketPrice` | `100000000000000000000000` (100,000 SHIB) | Base units, as a string |
| `roundDurationSeconds` | `roundDuration` | `604800` (7 days) | 60 s to 365 days |
| `firstRoundEnd` | `firstRoundEnd` | `0` = now + duration | Unix time; sets the weekly grid (e.g. Sunday 20:00 UTC). `FIRST_ROUND_END` env overrides |
| `claimWindowSeconds` | `claimWindow` | `2592000` (30 days) | 1 h to 365 days |
| `randomnessTimeoutSeconds` | `randomnessTimeout` | `86400` | After this, anyone can re-request randomness. 10 min to 30 days |
| `minTicketsPerEntry` | `minTicketsPerEntry` | 1 | |
| `maxTicketsPerWallet` | `maxTicketsPerWallet` | 0 (unlimited) | Per round. Wallets are cheap: this is a soft limit |
| `split.winnerBps` | `winnerBps` | 5000 | **All four must sum to 10000** |
| `split.burnBps` | `burnBps` | 4500 (5000 if no gas pool) | Rounding dust also goes to burn |
| `split.gasPoolBps` | `gasPoolBps` | 500 on mainnet, 0 on Sepolia/local | Requires a receiver |
| `split.feeBps` | `feeBps` | 0 | Optional operator fee; requires `feeRecipient` |
| `burnAddress` | `burnAddress` | `0x…dEaD` | Used only when `useTokenBurn = false` (optional dead-address mode) |
| `useTokenBurn` | `useTokenBurn` | true | true = call `token.burn(amount)` and reduce `totalSupply` (SHIB default) |
| `feeRecipient` | `feeRecipient` | `0x0` | |
| `unclaimedPolicy` | `unclaimedPolicy` | `"burn"` | `"burn"` or `"rollover"` (into the current round) |
| `relayedEntriesEnabled` | `relayedEntriesEnabled` | false (true on Sepolia/local) | **Owner can toggle** (it doesn't affect funds) |
| `randomness.type` | `randomness` | `chainlink` | `chainlink` (mainnet/Sepolia), `mock` (anvil only), or `existing` |
| `randomness.coordinator/keyHash/subscriptionId/callbackGasLimit/requestConfirmations/nativePayment` | VRF provider | see below | Provider owner can tune these later. `VRF_SUBSCRIPTION_ID` env overrides |
| `gasPool.deploySwapper/router/wrappedNative/refillRecipient/keeper` | `GasPoolSwapper` | Uniswap V2 + WETH | Or `gasPool.receiver` to send the share to a plain wallet |
| `OWNER` (env) | `owner` | deployer | Use a multisig. Provider/swapper ownership transfers are 2-step (`acceptOwnership`) |

Web config: `web/src/config/site.ts` (name, tagline, colors, logo, links, relayer URL) and
`web/src/config/deployments.ts` (addresses per chain id). Env: `VITE_WALLETCONNECT_PROJECT_ID`,
`VITE_RELAYER_URL`, `VITE_RPC_1`, `VITE_RPC_11155111`.

## Deploying

```bash
cd contracts
cp ../.env.example .env && source .env            # fill RPCs, ETHERSCAN_API_KEY, OWNER …
cast wallet import deployer --interactive           # encrypted keystore (recommended)

# 1. Sepolia rehearsal (MockSHIB, Chainlink VRF v2.5)
CONFIG=sepolia VRF_SUBSCRIPTION_ID=<id> FOUNDRY_PROFILE=sepolia \
  forge script script/Deploy.s.sol --rpc-url sepolia --account deployer --broadcast --verify

# 2. Ethereum mainnet, original SHIB
CONFIG=ethereum-mainnet VRF_SUBSCRIPTION_ID=<id> OWNER=<multisig> FIRST_ROUND_END=<unix> \
  FOUNDRY_PROFILE=mainnet forge script script/Deploy.s.sol --rpc-url mainnet --account deployer --broadcast --verify
```

The script deploys (MockSHIB if configured) → randomness provider → `GasPoolSwapper` (if
`gasPoolBps > 0` and `deploySwapper`) → `BurnLotto`, wires `provider.setConsumer(lotto)`,
and transfers provider/swapper ownership to `OWNER` (they must `acceptOwnership()`). It
checks that the config's `chainId` matches the RPC. Dry-run any config first by leaving off
`--broadcast` (add `--fork-url` to simulate against a live chain).

After deploying:
1. Add the **provider** address as a consumer of your VRF subscription.
2. Register a Chainlink Automation upkeep (or run the keeper as a backup).
3. `node scripts/export-abis.mjs` (if you changed the contracts), then put the lotto address
   and deploy block in `web/src/config/deployments.ts` and `npm run build` the web app.

## Chainlink VRF + Automation setup

Addresses below were copied from the Chainlink docs on 2026-11-28. Re-check
[VRF supported networks](https://docs.chain.link/vrf/v2-5/supported-networks) and
[Automation networks](https://docs.chain.link/chainlink-automation/overview/supported-networks)
before you deploy — they can change.

**Ethereum mainnet**

| Item | Address |
|---|---|
| SHIB | `0x95aD61b0a150d79219dCF64E1E6Cc01f0B64C4cE` |
| VRF v2.5 coordinator | `0xD7f86b4b8Cae7D942340FF628F82735b7a20893a` |
| 200 gwei key hash | `0x8077df514608a09f83e4e8d300645594e5d7234665448ba83f51a50f842bd3d9` |
| 500 gwei key hash (example config) | `0x3fd2fec10d06ee8f65e7f2e95f5c56511359ece3f33960ad8a866ae24a8ff10b` |
| 1000 gwei key hash | `0xc6bf2e7b88e5cfbb4946ff23af846494ae1f3c65270b79ee7876c9aa99d3d45f` |
| LINK | `0x514910771AF9Ca656af840dff83E8264EcF986CA` |
| Min request confirmations | 3 (used in the example config) |
| Automation registry | `0x6593c7De001fC8542bB1703532EE1E5aA0D458fD` |
| Automation registrar | `0x6B0B234fB2f380309D47A7E9391E29E9a179395a` |
| Uniswap V2 router | `0x7a250d5630B4cF539739dF2C5dAcb4c659F2488D` |
| WETH | `0xC02aaA39b223FE8D0A0e5C4F27eAD9083C756Cc2` |

**Sepolia**

| Item | Address |
|---|---|
| VRF v2.5 coordinator | `0x9DdfaCa8183c41ad55329BdeeD9F6A8d53168B1B` |
| 500 gwei key hash | `0x787d74caea10b2b357790d5b5247c2f63d1d91572a9846f780606e4d953677ae` |
| LINK (faucet: faucets.chain.link) | `0x779877A7B0D9E8603169DdbD7836e478b4624789` |
| Min request confirmations | 3 |
| Automation registry / registrar | `0x86EFBD0b6736Bed994962f9797049422A3A8E8Ad` / `0xb0E49c5D0d05cbc241d68c05BC5BA1d1B7B72976` |

**VRF v2.5 (subscription):**
1. Go to <https://vrf.chain.link>, pick Ethereum or Sepolia and create a subscription.
2. Fund it with LINK, or with ETH if you set `nativePayment: true`.
3. Deploy with `VRF_SUBSCRIPTION_ID=<id>`, then **add `ChainlinkVRFV25Provider` as a
   consumer** (the provider requests randomness, not the lotto).
4. Choose a key hash (gas lane) and keep `requestConfirmations` ≥ 3 on both networks.
   Keep `callbackGasLimit` at 500,000.

Chainlink VRF v1/v2 shut down in November 2026. This repo uses **v2.5** only.

**Automation (custom logic):**
1. At <https://automation.chain.link>, register a new upkeep → *Custom logic* → target the
   **BurnLotto** address, with a gas limit of about 1,000,000.
2. `checkUpkeep` returns one action at a time: settle a drawn round, close an ended round,
   retry timed-out randomness, or expire an unclaimed prize. `performUpkeep` re-validates
   everything, so performData can't be abused.
3. Fund the upkeep with LINK.

You don't need Automation: every action is a permissionless function (`closeRound`,
`retryDraw`, `settle`, `claim`, `expireUnclaimed`), and `relayer/` → `npm run keeper` does
the same job from any server.

## Gas modes

| Mode | Config | Player pays | Operator pays |
|---|---|---|---|
| **(a) Self-pay (default)** | `relayedEntriesEnabled: false` | approve (once) + each `enter` | VRF + Automation fees |
| **(b) Gasless relayed entries** | `relayedEntriesEnabled: true`, run `relayer`, set `VITE_RELAYER_URL` | approve once (SHIB has no permit) | every `enterFor` (refilled by the gas pool) |

* Relayed entries are EIP-712 `EnterRequest(address player,uint256 tickets,uint256 nonce,uint256 deadline)`
  signatures, with domain `BurnLotto` / version `1` / chainId / contract address. Sequential
  nonces (OpenZeppelin `Nonces`) prevent replays, `deadline` limits staleness, and ERC-1271
  smart wallets are supported.
* For permit tokens (not SHIB), `enterWithPermit` / `enterForWithPermit` try `permit()` first
  and ignore a failure, so a front-run permit can't block the entry.
* **Gas pool:** `gasPoolBps` of every pot goes to `GasPoolSwapper`, which swaps SHIB → WETH
  on Uniswap V2, unwraps, and sends ETH to the relayer wallet. Guards: `minNativeOut > 0`
  and within `maxSlippageBps` of the spot quote, a per-swap `maxSwapAmount`, and keeper-only
  by default. Use a private mempool (Flashbots Protect / MEV Blocker) on mainnet. The module
  is separable: set `gasPoolBps = 0`, or point `gasPool.receiver` at any wallet.

Mainnet gas is not cheap: each entry is roughly 100–150k gas (the first entry per wallet
per round costs more). Relayed mode means the operator pays that.

## Other EVM chains

This repo is **mainnet-only** as a supported product (plus Sepolia and local anvil for
testing). The contracts take every address and parameter from the constructor and use
timestamps rather than block numbers, so a determined fork could retarget them, but that
path is **untested and unsupported** here.

Notes from a look at **Shibarium / Puppynet** (no Chainlink VRF or Automation, ShibaSwap,
a thin SHIB/WBONE pool, BONE gas, and why a blockhash fallback is weaker) are in
**[docs/SHIBARIUM-NOTES.md](docs/SHIBARIUM-NOTES.md)**. An unsupported reference provider
lives in `contracts/extras/` and is not compiled or deployed by default.

## Security notes and known limitations

**What the owner can and cannot do**
* The owner **can**: pause *new entries* (draws, settlement, claims and expiry keep
  working), toggle relayed entries, and transfer or renounce ownership (2-step;
  renouncing is blocked while paused so entries can't be frozen forever).
* The owner **cannot**: withdraw or redirect pot/prize funds, change the split, price,
  token, burn target, timings or randomness provider, or pick a winner. There is no
  upgradeability or proxy, and every value-moving function is `nonReentrant`.
* The **VRF provider's owner** can tune operational parameters (key hash, gas limit,
  confirmations, subscription id, payment mode). A wrong setting can *stall* draws, which
  are then retried after the timeout, but it can't choose the VRF output. Renounce or hand
  it to a multisig once things are stable.
* The **swapper's owner** decides where the gas pool's ETH goes. That's the purpose of the
  gas pool, and it never touches the pot.

**Randomness**
* Chainlink VRF output is verified on-chain by the coordinator. Entries close before the
  request, so no one can buy tickets after seeing the result.
* **Re-request window:** if randomness hasn't arrived within `randomnessTimeout`, anyone can
  re-request. Previous request ids stay valid while the round is still `Drawing`, so the
  first fulfillment to land wins (an older in-flight VRF callback cannot be discarded by
  front-running `retryDraw()`). A later fulfillment after the round has left `Drawing` is
  ignored. Keep the timeout long (24 h default); Chainlink fulfillments normally land within
  minutes.
* Settlement runs inside the randomness callback through a try/catch'd self-call. If the
  callback runs out of gas, the round stays `Drawn` and anyone can `settle()`. Gas
  estimators pick the *lowest* gas that succeeds (the path where settle is skipped), so
  keepers that call a mock `fulfill` (local only) should send generous gas. The bundled
  keeper uses ≥ 800k.

**Tokens and economics**
* Fee-on-transfer tokens are handled (amount received is credited). **Rebasing tokens are
  not supported.**
* SHIB itself has no blacklist, so a SHIB winner can always be paid. On forks that use a
  token which can refuse a transfer (for example a blocklist), a winner who cannot receive
  tokens cannot claim, and the prize expires per policy after the claim window.
* `maxTicketsPerWallet` is per address, so sybils can get around it.
* Gas-pool swaps can be sandwiched: use private RPCs, conservative `maxSwapAmount`, and
  off-chain TWAP-based `minNativeOut`.
* Ticket ranges and per-player indexes grow with entries. Views are paginated, and the
  winner search is O(log n).

**Not audited.** Get an independent audit before holding meaningful value. Static-analysis
outputs, a finding-by-finding triage and a short threat model live in
[`docs/SECURITY.md`](docs/SECURITY.md) and the [`audit/`](audit/) folder. Re-run the tools
with `bash scripts/analyze.sh` (or `npm run analyze --prefix contracts`).

## Fork and customize

1. **Rebrand:** `web/src/config/site.ts` (name, tagline, colors, links, disclaimer) and
   `web/public/logo.svg` / `index.html`.
2. **Economics / schedule:** edit `contracts/script/config/ethereum-mainnet.json` (or
   `sepolia.json` for rehearsals).
3. **Payout logic:** multiple winners or tiers can be built on `_settle` / `onRandomness` in
   `BurnLotto.sol`. Keep the conservation invariant test passing.
4. After contract changes run `forge test`, then `node scripts/export-abis.mjs` so the web
   app and relayer get the new ABI.

## Testing

```bash
cd contracts
forge test                                   # unit + fuzz + invariant + Chainlink VRF mock
FOUNDRY_PROFILE=ci forge test                # heavier fuzz/invariant runs
MAINNET_RPC_URL=… forge test --match-path "test/fork/*"   # real SHIB + Uniswap V2
```

| Suite | What it covers |
|---|---|
| `BurnLotto.t.sol` | config validation, ranges/ticket lookup, caps, pause scope, ownership, full draw cycle, zero-entry rounds, schedule alignment, single pending draw, provider failures, retry/timeout + first-fulfillment-wins, claims/expiry (burn + rollover, reverting recipient), token-burn mode, settlement fallback, fee split, fee-on-transfer, permit paths, relayed entries (valid, replay, wrong signer, tampering, expiry, nonce order, cross-contract, ERC-1271), automation cycle |
| `BurnLotto.fuzz.t.sol` | ticket mapping vs a naive model, split conservation for any bps/price, schedule grid |
| `invariant/BurnLotto.invariant.t.sol` | **token conservation** (`entered + donated == burned + prizes + gasPool + fees + liabilities`), balance == liabilities, external balances == counters, ticket-range contiguity, ≤ 1 pending draw, winner owns the winning ticket |
| `ChainlinkVRFProvider.t.sol` | end-to-end with Chainlink's own `VRFCoordinatorV2_5Mock` (LINK and native payment, low callback gas, coordinator reverts) |
| `MockRandomnessProvider.t.sol` | local mock provider wired to the lotto |
| `GasPoolSwapper.t.sol` | swaps, access control, slippage floor, worse-than-quote execution, caps |
| `fork/Fork.t.sol` | real SHIB on Ethereum: `SHIB.burn()` reduces `totalSupply` by the burned amount; Uniswap V2 gas-pool swap (skipped unless `MAINNET_RPC_URL` is set) |
| `MockSHIB.t.sol` | mock token `burn()` drops `totalSupply` and emits `Transfer` to `address(0)`; no permit surface |

## License

[MIT](LICENSE)
