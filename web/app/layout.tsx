import type { Metadata } from "next";
import { Geist, Geist_Mono } from "next/font/google";
import { Nav } from "@/components/Nav";
import { Providers } from "@/components/Providers";
import "./globals.css";

const geistSans = Geist({ variable: "--font-geist-sans", subsets: ["latin"] });
const geistMono = Geist_Mono({ variable: "--font-geist-mono", subsets: ["latin"] });

export const metadata: Metadata = {
  title: "NoRegret — the pool that learns who should manage it",
  description:
    "A Uniswap v4 hook where curators compete inside one pool and capital follows the ones who beat holding, via the Hedge online-learning rule.",
};

export default function RootLayout({ children }: LayoutProps<"/">) {
  return (
    <html lang="en" className={`${geistSans.variable} ${geistMono.variable} h-full antialiased`}>
      <body className="min-h-full font-sans">
        <div className="aurora" aria-hidden />
        <Providers>
          <Nav />
          <main className="mx-auto w-full max-w-6xl px-5 pb-24 pt-8">{children}</main>
          <footer className="mx-auto max-w-6xl px-5 pb-10 text-xs text-[var(--color-ink2)]">
            UHI11 Hookathon · Uniswap v4 hook on Unichain Sepolia · testnet tokens & a mock oracle — not financial advice.
          </footer>
        </Providers>
      </body>
    </html>
  );
}
