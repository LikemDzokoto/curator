import { StrictMode } from "react";
import { createRoot } from "react-dom/client";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { WagmiProvider, createConfig, http } from "wagmi";
import { injected } from "wagmi/connectors";
import { supportedChains } from "@/lib/chains";
import { chain, rpc } from "@/lib/env";
import { App } from "./App";
import "./index.css";

const wagmiConfig = createConfig({
  chains: supportedChains,
  connectors: [injected()],
  transports: {
    [supportedChains[0].id]: http(chain.id === supportedChains[0].id ? rpc : undefined),
    [supportedChains[1].id]: http(chain.id === supportedChains[1].id ? rpc : undefined),
  },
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
