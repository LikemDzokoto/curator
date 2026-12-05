import { usePath } from "@/lib/router";
import { Toasts } from "@/components/m/toast";
import { Landing } from "@/pages/landing/Landing";
import { Pool } from "@/pages/Pool";
import { Curator } from "@/pages/Curator";
import { MandatePage } from "@/pages/Mandate";
import { Receipts } from "@/pages/Receipts";
import { Refused } from "@/pages/Refused";
import { Exit } from "@/pages/Exit";
import { Replay } from "@/pages/Replay";
import { Docs } from "@/pages/Docs";

const pages: Record<string, () => React.JSX.Element> = {
  "/": Landing,
  "/curator": Curator,
  "/pool": Pool,
  "/mandate": MandatePage,
  "/receipts": Receipts,
  "/refused": Refused,
  "/exit": Exit,
  "/replay": Replay,
  "/docs": Docs,
};

export function App() {
  const path = usePath();
  const Page = pages[path] ?? Landing;
  return (
    <>
      <Page key={path} />
      <Toasts />
    </>
  );
}
