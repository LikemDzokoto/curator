import { render, screen } from "@testing-library/react";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { WagmiProvider, createConfig, http } from "wagmi";
import { describe, expect, it, vi } from "vitest";
import type { ReactNode } from "react";
import { supportedChains } from "@/lib/chains";
import { Home } from "@/pages/Home";
import { Refused } from "@/pages/Refused";

const config = createConfig({ chains: supportedChains, transports: { 31337: http(), 1301: http() } });

function wrap(node: ReactNode) {
  vi.stubGlobal("fetch", vi.fn(async () => new Response("{}", { status: 404 })));
  return render(
    <WagmiProvider config={config}>
      <QueryClientProvider client={new QueryClient()}>{node}</QueryClientProvider>
    </WagmiProvider>,
  );
}

describe("pages", () => {
  it("home leads with the AI agent and says plainly when an agent is not deployed", async () => {
    wrap(<Home />);
    expect(screen.getByRole("heading", { level: 1 }).textContent).toMatch(/Hire an AI agent to run your liquidity/);
    expect((await screen.findAllByText(/Alpha isn't deployed/)).length).toBeGreaterThan(0);
    expect(screen.queryByText(/Mandate/)).toBeNull();
  });

  it("refused moves page never claims every move stayed inside the mandate", () => {
    wrap(<Refused />);
    expect(screen.getByText(/No refusal checked in this session. Refused moves leave no on-chain record./)).toBeInTheDocument();
    expect(screen.queryByText(/every move stayed inside the mandate/i)).toBeNull();
    expect(screen.getByText("a record, not events")).toBeInTheDocument();
  });
});
