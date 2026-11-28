# Relayer / keeper (optional)

Three small Node scripts for **Ethereum mainnet** and **Sepolia** (plus local anvil). None
are required: every on-chain action is permissionless and players can always pay their own
gas. On mainnet, Chainlink Automation + VRF normally handle draws without this.

| Script | What it does | When you need it |
|---|---|---|
| `npm run relayer` | HTTP server that accepts EIP-712 signed `EnterRequest`s and submits `enterFor()` | Gasless mode (`relayedEntriesEnabled = true`) |
| `npm run keeper` | Loop: `checkUpkeep`/`performUpkeep`. On local anvil, also fulfills `MockRandomnessProvider` | Backup if Automation is down; required for local mock draws |
| `npm run swap-gas-pool` | One-shot `GasPoolSwapper.swap()` with a quote-based `minOut` | From cron, if `gasPoolBps > 0` (mainnet) |

```bash
cp .env.example .env   # fill in (CHAIN_ID 1, 11155111 or 31337)
npm install
npm run relayer        # loads .env via node --env-file (Node >= 20.6)
```

Security notes
* `RELAYER_PRIVATE_KEY` is a hot wallet. Keep its balance small. The gas pool refills it.
* The relayer simulates every request first, so invalid signatures, replays and missing
  allowances never cost gas. Rate limiting is per IP and in memory; put it behind a proper
  reverse proxy/WAF in production.
* A malicious relayer can only *not* submit a request (or submit it late until the
  deadline). It cannot change tickets, player or nonce: those are signed.
* Swaps are sandwichable. Use `PRIVATE_TX_RPC_URL` (e.g. Flashbots Protect) on mainnet and
  keep `maxSwapAmount` on the swapper modest.
