import type * as React from 'react';

/** UI icon names in Kovan.icons, plus purpose keys. */
export type IconName =
  | 'search' | 'plus' | 'close' | 'chevron-right' | 'chevron-down' | 'folder' | 'folder-plus'
  | 'split-vertical' | 'split-horizontal' | 'sidebar' | 'inspector' | 'more' | 'send' | 'model'
  | 'account' | 'key' | 'shield-alert' | 'bell' | 'check' | 'copy' | 'filter' | 'settings'
  | 'git-branch' | 'clock' | 'play' | 'stop' | 'restart' | 'external' | 'hive' | Purpose;
export type Purpose = 'code' | 'review' | 'test' | 'debug' | 'docs' | 'deploy' | 'refactor' | 'research' | 'shell';
export type Status = 'running' | 'waiting' | 'input' | 'done' | 'failed' | 'idle';
export type AccountColor = 'teal' | 'pink' | 'violet' | 'lime' | 'sky' | 'apricot' | 'sand' | 'sage';
export interface AccountRef { letter: string; color: AccountColor; name?: string }

export interface ButtonProps extends React.ButtonHTMLAttributes<HTMLButtonElement> {
  variant?: 'primary' | 'secondary' | 'ghost';
  size?: 'sm' | 'md';
  icon?: IconName;
  kbd?: string;
}
export declare function Button(props: ButtonProps): React.ReactElement;

export interface IconButtonProps extends React.ButtonHTMLAttributes<HTMLButtonElement> {
  icon: IconName;
  /** Required accessible name and tooltip. */
  label: string;
  variant?: 'ghost' | 'secondary' | 'primary';
  size?: 'sm' | 'md';
}
export declare function IconButton(props: IconButtonProps): React.ReactElement;

export interface KbdProps { children?: React.ReactNode; className?: string }
export declare function Kbd(props: KbdProps): React.ReactElement;

export interface IconProps { name: IconName; size?: number; strokeWidth?: number; label?: string; color?: string; className?: string }
export declare function Icon(props: IconProps): React.ReactElement;

export interface AccountBadgeProps { letter: string; color?: AccountColor; name?: string; size?: 14 | 16 | 18 | 28; decorative?: boolean; className?: string }
export declare function AccountBadge(props: AccountBadgeProps): React.ReactElement;

export interface StatusDotProps { status: Status; size?: number; label?: string; className?: string }
export declare function StatusDot(props: StatusDotProps): React.ReactElement;

export interface StatusPillProps { status: Status; label?: string; className?: string }
export declare function StatusPill(props: StatusPillProps): React.ReactElement;

export interface PurposeIconProps { purpose: Purpose; size?: 'sm' | 'md' | 'lg'; selected?: boolean; decorative?: boolean; className?: string }
export declare function PurposeIcon(props: PurposeIconProps): React.ReactElement;

export interface FilterChipProps extends React.ButtonHTMLAttributes<HTMLButtonElement> { label: string; account?: AccountRef; pressed?: boolean }
export declare function FilterChip(props: FilterChipProps): React.ReactElement;

export interface GroupHeaderProps { name: string; count?: number; open?: boolean; running?: boolean; waiting?: boolean; onToggle?: () => void; className?: string }
export declare function GroupHeader(props: GroupHeaderProps): React.ReactElement;

export interface SessionRowProps extends Omit<React.ButtonHTMLAttributes<HTMLButtonElement>, 'title'> {
  title: string; model: string; account?: AccountRef; purpose: Purpose; status?: Status; shortcut?: string; active?: boolean;
}
export declare function SessionRow(props: SessionRowProps): React.ReactElement;

export interface TabProps extends Omit<React.ButtonHTMLAttributes<HTMLButtonElement>, 'title'> { title: string; purpose?: Purpose; account?: AccountRef; active?: boolean }
export declare function Tab(props: TabProps): React.ReactElement;

export interface PickerButtonProps extends React.ButtonHTMLAttributes<HTMLButtonElement> { label: string; detail?: string; icon?: IconName; account?: AccountRef }
export declare function PickerButton(props: PickerButtonProps): React.ReactElement;

export interface SearchFieldProps extends Omit<React.InputHTMLAttributes<HTMLInputElement>, 'size'> { scope?: string; kbd?: string; label?: string; size?: 'md' | 'lg' }
export declare function SearchField(props: SearchFieldProps): React.ReactElement;

export interface PaletteItemProps extends Omit<React.ButtonHTMLAttributes<HTMLButtonElement>, 'title'> {
  title: string; subtitle?: string; purpose?: Purpose; icon?: IconName; account?: AccountRef; meta?: string; shortcut?: string; selected?: boolean;
}
export declare function PaletteItem(props: PaletteItemProps): React.ReactElement;

export interface SectionHeaderProps { title: string; meta?: React.ReactNode; as?: 'h2' | 'h3' | 'h4'; className?: string }
export declare function SectionHeader(props: SectionHeaderProps): React.ReactElement;

export interface TerminalLineProps { kind?: 'prompt' | 'agent' | 'tool' | 'add' | 'del' | 'cmd' | 'out'; tag?: string; accent?: AccountColor; children?: React.ReactNode; className?: string }
export declare function TerminalLine(props: TerminalLineProps): React.ReactElement;

export interface ApprovalCardProps {
  tool?: string; command: string; description?: string;
  onAllow?: () => void; onAllowSession?: () => void; onDeny?: () => void;
  allowLabel?: string; sessionLabel?: string; denyLabel?: string; className?: string;
}
export declare function ApprovalCard(props: ApprovalCardProps): React.ReactElement;

export interface ComposerProps extends React.InputHTMLAttributes<HTMLInputElement> { model?: string; account?: AccountRef; onSend?: () => void; hints?: string[] }
export declare function Composer(props: ComposerProps): React.ReactElement;

export interface MeterProps { value: number; label?: string; valueLabel?: string; color?: AccountColor; warnAt?: number; note?: string; className?: string }
export declare function Meter(props: MeterProps): React.ReactElement;

export interface PurposePickerProps { value?: Purpose; onChange?: (purpose: Purpose) => void; className?: string }
export declare function PurposePicker(props: PurposePickerProps): React.ReactElement;

declare global {
  interface Window {
    Kovan: {
      Button: typeof Button; IconButton: typeof IconButton; Kbd: typeof Kbd; Icon: typeof Icon;
      AccountBadge: typeof AccountBadge; StatusDot: typeof StatusDot; StatusPill: typeof StatusPill; PurposeIcon: typeof PurposeIcon;
      FilterChip: typeof FilterChip; GroupHeader: typeof GroupHeader; SessionRow: typeof SessionRow; Tab: typeof Tab;
      PickerButton: typeof PickerButton; SearchField: typeof SearchField; PaletteItem: typeof PaletteItem; SectionHeader: typeof SectionHeader;
      TerminalLine: typeof TerminalLine; ApprovalCard: typeof ApprovalCard; Composer: typeof Composer;
      Meter: typeof Meter; PurposePicker: typeof PurposePicker;
      icons: string[]; purposes: Record<Purpose, { label: string; icon: string }>; statuses: Record<Status, { label: string; shape: string }>;
    };
  }
}
