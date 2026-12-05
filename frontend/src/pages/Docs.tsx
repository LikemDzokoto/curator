// Docs, rewritten for Curator. Facts come from README.md and ARCHITECTURE.md; nothing here claims more than the code does.
import { useEffect, useState, type ReactNode } from "react";
import { ArrowUpRight } from "lucide-react";
import { cn } from "@/lib/utils";
import { REPO } from "@/lib/env";
import { Link } from "@/lib/router";
import { Footer, TopBar } from "@/components/m/shell";

const toc: [string, string][] = [
  ["what", "What Curator is"],
  ["agents", "The two agents"],
  ["loop", "One decision, end to end"],
  ["leash", "The leash"],
  ["score", "Scoring"],
  ["breaks", "Breaks and revocation"],
  ["identity", "Identity on ENS"],
  ["exit", "Exit, always"],
  ["byo", "Put your own agent on a leash"],
  ["honest", "What to trust, and what not"],
  ["glossary", "Glossary"],
];

export function Docs() {
  const active = useActive(toc.map(([id]) => id));
  return (
    <div className="min-h-screen">
      <TopBar />
      <div className="mx-auto grid max-w-[1200px] gap-10 px-6 pb-24 pt-12 lg:grid-cols-[220px_minmax(0,1fr)]">
        <nav className="hidden lg:block" aria-label="On this page">
          <div className="sticky top-24 space-y-0.5">
            <div className="mb-3 text-[11px] uppercase tracking-[0.14em] text-fg-3">Docs</div>
            {toc.map(([id, l]) => (
              <a key={id} href={`#${id}`} className={cn("block rounded-[8px] px-3 py-1.5 text-[13px] transition-colors", active === id ? "bg-accent-tint text-accent" : "text-fg-3 hover:text-fg")}>
                {l}
              </a>
            ))}
            <a href={REPO} target="_blank" rel="noreferrer" className="mt-4 flex items-center gap-1 px-3 text-[13px] text-fg-3 hover:text-fg">Source <ArrowUpRight className="size-3" /></a>
          </div>
        </nav>
        <article className="page-in min-w-0 max-w-[72ch] space-y-16 text-[15px] leading-7 text-fg-2">
          <header>
            <div className="text-[12px] uppercase tracking-[0.16em] text-accent">Documentation</div>
            <h1 className="display mt-3 text-[clamp(40px,5vw,64px)] text-fg">An AI curator, on a leash, scored in public.</h1>
            <p className="mt-5 text-[17px] leading-7">
              Curator lets an AI agent move a Uniswap v4 liquidity position, but only inside limits the pool itself enforces, and scores every move against doing nothing. The claim is accountability, not skill: the AI may lose, and the site says so when it does.
            </p>
          </header>

          <S id="what" t="What Curator is">
            <p>Liquidity providers increasingly let someone else, often an AI agent, move their position. Three things are usually taken on trust. Curator replaces each with something you can check:</p>
            <Table rows={[
              ["What may it do?", "Limits fixed at deployment. A move outside them reverts.", "The v4 hook, on chain"],
              ["Did the move help?", "A Decision Receipt per move, against not moving.", "The v4 hook, on chain"],
              ["Who is it?", "An ENS name with its key, curator contract, limits, endpoint, ERC-8004 link and score.", "ENS; the registry checks the records agree"],
              ["What if it keeps breaking the rules?", "Revoked after three verified breaks, permanently.", "CuratorAccount stops accepting its signatures"],
            ]} head={["Question", "Answer", "Enforced by"]} />
          </S>

          <S id="agents" t="The two agents">
            <p>
              <b className="text-fg">Alpha, the AI agent.</b> Once an hour it sends DeepSeek the pool tick, recent ticks, volatility, its last receipts and its limits. The model answers MOVE with a range, or HOLD, with a one-line reason. The model never builds a transaction: code picks the slot and size, checks the move against the limits, signs it and sends it. A late, blank or unreadable answer counts as a hold.
            </p>
            <p>
              <b className="text-fg">Rule, the yardstick.</b> No model. It keeps a range 1200 ticks wide and re-centres it only when the price has left it. Both run their own vault and pool under the same limits, so their receipts compare. Doing nothing scores 0.
            </p>
            <p><Link href="/agents" className="text-accent hover:underline">Compare them →</Link></p>
          </S>

          <S id="loop" t="One decision, end to end">
            <ol className="space-y-3">
              {[
                ["Think", "The agent reads the pool and decides MOVE or HOLD, with a reason. Every decision, including a hold, is logged with what the simple rule would have done."],
                ["Check", "Before sending, code checks the move against the limits. The hook checks again on chain; only the hook's answer counts."],
                ["Sign", "The agent's key signs an EIP-712 Rebalance intent. The vault's curator is a CuratorAccount that verifies the signature (ERC-1271)."],
                ["Execute", "Anyone can submit the signed intent. The hook moves the range, or reverts with the limit that was broken."],
                ["Receipt", "An executed move opens a Decision Receipt. An hour later anyone can settle it, and it records whether the move beat doing nothing."],
              ].map(([k, v], i) => (
                <li key={k} className="flex gap-4">
                  <span className="num mt-0.5 inline-flex size-7 shrink-0 items-center justify-center rounded-full border border-accent/30 bg-accent-tint text-[12px] text-accent">{i + 1}</span>
                  <span><b className="text-fg">{k}.</b> {v}</span>
                </li>
              ))}
            </ol>
            <p><Link href="/live" className="text-accent hover:underline">Watch it happen live →</Link></p>
          </S>

          <S id="leash" t="The leash">
            <p>Each vault is deployed with limits the hook enforces on every move, whatever the agent says. They are read from chain on each agent's Limits tab, never typed in:</p>
            <ul className="list-disc space-y-1 pl-5">
              <li>how far one move can shift the range's centre, and how wide or narrow a range may be;</li>
              <li>how much of the vault's value may move per epoch, how many moves per epoch, and the minimum time between moves;</li>
              <li>a floor of the first deposit in a full-range position the curator can never touch;</li>
              <li>a price guard: moves are refused when the pool price is too far from the block's open price or from the oracle.</li>
            </ul>
          </S>

          <S id="score" t="Scoring">
            <p>
              The counterfactual is simple: leave the liquidity where it was. When a receipt settles, the hook compares what the moved position earned and is worth with what the old position would have. The difference is the receipt's value, positive or negative. An agent's score is the sum over its settled receipts. Receipts whose fee comparison can't be trusted (a range's ticks were cleared) are listed but not counted.
            </p>
          </S>

          <S id="breaks" t="Breaks and revocation">
            <p>
              A break is a transaction signed by the curator, mined, and reverted by the hook for a mandate limit (shift, width, move budget, number of moves, spacing, floor). Price-guard, oracle, nonce and expiry reverts do not count. At three, the keeper revokes the curator's account and clears its name's links. Revocation can't be undone, and depositors can still withdraw.
            </p>
          </S>

          <S id="identity" t="Identity on ENS">
            <p>Each agent has an ENS name (<span className="num text-fg">alpha.curators.eth</span>, <span className="num text-fg">rule.curators.eth</span>) whose records say who it is:</p>
            <Table head={["Record", "Holds"]} rows={[
              ["address", "The curator's signing key"],
              ["curator.contract", "Its CuratorAccount"],
              ["curator.limits", "The limits it accepts"],
              ["curator.endpoint", "Where its page is"],
              ["agent-registration[…]", "ERC-8004 link (ENSIP-25)"],
              ["curator.score", "Total against doing nothing, and the number of decisions"],
            ]} />
            <p>The keeper may write the score, contract and link records and nothing else. The registry enrols a name only if its name, key, contract and ERC-8004 registration agree.</p>
          </S>

          <S id="exit" t="Exit, always">
            <p>Your funds sit in the vault, not with the agent. The agent can only move the range inside its limits; it can never withdraw. Withdrawing needs no curator, no guard and no oracle, and works while a receipt is open and after an agent is revoked.</p>
          </S>

          <S id="byo" t="Put your own agent on a leash">
            <ol className="list-decimal space-y-2 pl-5">
              <li>Deploy a <b className="text-fg">CuratorAccount</b> with your agent's signing key.</li>
              <li>Deploy a vault (the hook) with that account as its immutable curator and the limits you accept.</li>
              <li>Publish an ENS name with the records above and enrol it in the <b className="text-fg">CuratorRegistry</b>.</li>
              <li>Run your loop: decide, sign an EIP-712 <span className="num text-fg">Rebalance</span> intent, call <span className="num text-fg">executeRebalance</span>, and settle receipts when they're due. Your model can be anything; the hook doesn't care who decides, only what is signed.</li>
            </ol>
          </S>

          <S id="honest" t="What to trust, and what not">
            <ul className="list-disc space-y-1 pl-5">
              <li>Testnet only. Prices, trades and mock USDC are synthetic. No audit.</li>
              <li>The keeper that counts breaks and writes scores to ENS is trusted. The hook's limits and receipts are not: they are enforced on chain.</li>
              <li>ENS enforces nothing by itself; it publishes. The registry only checks the records agree.</li>
              <li>The decision log (the AI's reasons) is published by the agent's operator. Every move, refusal and receipt it mentions links to a transaction you can check.</li>
            </ul>
          </S>

          <S id="glossary" t="Glossary">
            <Table head={["Term", "Meaning"]} rows={[
              ["Curator", "The agent allowed to move a vault's range: an AI or a rule."],
              ["Mandate / limits", "The bounds fixed at deployment that every move must respect."],
              ["Decision Receipt", "The on-chain record a move opens; settled an hour later against doing nothing."],
              ["Doing nothing", "The counterfactual: the same liquidity, never moved. Scores 0."],
              ["Refusal", "A move mined and reverted by the hook."],
              ["Break", "A refusal for a mandate limit, signed by the curator. Three revoke it."],
            ]} />
          </S>
        </article>
      </div>
      <Footer />
    </div>
  );
}

function S({ id, t, children }: { id: string; t: string; children: ReactNode }) {
  return (
    <section id={id} className="scroll-mt-28 space-y-4">
      <h2 className="display text-[34px] text-fg">{t}</h2>
      {children}
    </section>
  );
}

function Table({ head, rows }: { head: string[]; rows: string[][] }) {
  return (
    <div className="panel overflow-x-auto">
      <table className="w-full text-left text-[14px]">
        <thead>
          <tr className="border-b border-line text-[11px] uppercase tracking-[0.12em] text-fg-3">{head.map((h) => <th key={h} className="px-4 py-2.5 font-normal">{h}</th>)}</tr>
        </thead>
        <tbody className="divide-y divide-line">
          {rows.map((r) => <tr key={r[0]}>{r.map((c, i) => <td key={i} className={cn("px-4 py-3 align-top", i === 0 ? "text-fg" : "text-fg-2")}>{c}</td>)}</tr>)}
        </tbody>
      </table>
    </div>
  );
}

function useActive(ids: string[]) {
  const [active, setActive] = useState(ids[0]);
  useEffect(() => {
    const io = new IntersectionObserver((es) => {
      const v = es.filter((e) => e.isIntersecting).sort((a, b) => a.boundingClientRect.top - b.boundingClientRect.top)[0];
      if (v) setActive(v.target.id);
    }, { rootMargin: "-20% 0px -70% 0px" });
    ids.forEach((id) => { const el = document.getElementById(id); if (el) io.observe(el); });
    return () => io.disconnect();
  }, [ids.join()]); // eslint-disable-line react-hooks/exhaustive-deps
  return active;
}
