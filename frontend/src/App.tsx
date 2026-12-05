import { useEffect } from "react";
import { query, replace, usePath } from "@/lib/router";
import { Toasts } from "@/components/m/toast";
import { Home } from "@/pages/Home";
import { Agents } from "@/pages/Agents";
import { AgentProfile } from "@/pages/AgentProfile";
import { Live } from "@/pages/Live";
import { Portfolio } from "@/pages/Portfolio";
import { Proof } from "@/pages/Proof";
import { Replay } from "@/pages/Replay";
import { Docs } from "@/pages/Docs";

const pages: Record<string, () => React.JSX.Element> = {
  "/": Home,
  "/agents": Agents,
  "/live": Live,
  "/portfolio": Portfolio,
  "/proof": Proof,
  "/proof/replay": Replay,
  "/docs": Docs,
};

/** Old Mandate-era paths, absorbed into the pages above. */
function redirectFor(path: string): string | null {
  const slug = query().get("vault") === "rule" ? "rule" : "alpha";
  switch (path) {
    case "/pool": return `/agents/${slug}`;
    case "/exit": return "/portfolio";
    case "/receipts": return `/agents/${slug}?tab=receipts`;
    case "/refused": return "/live?filter=refusal";
    case "/mandate": return `/agents/${slug}?tab=limits`;
    case "/curator": return "/agents";
    case "/replay": return "/proof/replay";
    default: return null;
  }
}

export function App() {
  const path = usePath();
  const to = redirectFor(path);
  useEffect(() => {
    if (to) replace(to);
  }, [to]);
  if (to) return <></>;
  const agent = path.match(/^\/agents\/([a-z0-9-]+)$/);
  const Page = pages[path];
  return (
    <>
      {agent ? <AgentProfile key={path} slug={agent[1]} /> : Page ? <Page key={path} /> : <Home key={path} />}
      <Toasts />
    </>
  );
}
