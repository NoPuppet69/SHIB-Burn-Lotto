# Static-analysis triage

Scope: `contracts/src` (BurnLotto, GasPoolSwapper, ChainlinkVRFV25Provider, interfaces).
Vendor, mocks, extras, tests and scripts were excluded unless a finding there was relevant
to production behavior.

Tools: **Slither 0.11.6** (solc 0.8.28 via solc-select 1.2.0), **Aderyn 0.6.8** (88
detectors; built from the official v0.6.8 source tarball after the Cyfrin installer was
retired on 2026-11-13). Raw outputs: `slither-before.txt`, `slither.txt` / `slither.json`,
`aderyn-report.md` / `aderyn-report.json`.

Status key:

- **Fixed** — true positive, code changed (and tests added where it mattered).
- **False positive / intended** — documented; a `slither-disable` is present only together
  with a justification comment in the source.
- **Informational, cheap fix** — style / NatSpec / events / constants, applied.
- **Left as-is** — accepted residual or style nit, with rationale.

## Counts

| Tool | When | High | Medium | Low | Informational | Total |
|---|---|---:|---:|---:|---:|---:|
| Slither | Before fixes | 1 | 4 | 15 | 6 | 26 |
| Slither | After fixes + justified disables | 0 | 0 | 0 | 1 | 1 |
| Aderyn | First run (pre-style fixes) | 0 | — | 6 | — | 6 |
| Aderyn | After pragma pin + named constants | 0 | — | 3 | — | 3 |

Aderyn has no Medium band in this report.

---

## Slither — before → after

| ID | Detector | Severity | Status | Rationale / fix |
|---|---|---|---|---|
| S-H1 | `reentrancy-balance` on `GasPoolSwapper.swap` | High | False positive / intended | The WETH balance is read before the router call and subtracted after it (standard balance-delta). The function is `nonReentrant`, so the post-swap check cannot observe a stale balance from a reentrant swap. Disabled with a justification comment around `swap`. |
| S-M1 | `incorrect-equality` (`received == 0` in `_pull`) | Medium | False positive / intended | Exact zero is the failure we want (the token paid the lotto nothing). A 1-wei residual is credited, not rejected. Disabled on that line with a justification. |
| S-M2 | `reentrancy-no-eth` on `_requestRandomness` | Medium | False positive / intended | The provider must return the request id before it can be stored. Official providers (Chainlink VRF v2.5, the local mock) deliver the word in a *later* transaction. `closeRound` / `retryDraw` are already `nonReentrant`, so a hypothetical sync callback cannot re-enter fund flows. Disabled around `_requestRandomness` with a justification. A sync callback that arrived before the id was stored would leave the draw stuck and retryable — not a loss of funds. |
| S-M3 | `uninitialized-local` `toRound` in `_expire` | Medium | Fixed | Initialized to `0`. The burn-policy path never writes it; the event still needs a defined value. |
| S-M4 | `uninitialized-local` `carried` in `_openNext` (or equivalent) | Medium | Fixed | Initialized to `0`. |
| S-L1 | `reentrancy-benign` on `_requestRandomness` (write `requestToRound` after the call) | Low | False positive / intended | Same justification as S-M2; same disable block. |
| S-L2 | `reentrancy-benign` on `enterWithPermit` | Low | False positive / intended | `permit` then `_enter` is one atomic `nonReentrant` function. A malicious token cannot re-enter the lotto mid-entry. SHIB has no permit; this path is for forks onto permit-capable tokens. Disabled with a justification. |
| S-L3 | `reentrancy-benign` on `enterForWithPermit` | Low | False positive / intended | Same as S-L2. |
| S-L4 | `reentrancy-benign` on `_expire` (cursor / burn order) | Low | Fixed | Checks-effects-interactions: mark expired, move accounting, emit, advance the expiry cursor, *then* burn (external transfer or `token.burn`). |
| S-L5 | `reentrancy-events` on `ChainlinkVRFV25Provider.requestRandomness` | Low | False positive / intended | The coordinator returns the request id; the event has to follow. Fulfillment is a later transaction. Disabled with a justification. |
| S-L6–S-L15 | `timestamp` (10 hits: `isClaimable`, `_closeRound`, `_expire`, constructor, `_retryDraw`, `_enter`, `claim`, `_nextAction`, `_verifyRequest`, and a misattribution on `ownerOfTicket`) | Low | False positive / intended | Round length, claim windows, EIP-712 deadlines and the VRF retry timeout are specified in seconds, so they use `block.timestamp` on purpose. `block.number` is avoided because L2 / variable block times would change real-world duration. A validator can skew a timestamp by a few seconds, which is immaterial for a weekly round or a 24-hour timeout. The `ownerOfTicket` hit is a detector misattribution (the check is `ticket >= totalTickets`). A file-level `slither-disable-start timestamp` was tried and dropped: Slither only honors one active `disable-start` at a time, which would have swallowed the justified disables on reentrancy findings. Instead `scripts/analyze.sh` and `contracts/slither.config.json` exclude the `timestamp` detector project-wide. The 10 hits remain in `slither-before.txt`. |
| S-I1 | `cyclomatic-complexity` of the constructor (14) | Informational | Left as-is | The constructor validates a large `Config` struct once. Splitting it would not change behavior or reduce risk. This is the only Slither finding remaining after the pass. |
| S-I2 | `low-level-calls` in `GasPoolSwapper.swap` (ETH send) | Informational | False positive / intended | Sending ETH requires a low-level `call`. A reverting recipient rolls the whole swap back. Disabled on that line with a justification. `Swapped` is now emitted *before* the ETH transfer so a recipient that reenters the recipient contract (not the swapper — it is `nonReentrant`) still has a consistent log if the call were somehow to succeed after a partial effect; a revert still undoes the emit. |
| S-I3–S-I6 | `unindexed-event-address` on `ConsumerSet`, `RouterSet`, `RefillRecipientSet`, `KeeperSet` | Informational | Fixed | Those address parameters are now `indexed`. |

## Aderyn

| ID | Detector | Severity | Status | Rationale / fix |
|---|---|---|---|---|
| A-L1 | Centralization risk (Ownable2Step on BurnLotto, GasPoolSwapper, ChainlinkVRFV25Provider; `pause` / `unpause` / `setRelayedEntriesEnabled` / `renounceOwnership`; swapper policy + keepers; VRF `setConsumer` / `setParams`) | Low | False positive / intended (product assumption) | Owners are trusted for *operational* knobs only. The lotto owner cannot withdraw or redirect pot/prize funds, change the split, token, price, timings or randomness provider, or pick a winner. Pause only blocks new entries. The VRF owner can stall draws (wrong key hash / subscription) but cannot choose the VRF output; retries after timeout still depend on a working provider. The swapper owner directs gas-pool ETH (that is the point of the gas pool) and never touches the pot. See `THREAT-MODEL.md`. A human auditor should still review the owner surface and deployment key hygiene. |
| A-L2 | Large numeric literal `10_000` (`BPS` in BurnLotto; previously also inline in the swapper) | Low | Informational; partly fixed / remainder left as-is | The swapper now uses a `BPS` constant. `BPS = 10_000` in BurnLotto is left as an underscore literal rather than `1e4` because the basis-point meaning is clearer to reviewers. |
| A-L3 | Literal instead of constant (`60`, `1 hours`, `365 days`, `10 minutes`, `30 days`, default 3% slippage, `10_000` in the swapper) | Low | Fixed | Named constants: `MIN_/MAX_ROUND_DURATION`, `MIN_/MAX_CLAIM_WINDOW`, `MIN_/MAX_RANDOMNESS_TIMEOUT` on BurnLotto; `BPS`, `DEFAULT_MAX_SLIPPAGE_BPS`, `MAX_SLIPPAGE_BPS` on the swapper. |
| A-L4 | Local variable shadows state variable (every field of `BurnLotto.Config`) | Low | False positive / intended | The constructor-config struct deliberately uses the same names as the immutables it initializes (`c.ticketPrice` → `ticketPrice`, and so on). Renaming the struct fields would be a noisy API break for deploy scripts and would not remove a bug. |
| A-L5 | PUSH0 opcode (`pragma` / Shanghai+) | Low | False positive / intended | Supported deployment is Ethereum mainnet (and Sepolia / local anvil) with `evm_version = cancun`. PUSH0 is required and available. |
| A-L6 | Unspecific Solidity pragma `^0.8.24` | Low | Fixed | Production `src/` (including interfaces) is pinned to `pragma solidity 0.8.28`, matching `foundry.toml`. |

---

## Manual review (focused areas) — issues fixed in this pass

These were reviewed independently of the scanners.

| Area | Finding | Status |
|---|---|---|
| VRF callback + timeout re-request | After `randomnessTimeout`, `_retryDraw` used to delete `requestToRound[oldId]` and `onRandomness` required `r.requestId == requestId`. A caller who saw an in-flight VRF fulfillment in the mempool after the timeout could `retryDraw()` first and invalidate it. | **Fixed.** First fulfillment wins: old request ids stay mapped; `onRandomness` accepts any id mapped to a still-`Drawing` round. Tests: `test_Retry_AfterTimeout_EarlierFulfillmentStillCounts`, `test_Retry_AfterTimeout_NewRequestCanFulfillIfOldNeverArrives`. |
| Binary search / range boundaries | Search assumed a non-empty `ranges` array (public `ownerOfTicket` already returned `address(0)` for `ticket >= totalTickets`). `TicketRange.first` is `uint96`; a truncated index would break the search. | **Fixed.** Empty-range guard returns `address(0)`. `_enter` reverts `TicketOverflow` if `first + numTickets` would exceed `uint96`. The 2^96 boundary is not exercised end-to-end (infeasible to fill); the check is straightforward arithmetic. |
| EIP-712 relayed entries | Domain is OpenZeppelin `EIP712("BurnLotto", "1")` (name, version, chainId, verifyingContract). Sequential `Nonces`. `SignatureChecker` (EOA + ERC-1271). Existing tests cover valid / replay / wrong signer / tampering / expiry / nonce order / cross-contract / ERC-1271. | **No bug found.** Residual: a player who reuses the same nonce on a *different* chain is already protected by chainId in the domain; a different lotto deployment has a different `verifyingContract`. |
| GasPoolSwapper minOut / slippage / sandwich | `minNativeOut` must be > 0 and at least `(1 - maxSlippageBps)` of the router's *spot* quote. Spot is sandwichable in the public mempool. `maxSwapAmount` and keeper-only mode exist. | **No additional code bug.** Residual risk for a human auditor / operator: use a private RPC (or MEV-aware relay), conservative `maxSwapAmount`, and an off-chain TWAP when choosing `minNativeOut`. See `THREAT-MODEL.md`. `Swapped` is now emitted before the ETH send. |
| Conservation | Invariant: `entered + donated == burned + prizes + gasPool + fees + liabilities`. Still holds after the expiry CEI change (burn happens after accounting). | **No bug found.** Invariant suite still passes. |
| Claim / expiry, winner who cannot receive tokens | Claim already used CEI (`prizeClaimed` and liabilities update before `safeTransfer`); a reverting transfer rolls the claim back so the prize stays claimable and can later expire. | **Covered with a test.** `test_RevertingRecipient_ClaimReverts_ExpireRecoversFunds`: if the winner cannot receive the ticket token (e.g. a fork onto a token with a blocklist, or a contract that reverts on transfer), claim rolls back and after the window `expireUnclaimed` recovers the prize. **Mainnet SHIB has no blacklist**, so a SHIB winner can always be paid. |

`onRandomness` is deliberately **not** `nonReentrant`: settlement is an external self-call (`settleFromCallback`) that must be able to take the guard. The callback itself is gated by `OnlyRandomnessProvider` and first-fulfillment-wins.

---

## Items that still need a human auditor's judgment

Not simple code bugs; they are product / operational residual risks.

1. **Gas-pool sandwiching.** The on-chain slippage floor is against a manipulable Uniswap V2 spot quote. Operators should not rely on it alone for large swaps.
2. **VRF provider owner can stall draws** (bad key hash, subscription, or consumer). They cannot choose the random word, but liveness depends on a working provider and a funded subscription. Prefer a multisig / renounce once parameters are stable.
3. **Lotto owner pause / relay toggle / two-step ownership.** Pause is scoped to new entries, and renounce is blocked while paused, but a compromised owner can still halt ticket sales.
4. **Winner who cannot receive tokens** (relevant to forks onto tokens with blocklists, or a contract winner that reverts on transfer). Funds are not stuck forever, but they sit until `claimWindow` elapses and someone calls `expireUnclaimed`. Mainnet SHIB has no blacklist, so a SHIB winner can always be paid.
5. **SHIB has no `permit`** (first-time approvals cost the player gas). It *does* have a public `burn(uint256)`; the shipped default is `useTokenBurn = true` so settlement calls `SHIB.burn(amount)` and `totalSupply` drops. `useTokenBurn = false` (transfer to a dead address) remains an optional mode.
6. **Rebasing / fee-on-balance tokens are unsupported.** Fee-on-*transfer* is handled via balance-delta.
7. **`maxTicketsPerWallet` is per address** and can be bypassed with sybil wallets.
8. **Chainlink addresses** in the docs / configs are a snapshot as of 2026-11-28 and must be re-checked against Chainlink docs before a live deploy.
9. **This repo is not a substitute for a professional audit** before holding meaningful value.
10. **`uint96` ticket-index cap** is defensive and not e2e-tested at the 2^96 boundary (economically unreachable at normal ticket prices).
11. **First-fulfillment-wins** means that if both the original and the retried VRF requests are in flight, whichever callback is mined first settles the round. That is the intended liveness/fairness tradeoff after a timeout; an auditor may want to confirm they agree.

`slither-disable` comments in source always sit next to a short justification. Do not treat a disable as a suppression without reading that comment and this table.
