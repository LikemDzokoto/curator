import { StrictMode } from "react";
import { createRoot } from "react-dom/client";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { WagmiProvider, createConfig, http } from "wagmi";
import { injected } from "wagmi/connectors";
import { supportedChains } from "@/lib/chains";
import { App } from "./App";
import "./index.css";

// Wallet only: reads go through viem in lib/overview.ts. Nothing signs in this build.
const wagmiConfig = createConfig({
  chains: supportedChains,
  connectors: [injected()],
  transports: { [supportedChains[0].id]: http(), [supportedChains[1].id]: http() },
});
const queryClient = new QueryClient();

createRoot(document.getElementById("root")!).render(
  <StrictMode>
    <WagmiProvider config={wagmiConfig}>
      <QueryClientProvider client={queryClient}>
        <App />
      </QueryClientProvider>
    </WagmiProvider>
  </StrictMode>,
);
