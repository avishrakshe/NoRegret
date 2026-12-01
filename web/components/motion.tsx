"use client";

import { animate, motion, useInView, useMotionValue, useReducedMotion, useTransform } from "motion/react";
import { ReactLenis } from "lenis/react";
import { useEffect, useRef, useState, type ReactNode } from "react";

/** Site-wide smooth scrolling (off for users who prefer reduced motion). */
export function SmoothScroll({ children }: { children: ReactNode }) {
  const reduce = useReducedMotion();
  if (reduce) return <>{children}</>;
  return (
    <ReactLenis root options={{ lerp: 0.09, smoothWheel: true }}>
      {children}
    </ReactLenis>
  );
}

/** Fade + rise into view, once. */
export function Reveal({ children, delay = 0, className = "" }: { children: ReactNode; delay?: number; className?: string }) {
  return (
    <motion.div
      className={className}
      initial={{ opacity: 0, y: 28, filter: "blur(6px)" }}
      whileInView={{ opacity: 1, y: 0, filter: "blur(0px)" }}
      viewport={{ once: true, margin: "-60px" }}
      transition={{ duration: 0.8, delay, ease: [0.2, 0.8, 0.2, 1] }}
    >
      {children}
    </motion.div>
  );
}

/** Headline that reveals word by word. */
export function SplitWords({ text, className = "" }: { text: string; className?: string }) {
  return (
    <span className={className}>
      {text.split(" ").map((w, i) => (
        <span key={i} className="inline-block overflow-hidden pb-[0.08em] align-bottom">
          <motion.span
            className="inline-block"
            initial={{ y: "110%" }}
            animate={{ y: "0%" }}
            transition={{ duration: 0.9, delay: 0.08 * i, ease: [0.2, 0.8, 0.2, 1] }}
          >
            {w}&nbsp;
          </motion.span>
        </span>
      ))}
    </span>
  );
}

/** Number that counts up when it enters the viewport and eases between updates. */
export function CountUp({ value, decimals = 2, prefix = "", suffix = "" }: { value: number; decimals?: number; prefix?: string; suffix?: string }) {
  const ref = useRef<HTMLSpanElement>(null);
  const inView = useInView(ref, { once: true });
  const mv = useMotionValue(0);
  const text = useTransform(mv, (v) => `${prefix}${v.toLocaleString(undefined, { minimumFractionDigits: decimals, maximumFractionDigits: decimals })}${suffix}`);
  const [out, setOut] = useState(`${prefix}${(0).toFixed(decimals)}${suffix}`);
  useEffect(() => text.on("change", setOut), [text]);
  useEffect(() => {
    if (!inView || !Number.isFinite(value)) return;
    const c = animate(mv, value, { duration: 1.4, ease: [0.2, 0.8, 0.2, 1] });
    return () => c.stop();
  }, [inView, value, mv]);
  return <span ref={ref} className="num">{out}</span>;
}

/** Plain-language explanation for a piece of jargon, on hover or focus. */
export function Term({ children, tip }: { children: ReactNode; tip: string }) {
  const [open, setOpen] = useState(false);
  return (
    <span
      className="relative inline-block cursor-help border-b border-dashed border-[var(--color-lime)]/60"
      tabIndex={0}
      onMouseEnter={() => setOpen(true)}
      onMouseLeave={() => setOpen(false)}
      onFocus={() => setOpen(true)}
      onBlur={() => setOpen(false)}
    >
      {children}
      {open && (
        <motion.span
          initial={{ opacity: 0, y: 6 }}
          animate={{ opacity: 1, y: 0 }}
          className="absolute bottom-full left-1/2 z-50 mb-2 w-64 -translate-x-1/2 rounded-xl border border-[var(--color-line)] bg-[#14141c] p-3 text-left font-sans text-xs font-normal normal-case leading-relaxed tracking-normal text-[var(--color-paper)] shadow-2xl"
          role="tooltip"
        >
          {tip}
        </motion.span>
      )}
    </span>
  );
}
