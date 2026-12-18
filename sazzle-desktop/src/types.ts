export interface ThemeHues {
  tint: number | null;
  accent: number | null;
}

export interface LookSettings {
  themeId: string;
  custom: ThemeHues;
  frost: number;
  darkness: number;
}

export interface DragShortcut {
  modifiers: string[];
  key: string | null;
}

export interface StoredSettings {
  resizeId: string;
  qualityId: string;
  keepOnTop: boolean;
  showInDock: boolean;
  keepOrbVisible: boolean;
  summonOnDrag: boolean;
  dragShortcut: DragShortcut;
  requireControlDrag: boolean;
  hoverHaptics: boolean;
  conversionSounds: boolean;
  autoCheckUpdates: boolean;
  autoInstallUpdates: boolean;
  globalHotkey: string;
  aiEndpoint: string;
  aiModel: string;
  look: LookSettings;
}

export type RingId =
  | "category"
  | "batch"
  | "custom"
  | "photo"
  | "photo-formats"
  | "photo-pro"
  | "photo-tools"
  | "photo-compress"
  | "photo-upscale"
  | "photo-transform"
  | "office"
  | "office-docs"
  | "office-data"
  | "office-pdf"
  | "video"
  | "video-tools"
  | "video-upscale"
  | "music"
  | "music-more"
  | "music-transcribe"
  | "video-transcribe"
  | "files"
  | "files-more"
  | "files-fonts"
  | "size";

export interface RingItem {
  id: string;
  label: string;
  sub?: string;
  disabled?: boolean;
  nav?: RingId;
  preset?: boolean;
}

export interface Ring {
  id: RingId;
  items: RingItem[];
  start: number;
  sector: number;
}

export interface WorkspaceConfig {
  id: string;
  name: string;
  mode: "rooms" | "direct";
  customSlots: string[];
  roomSlots: Record<string, string[]>;
  builtin: boolean;
}

export interface WorkspacesState {
  activeId: string;
  workspaces: WorkspaceConfig[];
}

export interface HistoryEntry {
  id: string;
  paths: string[];
  target: string;
  timestamp: number;
}

export interface CompressEstimate {
  id: string;
  before: number;
  after: number | null;
  note: string;
  approximate: boolean;
}

export interface CoreStatus {
  title: string;
  hint: string;
  tone: "idle" | "busy" | "ok" | "warn" | "error";
  progress?: number;
  outputs: string[];
}

export interface ModuleStatus {
  id: string;
  name: string;
  subtitle: string;
  estimatedMb: number;
  installed: boolean;
  systemFound: boolean;
  binaryPath: string | null;
  bytesOnDisk: number;
  supportsFallback: boolean;
  fallbackNote: string | null;
  platformSupported: boolean;
}

export interface SummaryFact {
  label: string;
  value: string;
}

export interface SummaryContent {
  docType: string;
  title: string;
  tldr: string;
  points: string[];
  facts: SummaryFact[];
  actions: string[];
  keywords: string[];
  questions: string[];
}

export interface SummaryResponse {
  name: string;
  kind: string;
  pages: number | null;
  rawText: string;
  peekSentences: string[];
  engineUsed: string;
  summary: SummaryContent;
}

export interface BootstrapPayload {
  version: string;
  os: string;
  arch: string;
  settings: StoredSettings;
  workspaces: WorkspacesState;
  history: HistoryEntry[];
  modules: ModuleStatus[];
  downloadsDir: string;
}

export interface BatchResult {
  outputs: string[];
  errors: string[];
  pages: number;
  bytesBefore: number;
  bytesAfter: number;
  note: string | null;
}

export interface ConversionProgressEvent {
  jobId: string;
  done: number;
  total: number;
  unit: string;
  note: string | null;
}

export interface PhotoCrop {
  x: number;
  y: number;
  width: number;
  height: number;
}

export interface ToneCurveAdjust {
  blacks: number;
  shadows: number;
  midtones: number;
  highlights: number;
  whites: number;
}

export interface HslAdjust {
  hue: number[];
  saturation: number[];
  luminance: number[];
}

export interface SelectivePoint {
  x: number;
  y: number;
  radius: number;
  brightness: number;
  contrast: number;
  saturation: number;
  structure: number;
}

export interface HealSpot {
  x: number;
  y: number;
  sourceX: number;
  sourceY: number;
  radius: number;
}

export interface PhotoAdjust {
  brightness: number;
  contrast: number;
  saturation: number;
  warmth: number;
  exposure: number;
  highlights: number;
  shadows: number;
  whites: number;
  blacks: number;
  vibrance: number;
  tint: number;
  texture: number;
  clarity: number;
  ambiance: number;
  dehaze: number;
  fade: number;
  sharpness: number;
  noiseReduction: number;
  vignette: number;
  vignetteMidpoint: number;
  grain: number;
  shadowHue: number;
  shadowSat: number;
  highlightHue: number;
  highlightSat: number;
  colorBalance: number;
  curve: ToneCurveAdjust;
  hsl: HslAdjust;
}

export interface PhotoEditsPayload {
  path: string;
  toDownloads: boolean;
  rotation: number;
  flipH: boolean;
  flipV: boolean;
  crop: PhotoCrop | null;
  straighten: number;
  perspectiveV: number;
  perspectiveH: number;
  scale: number;
  quality: number;
  cutout: boolean;
  format: string | null;
  adjust: PhotoAdjust;
  selectivePoints: SelectivePoint[];
  healSpots: HealSpot[];
}

export interface UpdateInfo {
  currentVersion: string;
  latestVersion: string;
  updateAvailable: boolean;
  releaseUrl: string;
  downloadUrl: string | null;
  assetName: string | null;
  notes: string;
}

export type SidePanelMode =
  | { kind: "none" }
  | { kind: "workshop" }
  | { kind: "photo"; path: string; toDownloads: boolean }
  | { kind: "pdf"; paths: string[]; toDownloads: boolean }
  | { kind: "summary"; path: string };
