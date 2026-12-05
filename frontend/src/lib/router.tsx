import { useEffect, useState, type AnchorHTMLAttributes, type MouseEvent } from "react";

/** A tiny path router: pushState navigation with a scroll reset. Vercel serves index.html on every path. */
const listeners = new Set<() => void>();

export function navigate(to: string) {
  if (to === window.location.pathname + window.location.hash) return;
  window.history.pushState(null, "", to);
  if (!to.includes("#")) window.scrollTo({ top: 0 });
  listeners.forEach((l) => l());
}

/** Swap the current entry (for redirects), keeping the back button useful. */
export function replace(to: string) {
  window.history.replaceState(null, "", to);
  listeners.forEach((l) => l());
}

export const query = () => new URLSearchParams(window.location.search);

export function usePath() {
  const [path, setPath] = useState(() => window.location.pathname);
  useEffect(() => {
    const update = () => setPath(window.location.pathname);
    listeners.add(update);
    window.addEventListener("popstate", update);
    return () => {
      listeners.delete(update);
      window.removeEventListener("popstate", update);
    };
  }, []);
  return path.replace(/\/$/, "") || "/";
}

export function Link({ href = "/", onClick, ...rest }: AnchorHTMLAttributes<HTMLAnchorElement>) {
  const internal = href.startsWith("/") && !href.startsWith("//");
  const handle = (e: MouseEvent<HTMLAnchorElement>) => {
    onClick?.(e);
    if (!internal || e.defaultPrevented || e.metaKey || e.ctrlKey || e.shiftKey || e.button !== 0) return;
    e.preventDefault();
    navigate(href);
  };
  return <a href={href} onClick={handle} {...rest} />;
}
