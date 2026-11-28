import { formatUnits } from "viem";

const compact = new Intl.NumberFormat("en-US", { notation: "compact", maximumFractionDigits: 2 });
const full = new Intl.NumberFormat("en-US", { maximumFractionDigits: 4 });

export function fmtToken(v: bigint | undefined, decimals = 18, mode: "compact" | "full" = "compact"): string {
  if (v === undefined) return "…";
  const n = Number(formatUnits(v, decimals));
  return mode === "compact" ? compact.format(n) : full.format(n);
}

export function shortAddr(a?: string): string {
  return a ? `${a.slice(0, 6)}…${a.slice(-4)}` : "";
}

export function fmtDate(ts: bigint | number): string {
  const d = new Date(Number(ts) * 1000);
  return d.toLocaleString(undefined, { dateStyle: "medium", timeStyle: "short" });
}

export function fmtDuration(seconds: number): string {
  if (seconds <= 0) return "0s";
  const d = Math.floor(seconds / 86400);
  const h = Math.floor((seconds % 86400) / 3600);
  const m = Math.floor((seconds % 3600) / 60);
  const s = Math.floor(seconds % 60);
  if (d > 0 && h === 0 && m === 0) return `${d} day${d === 1 ? "" : "s"}`;
  return d > 0 ? `${d}d ${h}h ${m}m` : h > 0 ? `${h}h ${m}m ${s}s` : `${m}m ${s}s`;
}

export const STATUS = ["None", "Open", "Drawing", "Drawn", "Settled"] as const;
