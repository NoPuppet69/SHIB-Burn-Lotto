/**
 * Branding + UX settings. Forks: edit this file (and public/logo.svg) to rebrand.
 */
export const site = {
  name: "SHIB Burn Lotto",
  tagline: "Buy tickets. Half the pot wins. The rest burns forever.",
  logo: "/logo.svg",
  /** CSS colors - applied as CSS variables in main.tsx */
  colors: {
    primary: "#ff6a00",
    accent: "#ffb300",
    background: "#0f0b14",
    surface: "#1a1422",
    text: "#f5f0fa",
    muted: "#a89bb8",
    success: "#3ddc97",
    danger: "#ff4d6d",
  },
  links: {
    github: "https://github.com/your-org/shib-burn-lotto",
    twitter: "",
    telegram: "",
  },
  /** How many past rounds History / My Tickets load per page */
  roundsPerPage: 12,
  /** Relayer for gasless entries (only used if the contract has relayed entries enabled) */
  relayerUrl: import.meta.env.VITE_RELAYER_URL as string | undefined,
  walletConnectProjectId: (import.meta.env.VITE_WALLETCONNECT_PROJECT_ID as string) || "YOUR_PROJECT_ID",
  /** Shown in the footer. Operators are responsible for local law compliance. */
  disclaimer:
    "Participation may be restricted in your jurisdiction. Smart contracts are experimental; only spend what you can afford to lose.",
};
