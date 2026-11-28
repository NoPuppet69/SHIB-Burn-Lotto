# Shibarium notes (not a supported target)

This project is built and tested for **original SHIB on Ethereum mainnet**. Shibarium
(chain 109) and its Puppynet testnet (chain 157) are documented here only, from checks run
on 2026-11-28, so a fork author can see what would have to change. Nothing in this folder
is a supported deployment path.

## What we found

| Item | Shibarium (109) | Puppynet (157) |
|---|---|---|
| Native gas coin | BONE | BONE |
| Wrapped native | WBONE `0xC76F4c819D820369Fb2d7C1531aB3Bb18e6fE8d8` | — |
| Bridged SHIB | `0x495eea66B0f8b636D441dC6a98d8F5C3D455C4c0` (docs.shib.io; on-chain `SHIB`, 18 decimals) | use a mock token |
| Chainlink VRF v2.5 | **Not listed** in [Chainlink's supported networks](https://docs.chain.link/vrf/v2-5/supported-networks) | Not listed |
| Chainlink Automation | **Not listed** in [Automation networks](https://docs.chain.link/chainlink-automation/overview/supported-networks) | Not listed |
| DEX (V2-style) | ShibaSwap V1 router `0xEF83bbB63E8A7442E3a4a5d28d9bBf32D7c813c8` (`WETH()` returns WBONE, confirmed on-chain) | n/a |
| Avg block time | ~6.0–6.9 s (measured over recent blocks) | ~5.0 s |
| EVM opcodes | `PUSH0`, `MCOPY` and `TLOAD` succeeded in `eth_call` probes | same |
| RPC | `https://rpc.shibarium.shib.io` (some HTTP clients need a User-Agent header) | `https://rpc.puppynet.shib.io` |
| Explorer | shibariumscan.io (Blockscout) | puppyscan.shib.io |

A fork test against live Shibarium (2026-11-28) swapped 5M SHIB → WBONE on ShibaSwap and
received **~440 BONE**. That looks like a thin or mispriced pool, so a gas-pool swap of any
real size would need a tight `maxSwapAmount` and a hard look at the quote first.

## Why this repo does not ship a Shibarium build

The official randomness source is **Chainlink VRF v2.5**, which is not available on
Shibarium. Without it you would have to plug in another `IRandomnessProvider`. The only
reference implementation in this repo is
`contracts/extras/BlockhashRandomnessProvider.sol`, which is **unsupported and not for
production**. Its weaknesses:

* It derives the word from a future `blockhash` (plus an optional operator commit-reveal
  secret). Block producers on Bor-based chains (Shibarium is one) can influence or withhold
  blocks.
* In commit-reveal mode the operator can refuse to reveal an unfavourable result and force
  a retry — a free re-roll.
* If nobody calls `fulfill` within 256 blocks (~25 minutes at ~6 s/block) the blockhash is
  gone and the lotto has to re-request after `randomnessTimeout`.
* That is acceptable for experiments and tiny pots, and not acceptable for a real prize.

`delayBlocks` (5 in the old draft config) waits ~30 s after the request. Bor checkpoints
to Ethereum through Heimdall; short reorgs are possible, so a larger delay is safer.
**Finality depth on Shibarium was not verified.**

There is also no Chainlink Automation, so draws would need the `relayer/` keeper (or any
cron that calls the permissionless `closeRound` / `retryDraw` / `settle` / `expireUnclaimed`
functions) plus a `fulfill` on whatever randomness provider you use.

## What a fork would need to change

1. **Randomness.** Implement `IRandomnessProvider` (async; return a non-zero unique id;
   later call `onRandomness(id, word)`). Options: a third-party VRF if one exists on
   Shibarium, or — with eyes open to the weaknesses above — the extras blockhash provider.
   Do not treat that extras contract as production-ready.
2. **Token and burn.** Use Shibarium SHIB `0x495eea66…C4c0`. Mainnet SHIB *does* implement
   a public `burn(uint256)`; this note does not re-verify that selector on the Shibarium
   token. Check it on-chain before choosing a mode: set `useTokenBurn = true` if that
   token's `burn(uint256)` works the same way, otherwise keep `useTokenBurn = false` and
   transfer the burn share to `0x…dEaD`.
3. **Gas pool.** Point the swapper at the ShibaSwap V1 router and WBONE, and treat
   liquidity as suspect until you have checked it yourself. Native gas is BONE, not ETH.
4. **Automation / keeper.** Run `relayer/` → `npm run keeper` (you would also have to
   restore any fulfill path your provider needs — the shipped keeper only auto-fulfills
   the local `MockRandomnessProvider`).
5. **Compiler / verification.** A `paris` or `cancun` evm_version should work based on the
   opcode probes; verify with Blockscout
   (`forge verify-contract … --verifier blockscout --verifier-url https://shibariumscan.io/api/`).
   Whether Puppynet's explorer accepts the same API is **unverified**.
6. **Web / relayer.** Add chain 109 (and 157) to `web/src/config/chains.ts` and
   `deployments.ts`, and relax the relayer's chain-id allow-list. Public RPCs may need a
   User-Agent header and a small `logRange` for `eth_getLogs`.

None of that is maintained or tested in this repository.
