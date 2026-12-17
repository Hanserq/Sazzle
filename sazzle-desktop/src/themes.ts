import type { LookSettings, ThemeHues } from "./types";

export interface RingTheme {
  id: string;
  name: string;
  hues: ThemeHues;
}

export const RING_THEMES: RingTheme[] = [
  { id: "rose-gold", name: "Rose Gold", hues: { tint: 342, accent: 346 } },
  { id: "rose", name: "Crimson Rose", hues: { tint: 338, accent: 38 } },
  { id: "midnight", name: "Midnight", hues: { tint: null, accent: null } },
  { id: "ocean", name: "Ocean", hues: { tint: 210, accent: 198 } },
  { id: "violet", name: "Violet", hues: { tint: 262, accent: 258 } },
  { id: "sunset", name: "Sunset", hues: { tint: 22, accent: 32 } },
  { id: "forest", name: "Forest", hues: { tint: 150, accent: 142 } },
];

export interface ThemeTokens {
  tintCss: string;
  frostCss: string;
  accentCss: string;
  accentSecondaryCss: string;
  accentTextCss: string;
  accentGlowCss: string;
}

function hslToRgb(h: number, s: number, l: number): [number, number, number] {
  const a = s * Math.min(l, 1 - l);
  const f = (n: number) => {
    const k = (n + h / 30) % 12;
    return l - a * Math.max(-1, Math.min(k - 3, 9 - k, 1));
  };
  return [Math.round(f(0) * 255), Math.round(f(8) * 255), Math.round(f(4) * 255)];
}

export function computeThemeTokens(look: LookSettings): ThemeTokens {
  const theme = RING_THEMES.find((t) => t.id === look.themeId) ?? RING_THEMES[0];
  const hues = look.themeId === "custom" ? look.custom : theme.hues;
  const dark = Math.min(Math.max(look.darkness, 0.1), 0.85);
  const frost = Math.min(Math.max(look.frost, 0.05), 0.7);

  let tintCss: string;
  let frostCss: string;
  if (hues.tint !== null) {
    const [r, g, b] = hslToRgb(hues.tint, 0.4, 0.1);
    tintCss = `rgba(${r}, ${g}, ${b}, ${(0.45 + dark * 0.5).toFixed(3)})`;
    const [fr, fg, fb] = hslToRgb(hues.tint, 0.7, 0.9);
    frostCss = `rgba(${fr}, ${fg}, ${fb}, ${(0.1 + frost * 0.42).toFixed(3)})`;
  } else {
    tintCss = `rgba(16, 18, 26, ${(0.45 + dark * 0.5).toFixed(3)})`;
    frostCss = `rgba(255, 255, 255, ${(0.1 + frost * 0.35).toFixed(3)})`;
  }

  let accentCss = "#ffffff";
  let accentSecondaryCss = "#dfe2e8";
  let accentTextCss = "#1c1c1f";
  let accentGlowCss = "rgba(255, 255, 255, 0.35)";
  if (hues.accent !== null) {
    const [r, g, b] = hslToRgb(hues.accent, 0.9, 0.78);
    const [r2, g2, b2] = hslToRgb(hues.accent, 0.8, 0.64);
    const [tr, tg, tb] = hslToRgb(hues.accent, 0.6, 0.13);
    const [gr, gg, gb] = hslToRgb(hues.accent, 0.9, 0.7);
    accentCss = `rgb(${r}, ${g}, ${b})`;
    accentSecondaryCss = `rgba(${r2}, ${g2}, ${b2}, 0.45)`;
    accentTextCss = `rgb(${tr}, ${tg}, ${tb})`;
    accentGlowCss = `rgba(${gr}, ${gg}, ${gb}, 0.5)`;
  }

  return { tintCss, frostCss, accentCss, accentSecondaryCss, accentTextCss, accentGlowCss };
}
