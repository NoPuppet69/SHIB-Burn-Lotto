import { useAccount, useReadContract } from "wagmi";
import { Link } from "react-router-dom";
import { BurnLottoAbi } from "../abi";
import { BuyTickets } from "../components/BuyTickets";
import { Countdown } from "../components/Countdown";
import { site } from "../config/site";
import { useLottoInfo } from "../hooks/useLotto";
import { fmtDate, fmtDuration, fmtToken } from "../lib/format";

export default function Home() {
  const info = useLottoInfo();
  const { address } = useAccount();
  const mine = useReadContract({
    address: info.lotto,
    abi: BurnLottoAbi,
    functionName: "ticketsOf",
    args: info.roundId && address ? [info.roundId, address] : undefined,
    query: { enabled: !!info.roundId && !!address },
  });
  const r = info.round;
  const pot = r ? r.entered + r.bonus : undefined;
  const pct = (bps?: number) => (bps === undefined ? "…" : `${bps / 100}%`);
  const share = (bps?: number) => (pot === undefined || bps === undefined ? undefined : (pot * BigInt(bps)) / 10_000n);

  return (
    <>
      <section className="hero">
        <h1>{site.tagline}</h1>
        <p className="muted">
          Every ticket is an on-chain record. A verifiable random draw picks the winner, and the burn happens in the same
          transaction.
        </p>
      </section>

      <div className="grid two">
        <div className="card round">
          <div className="row between">
            <h2>Round #{info.roundId?.toString() ?? "…"}</h2>
            {info.paused && <span className="pill pill-warn">Entries paused</span>}
          </div>
          <div className="pot">
            <span className="muted">Current pot</span>
            <span className="pot-value">
              {fmtToken(pot, info.decimals)} <small>{info.symbol}</small>
            </span>
          </div>
          <Countdown end={r?.endTime} />
          <p className="muted small">Draw at {r ? fmtDate(r.endTime) : "…"}</p>

          <div className="split">
            <div>
              <span className="label">🏆 Winner</span>
              <strong>{pct(info.split?.winner)}</strong>
              <span className="muted small">
                {fmtToken(share(info.split?.winner), info.decimals)} {info.symbol}
              </span>
            </div>
            <div>
              <span className="label">🔥 Burn</span>
              <strong>{pct(info.split?.burn)}</strong>
              <span className="muted small">
                {fmtToken(share(info.split?.burn), info.decimals)} {info.symbol}
              </span>
            </div>
            {!!info.split?.gasPool && (
              <div>
                <span className="label">⛽ Gas pool</span>
                <strong>{pct(info.split.gasPool)}</strong>
              </div>
            )}
            {!!info.split?.fee && (
              <div>
                <span className="label">Operator fee</span>
                <strong>{pct(info.split.fee)}</strong>
              </div>
            )}
          </div>

          <div className="stats-row">
            <div>
              <span className="muted small">Tickets sold</span>
              <strong>{r?.totalTickets.toString() ?? "…"}</strong>
            </div>
            <div>
              <span className="muted small">Your tickets</span>
              <strong>{address ? (mine.data?.toString() ?? "…") : "-"}</strong>
            </div>
            <div>
              <span className="muted small">Burned all-time</span>
              <strong>
                {fmtToken(info.totalBurned, info.decimals)} {info.symbol}
              </strong>
            </div>
          </div>
          {r && r.bonus > 0n && (
            <p className="small muted">
              Includes {fmtToken(r.bonus, info.decimals)} {info.symbol} rolled over / donated.
            </p>
          )}
          <Link to="/tickets" className="small">
            View my tickets →
          </Link>
        </div>
        <BuyTickets />
      </div>

      <section className="card how">
        <h3>How it works</h3>
        <ol>
          <li>Approve {info.symbol} once, then buy any number of tickets. Each purchase gets consecutive ticket numbers.</li>
          <li>When the countdown ends, anyone (or an automation keeper) closes the round and requests randomness.</li>
          <li>
            The winning ticket is <code>random % totalTickets</code>. {pct(info.split?.burn)} of the pot is burned
            {info.useTokenBurn ? " via the token's burn()" : " (sent to the dead address)"} in the same transaction.
          </li>
          <li>
            The winner claims from <Link to="/tickets">My Tickets</Link> within{" "}
            {info.claimWindow ? fmtDuration(Number(info.claimWindow)) : "…"}.
          </li>
        </ol>
      </section>
    </>
  );
}
