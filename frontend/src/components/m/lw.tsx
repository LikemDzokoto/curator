import { useEffect, useRef } from "react";
import { ColorType, CrosshairMode, LineStyle, createChart, type DeepPartial, type IChartApi, type ChartOptions } from "lightweight-charts";

/** Terminal theme for TradingView Lightweight Charts on the ink ground. */
export const lwTheme: DeepPartial<ChartOptions> = {
  layout: {
    background: { type: ColorType.Solid, color: "transparent" },
    textColor: "#949e9c",
    fontFamily: "Geist Mono Variable, ui-monospace, monospace",
    fontSize: 11,
    attributionLogo: true,
  },
  grid: { vertLines: { color: "rgba(255,255,255,0.045)" }, horzLines: { color: "rgba(255,255,255,0.045)" } },
  rightPriceScale: { borderColor: "rgba(255,255,255,0.09)", scaleMargins: { top: 0.12, bottom: 0.08 } },
  timeScale: { borderColor: "rgba(255,255,255,0.09)", timeVisible: true, secondsVisible: false },
  crosshair: {
    mode: CrosshairMode.Magnet,
    vertLine: { color: "rgba(151,252,227,0.5)", style: LineStyle.Dashed, labelBackgroundColor: "#97fce3" },
    horzLine: { color: "rgba(151,252,227,0.5)", style: LineStyle.Dashed, labelBackgroundColor: "#97fce3" },
  },
  handleScale: { mouseWheel: false, pinch: true, axisPressedMouseMove: true },
  handleScroll: { mouseWheel: false, pressedMouseMove: true, horzTouchDrag: true, vertTouchDrag: false },
};

/**
 * Mounts a chart and calls `build` with it; `build` adds series and may return a cleanup.
 * Rebuilt whenever `deps` change. Sized by its container (autoSize).
 */
export function LWChart({ build, deps, height = 360, className, label }: { build: (chart: IChartApi) => void | (() => void); deps: unknown[]; height?: number; className?: string; label: string }) {
  const el = useRef<HTMLDivElement>(null);
  useEffect(() => {
    if (!el.current) return;
    let chart: IChartApi;
    try {
      chart = createChart(el.current, { ...lwTheme, autoSize: true, height });
    } catch {
      return; // jsdom has no canvas
    }
    const cleanup = build(chart);
    chart.timeScale().fitContent();
    return () => {
      cleanup?.();
      chart.remove();
    };
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, deps);
  return <div ref={el} role="img" aria-label={label} className={className} style={{ height }} />;
}
