// The product tour video, framed as a player so it reads as a video and not as part of the page: a light travels
// around its border while it plays, with a play/pause control and a progress bar that follows the video.
import { useRef, useState } from "react";
import { Pause, Play } from "lucide-react";

export function Tour() {
  const ref = useRef<HTMLVideoElement>(null);
  const [playing, setPlaying] = useState(true);
  const [at, setAt] = useState(0);
  const [len, setLen] = useState(19);
  const toggle = () => {
    const v = ref.current;
    if (!v) return;
    if (v.paused) void v.play();
    else v.pause();
  };
  const clock = (s: number) => `0:${String(Math.floor(s)).padStart(2, "0")}`;
  return (
    <div className={`orbit ${playing ? "" : "orbit-paused"}`}>
      <div className="overflow-hidden rounded-[13px] bg-raise">
        <div className="flex items-center justify-between border-b-[1.5px] border-line-2 px-4 py-2.5">
          <span className="label inline-flex items-center gap-2 text-fg-2"><Play className="size-3 fill-accent text-accent" /> Product tour · video</span>
          <span className="label">{clock(at)} / {clock(len)}</span>
        </div>
        <button type="button" onClick={toggle} className="group relative block w-full cursor-pointer" aria-label={playing ? "Pause the tour" : "Play the tour"}>
          <video
            ref={ref}
            className="block w-full"
            src="/tour.mp4"
            poster="/tour.jpg"
            autoPlay
            muted
            loop
            playsInline
            preload="metadata"
            onPlay={() => setPlaying(true)}
            onPause={() => setPlaying(false)}
            onTimeUpdate={(e) => setAt(e.currentTarget.currentTime)}
            onLoadedMetadata={(e) => Number.isFinite(e.currentTarget.duration) && setLen(e.currentTarget.duration)}
          />
          <span className={`absolute left-1/2 top-1/2 inline-flex size-16 -translate-x-1/2 -translate-y-1/2 items-center justify-center rounded-full bg-accent text-ink transition-opacity duration-200 ${playing ? "opacity-0 group-hover:opacity-100" : "opacity-100"}`}>
            {playing ? <Pause className="size-6 fill-current" /> : <Play className="size-6 translate-x-0.5 fill-current" />}
          </span>
        </button>
        <div className="h-1 bg-line-2" aria-hidden><div className="h-full bg-accent" style={{ width: `${Math.min(100, (at / len) * 100)}%` }} /></div>
        <p className="label px-4 py-2.5">Recorded on a local test chain with the clock sped up, so a day fits in a few minutes</p>
      </div>
    </div>
  );
}
