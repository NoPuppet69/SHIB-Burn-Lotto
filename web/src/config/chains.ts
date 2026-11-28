import { http, type Transport } from "wagmi";
import { foundry, mainnet, sepolia, type Chain } from "wagmi/chains";
import { deployments, ZERO } from "./deployments";

/** Supported networks: Ethereum mainnet (SHIB), Sepolia (MockSHIB), and local anvil. */
const known: Chain[] = [mainnet, sepolia, foundry];

const enabled = known.filter((c) => deployments[c.id] && deployments[c.id].lotto !== ZERO);
// Hide the local chain in production builds unless it is the only one configured.
const filtered = import.meta.env.PROD && enabled.length > 1 ? enabled.filter((c) => c.id !== foundry.id) : enabled;

export const chains = (filtered.length ? filtered : [sepolia]) as [Chain, ...Chain[]];

export const transports: Record<number, Transport> = Object.fromEntries(
  chains.map((c) => {
    const override = (import.meta.env as Record<string, string | undefined>)[`VITE_RPC_${c.id}`];
    return [c.id, http(override || undefined)];
  }),
);

export function explorerUrl(chainId: number): string | undefined {
  return known.find((c) => c.id === chainId)?.blockExplorers?.default.url;
}
