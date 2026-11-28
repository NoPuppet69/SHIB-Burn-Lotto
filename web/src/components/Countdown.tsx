import { useNow } from "../hooks/useNow";
import { fmtDuration } from "../lib/format";

export function Countdown({ end }: { end?: bigint }) {
  const now = useNow();
  if (end === undefined) return <span>…</span>;
  const left = Number(end) - now;
  if (left <= 0) return <span className="pill pill-warn">Draw due - waiting for close</span>;
  const d = Math.floor(left / 86400);
  const h = Math.floor((left % 86400) / 3600);
  const m = Math.floor((left % 3600) / 60);
  const s = left % 60;
  return (
    <div className="countdown" aria-label={fmtDuration(left)}>
      {[
        [d, "days"],
        [h, "hrs"],
        [m, "min"],
        [s, "sec"],
      ].map(([v, l]) => (
        <div key={l as string} className="cd-cell">
          <span className="cd-num">{String(v).padStart(2, "0")}</span>
          <span className="cd-label">{l}</span>
        </div>
      ))}
    </div>
  );
}
