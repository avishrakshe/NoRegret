import type { Metadata } from "next";
import { Bricolage_Grotesque, Instrument_Serif, JetBrains_Mono } from "next/font/google";
import { SmoothScroll } from "@/components/motion";
import { Nav } from "@/components/Nav";
import { Providers } from "@/components/Providers";
import "./globals.css";

const serif = Instrument_Serif({ variable: "--font-instrument-serif", subsets: ["latin"], weight: "400", style: ["normal", "italic"] });
const sans = Bricolage_Grotesque({ variable: "--font-bricolage", subsets: ["latin"] });
const mono = JetBrains_Mono({ variable: "--font-jetbrains", subsets: ["latin"] });

export const metadata: Metadata = {
  title: "NoRegret — the pool that learns who should manage it",
  description:
    "A Uniswap v4 hook where curators compete inside one pool and capital follows the ones who beat holding, via the Hedge online-learning rule.",
};

export default function RootLayout({ children }: LayoutProps<"/">) {
  return (
    <html lang="en" className={`${serif.variable} ${sans.variable} ${mono.variable} h-full antialiased`}>
      <body className="min-h-full font-sans">
        <div className="aurora" aria-hidden />
        <div className="grain" aria-hidden />
        <Providers>
          <SmoothScroll>
            <Nav />
            <main className="mx-auto w-full max-w-7xl px-5 pb-24 pt-6">{children}</main>
            <footer className="mx-auto flex max-w-7xl flex-wrap items-end justify-between gap-6 border-t border-[var(--color-line)] px-5 py-12">
              <div className="display text-5xl md:text-7xl">
                No<span className="italic text-[var(--color-lime)]">Regret</span>
              </div>
              <div className="max-w-sm text-xs leading-relaxed text-[var(--color-paper-2)]">
                UHI11 Hookathon · Uniswap v4 hook on Unichain Sepolia. Testnet tokens and a mock oracle — not financial
                advice. Built by Avish Rakshe.
              </div>
            </footer>
          </SmoothScroll>
        </Providers>
      </body>
    </html>
  );
}
