import { ConnectButton } from "@rainbow-me/rainbowkit";
import { NavLink } from "react-router-dom";
import { site } from "../config/site";

export function Header() {
  return (
    <header className="header">
      <div className="container header-inner">
        <NavLink to="/" className="brand">
          <img src={site.logo} alt="" width={36} height={36} />
          <span>{site.name}</span>
        </NavLink>
        <nav className="nav">
          <NavLink to="/" end>
            Play
          </NavLink>
          <NavLink to="/tickets">My Tickets</NavLink>
          <NavLink to="/history">History</NavLink>
          <NavLink to="/burn">Burn Stats</NavLink>
        </nav>
        <div className="connect">
          <ConnectButton chainStatus="icon" accountStatus={{ smallScreen: "avatar", largeScreen: "full" }} showBalance={false} />
        </div>
      </div>
    </header>
  );
}
