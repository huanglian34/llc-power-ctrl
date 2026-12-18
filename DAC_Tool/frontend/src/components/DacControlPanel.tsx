import { memo, useCallback, useEffect, useRef, useState } from 'react';
import { Minus, Plus, RefreshCw, Wrench } from 'lucide-react';
import { api } from '../api';

interface DacControlPanelProps {
  actualCv: number | null;
  actualCc: number | null;
  dark: boolean;
  notify: (msg: string, type?: 'ok' | 'err') => void;
  onOpenCalib: () => void;
}

interface ChannelProps {
  channel: 'cv' | 'cc';
  label: string;
  actual: number | null;
  accentColor: string;
  textColorClass: string;
  autoApplyOnRelease: boolean;
  syncToken: number;
  notify: (msg: string, type?: 'ok' | 'err') => void;
}

const MIN_V = 0.0;
const MAX_V = 2.5;

function clampDac(v: number): number {
  return Math.max(MIN_V, Math.min(MAX_V, Math.round(v * 10000) / 10000));
}

function trackBg(value: number, color: string): string {
  const pct = Math.max(0, Math.min(100, (value / MAX_V) * 100));
  return `linear-gradient(to right, ${color} 0%, ${color} ${pct}%, var(--md-surface-container-high) ${pct}%, var(--md-surface-container-high) 100%)`;
}

const DacChannelRow = memo(function DacChannelRow({
  channel,
  label,
  actual,
  accentColor,
  textColorClass,
  autoApplyOnRelease,
  syncToken,
  notify,
}: ChannelProps) {
  const initialVal = actual ?? (channel === 'cv' ? 2.5 : 0.0);
  const [draftNum, setDraftNum] = useState<number>(initialVal);
  const [draftStr, setDraftStr] = useState<string>(initialVal.toFixed(4));
  const [busy, setBusy] = useState<boolean>(false);

  const draggingRef = useRef(false);
  const lastActualRef = useRef<number | null>(actual);

  useEffect(() => {
    if (actual !== null && actual !== lastActualRef.current) {
      lastActualRef.current = actual;
      if (!draggingRef.current) {
        setDraftNum(actual);
        setDraftStr(actual.toFixed(4));
      }
    }
  }, [actual]);

  useEffect(() => {
    if (syncToken > 0 && actual !== null) {
      setDraftNum(actual);
      setDraftStr(actual.toFixed(4));
    }
  }, [syncToken, actual]);

  const sendValue = useCallback(
    async (val: number) => {
      const clamped = clampDac(val);
      setDraftNum(clamped);
      setDraftStr(clamped.toFixed(4));
      setBusy(true);
      try {
        if (channel === 'cv') {
          await api.setDac(clamped, undefined);
        } else {
          await api.setDac(undefined, clamped);
        }
        notify(`已下发 ${label} = ${clamped.toFixed(4)} V`, 'ok');
      } catch (e) {
        notify(e instanceof Error ? e.message : String(e), 'err');
      } finally {
        setBusy(false);
      }
    },
    [channel, label, notify]
  );

  const handleSubmit = (e: React.FormEvent) => {
    e.preventDefault();
    const parsed = parseFloat(draftStr);
    if (Number.isNaN(parsed)) {
      notify(`请输入合法的 ${label} 电压 (0 ~ 2.5V)`, 'err');
      return;
    }
    void sendValue(parsed);
  };

  const step = (delta: number) => {
    const base = parseFloat(draftStr);
    const next = clampDac((Number.isNaN(base) ? draftNum : base) + delta);
    setDraftNum(next);
    setDraftStr(next.toFixed(4));
    if (autoApplyOnRelease) {
      void sendValue(next);
    }
  };

  const isDirty = actual !== null && Math.abs(actual - draftNum) >= 0.0005;

  return (
    <div className="rounded-[16px] bg-[var(--md-surface-container)]/55 p-2.5">
      <div className="mb-1.5 flex items-center justify-between text-xs leading-tight">
        <div className="flex items-center gap-1.5">
          <span className="font-semibold text-[var(--md-text)]">{label}</span>
          <span className="font-mono-num text-[11px] text-[var(--md-text-muted)]">
            实际 {actual !== null ? `${actual.toFixed(4)}V` : '-.----V'}
          </span>
        </div>
        <span className={`font-mono-num font-bold ${textColorClass}`}>
          {draftNum.toFixed(4)} V
          {isDirty && (
            <span className="ml-1 text-[10px] font-medium text-amber-600 dark:text-amber-400">
              (未下发)
            </span>
          )}
        </span>
      </div>

      <div className="mb-2 py-0.5">
        <input
          type="range"
          min={MIN_V}
          max={MAX_V}
          step={0.005}
          value={draftNum}
          onPointerDown={() => {
            draggingRef.current = true;
          }}
          onPointerUp={(e) => {
            draggingRef.current = false;
            if (autoApplyOnRelease) {
              const v = parseFloat((e.target as HTMLInputElement).value);
              if (!Number.isNaN(v)) void sendValue(v);
            }
          }}
          onPointerCancel={() => {
            draggingRef.current = false;
          }}
          onChange={(e) => {
            const v = parseFloat(e.target.value);
            if (!Number.isNaN(v)) {
              setDraftNum(v);
              setDraftStr(v.toFixed(4));
            }
          }}
          className="m3-slider w-full"
          style={
            {
              '--slider-color': accentColor,
              background: trackBg(draftNum, accentColor),
            } as React.CSSProperties
          }
        />
      </div>

      <form onSubmit={handleSubmit} className="flex items-center gap-1.5">
        <button
          type="button"
          onClick={() => step(-0.01)}
          title="-0.01V"
          className="flex h-8 w-8 shrink-0 cursor-pointer items-center justify-center rounded-full bg-[var(--md-surface)] text-[var(--md-text)] shadow-xs transition hover:bg-[var(--md-surface-container-high)]"
        >
          <Minus className="h-3.5 w-3.5" />
        </button>

        <input
          type="text"
          inputMode="decimal"
          value={draftStr}
          onChange={(e) => {
            const s = e.target.value;
            setDraftStr(s);
            const v = parseFloat(s);
            if (!Number.isNaN(v)) setDraftNum(clampDac(v));
          }}
          className="h-8 min-w-0 flex-1 rounded-full bg-[var(--md-surface)] px-3 text-right font-mono-num text-xs font-semibold text-[var(--md-text)] outline-none focus:ring-2 focus:ring-[var(--md-primary)]"
        />

        <button
          type="button"
          onClick={() => step(0.01)}
          title="+0.01V"
          className="flex h-8 w-8 shrink-0 cursor-pointer items-center justify-center rounded-full bg-[var(--md-surface)] text-[var(--md-text)] shadow-xs transition hover:bg-[var(--md-surface-container-high)]"
        >
          <Plus className="h-3.5 w-3.5" />
        </button>

        <button
          type="submit"
          disabled={busy}
          className="h-8 shrink-0 cursor-pointer rounded-full bg-[var(--md-primary)] px-3.5 text-xs font-semibold text-[var(--md-on-primary)] transition hover:opacity-90 disabled:opacity-60"
        >
          {busy ? '发送中' : channel === 'cv' ? '设 CV' : '设 CC'}
        </button>
      </form>
    </div>
  );
});

export const DacControlPanel = memo(function DacControlPanel({
  actualCv,
  actualCc,
  dark,
  notify,
  onOpenCalib,
}: DacControlPanelProps) {
  const [autoApply, setAutoApply] = useState(false);
  const [syncToken, setSyncToken] = useState(0);

  const vColor = dark ? '#34D399' : '#0F9D58';
  const iColor = dark ? '#60A5FA' : '#1A73E8';

  return (
    <div className="space-y-2.5 pt-0.5">
      <div className="flex items-center justify-between gap-1.5 px-0.5 text-[11px]">
        <label className="inline-flex cursor-pointer items-center gap-1 text-[var(--md-text-muted)] select-none">
          <input
            type="checkbox"
            checked={autoApply}
            onChange={(e) => setAutoApply(e.target.checked)}
            className="h-3.5 w-3.5 accent-[var(--md-primary)]"
          />
          松手自动下发
        </label>
        <div className="flex items-center gap-1">
          <button
            type="button"
            onClick={onOpenCalib}
            className="inline-flex cursor-pointer items-center gap-1 rounded-full bg-[var(--md-primary-container)] px-2.5 py-0.5 font-semibold text-[var(--md-on-primary-container)] transition hover:opacity-90"
          >
            <Wrench className="h-3 w-3" />
            校准工作台
          </button>
          <button
            type="button"
            onClick={() => setSyncToken((t) => t + 1)}
            className="inline-flex cursor-pointer items-center gap-1 rounded-full bg-[var(--md-surface-container)] px-2 py-0.5 font-medium text-[var(--md-text-muted)] transition hover:bg-[var(--md-surface-container-high)] hover:text-[var(--md-text)]"
            title="同步下位机当前 DAC 设定值"
          >
            <RefreshCw className="h-3 w-3" />
            同步
          </button>
        </div>
      </div>

      <DacChannelRow
        channel="cv"
        label="DAC_CV"
        actual={actualCv}
        accentColor={vColor}
        textColorClass="text-emerald-700 dark:text-emerald-400"
        autoApplyOnRelease={autoApply}
        syncToken={syncToken}
        notify={notify}
      />

      <DacChannelRow
        channel="cc"
        label="DAC_CC"
        actual={actualCc}
        accentColor={iColor}
        textColorClass="text-blue-700 dark:text-blue-400"
        autoApplyOnRelease={autoApply}
        syncToken={syncToken}
        notify={notify}
      />
    </div>
  );
});
