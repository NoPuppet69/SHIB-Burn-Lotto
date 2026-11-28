/**
 * Keeper loop — a backup for Chainlink Automation on Ethereum mainnet / Sepolia, and the
 * closer + mock-randomness fulfiller on local anvil.
 *
 * Every KEEPER_INTERVAL_SECONDS it:
 *   1. calls checkUpkeep() and, if needed, performUpkeep() (close / retry / settle / expire)
 *   2. if the lotto uses MockRandomnessProvider (local only), fulfills the pending request.
 *
 * Chainlink VRF fulfils itself; this script does not touch it. All of these functions are
 * permissionless, so anyone can run this.
 */
import { keccak256, encodePacked, type Address } from "viem";
import { BurnLottoAbi, MockRandomnessProviderAbi } from "./abi/index.js";
import { account, env, log, publicClient, walletClient } from "./config.js";

/**
 * `gasFloor`: BurnLotto.onRandomness settles inside a try/catch. eth_estimateGas finds the
 * lowest gas at which the tx succeeds, which is the path where the inner settle runs out
 * of gas and is caught (the round then needs a separate settle tx). So fulfil calls get a
 * generous fixed floor so burn + gas-pool transfers happen in the same transaction.
 */
async function write(address: Address, abi: any, functionName: string, args: unknown[], gasFloor = 0n) {
  const { request } = await publicClient.simulateContract({ account, address, abi, functionName, args } as any);
  const est = await publicClient.estimateContractGas({ account, address, abi, functionName, args } as any);
  const gas = est * 2n > gasFloor ? est * 2n : gasFloor;
  const hash = await walletClient.writeContract({ ...(request as any), gas });
  log(functionName, ...args.map(String), "->", hash);
  await publicClient.waitForTransactionReceipt({ hash });
}

async function tick() {
  const [needed, performData] = await publicClient.readContract({
    address: env.lotto,
    abi: BurnLottoAbi,
    functionName: "checkUpkeep",
    args: ["0x"],
  });
  if (needed) await write(env.lotto, BurnLottoAbi, "performUpkeep", [performData]);

  // Local mock randomness only. Chainlink VRF delivers its own callback.
  const provider = (await publicClient.readContract({
    address: env.lotto,
    abi: BurnLottoAbi,
    functionName: "randomness",
  })) as Address;
  let name = "";
  try {
    name = (await publicClient.readContract({
      address: provider,
      abi: MockRandomnessProviderAbi,
      functionName: "providerName",
    })) as string;
  } catch {
    return;
  }
  if (!name.toLowerCase().startsWith("mock")) return;

  const pending = await publicClient.readContract({
    address: env.lotto,
    abi: BurnLottoAbi,
    functionName: "pendingDrawRound",
  });
  if (pending === 0n) return;
  const round = await publicClient.readContract({
    address: env.lotto,
    abi: BurnLottoAbi,
    functionName: "getRound",
    args: [pending],
  });
  if (round.requestId === 0n) return;
  const isPending = await publicClient.readContract({
    address: provider,
    abi: MockRandomnessProviderAbi,
    functionName: "pending",
    args: [round.requestId],
  });
  if (!isPending) return;
  const word = BigInt(keccak256(encodePacked(["uint256", "uint256"], [round.requestId, BigInt(Date.now())])));
  await write(provider, MockRandomnessProviderAbi, "fulfill", [round.requestId, word], 800_000n);
}

log(`keeper started as ${account.address}, every ${env.keeperIntervalSeconds}s`);
for (;;) {
  try {
    await tick();
  } catch (e: any) {
    log("tick error:", e?.shortMessage ?? e?.message);
  }
  await new Promise((r) => setTimeout(r, env.keeperIntervalSeconds * 1000));
}
