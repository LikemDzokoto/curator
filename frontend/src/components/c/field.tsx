/**
 * The hero's live field: an ordered-dither warp drawn with
 * Canvas 2D at cell resolution, no WebGL and no library. `pressure` (0 calm .. 1 storm) comes from the vaults' latest
 * results: calm is mint, pressure turns it toward the loss colour, tightens the warp and speeds it up.
 * It drifts slowly (about 8 frames a second) while on screen; reduced motion draws one still frame.
 */
import { useEffect, useRef } from "react";
import { useReducedMotion } from "./motion";

type RGB = [number, number, number];
const CALM: RGB = [151, 252, 227];
const STORM: RGB = [237, 112, 136];
const BACK: RGB = [10, 10, 9];

export const BAYER8 = (() => {
  let m = [[0]];
  for (let n = 1; n < 8; n *= 2) {
    const next: number[][] = Array.from({ length: n * 2 }, () => Array(n * 2).fill(0));
    for (let y = 0; y < n; y++)
      for (let x = 0; x < n; x++) {
        const v = m[y][x] * 4;
        next[y][x] = v;
        next[y][x + n] = v + 2;
        next[y + n][x] = v + 3;
        next[y + n][x + n] = v + 1;
      }
    m = next;
  }
  return m;
})();

export function DitherField({ pressure = 0, cell = 6, alpha = 0.55, className = "" }: { pressure?: number; cell?: number; alpha?: number; className?: string }) {
  const ref = useRef<HTMLCanvasElement>(null);
  const reduce = useReducedMotion();
  const k = Math.max(0, Math.min(1, pressure));

  useEffect(() => {
    const c = ref.current;
    const box = c?.parentElement;
    if (!c || !box) return;
    const ctx = c.getContext("2d");
    if (!ctx) return;
    let W = 0, H = 0, img: ImageData | null = null;
    const size = () => {
      W = Math.max(1, Math.ceil(box.clientWidth / cell));
      H = Math.max(1, Math.ceil(box.clientHeight / cell));
      c.width = W;
      c.height = H;
      img = ctx.createImageData(W, H);
    };
    const front = CALM.map((v, i) => v + (STORM[i] - v) * k);
    const on = front.map((v, i) => Math.round(BACK[i] + (v - BACK[i]) * alpha));
    const draw = (t: number) => {
      if (!img) return;
      const d = img.data;
      const sc = ((1.15 - k * 0.45) * 7.5) / Math.max(W, H);
      const rot = ((k * 35 + t * 2) * Math.PI) / 180, cr = Math.cos(rot), sr = Math.sin(rot);
      const ph = t * (0.25 + k * 1.2);
      for (let y = 0; y < H; y++)
        for (let x = 0; x < W; x++) {
          const ux = (x - W / 2) * sc, uy = (y - H / 2) * sc;
          let px = ux * cr - uy * sr + 1.3, py = ux * sr + uy * cr - 0.7;
          for (let i = 1; i < 4; i++) {
            const nx = px + (0.6 / i) * Math.sin(i * 2.1 * py + 0.9 * i + ph);
            const ny = py + (0.6 / i) * Math.cos(i * 1.7 * px + 1.3 * i - ph * 0.7);
            px = nx;
            py = ny;
          }
          const v = 0.5 + 0.5 * Math.sin(px * 2.2 + py * 1.4);
          const lit = v * v > (BAYER8[y & 7][x & 7] + 0.5) / 64;
          const o = (y * W + x) * 4, col = lit ? on : BACK;
          d[o] = col[0];
          d[o + 1] = col[1];
          d[o + 2] = col[2];
          d[o + 3] = lit ? 255 : 0; // unlit cells stay clear, so the glow underneath shows through
        }
      ctx.putImageData(img, 0, 0);
    };
    size();
    draw(0);
    const ro = new ResizeObserver(() => {
      size();
      draw(performance.now() / 1000);
    });
    ro.observe(box);
    if (reduce) return () => ro.disconnect();

    let raf = 0, last = 0, visible = true;
    const io = new IntersectionObserver(([e]) => (visible = e.isIntersecting));
    io.observe(c);
    const loop = (now: number) => {
      raf = requestAnimationFrame(loop);
      if (!visible || document.hidden || now - last < 120) return;
      last = now;
      draw(now / 1000);
    };
    raf = requestAnimationFrame(loop);
    return () => {
      cancelAnimationFrame(raf);
      ro.disconnect();
      io.disconnect();
    };
  }, [k, cell, alpha, reduce]);

  return <canvas ref={ref} aria-hidden className={`absolute inset-0 h-full w-full ${className}`} style={{ imageRendering: "pixelated" }} />;
}
