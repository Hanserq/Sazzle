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

export type SidePanelMode =
  | { kind: "none" }
  | { kind: "workshop" }
  | { kind: "photo"; path: string; toDownloads: boolean }
  | { kind: "pdf"; path: string; toDownloads: boolean }
  | { kind: "summary"; path: string };
