import { useEffect, useState } from "react";
import { Check, ExternalLink, Loader2, X } from "lucide-react";
import { cn } from "@/lib/utils";
import { txUrl } from "@/lib/env";

type Toast = { id: number; title: string; body?: string; state: "pending" | "success" | "error"; hash?: string };
let toasts: Toast[] = [];
let next = 1;
const subs = new Set<(t: Toast[]) => void>();
const emit = () => subs.forEach((s) => s([...toasts]));

function upsert(t: Toast) {
  toasts = toasts.some((x) => x.id === t.id) ? toasts.map((x) => (x.id === t.id ? t : x)) : [...toasts, t].slice(-4);
  emit();
  if (t.state !== "pending") setTimeout(() => dismiss(t.id), 7000);
}
export function dismiss(id: number) {
  toasts = toasts.filter((x) => x.id !== id);
  emit();
}

type Result = { kind: string; status?: string; hash?: string; message?: string; name?: string; refusal?: { message?: string } | null } | null | undefined;

/** Shows a pending toast while `work` runs, then success (with explorer link) or the decoded reason. Returns the result. */
export async function track<T>(labels: { pending: string; done: string }, work: () => Promise<T>): Promise<T> {
  const id = next++;
  upsert({ id, title: labels.pending, body: "Confirm in your wallet", state: "pending" });
  const r = (await work()) as Result;
  if (r && r.kind === "mined" && r.status === "success") upsert({ id, title: labels.done, state: "success", hash: r.hash });
  else {
    const msg = !r ? "Nothing happened" : r.kind === "refused" || r.kind === "unrecognised" ? `${r.name ? `${r.name}: ` : ""}${r.message}` : r.kind === "mined" ? `Reverted${r.refusal?.message ? `: ${r.refusal.message}` : ""}` : r.message;
    upsert({ id, title: r?.kind === "refused" ? "Refused, nothing was sent" : "Transaction failed", body: msg, state: "error", hash: r?.hash });
  }
  return r as T;
}

export function Toasts() {
  const [list, setList] = useState<Toast[]>(toasts);
  useEffect(() => {
    subs.add(setList);
    return () => void subs.delete(setList);
  }, []);
  return (
    <div className="pointer-events-none fixed bottom-5 right-5 z-[60] flex w-[340px] max-w-[calc(100vw-40px)] flex-col gap-2" aria-live="polite">
      {list.map((t) => (
        <div key={t.id} className="rise pointer-events-auto flex gap-3 rounded-[10px] border border-line-2 bg-raise p-4 shadow-[0_12px_40px_-12px_rgb(0_0_0/0.7)]">
          <span className={cn("mt-0.5 inline-flex size-7 shrink-0 items-center justify-center rounded-full", t.state === "pending" ? "bg-accent-tint text-accent" : t.state === "success" ? "bg-good-tint text-good" : "bg-bad-tint text-bad")}>
            {t.state === "pending" ? <Loader2 className="size-4 animate-spin" /> : t.state === "success" ? <Check className="pop size-4" /> : <X className="pop size-4" />}
          </span>
          <div className="min-w-0 flex-1">
            <p className="text-[14px] font-medium text-fg">{t.title}</p>
            {t.body && <p className="mt-0.5 break-words text-xs text-fg-3">{t.body}</p>}
            {t.hash && txUrl(t.hash) && (
              <a href={txUrl(t.hash)} target="_blank" rel="noreferrer" className="mt-1 inline-flex items-center gap-1 text-xs text-accent hover:underline">
                View on explorer <ExternalLink className="size-3" />
              </a>
            )}
          </div>
          <button onClick={() => dismiss(t.id)} className="self-start text-fg-4 hover:text-fg" aria-label="Dismiss"><X className="size-3.5" /></button>
        </div>
      ))}
    </div>
  );
}
