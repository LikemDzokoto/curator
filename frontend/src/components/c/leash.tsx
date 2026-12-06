// The hero's explainer, as a looping diagram: the agent moves its range inside the limits (executed), then asks for a
// move outside them and the pool refuses it. An illustration of the rule, not live data.
export function LeashDiagram() {
  return (
    <figure className="leash">
      <figcaption className="flex items-center justify-between">
        <span className="label">How the leash works</span>
        <span className="label">illustration</span>
      </figcaption>
      <svg viewBox="0 0 520 170" className="mt-2 w-full" role="img" aria-label="A range moves inside its limits and is executed; a move outside the limits is refused by the pool.">
        {/* limits */}
        <rect x="96" y="34" width="300" height="72" rx="10" fill="rgb(151 252 227 / 0.04)" stroke="var(--accent)" strokeOpacity="0.45" strokeDasharray="4 5" />
        <text x="104" y="26" className="fill-[var(--fg-3)] text-[11px]">limits, enforced by the pool</text>
        {/* price axis */}
        <line x1="20" x2="500" y1="124" y2="124" stroke="var(--line-2)" />
        <text x="20" y="146" className="fill-[var(--fg-4)] text-[10.5px]">price</text>
        {/* the refused attempt */}
        <g className="leash-ghost">
          <rect x="170" y="50" width="104" height="40" rx="8" fill="rgb(255 143 165 / 0.14)" stroke="var(--bad)" strokeWidth="1.5" />
        </g>
        {/* the agent's range */}
        <g className="leash-range">
          <rect x="170" y="50" width="104" height="40" rx="8" fill="rgb(151 252 227 / 0.16)" stroke="var(--accent)" strokeWidth="1.5" />
          <text x="222" y="75" textAnchor="middle" className="fill-[var(--fg)] text-[11.5px] font-medium">range</text>
        </g>
        {/* price */}
        <g className="leash-price">
          <line x1="208" x2="208" y1="40" y2="124" stroke="var(--fg-2)" strokeOpacity="0.5" strokeDasharray="2 4" />
          <circle cx="208" cy="124" r="5" fill="var(--fg)" />
        </g>
        {/* verdicts */}
        <g className="leash-ok">
          <rect x="150" y="150" width="220" height="1" fill="none" />
          <text x="260" y="162" textAnchor="middle" className="fill-[var(--good)] text-[12px] font-medium">✓ inside the limits · executed · receipt opened</text>
        </g>
        <g className="leash-no">
          <text x="260" y="162" textAnchor="middle" className="fill-[var(--bad)] text-[12px] font-medium">✕ refused by the pool · ShiftTooLarge</text>
        </g>
      </svg>
    </figure>
  );
}
