import type { ReactNode } from "react";
import { useAccount, useSwitchChain } from "wagmi";
import { chains } from "../config/chains";
import { useDeployment } from "../hooks/useLotto";

export function NetworkGuard({ children }: { children: ReactNode }) {
  const { isConnected, chain } = useAccount();
  const { switchChain } = useSwitchChain();
  const { deployed } = useDeployment();

  if (isConnected && !chain) {
    return (
      <div className="card warn">
        <h3>Unsupported network</h3>
        <p className="muted">Switch your wallet to one of the networks this lotto is deployed on:</p>
        <div className="row wrap">
          {chains.map((c) => (
            <button key={c.id} className="btn" onClick={() => switchChain({ chainId: c.id })}>
              {c.name}
            </button>
          ))}
        </div>
      </div>
    );
  }
  if (!deployed) {
    return (
      <div className="card warn">
        <h3>Not deployed yet</h3>
        <p className="muted">
          No lotto address is configured for this network. Deploy the contracts and add the address to{" "}
          <code>web/src/config/deployments.ts</code>.
        </p>
      </div>
    );
  }
  return <>{children}</>;
}
