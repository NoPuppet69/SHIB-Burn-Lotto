import { createPublicClient, createWalletClient, http, type Address, type Hex } from "viem";
import { privateKeyToAccount } from "viem/accounts";
import { foundry, mainnet, sepolia } from "viem/chains";

function req(name: string): string {
  const v = process.env[name];
  if (!v) throw new Error(`Missing env var ${name}`);
  return v;
}

export const env = {
  rpcUrl: req("RPC_URL"),
  chainId: Number(req("CHAIN_ID")),
  lotto: req("LOTTO_ADDRESS") as Address,
  privateKey: req("RELAYER_PRIVATE_KEY") as Hex,
  port: Number(process.env.PORT ?? 8787),
  allowedOrigins: (process.env.ALLOWED_ORIGINS ?? "*").split(",").map((s) => s.trim()),
  maxTicketsPerRequest: BigInt(process.env.MAX_TICKETS_PER_REQUEST ?? "1000"),
  rateLimitPerMinute: Number(process.env.RATE_LIMIT_PER_MINUTE ?? 20),
  keeperIntervalSeconds: Number(process.env.KEEPER_INTERVAL_SECONDS ?? 60),
  swapper: process.env.SWAPPER_ADDRESS as Address | undefined,
  swapSlippageBps: BigInt(process.env.SWAP_SLIPPAGE_BPS ?? "100"),
  minNativeOutWei: BigInt(process.env.MIN_NATIVE_OUT_WEI ?? "0"),
  privateTxRpcUrl: process.env.PRIVATE_TX_RPC_URL || undefined,
};

const supported = [mainnet, sepolia, foundry] as const;
export const chain = supported.find((c) => c.id === env.chainId);
if (!chain) {
  throw new Error(
    `Unsupported CHAIN_ID ${env.chainId}. This relayer supports Ethereum mainnet (1), Sepolia (11155111) and local anvil (31337) only.`,
  );
}

export const account = privateKeyToAccount(env.privateKey);
export const publicClient = createPublicClient({ chain, transport: http(env.rpcUrl) });
export const walletClient = createWalletClient({ account, chain, transport: http(env.rpcUrl) });

export const log = (...a: unknown[]) => console.log(new Date().toISOString(), ...a);
