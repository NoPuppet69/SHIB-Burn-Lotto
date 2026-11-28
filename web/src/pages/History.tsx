import { useState } from "react";
import { site } from "../config/site";
import { pageIds, useLottoInfo, useRounds } from "../hooks/useLotto";
import { useDrawLogs } from "../hooks/useDrawLogs";
import { fmtDate, fmtToken, STATUS } from "../lib/format";
import { AddressLink, TxLink } from "../components/Links";
import { Pager } from "./MyTickets";

export default function History() {
  const info = useLottoInfo();
  const [page, setPage] = useState(0);
  const ids = pageIds(info.roundId, page, site.roundsPerPage, false);
  const rounds = useRounds(ids);
  const logs = useDrawLogs();

  return (
    <>
      <h2>Past rounds</h2>
      {ids.length === 0 && <div className="card center muted">No finished rounds yet.</div>}
      <div className="table-wrap card">
        <table>
          <thead>
            <tr>
              <th>Round</th>
              <th>Ended</th>
              <th>Status</th>
              <th>Tickets</th>
              <th>Pot</th>
              <th>Winning #</th>
              <th>Winner</th>
              <th>Prize</th>
              <th>Burned</th>
              <th>Randomness req.</th>
              <th>Draw tx</th>
            </tr>
          </thead>
          <tbody>
            {ids.map((id, i) => {
              const r = rounds.data?.[i];
              const l = logs.data?.[id.toString()];
              const drawn = r && r.status >= 3;
              return (
                <tr key={id.toString()}>
                  <td data-label="Round">#{id.toString()}</td>
                  <td data-label="Ended">{r ? fmtDate(r.endTime) : "…"}</td>
                  <td data-label="Status">
                    {r ? (r.totalTickets === 0n ? "Skipped (no entries)" : STATUS[r.status]) : "…"}
                    {r?.prizeExpired && " · prize expired"}
                    {r?.prizeClaimed && " · claimed"}
                  </td>
                  <td data-label="Tickets">{r?.totalTickets.toString() ?? "…"}</td>
                  <td data-label="Pot">{r ? `${fmtToken(r.entered + r.bonus, info.decimals)} ${info.symbol}` : "…"}</td>
                  <td data-label="Winning #">{drawn ? `#${r!.winningTicket.toString()}` : "-"}</td>
                  <td data-label="Winner">{drawn ? <AddressLink address={r!.winner} /> : "-"}</td>
                  <td data-label="Prize">{r && r.prize > 0n ? fmtToken(r.prize, info.decimals) : "-"}</td>
                  <td data-label="Burned">{r && r.burned > 0n ? `🔥 ${fmtToken(r.burned, info.decimals)}` : "-"}</td>
                  <td data-label="Randomness req.">
                    <TxLink hash={l?.request} />
                  </td>
                  <td data-label="Draw tx">
                    <TxLink hash={l?.fulfill} />
                  </td>
                </tr>
              );
            })}
          </tbody>
        </table>
      </div>
      {logs.isError && <p className="muted small">Could not load event logs from this RPC (tx links unavailable).</p>}
      <p className="muted small">
        Randomness: {info.providerName ?? "…"} (<AddressLink address={info.randomness} />). Anyone can verify each draw:
        winning ticket = randomWord % totalTickets.
      </p>
      <Pager page={page} setPage={setPage} hasMore={(ids.at(-1) ?? 1n) > 1n} />
    </>
  );
}
