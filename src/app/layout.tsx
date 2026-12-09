import type { Metadata, Viewport } from "next";
import { Plus_Jakarta_Sans, JetBrains_Mono } from "next/font/google";
import "./globals.css";

import { MotionConfigProvider } from "@/components/shared/motion-config-provider";
import { ToastHost } from "@/components/shared/toast-host";

const sans = Plus_Jakarta_Sans({
  subsets: ["latin"],
  variable: "--font-forge-sans",
  display: "swap",
  weight: ["400", "500", "600", "700"],
});

const mono = JetBrains_Mono({
  subsets: ["latin"],
  variable: "--font-forge-mono",
  display: "swap",
  weight: ["400", "500"],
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
    <html lang="en" className={`dark ${sans.variable} ${mono.variable}`}>
      <body className="min-h-[100dvh] bg-background font-sans antialiased">
        <MotionConfigProvider>
          {children}
          <ToastHost />
        </MotionConfigProvider>
      </body>
    </html>
  );
}
