import { useAccount, useChainId, useReadContract, useReadContracts } from "wagmi";
import type { Address } from "viem";
import { BurnLottoAbi } from "../abi";
import { deployments, ZERO } from "../config/deployments";
import { erc20Abi } from "../lib/erc20";

export function useDeployment() {
  const chainId = useChainId();
  const d = deployments[chainId];
  const lotto = (d?.lotto ?? ZERO) as Address;
  return { chainId, deployment: d, lotto, deployed: !!d && lotto !== ZERO };
}

/** Static-ish config + global stats of the lotto. */
export function useLottoInfo() {
  const { lotto, deployed, deployment } = useDeployment();
  const c = { address: lotto, abi: BurnLottoAbi } as const;
  const q = useReadContracts({
    allowFailure: false,
    query: { enabled: deployed },
    contracts: [
      { ...c, functionName: "token" },
      { ...c, functionName: "ticketPrice" },
      { ...c, functionName: "currentRound" },
      { ...c, functionName: "winnerBps" },
      { ...c, functionName: "burnBps" },
      { ...c, functionName: "gasPoolBps" },
      { ...c, functionName: "feeBps" },
      { ...c, functionName: "totalBurned" },
      { ...c, functionName: "totalEntered" },
      { ...c, functionName: "totalPrizesPaid" },
      { ...c, functionName: "relayedEntriesEnabled" },
      { ...c, functionName: "paused" },
      { ...c, functionName: "burnAddress" },
      { ...c, functionName: "useTokenBurn" },
      { ...c, functionName: "maxTicketsPerWallet" },
      { ...c, functionName: "minTicketsPerEntry" },
      { ...c, functionName: "randomness" },
      { ...c, functionName: "claimWindow" },
      { ...c, functionName: "totalGasPool" },
      { ...c, functionName: "totalFees" },
      { ...c, functionName: "totalDonated" },
      { ...c, functionName: "pendingDrawRound" },
    ],
  });
  const token = q.data?.[0] as Address | undefined;
  const meta = useReadContracts({
    allowFailure: true,
    query: { enabled: !!token, refetchInterval: false },
    contracts: token
      ? [
          { address: token, abi: erc20Abi, functionName: "symbol" },
          { address: token, abi: erc20Abi, functionName: "decimals" },
        ]
      : [],
  });
  const provider = q.data?.[16] as Address | undefined;
  const providerName = useReadContract({
    address: provider,
    abi: [
      { type: "function", name: "providerName", stateMutability: "view", inputs: [], outputs: [{ type: "string" }] },
    ] as const,
    functionName: "providerName",
    query: { enabled: !!provider, refetchInterval: false },
  });

  const d = q.data;
  return {
    ...q,
    lotto,
    deployed,
    token,
    symbol: deployment?.tokenSymbolOverride ?? (meta.data?.[0]?.result as string | undefined) ?? "TOKEN",
    decimals: (meta.data?.[1]?.result as number | undefined) ?? 18,
    ticketPrice: d?.[1],
    roundId: d?.[2][0],
    round: d?.[2][1],
    split: d ? { winner: d[3], burn: d[4], gasPool: d[5], fee: d[6] } : undefined,
    totalBurned: d?.[7],
    totalEntered: d?.[8],
    totalPrizesPaid: d?.[9],
    relayed: d?.[10],
    paused: d?.[11],
    burnAddress: d?.[12],
    useTokenBurn: d?.[13],
    maxTicketsPerWallet: d?.[14],
    minTicketsPerEntry: d?.[15],
    randomness: provider,
    providerName: providerName.data,
    claimWindow: d?.[17],
    totalGasPool: d?.[18],
    totalFees: d?.[19],
    totalDonated: d?.[20],
    pendingDrawRound: d?.[21],
  };
}

/** Token balance + allowance of the connected wallet. */
export function useWalletToken(token?: Address, spender?: Address) {
  const { address } = useAccount();
  const q = useReadContracts({
    allowFailure: false,
    query: { enabled: !!token && !!address && !!spender },
    contracts:
      token && address && spender
        ? [
            { address: token, abi: erc20Abi, functionName: "balanceOf", args: [address] },
            { address: token, abi: erc20Abi, functionName: "allowance", args: [address, spender] },
          ]
        : [],
  });
  return { ...q, balance: q.data?.[0] as bigint | undefined, allowance: q.data?.[1] as bigint | undefined };
}

/** Rounds [from..to] (inclusive), newest first. */
export function useRounds(ids: bigint[]) {
  const { lotto, deployed } = useDeployment();
  return useReadContracts({
    allowFailure: false,
    query: { enabled: deployed && ids.length > 0 },
    contracts: ids.map((id) => ({ address: lotto, abi: BurnLottoAbi, functionName: "getRound", args: [id] }) as const),
  });
}

export function pageIds(latest: bigint | undefined, page: number, perPage: number, includeLatest: boolean): bigint[] {
  if (!latest) return [];
  const top = includeLatest ? latest : latest - 1n;
  const out: bigint[] = [];
  const start = top - BigInt(page * perPage);
  for (let i = 0n; i < BigInt(perPage); i++) {
    const id = start - i;
    if (id < 1n) break;
    out.push(id);
  }
  return out;
}
