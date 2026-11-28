import { useQuery } from "@tanstack/react-query";
import { usePublicClient } from "wagmi";
import { parseAbiItem, type Hash } from "viem";
import { useDeployment } from "./useLotto";

const drawRequested = parseAbiItem("event DrawRequested(uint256 indexed roundId, uint256 indexed requestId)");
const drawn = parseAbiItem(
  "event Drawn(uint256 indexed roundId, uint256 indexed requestId, uint256 randomWord, uint256 winningTicket, address winner)",
);

/**
 * Best-effort: transaction hashes of the randomness request and fulfillment per round,
 * scanned from deployBlock in chunks (public RPCs limit eth_getLogs ranges).
 */
export function useDrawLogs() {
  const client = usePublicClient();
  const { lotto, deployed, deployment, chainId } = useDeployment();
  return useQuery({
    queryKey: ["drawLogs", chainId, lotto],
    enabled: deployed && !!client,
    refetchInterval: 60_000,
    queryFn: async () => {
      const map: Record<string, { request?: Hash; fulfill?: Hash }> = {};
      const latest = await client!.getBlockNumber();
      const step = deployment?.logRange ?? 50_000n;
      // If deployBlock is not configured, only scan recent history.
      const configured = deployment?.deployBlock ?? 0n;
      const start = configured > 0n || latest < 200_000n ? configured : latest - 200_000n;
      let calls = 0;
      for (let from = start; from <= latest && calls < 400; from += step, calls++) {
        const to = from + step - 1n > latest ? latest : from + step - 1n;
        const [reqs, draws] = await Promise.all([
          client!.getLogs({ address: lotto, event: drawRequested, fromBlock: from, toBlock: to }),
          client!.getLogs({ address: lotto, event: drawn, fromBlock: from, toBlock: to }),
        ]);
        for (const l of reqs) (map[String(l.args.roundId)] ??= {}).request = l.transactionHash;
        for (const l of draws) (map[String(l.args.roundId)] ??= {}).fulfill = l.transactionHash;
      }
      return map;
    },
  });
}
