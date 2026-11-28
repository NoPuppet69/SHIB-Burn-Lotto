import { useState } from "react";
import { useAccount, useReadContracts, useWriteContract, useWaitForTransactionReceipt } from "wagmi";
import { useConnectModal } from "@rainbow-me/rainbowkit";
import { BurnLottoAbi } from "../abi";
import { site } from "../config/site";
import { pageIds, useLottoInfo, useRounds } from "../hooks/useLotto";
import { useNow } from "../hooks/useNow";
import { fmtDate, fmtToken, STATUS } from "../lib/format";
import { TxLink } from "../components/Links";

export default function MyTickets() {
  const info = useLottoInfo();
  const { address, isConnected } = useAccount();
  const { openConnectModal } = useConnectModal();
  const [page, setPage] = useState(0);
  const now = useNow(5000);
  const ids = pageIds(info.roundId, page, site.roundsPerPage, true);
  const rounds = useRounds(ids);
  const ranges = useReadContracts({
    allowFailure: false,
    query: { enabled: !!address && ids.length > 0 },
    contracts: ids.map(
      (id) => ({ address: info.lotto, abi: BurnLottoAbi, functionName: "getPlayerRanges", args: [id, address!] }) as const,
    ),
  });
  const { writeContractAsync, data: hash, isPending } = useWriteContract();
  const receipt = useWaitForTransactionReceipt({ hash });
  const [err, setErr] = useState<string>();

  if (!isConnected)
    return (
      <div className="card center">
        <h2>My tickets</h2>
        <p className="muted">Connect your wallet to see your tickets and claim prizes.</p>
        <button className="btn primary" onClick={openConnectModal}>
          Connect wallet
        </button>
      </div>
    );

  const claim = (id: bigint) =>
    writeContractAsync({ address: info.lotto, abi: BurnLottoAbi, functionName: "claim", args: [id] })
      .then(() => setTimeout(() => rounds.refetch(), 2000))
      .catch((e: any) => setErr(e?.shortMessage ?? e?.message));

  const rows = ids
    .map((id, i) => ({ id, round: rounds.data?.[i], ranges: ranges.data?.[i] }))
    .filter((x) => x.ranges && x.ranges[0].length > 0);

  return (
    <>
      <h2>My tickets</h2>
      {(rounds.isLoading || ranges.isLoading) && <p className="muted">Loading…</p>}
      {rows.length === 0 && !ranges.isLoading && (
        <div className="card center muted">No tickets in rounds {ids.at(-1)?.toString()}–{ids[0]?.toString()}.</div>
      )}
      <div className="list">
        {rows.map(({ id, round, ranges: rg }) => {
          const [firsts, lasts] = rg!;
          const count = firsts.reduce((a, f, k) => a + (lasts[k] - f + 1n), 0n);
          const won = round && round.winner.toLowerCase() === address!.toLowerCase() && round.status >= 3;
          const claimable =
            won && round!.status === 4 && !round!.prizeClaimed && !round!.prizeExpired && BigInt(now) <= round!.claimDeadline;
          return (
            <div key={id.toString()} className={`card ticket ${won ? "winner" : ""}`}>
              <div className="row between">
                <h3>Round #{id.toString()}</h3>
                <span className="pill">{round ? STATUS[round.status] : "…"}</span>
              </div>
              <p className="muted small">
                {count.toString()} ticket{count === 1n ? "" : "s"}
                {round && round.status >= 3 && <> · winning ticket #{round.winningTicket.toString()}</>}
              </p>
              <div className="ranges">
                {firsts.map((f, k) => (
                  <span
                    key={k}
                    className={`range ${round && round.status >= 3 && round.winningTicket >= f && round.winningTicket <= lasts[k] ? "hit" : ""}`}
                  >
                    #{f.toString()}
                    {lasts[k] !== f && `–#${lasts[k].toString()}`}
                  </span>
                ))}
              </div>
              {won && (
                <div className="win">
                  <strong>🏆 You won {fmtToken(round!.prize, info.decimals, "full")} {info.symbol}</strong>
                  {round!.prizeClaimed ? (
                    <span className="pill pill-ok">Claimed</span>
                  ) : round!.prizeExpired ? (
                    <span className="pill pill-warn">Expired</span>
                  ) : claimable ? (
                    <>
                      <button className="btn primary" disabled={isPending || receipt.isLoading} onClick={() => claim(id)}>
                        {isPending || receipt.isLoading ? "Claiming…" : "Claim prize"}
                      </button>
                      <span className="muted small">Claim by {fmtDate(round!.claimDeadline)}</span>
                    </>
                  ) : (
                    <span className="muted small">Settling…</span>
                  )}
                </div>
              )}
            </div>
          );
        })}
      </div>
      {hash && (
        <p className="small">
          Tx <TxLink hash={hash} /> {receipt.isSuccess && "✅"}
        </p>
      )}
      {err && <p className="notice small">{err}</p>}
      <Pager page={page} setPage={setPage} hasMore={(ids.at(-1) ?? 1n) > 1n} />
    </>
  );
}

export function Pager({ page, setPage, hasMore }: { page: number; setPage: (p: number) => void; hasMore: boolean }) {
  return (
    <div className="row center gap">
      <button className="btn ghost" disabled={page === 0} onClick={() => setPage(page - 1)}>
        ← Newer
      </button>
      <button className="btn ghost" disabled={!hasMore} onClick={() => setPage(page + 1)}>
        Older →
      </button>
    </div>
  );
}
