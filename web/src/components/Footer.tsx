import { site } from "../config/site";
import { useLottoInfo } from "../hooks/useLotto";
import { AddressLink } from "./Links";

export function Footer() {
  const info = useLottoInfo();
  return (
    <footer className="footer">
      <div className="container">
        <p className="muted small">
          {info.deployed && (
            <>
              Contract <AddressLink address={info.lotto} /> · Randomness: {info.providerName ?? "…"} ·{" "}
            </>
          )}
          {site.links.github && (
            <a href={site.links.github} target="_blank" rel="noreferrer">
              Source
            </a>
          )}
        </p>
        <p className="muted small">{site.disclaimer}</p>
      </div>
    </footer>
  );
}
