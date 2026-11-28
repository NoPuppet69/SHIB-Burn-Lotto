# Threat model (short)

A starting point for a future auditor. This is not a complete audit.

Supported deployment: original SHIB on **Ethereum mainnet**, with Chainlink VRF v2.5,
Chainlink Automation (optional), and Uniswap V2 (WETH) for the optional gas-pool swapper.
Sepolia and local anvil are for rehearsal only.

## Assets

- **Round pot** — ticket payments plus donations held by `BurnLotto` until settlement.
  After settlement the contract should only still hold the **winner's prize** (and only
  until claim or expiry). The burn share is sent at settlement; gas-pool and fee shares
  are transferred at settlement to their configured receivers.
- **Unclaimed prize** — remains a liability until `claim` or `expireUnclaimed`.
- **Accounting invariant** — `entered + donated == burned + prizes + gasPool + fees + liabilities`.
- **Draw integrity** — the winning ticket must be a verifiable function of a random word
  that cannot be influenced by late entries.
- **Gas-pool inventory** — SHIB (or the configured token) at `GasPoolSwapper`, and the ETH
  it unwraps for the refill recipient. This is *not* pot money, but it is still value.
- **VRF subscription funds** — LINK or native paid to Chainlink, held outside these
  contracts (the provider owner / subscription admin).

## Actors

| Actor | What they can do | What they must not be able to do |
|---|---|---|
| Player | Enter (or sign an EIP-712 entry for a relayer), donate, claim their prize, permissionlessly close / retry / settle / expire | Buy tickets after the round is closed; change the split; steal another player's prize; replay a relayed entry |
| Relayer | Submit a valid `enterFor` / `enterForWithPermit` | Forge a signature, replay a nonce, or bind a request to a different chain or lotto |
| Keeper / Automation / any caller | `checkUpkeep` / `performUpkeep`, `closeRound`, `retryDraw`, `settle`, `expireUnclaimed`; optionally `GasPoolSwapper.swap` if they are a keeper (or if permissionless mode is on) | Redirect the pot; choose the winning ticket; disable the slippage floor |
| Lotto owner (Ownable2Step) | Pause/unpause *new entries*, toggle relayed entries, transfer/renounce ownership (renounce blocked while paused) | Withdraw or redirect pot/prize, change token / price / split / timings / burn target / randomness provider, pick a winner, upgrade the contract |
| VRF provider owner | Set the consumer once; retune key hash, subscription, callback gas, confirmations, native vs LINK payment | Choose the VRF output; spend the pot |
| Swapper owner | Set router/path, refill recipient, keepers, permissionless flag, max slippage, max swap amount | Touch the lotto pot |
| Chainlink VRF coordinator | Deliver a verified random word to the provider, which forwards `onRandomness` | The lotto only accepts the provider it was constructed with |
| Token (SHIB) | Transfers and a public self-burn `burn(uint256)`. No permit, no pause, no owner, no blacklist. | SHIB itself cannot block a winner; a fork onto a token that reverts on transfer is a different matter (expiry after the claim window is the recovery path) |
| Miner / validator / searcher | Reorder transactions, sandwich a public-mempool swap, slightly skew `block.timestamp` | Insert tickets after close; un-do a mined first fulfillment; jump a weekly window by more than a small timestamp skew |
| Attacker (general) | Grief with zero-value transfers, spam ranges, front-run public swaps, try to stall or re-request draws | Drain the pot or bias the official VRF word |

## Trust assumptions

- **Chainlink VRF v2.5** is honest and available, and the subscription stays funded. The
  on-chain coordinator verifies the proof. This template does **not** treat the
  unsupported `extras/BlockhashRandomnessProvider` as a production randomness source.
- **The ticket token** is a non-rebasing ERC-20. Fee-on-transfer is tolerated (credited
  amount is the balance delta). A 100% fee transfer is rejected. SHIB on Ethereum matches
  this: no `permit`, no pause, no owner, no blacklist, and a public `burn(uint256)` that
  reduces `totalSupply`. The shipped default is `useTokenBurn = true`.
- **Owners** of the three contracts are operationally trusted but capability-limited as in
  the table above. Production deploys should use a multisig (or renounce the VRF/lotto
  owner once parameters are stable).
- **Uniswap V2** spot quotes are not an oracle. They are only a *floor* under `minNativeOut`.
- **Timing** uses `block.timestamp` (never `block.number`). Operators accept a small
  validator skew relative to weekly rounds and a 24-hour randomness timeout.
- **IRandomnessProvider** implementations used in production must fulfill in a **separate
  transaction**. A synchronous callback is outside the supported model (the draw would
  stall and become retryable rather than lose funds).
- Launchers — not this template — are responsible for lottery / gaming-law compliance.

## Controls already in the design

- No proxies or upgradeability; almost all economics are `immutable`.
- `ReentrancyGuard` on every value-moving entry point. `onRandomness` is the exception
  (settlement is a try/catch'd self-call that needs the guard free); it is gated by
  provider address and first-fulfillment-wins.
- Pull-pattern claims; failed transfers roll back so expiry can still run.
- Relayed entries: EIP-712 domain includes name, version, chainId and verifyingContract;
  sequential nonces; ERC-1271 via OpenZeppelin `SignatureChecker`.
- Permissionless liveness for close / retry / settle / expire / claim.
- `uint96` ticket-index overflow reverts rather than truncating.
- First fulfillment of any still-mapped request settles a `Drawing` round; `retryDraw`
  does not invalidate in-flight VRF callbacks.

## Known limitations (residual risk)

- **Gas-pool swaps can be sandwiched** if broadcast in the public mempool. Mitigations:
  private RPC or MEV-aware relay, conservative `maxSwapAmount`, keeper-only mode, and an
  off-chain TWAP when picking `minNativeOut`. The on-chain spot floor is not sufficient
  on its own for large swaps.
- **VRF liveness** depends on the provider owner and a funded subscription. A misconfigured
  provider stalls draws until it is fixed; retries after `randomnessTimeout` still go to
  the same provider.
- **A winner address that cannot receive tokens** (for example a fork that uses a token
  with a blocklist, or a contract that reverts on transfer) cannot be paid until they can
  receive again; otherwise the prize expires (burn or rollover) after `claimWindow`
  (default 30 days). **SHIB itself has no blacklist**, so a SHIB winner can always be paid.
- **`maxTicketsPerWallet` is sybil-able.**
- **No rebasing-token support.** Accounting would break if balances change without
  transfers.
- **Range storage grows** with the number of entries. Winner lookup is O(log n); views are
  paginated. A pathological number of tiny entries raises gas for close/settle callers.
- **Chainlink mainnet addresses** in the README / configs are a snapshot (2026-11-28) and
  must be re-verified before deploying.
- **This is not a professional audit.** Do not put meaningful value in an unaudited fork
  without an independent review.
