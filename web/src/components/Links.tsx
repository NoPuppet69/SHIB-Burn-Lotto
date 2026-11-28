import { useChainId } from "wagmi";
import { explorerUrl } from "../config/chains";
import { shortAddr } from "../lib/format";

export function AddressLink({ address, label }: { address?: string; label?: string }) {
  const chainId = useChainId();
  const base = explorerUrl(chainId);
  if (!address) return <span>…</span>;
  const text = label ?? shortAddr(address);
  return base ? (
    <a href={`${base}/address/${address}`} target="_blank" rel="noreferrer" className="mono">
      {text}
    </a>
  ) : (
    <span className="mono">{text}</span>
  );
}

export function TxLink({ hash, label }: { hash?: string; label?: string }) {
  const chainId = useChainId();
  const base = explorerUrl(chainId);
  if (!hash) return <span className="muted">-</span>;
  const text = label ?? shortAddr(hash);
  return base ? (
    <a href={`${base}/tx/${hash}`} target="_blank" rel="noreferrer" className="mono">
      {text}
    </a>
  ) : (
    <span className="mono">{text}</span>
  );
}
