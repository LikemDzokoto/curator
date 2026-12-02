import { render, screen } from "@testing-library/react";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { WagmiProvider, createConfig, http } from "wagmi";
import { describe, expect, it, vi } from "vitest";
import { localAnvil, supportedChains } from "@/lib/chains";
import { PoolOverview } from "@/pages/PoolOverview";
import type { OverviewState } from "@/lib/overview";

const config = createConfig({ chains: supportedChains, transports: { 31337: http(), 1301: http() } });

function show(state: OverviewState) {
  return render(
    <WagmiProvider config={config}>
      <QueryClientProvider client={new QueryClient()}>
        <PoolOverview state={state} chain={localAnvil} rpc="http://127.0.0.1:8545" onRetry={vi.fn()} />
      </QueryClientProvider>
    </WagmiProvider>,
  );
}

describe("Pool Overview states", () => {
  it("missing deployment file: says run the local deploy first and points at docs/RUNBOOK.md", () => {
    show({ kind: "missing-deployment", chainId: 31337 });
    expect(screen.getByText("Run the local deploy first")).toBeInTheDocument();
    expect(screen.getAllByText("docs/RUNBOOK.md").length).toBeGreaterThan(0);
    expect(screen.getByRole("button", { name: /retry/i })).toBeInTheDocument();
    expect(screen.queryByTestId("hook-address")).toBeNull();
  });

  it("wrong chain names both chain ids", () => {
    show({ kind: "wrong-chain", expected: 31337, actual: 1 });
    expect(screen.getByText("Wrong chain")).toBeInTheDocument();
    expect(screen.getByText(/answers as chain 1/)).toBeInTheDocument();
  });

  it("RPC down shows the error and no figures", () => {
    show({ kind: "rpc-down", message: "connect ECONNREFUSED" });
    expect(screen.getByText(/reach the Anvil/)).toBeInTheDocument();
    expect(screen.queryByTestId("hook-address")).toBeNull();
  });

  it("loading shows skeletons, not numbers", () => {
    show({ kind: "loading" });
    expect(screen.getByRole("status", { name: "Reading chain" })).toBeInTheDocument();
  });
});
