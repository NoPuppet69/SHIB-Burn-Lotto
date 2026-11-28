import "@rainbow-me/rainbowkit/styles.css";
import "./styles.css";
import { darkTheme, RainbowKitProvider } from "@rainbow-me/rainbowkit";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import React from "react";
import ReactDOM from "react-dom/client";
import { BrowserRouter } from "react-router-dom";
import { WagmiProvider } from "wagmi";
import App from "./App";
import { site } from "./config/site";
import { config } from "./wagmi";

// Branding -> CSS variables
const root = document.documentElement;
for (const [k, v] of Object.entries(site.colors)) root.style.setProperty(`--${k}`, v);
document.title = site.name;

const queryClient = new QueryClient({ defaultOptions: { queries: { refetchInterval: 15_000 } } });

ReactDOM.createRoot(document.getElementById("root")!).render(
  <React.StrictMode>
    <WagmiProvider config={config}>
      <QueryClientProvider client={queryClient}>
        <RainbowKitProvider theme={darkTheme({ accentColor: site.colors.primary, borderRadius: "large" })}>
          <BrowserRouter>
            <App />
          </BrowserRouter>
        </RainbowKitProvider>
      </QueryClientProvider>
    </WagmiProvider>
  </React.StrictMode>,
);
