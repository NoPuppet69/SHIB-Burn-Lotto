import { useEffect, useState } from "react";
import { useAccount, useSignTypedData, useWaitForTransactionReceipt, useWriteContract, useReadContract } from "wagmi";
import { maxUint256 } from "viem";
import { useConnectModal } from "@rainbow-me/rainbowkit";
import { BurnLottoAbi } from "../abi";
import { site } from "../config/site";
import { useLottoInfo, useWalletToken } from "../hooks/useLotto";
import { erc20Abi } from "../lib/erc20";
import { fmtToken } from "../lib/format";
import { TxLink } from "./Links";

export function BuyTickets() {
  const info = useLottoInfo();
  const { address, isConnected, chainId } = useAccount();
  const { openConnectModal } = useConnectModal();
  const wallet = useWalletToken(info.token, info.lotto);
  const [n, setN] = useState(1);
  const [gasless, setGasless] = useState(false);
  const [msg, setMsg] = useState<string>();
  const [relayHash, setRelayHash] = useState<`0x${string}`>();

  const { writeContractAsync, data: hash, isPending } = useWriteContract();
  const receipt = useWaitForTransactionReceipt({ hash });
  const { signTypedDataAsync } = useSignTypedData();
  const nonce = useReadContract({
    address: info.lotto,
    abi: BurnLottoAbi,
    functionName: "nonces",
    args: address ? [address] : undefined,
    query: { enabled: !!address },
  });

  const price = info.ticketPrice ?? 0n;
  const cost = price * BigInt(n || 0);
  const needsApproval = wallet.allowance !== undefined && wallet.allowance < cost;
  const insufficient = wallet.balance !== undefined && wallet.balance < cost;
  const ended = info.round ? BigInt(Math.floor(Date.now() / 1000)) >= info.round.endTime : false;
  const canGasless = !!info.relayed && !!site.relayerUrl;
  const min = Number(info.minTicketsPerEntry ?? 1) || 1;
  const busy = isPending || receipt.isLoading;

  const refresh = () => {
    wallet.refetch();
    info.refetch();
  };

  async function approve() {
    setMsg(undefined);
    await writeContractAsync({ address: info.token!, abi: erc20Abi, functionName: "approve", args: [info.lotto, maxUint256] });
  }

  async function enter() {
    setMsg(undefined);
    await writeContractAsync({ address: info.lotto, abi: BurnLottoAbi, functionName: "enter", args: [BigInt(n)] });
  }

  async function enterGasless() {
    setMsg(undefined);
    const message = {
      player: address!,
      tickets: BigInt(n),
      nonce: nonce.data ?? 0n,
      deadline: BigInt(Math.floor(Date.now() / 1000) + 3600),
    };
    const signature = await signTypedDataAsync({
      domain: { name: "BurnLotto", version: "1", chainId, verifyingContract: info.lotto },
      types: {
        EnterRequest: [
          { name: "player", type: "address" },
          { name: "tickets", type: "uint256" },
          { name: "nonce", type: "uint256" },
          { name: "deadline", type: "uint256" },
        ],
      },
      primaryType: "EnterRequest",
      message,
    });
    const res = await fetch(`${site.relayerUrl}/enter`, {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({
        request: { ...message, tickets: String(message.tickets), nonce: String(message.nonce), deadline: String(message.deadline) },
        signature,
      }),
    });
    const body = await res.json();
    if (!res.ok) throw new Error(body.error ?? "relayer error");
    setRelayHash(body.hash);
    setMsg("Submitted by relayer - tickets appear once the transaction confirms.");
    setTimeout(refresh, 6000);
    nonce.refetch();
  }

  const run = (f: () => Promise<unknown>) => () =>
    f()
      .then(() => setTimeout(refresh, 1500))
      .catch((e: any) => setMsg(e?.shortMessage ?? e?.message ?? "Transaction failed"));

  useEffect(() => {
    if (receipt.isSuccess) refresh();
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [receipt.isSuccess]);

  return (
    <div className="card buy">
      <h2>Buy tickets</h2>
      <p className="muted">
        {fmtToken(price, info.decimals, "full")} {info.symbol} per ticket
        {info.maxTicketsPerWallet ? ` · max ${info.maxTicketsPerWallet} per wallet` : ""}
      </p>

      <div className="stepper">
        <button className="btn ghost" onClick={() => setN(Math.max(min, n - 1))} aria-label="fewer">
          −
        </button>
        <input
          type="number"
          min={min}
          value={n}
          onChange={(e) => setN(Math.max(0, Math.floor(Number(e.target.value))))}
          aria-label="tickets"
        />
        <button className="btn ghost" onClick={() => setN(n + 1)} aria-label="more">
          +
        </button>
      </div>
      <div className="quick row wrap">
        {[1, 5, 10, 25, 100].map((q) => (
          <button key={q} className={`chip ${n === q ? "active" : ""}`} onClick={() => setN(q)}>
            {q}
          </button>
        ))}
      </div>

      <div className="kv">
        <span>Total</span>
        <strong>
          {fmtToken(cost, info.decimals, "full")} {info.symbol}
        </strong>
      </div>
      {isConnected && (
        <div className="kv muted">
          <span>Your balance</span>
          <span>
            {fmtToken(wallet.balance, info.decimals)} {info.symbol}
          </span>
        </div>
      )}

      {canGasless && (
        <label className="toggle">
          <input type="checkbox" checked={gasless} onChange={(e) => setGasless(e.target.checked)} />
          <span>Gasless entry (sign a message; a relayer pays gas)</span>
        </label>
      )}

      {!isConnected ? (
        <button className="btn primary block" onClick={openConnectModal}>
          Connect wallet
        </button>
      ) : info.paused ? (
        <button className="btn block" disabled>
          Entries paused
        </button>
      ) : ended ? (
        <button className="btn block" disabled>
          Round ended - next round opens after the draw
        </button>
      ) : n < min ? (
        <button className="btn block" disabled>
          Minimum {min} tickets
        </button>
      ) : insufficient ? (
        <button className="btn block" disabled>
          Not enough {info.symbol}
        </button>
      ) : needsApproval ? (
        <>
          <button className="btn primary block" disabled={busy} onClick={run(approve)}>
            {busy ? "Confirming…" : `Step 1 of 2: Approve ${info.symbol}`}
          </button>
          <p className="muted small">
            One-time approval{gasless ? " (needs a little gas: this token has no permit)" : ""}. Then buy tickets.
          </p>
        </>
      ) : (
        <button className="btn primary block" disabled={busy} onClick={run(gasless ? enterGasless : enter)}>
          {busy ? "Confirming…" : `Buy ${n} ticket${n === 1 ? "" : "s"}${gasless ? " (gasless)" : ""}`}
        </button>
      )}

      {hash && (
        <p className="small">
          Tx: <TxLink hash={hash} /> {receipt.isSuccess ? "✅ confirmed" : receipt.isLoading ? "⏳" : ""}
        </p>
      )}
      {relayHash && (
        <p className="small">
          Relayed tx: <TxLink hash={relayHash} />
        </p>
      )}
      {msg && <p className="small notice">{msg}</p>}
    </div>
  );
}
