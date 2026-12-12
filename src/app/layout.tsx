import type { Metadata, Viewport } from "next";
import localFont from "next/font/local";
import "./globals.css";

import { MotionConfigProvider } from "@/components/shared/motion-config-provider";
import { ToastHost } from "@/components/shared/toast-host";

const sans = localFont({
  src: [
    { path: "../../ForgeSwift/Fonts/Geist-Regular.ttf", weight: "400", style: "normal" },
    { path: "../../ForgeSwift/Fonts/Geist-Medium.ttf", weight: "500", style: "normal" },
    { path: "../../ForgeSwift/Fonts/Geist-SemiBold.ttf", weight: "600", style: "normal" },
    { path: "../../ForgeSwift/Fonts/Geist-Bold.ttf", weight: "700", style: "normal" },
  ],
  variable: "--font-forge-sans",
  display: "swap",
});

const serif = localFont({
  src: [{ path: "../../ForgeSwift/Fonts/InstrumentSerif-Regular.ttf", weight: "400", style: "normal" }],
  variable: "--font-forge-serif",
  display: "swap",
});

export const metadata: Metadata = {
  title: "Forge — ARIA Coaching",
  description:
    "Forge unifies your health signals. ARIA coaches from inside the life you already have.",
  manifest: "/manifest.json",
  applicationName: "Forge",
  formatDetection: {
    telephone: false,
  },
  icons: {
    icon: [
      { url: "/icon-192.png", sizes: "192x192", type: "image/png" },
      { url: "/icon-512.png", sizes: "512x512", type: "image/png" },
    ],
    apple: [{ url: "/apple-touch-icon.png", sizes: "180x180", type: "image/png" }],
  },
  appleWebApp: {
    capable: true,
    statusBarStyle: "black-translucent",
    title: "Forge",
  },
  other: {
    "mobile-web-app-capable": "yes",
  },
};

export const viewport: Viewport = {
  width: "device-width",
  initialScale: 1,
  viewportFit: "cover",
  themeColor: "#08080C",
};

export default function RootLayout({
  children,
}: {
  children: React.ReactNode;
}) {
  return (
    <html lang="en" className={`dark ${sans.variable} ${serif.variable}`}>
      <body className="min-h-[100dvh] bg-background antialiased">
        <MotionConfigProvider>
          {children}
          <ToastHost />
        </MotionConfigProvider>
      </body>
    </html>
  );
}
