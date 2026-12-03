import { useEffect, useState, type ReactNode } from "react";
import { ArrowUpRight } from "lucide-react";
import { cn } from "@/lib/utils";
import { REPO } from "@/lib/env";
import { HOOK, coreContracts, libraries, sourcifyUrl, type Contract } from "@/lib/contracts";
import { CopyBtn, Eyebrow, Pill } from "@/components/m/kit";
import { Footer, TopBar } from "@/components/m/shell";

const UNISCAN = "https://sepolia.uniscan.xyz/address/";

const toc: [string, string][] = [
  ["quickstart", "Quickstart"],
  ["problem", "Problem and fix"],
  ["rebalance", "One rebalance"],
  ["intent", "The signed intent"],
  ["permissions", "Hook permissions"],
  ["mandate", "The mandate"],
  ["guard", "The price guard"],
  ["receipts", "Decision Receipts"],
  ["exit", "Exit and fallback"],
  ["api", "Contract calls"],
  ["read", "Read it in code"],
  ["deployments", "Deployments"],
  ["local", "Run it locally"],
  ["limits", "Security and limits"],
];

export function Docs() {
  const active = useActiveSection(toc.map(([id]) => id));
  return (
    <div className="min-h-screen bg-bg">
      <TopBar landing />
      <div className="mx-auto flex max-w-[1240px] gap-12 px-5">
        <aside className="sticky top-16 hidden h-[calc(100vh-4rem)] w-56 shrink-0 overflow-y-auto py-10 lg:block">
          <p className="eyebrow text-fg-4">Docs</p>
          <nav className="mt-4 flex flex-col gap-0.5 border-l border-line">
            {toc.map(([id, label]) => (
              <a key={id} href={`#${id}`} className={cn("-ml-px border-l py-1.5 pl-4 text-[13px] transition-colors", active === id ? "border-accent text-fg" : "border-transparent text-fg-3 hover:text-fg")}>
                {label}
              </a>
            ))}
          </nav>
          <div className="mt-8 flex flex-col gap-2 text-[13px]">
            <a href="/deck/" className="text-fg-3 transition-colors hover:text-accent">Slide deck ↗</a>
            <a href={REPO} target="_blank" rel="noreferrer" className="text-fg-3 transition-colors hover:text-accent">GitHub ↗</a>
          </div>
        </aside>

        <main className="min-w-0 max-w-[780px] flex-1 pb-24 pt-12">
          <Eyebrow>Documentation</Eyebrow>
          <h1 className="display mt-3 text-[44px] leading-[1.04] text-fg md:text-[56px]">Mandate docs</h1>
          <p className="mt-5 text-[16px] leading-7 text-fg-3">
            Mandate is a Uniswap v4 hook that is also a vault. A curator rebalances its liquidity only through signed intents, a move outside fixed limits or at a pushed price reverts, every move that passes opens a Decision Receipt priced against doing nothing, and withdrawals never close.
          </p>

          <Sec id="quickstart" title="Quickstart">
            <ol className="list-decimal space-y-2 pl-5 text-[15px] leading-7 text-fg-2 marker:text-fg-4">
              <li><b className="text-fg">Watch it.</b> The <a className="lnk" href="https://www.youtube.com/watch?v=sfQIWcGMKhQ" target="_blank" rel="noreferrer">4-minute video</a> or the <a className="lnk" href="/deck/">slide deck</a>.</li>
              <li><b className="text-fg">Use it.</b> <a className="lnk" href="/pool">Launch the app</a>: it reads the hook on Unichain Sepolia live. Connect a wallet to deposit, sign or settle.</li>
              <li><b className="text-fg">Check it.</b> No wallet, no keys:</li>
            </ol>
            <Code lang="bash">{`forge test --match-test test_attack_A1_AC83 -vv     # a same-block price push, refused
forge script script/Demo.s.sol                         # moves executed, refused, settled
cast call ${HOOK} "receiptCount()(uint64)" --rpc-url https://sepolia.unichain.org`}</Code>
          </Sec>

          <Sec id="problem" title="Problem and fix">
            <P>LPs increasingly hand liquidity to a curator who rebalances it for them. Today that runs on trust. Each problem below has an on-chain fix and a test behind it.</P>
            <Table
              head={["Problem", "What Mandate does", "Proof"]}
              rows={[
                ["The curator can move anything, any time", "Every move is checked against limits fixed at deployment; a breach reverts with its own error", "Malicious curator held to 40%, 32%, 32% of NAV a day (A-8)"],
                ["A rebalance at a pushed price", "Spot must sit near the block-open price, and the block-open price near Chainlink", "Same-block and next-block pushes refused (A-1, A-2)"],
                ["Whoever holds the key moves the funds", "The curator holds no funds; one EIP-712 intent per move, single-use nonce", "Replayed intent refused (BadNonce)"],
                ["Nobody measures if a move helped", "A Decision Receipt per move: what it earned minus doing nothing", "Do-nothing fees match a real twin-pool position within 1 wei"],
                ["Rules change, the exit closes", "No owner, setter or upgrade; withdraw reads nothing that can block it", "Invariant: every holder can always withdraw"],
              ]}
            />
            <P>One number from the tests: with the price guard switched off, a single same-block push costs depositors <b className="text-fg">5.4067 of 2000</b>. With it on, the rebalance is refused.</P>
          </Sec>

          <Sec id="rebalance" title="One rebalance">
            <Steps
              items={[
                ["Curator signs", "An EIP-712 Rebalance intent: from slot, to slot, ticks, share to move, nonce, deadline."],
                ["Anyone sends", "executeRebalance(r, sig). The executor needs no permission and earns nothing."],
                ["The hook checks", "Block-open price recorded, then the signature, nonce and deadline, every bound, the price guard and the daily budget."],
                ["Liquidity moves", "Source out, target in, inside one PoolManager unlock. A Decision Receipt opens with a snapshot of both ranges' fee growth."],
                ["Anyone settles", "After one hour: settleReceipt(id) stores what the move made against doing nothing."],
              ]}
            />
            <P>If any check fails, the whole transaction reverts: no liquidity moves, and not even the nonce is consumed.</P>
          </Sec>

          <Sec id="intent" title="The signed intent">
            <P>Domain: name <C>Mandate</C>, version <C>1</C>, chain id 1301, verifying contract the hook. The nonce must equal <C>curatorNonce()</C> and goes up by one on success, so an intent runs once. Contract wallets sign through ERC-1271.</P>
            <Code lang="solidity">{`struct Rebalance {
    uint8  fromSlot;   // 1-3, or IDLE; slot 0 (the floor) is untouchable
    uint8  toSlot;     // 1-3
    int24  tickLower;
    int24  tickUpper;
    uint16 moveBps;    // share of the source to move, 1-10000
    uint64 nonce;      // must equal curatorNonce()
    uint64 deadline;   // unix seconds
}
// Rebalance(uint8 fromSlot,uint8 toSlot,int24 tickLower,int24 tickUpper,uint16 moveBps,uint64 nonce,uint64 deadline)`}</Code>
          </Sec>

          <Sec id="permissions" title="Hook permissions">
            <P>Four callbacks, address bits <C>0x28A0</C>. No return deltas, no fee override: the pool stays routable for normal swaps.</P>
            <Table
              head={["Callback", "What it does"]}
              rows={[
                ["beforeInitialize", "Binds the hook to one pool, once: no native ETH, no dynamic fee, matching tick spacing"],
                ["beforeAddLiquidity", "Reverts OnlyVault: no outside liquidity, so the pool is exactly the vault"],
                ["beforeSwap", "Records the block-open tick once per block, then steps aside (zero delta, no fee change)"],
                ["beforeDonate", "Reverts DonationsDisabled: a donation could inflate fee growth and fake a receipt"],
              ]}
            />
            <P>Why it has to be a hook: the pool itself refuses foreign liquidity and donations, v4 keeps no block-open price, and the price check, the move and the receipt snapshot happen inside one unlock reading the pool's own fee growth.</P>
          </Sec>

          <Sec id="mandate" title="The mandate">
            <P>Fixed in the constructor and readable with <C>mandate()</C>. These are the deployed values.</P>
            <Table
              head={["Limit", "Deployed", "What it protects"]}
              rows={[
                ["Floor", "20% of the first deposit, full range", "A fifth stays out of the curator's reach"],
                ["Max shift", "1,200 ticks per move (about 12%)", "No jumping a range far from the market"],
                ["Range width", "600 to 12,000 ticks", "No razor-thin or meaningless ranges"],
                ["Move budget", "50% of value per day", "Half the vault at most"],
                ["Moves", "4 a day, at least 1 hour apart", "Caps churn (does not remove it)"],
                ["Price band", "150 ticks (about 1.5%) per check", "Moves and deposits at a pushed price"],
                ["Curator timeout", "3 days", "An absent curator can't strand the vault"],
                ["Receipt window", "1 hour", "A decision is judged after the fact"],
                ["Curator pay", "0 (disabled)", "Its cap was found bypassable in review"],
              ]}
            />
          </Sec>

          <Sec id="guard" title="The price guard">
            <P>Runs before every rebalance, deposit, settlement and passive redeploy. Two checks, both inclusive bands of 150 ticks:</P>
            <Code lang="solidity">{`checkSpot(spot, openTick, band);    // a push inside this block
checkOpen(openTick, oracleTick, band); // a push held into the next block (Chainlink ETH/USD)
// reverts PriceOutOfBand, OracleStale (feed older than 25 hours) or OracleInvalid`}</Code>
            <P>The same block-open price that lets a move through is the price its receipt is valued at, so a push can neither pass a move nor flatter its result.</P>
          </Sec>

          <Sec id="receipts" title="Decision Receipts">
            <P>Every executed move opens one. After the one-hour window anyone can settle it:</P>
            <Code lang="text">{`value(a0, a1) = a0 * sqrtP^2 / 2^192 + a1            token1 units, guarded block-open price
fees          = L * (feeGrowthInside_now - feeGrowthInside_at_open) / 2^128

act     = value(new range) + its fees + leftover idle     rounded down
cf      = value(old range) + its fees                     rounded up   "the curator did nothing"
receipt = act - cf`}</Code>
            <ul className="mt-4 space-y-2 text-[15px] leading-7 text-fg-2">
              <li>The do-nothing position is computed, never held. Its fees match a real position in a twin pool within 1 wei (fuzz test).</li>
              <li>A 100% move would erase the old range's fee data, so a dust position keeps it readable until settlement.</li>
              <li>Receipts add up to <C>cumulativeReceipts</C>; its running maximum is the high-water mark.</li>
            </ul>
          </Sec>

          <Sec id="exit" title="Exit and fallback">
            <P><C>withdraw</C> burns shares and returns tokens pro rata in kind, fees included. It reads no curator, no oracle, no guard and no receipt. If the curator is silent for more than 3 days, anyone can call <C>fallbackToPassive()</C>: slots 1 to 3 are emptied and, if the price guard passes, the idle goes into the full-range floor.</P>
          </Sec>

          <Sec id="api" title="Contract calls">
            <Table
              head={["Call", "Who", "What happens"]}
              mono
              rows={[
                ["depositInitial(amount0, amount1, to)", "Anyone, once", "First deposit: seeds the floor, mints shares at the guarded price"],
                ["deposit(shares, max0, max1, to)", "Anyone", "Pro rata in kind, never priced from a valuation; behind the guard"],
                ["withdraw(shares, min0, min1, to)", "Any holder", "Pro rata in kind, fees included; never blocked"],
                ["executeRebalance(r, sig)", "Anyone with the curator's signature", "Verify, bounds, guard, move, open a receipt"],
                ["settleReceipt(id)", "Anyone, after the window", "Stores act minus cf; behind the guard"],
                ["poke()", "Anyone", "Collects fees into idle and checkpoints NAV per share"],
                ["fallbackToPassive()", "Anyone, after 3 days of silence", "Empties slots 1 to 3 into the floor"],
                ["redeployPassive()", "Anyone", "After a fallback that found the guard failing: places the idle into the floor"],
              ]}
            />
          </Sec>

          <Sec id="read" title="Read it in code">
            <P>From a terminal:</P>
            <Code lang="bash">{`RPC=https://sepolia.unichain.org
cast call ${HOOK} "receiptCount()(uint64)" --rpc-url $RPC
cast call ${HOOK} "curatorNonce()(uint64)" --rpc-url $RPC
cast call ${HOOK} "checkPriceGuard()" --rpc-url $RPC   # reverts while the price is outside the band`}</Code>
            <P>Sign an intent with viem:</P>
            <Code lang="ts">{`const signature = await wallet.signTypedData({
  domain: { name: "Mandate", version: "1", chainId: 1301, verifyingContract: "${HOOK}" },
  types: { Rebalance: [
    { name: "fromSlot", type: "uint8" }, { name: "toSlot", type: "uint8" },
    { name: "tickLower", type: "int24" }, { name: "tickUpper", type: "int24" },
    { name: "moveBps", type: "uint16" }, { name: "nonce", type: "uint64" }, { name: "deadline", type: "uint64" },
  ] },
  primaryType: "Rebalance",
  message: intent,
});
// anyone can now send executeRebalance(intent, signature)`}</Code>
          </Sec>

          <Sec id="deployments" title="Deployments">
            <P>Unichain Sepolia, chain 1301. Our contracts are verified on Sourcify. Full history: <a className="lnk" href={`${REPO}/blob/main/docs/testnet.md`} target="_blank" rel="noreferrer">docs/testnet.md</a>.</P>
            <AddrTable list={coreContracts} />
            <p className="mt-8 font-medium text-fg">Linked libraries</p>
            <AddrTable list={libraries} />
          </Sec>

          <Sec id="local" title="Run it locally">
            <Code lang="bash">{`git -c core.longpaths=true clone --recurse-submodules ${REPO}.git   # Windows (Git Bash)
cd mandate && forge build --sizes && forge test                         # 412 tests
anvil & bash script/demo-anvil.sh                                       # a local chain demo
cd frontend && npm ci && npm run dev                                    # the app`}</Code>
          </Sec>

          <Sec id="limits" title="Security and limits">
            <P>412 forge tests: 374 unit, 23 fuzz, 14 attack and an invariant campaign of 7 properties. Not audited; testnet only.</P>
            <ul className="mt-4 space-y-2 text-[15px] leading-7 text-fg-2">
              <li><b className="text-fg">Churn inside the limits is not stopped.</b> Many small moves cost depositors about 3 bps against a passive twin, and receipts understate it (A-5).</li>
              <li><b className="text-fg">Curator pay is disabled.</b> Review bypassed its cap by fee recycling, so the deployment pays 0.</li>
              <li>A push held across a block can leave spot about 3% from the oracle and still pass.</li>
              <li>One pool, one curator. The hook never swaps, so tokens can sit idle after a move.</li>
              <li>Anyone can execute or settle, but nobody is paid to.</li>
            </ul>
          </Sec>
        </main>
      </div>
      <Footer />
    </div>
  );
}

function useActiveSection(ids: string[]) {
  const [active, setActive] = useState(ids[0]);
  useEffect(() => {
    const obs = new IntersectionObserver(
      (entries) => {
        const vis = entries.filter((e) => e.isIntersecting).sort((a, b) => a.boundingClientRect.top - b.boundingClientRect.top);
        if (vis[0]) setActive(vis[0].target.id);
      },
      { rootMargin: "-80px 0px -60% 0px" },
    );
    ids.forEach((id) => {
      const el = document.getElementById(id);
      if (el) obs.observe(el);
    });
    return () => obs.disconnect();
  }, [ids.join()]); // eslint-disable-line react-hooks/exhaustive-deps
  return active;
}

function Sec({ id, title, children }: { id: string; title: string; children: ReactNode }) {
  return (
    <section id={id} className="scroll-mt-24 border-t border-line pt-10 mt-12">
      <h2 className="group text-[26px] font-medium tracking-[-0.02em] text-fg">
        <a href={`#${id}`}>{title}<span className="ml-2 text-fg-4 opacity-0 transition-opacity group-hover:opacity-100">#</span></a>
      </h2>
      <div className="mt-4">{children}</div>
    </section>
  );
}

function P({ children }: { children: ReactNode }) {
  return <p className="mt-4 text-[15px] leading-7 text-fg-2 first:mt-0">{children}</p>;
}

function C({ children }: { children: ReactNode }) {
  return <code className="num rounded-md border border-line bg-raise px-1.5 py-0.5 text-[13px] text-fg">{children}</code>;
}

function Code({ lang, children }: { lang: string; children: string }) {
  return (
    <div className="mt-4 overflow-hidden rounded-xl border border-line bg-well">
      <div className="flex items-center justify-between border-b border-line px-4 py-1.5">
        <span className="num text-[11px] uppercase tracking-wider text-fg-4">{lang}</span>
        <CopyBtn text={children} label="Copy code" />
      </div>
      <pre className="num overflow-x-auto p-4 text-[13px] leading-6 text-fg-2">{children}</pre>
    </div>
  );
}

function Table({ head, rows, mono }: { head: string[]; rows: string[][]; mono?: boolean }) {
  return (
    <div className="mt-4 overflow-x-auto rounded-xl border border-line">
      <table className="w-full text-left text-[14px]">
        <thead className="bg-raise text-[12px] text-fg-4">
          <tr>{head.map((h) => <th key={h} className="px-4 py-2.5 font-medium">{h}</th>)}</tr>
        </thead>
        <tbody>
          {rows.map((r, i) => (
            <tr key={i} className="border-t border-line align-top">
              {r.map((c, j) => (
                <td key={j} className={cn("px-4 py-3 leading-6", j === 0 ? "text-fg" : "text-fg-3", j === 0 && mono && "num text-[13px]")}>{c}</td>
              ))}
            </tr>
          ))}
        </tbody>
      </table>
    </div>
  );
}

function Steps({ items }: { items: [string, string][] }) {
  return (
    <ol className="mt-2 space-y-3">
      {items.map(([k, s], i) => (
        <li key={k} className="flex gap-4 rounded-xl border border-line bg-raise p-4">
          <span className="num flex size-7 shrink-0 items-center justify-center rounded-full bg-accent-tint text-[12px] text-accent">{String(i + 1).padStart(2, "0")}</span>
          <span><b className="font-medium text-fg">{k}</b><span className="mt-0.5 block text-[14px] leading-6 text-fg-3">{s}</span></span>
        </li>
      ))}
    </ol>
  );
}

function AddrTable({ list }: { list: Contract[] }) {
  return (
    <div className="mt-3 overflow-hidden rounded-xl border border-line">
      {list.map((c) => (
        <div key={c.address} className="flex flex-wrap items-center gap-x-4 gap-y-1 border-b border-line px-4 py-3 last:border-0">
          <span className="w-40 shrink-0 text-[14px] text-fg">{c.name}</span>
          <span className="flex min-w-0 flex-1 items-center gap-1">
            <a href={UNISCAN + c.address} target="_blank" rel="noreferrer" className="num truncate text-[13px] text-fg-2 hover:text-accent">{c.address}</a>
            <CopyBtn text={c.address} label={`Copy ${c.name} address`} />
          </span>
          {c.verified ? (
            <a href={sourcifyUrl(c.address)} target="_blank" rel="noreferrer"><Pill tone="good" dot>Verified <ArrowUpRight className="size-3" /></Pill></a>
          ) : (
            <span className="text-[12px] text-fg-4">external</span>
          )}
        </div>
      ))}
    </div>
  );
}
