/**
 * One-shot gas-pool swap (run from cron, e.g. weekly after the draw):
 *   0 21 * * 0  cd /opt/burn-lotto/relayer && npm run swap-gas-pool
 *
 * Quotes the router, applies SWAP_SLIPPAGE_BPS, and calls GasPoolSwapper.swap().
 * MEV: set PRIVATE_TX_RPC_URL (e.g. Flashbots Protect on Ethereum) so the swap is not
 * visible in the public mempool. The caller must be a keeper/owner of the swapper unless
 * it is permissionless.
 */
import { createWalletClient, http } from "viem";
import { GasPoolSwapperAbi } from "./abi/index.js";
import { account, chain, env, log, publicClient, walletClient } from "./config.js";

if (!env.swapper) throw new Error("SWAPPER_ADDRESS not set");
const swapper = env.swapper;

const tokenAddr = await publicClient.readContract({ address: swapper, abi: GasPoolSwapperAbi, functionName: "token" });
const bal = await publicClient.readContract({
  address: tokenAddr,
  abi: [
    {
      type: "function",
      name: "balanceOf",
      stateMutability: "view",
      inputs: [{ type: "address" }],
      outputs: [{ type: "uint256" }],
    },
  ] as const,
  functionName: "balanceOf",
  args: [swapper],
});
const cap = await publicClient.readContract({ address: swapper, abi: GasPoolSwapperAbi, functionName: "maxSwapAmount" });
const amountIn = cap > 0n && bal > cap ? cap : bal;
if (amountIn === 0n) {
  log("gas pool empty");
  process.exit(0);
}
const quote = await publicClient.readContract({
  address: swapper,
  abi: GasPoolSwapperAbi,
  functionName: "quote",
  args: [amountIn],
});
if (quote < env.minNativeOutWei) {
  log(`quote ${quote} below MIN_NATIVE_OUT_WEI; skipping`);
  process.exit(0);
}
const minOut = (quote * (10_000n - env.swapSlippageBps)) / 10_000n;
const deadline = BigInt(Math.floor(Date.now() / 1000) + 600);
const { request } = await publicClient.simulateContract({
  account,
  address: swapper,
  abi: GasPoolSwapperAbi,
  functionName: "swap",
  args: [amountIn, minOut, deadline],
});
const sender = env.privateTxRpcUrl
  ? createWalletClient({ account, chain, transport: http(env.privateTxRpcUrl) })
  : walletClient;
const hash = await sender.writeContract(request);
log(`swap ${amountIn} -> >=${minOut} native, tx ${hash}`);
await publicClient.waitForTransactionReceipt({ hash });
log("done");
