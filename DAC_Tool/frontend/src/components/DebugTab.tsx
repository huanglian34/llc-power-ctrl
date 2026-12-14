import { useEffect, useRef, useState } from 'react';
import { Plus, Repeat, Save, Send, Terminal, Trash2 } from 'lucide-react';
import { api } from '../api';
import type { CustomSlot, RawLogEntry, Stats } from '../types';

interface Props {
  connected: boolean;
  slots: CustomSlot[];
  rawLogs: RawLogEntry[];
  stats: Stats;
  onSlotsChange: (slots: CustomSlot[]) => void;
  onClearRawLogs: () => void;
  notify: (msg: string, type?: 'ok' | 'err') => void;
}

const BASIC_CMDS: Array<{ label: string; run: () => Promise<unknown> }> = [
  { label: '0x01 查询遥测 + ADC', run: () => api.queryTelemetry() },
  { label: '0x06 查询原始 ADC', run: () => api.sysAction(4) },
  { label: '0x06 设备诊断信息', run: () => api.sysAction(3) },
  { label: '0x02 开启电源 (ON)', run: () => api.setPower(true) },
  { label: '0x02 关闭电源 (OFF)', run: () => api.setPower(false) },
  { label: '0x07 开启推送 (250ms)', run: () => api.setStream(250) },
  { label: '0x07 停止推送 (0ms)', run: () => api.setStream(0) },
  { label: '0x06 清除故障锁存', run: () => api.sysAction(1) },
  { label: '0x06 电流空载校零', run: () => api.sysAction(2) },
  { label: '0x05 风扇自动温控', run: () => api.setFan(false, 0) },
  { label: '0x05 风扇手动 50%', run: () => api.setFan(true, 50) },
];

export function DebugTab({
  connected,
  slots,
  rawLogs,
  stats,
  onSlotsChange,
  onClearRawLogs,
  notify,
}: Props) {
  const [localSlots, setLocalSlots] = useState<CustomSlot[]>(slots);
  const [sendMode, setSendMode] = useState<'FRAME' | 'HEX' | 'ASCII'>('FRAME');
  const [appendCrlf, setAppendCrlf] = useState(true);
  const [freeInput, setFreeInput] = useState('01');
  const [repeatEn, setRepeatEn] = useState(false);
  const [repeatMs, setRepeatMs] = useState(500);
  const [viewMode, setViewMode] = useState<'HEX' | 'ASCII' | 'BOTH'>('HEX');

  const rawEndRef = useRef<HTMLDivElement | null>(null);

  useEffect(() => {
    setLocalSlots(slots);
  }, [slots]);

  useEffect(() => {
    rawEndRef.current?.scrollIntoView({ behavior: 'auto' });
  }, [rawLogs.length]);

  useEffect(() => {
    if (!repeatEn) return;
    if (!connected) {
      setRepeatEn(false);
      return;
    }
    const ms = Math.max(50, Math.min(60000, Number(repeatMs) || 500));
    const timer = window.setInterval(() => {
      api.sendCustom(sendMode, freeInput, appendCrlf).catch(() => setRepeatEn(false));
    }, ms);
    return () => window.clearInterval(timer);
  }, [repeatEn, repeatMs, sendMode, freeInput, appendCrlf, connected]);

  const exec = async (fn: () => Promise<unknown>, okMsg?: string) => {
    try {
      await fn();
      if (okMsg) notify(okMsg, 'ok');
    } catch (e) {
      notify(e instanceof Error ? e.message : String(e), 'err');
    }
  };

  const updateSlot = (idx: number, patch: Partial<CustomSlot>) => {
    setLocalSlots((prev) => prev.map((s, i) => (i === idx ? { ...s, ...patch } : s)));
  };

  const saveSlots = () => {
    exec(async () => {
      const res = await api.saveCustomSlots(localSlots);
      onSlotsChange(res.slots);
    }, '自定义命令槽已保存到本地 config.json');
  };

  return (
    <div className="flex h-full min-h-0 flex-col gap-3.5">
      {/* Top 2 columns */}
      <div className="grid shrink-0 grid-cols-12 gap-3.5">
        <div className="col-span-12 rounded-[24px] bg-[var(--md-surface)] p-4 shadow-[0_1px_3px_rgba(0,0,0,0.06)] lg:col-span-5">
          <div className="mb-3 text-sm font-semibold text-[var(--md-text)]">
            基本协议命令 (v1.0)
          </div>
          <div className="grid grid-cols-2 gap-2">
            {BASIC_CMDS.map((item) => (
              <button
                key={item.label}
                onClick={() => exec(item.run)}
                className="rounded-full bg-[var(--md-surface-container)] px-3 py-1.5 text-left text-xs font-medium text-[var(--md-text)] transition hover:bg-[var(--md-primary-container)] hover:text-[var(--md-on-primary-container)] active:scale-[0.98]"
              >
                {item.label}
              </button>
            ))}
          </div>
        </div>

        <div className="col-span-12 flex flex-col rounded-[24px] bg-[var(--md-surface)] p-4 shadow-[0_1px_3px_rgba(0,0,0,0.06)] lg:col-span-7">
          <div className="mb-3 flex items-center justify-between">
            <span className="text-sm font-semibold text-[var(--md-text)]">自定义命令槽</span>
            <div className="flex items-center gap-1.5">
              <button
                onClick={() =>
                  setLocalSlots((prev) => [...prev, { name: '新命令', mode: 'FRAME', data: '01' }])
                }
                className="inline-flex items-center gap-1 rounded-full bg-[var(--md-surface-container)] px-3 py-1 text-xs font-medium hover:bg-[var(--md-surface-container-high)]"
              >
                <Plus className="h-3.5 w-3.5" />
                新增
              </button>
              <button
                onClick={saveSlots}
                className="inline-flex items-center gap-1 rounded-full bg-[var(--md-primary)] px-3.5 py-1 text-xs font-semibold text-[var(--md-on-primary)] hover:opacity-90"
              >
                <Save className="h-3.5 w-3.5" />
                保存
              </button>
            </div>
          </div>

          <div className="max-h-44 space-y-2 overflow-y-auto pr-1">
            {localSlots.map((slot, idx) => (
              <div key={idx} className="flex items-center gap-1.5">
                <input
                  value={slot.name}
                  onChange={(e) => updateSlot(idx, { name: e.target.value })}
                  className="h-8 w-28 rounded-full bg-[var(--md-surface-container)] px-3 text-xs outline-none focus:ring-2 focus:ring-[var(--md-primary)]"
                />
                <select
                  value={slot.mode}
                  onChange={(e) =>
                    updateSlot(idx, { mode: e.target.value as 'FRAME' | 'HEX' | 'ASCII' })
                  }
                  className="h-8 w-20 rounded-full bg-[var(--md-surface-container)] px-2 font-mono-num text-xs outline-none"
                >
                  <option value="FRAME" className="bg-[var(--md-surface)]">FRAME</option>
                  <option value="HEX" className="bg-[var(--md-surface)]">HEX</option>
                  <option value="ASCII" className="bg-[var(--md-surface)]">ASCII</option>
                </select>
                <input
                  value={slot.data}
                  onChange={(e) => updateSlot(idx, { data: e.target.value })}
                  className="h-8 min-w-0 flex-1 rounded-full bg-[var(--md-surface-container)] px-3 font-mono-num text-xs outline-none focus:ring-2 focus:ring-[var(--md-primary)]"
                />
                <button
                  onClick={() => exec(() => api.sendCustom(slot.mode, slot.data, appendCrlf))}
                  className="h-8 rounded-full bg-[var(--md-primary-container)] px-3 text-xs font-semibold text-[var(--md-on-primary-container)] transition hover:opacity-90"
                >
                  发送
                </button>
                <button
                  onClick={() => setLocalSlots((prev) => prev.filter((_, i) => i !== idx))}
                  className="rounded-full p-1.5 text-[var(--md-text-muted)] transition hover:bg-rose-500/15 hover:text-rose-500"
                >
                  <Trash2 className="h-3.5 w-3.5" />
                </button>
              </div>
            ))}
          </div>
        </div>
      </div>

      {/* Middle: Free-form Sender */}
      <div className="shrink-0 rounded-[24px] bg-[var(--md-surface)] p-4 shadow-[0_1px_3px_rgba(0,0,0,0.06)]">
        <div className="mb-2.5 flex flex-wrap items-center justify-between gap-2 text-xs">
          <div className="flex flex-wrap items-center gap-2">
            <span className="mr-1 text-sm font-semibold text-[var(--md-text)]">自由发送</span>
            <div className="inline-flex rounded-full bg-[var(--md-surface-container)] p-0.5">
              {(['FRAME', 'HEX', 'ASCII'] as const).map((m) => (
                <button
                  key={m}
                  onClick={() => setSendMode(m)}
                  className={`rounded-full px-3 py-1 text-xs font-medium transition ${
                    sendMode === m
                      ? 'bg-[var(--md-primary-container)] font-semibold text-[var(--md-on-primary-container)]'
                      : 'text-[var(--md-text-muted)] hover:text-[var(--md-text)]'
                  }`}
                >
                  {m === 'FRAME' ? '自动封帧' : m === 'HEX' ? '原始 Hex' : 'ASCII'}
                </button>
              ))}
            </div>

            <label className="ml-2 inline-flex cursor-pointer items-center gap-1.5 text-[var(--md-text-muted)]">
              <input
                type="checkbox"
                checked={appendCrlf}
                onChange={(e) => setAppendCrlf(e.target.checked)}
                className="accent-[var(--md-primary)]"
              />
              <span>追加 \r\n</span>
            </label>
          </div>

          <div className="flex items-center gap-2">
            <label className="inline-flex cursor-pointer items-center gap-1.5 font-medium">
              <input
                type="checkbox"
                checked={repeatEn}
                onChange={(e) => setRepeatEn(e.target.checked)}
                className="accent-[var(--md-primary)]"
              />
              <Repeat className={`h-3.5 w-3.5 ${repeatEn ? 'animate-spin text-[var(--md-primary)]' : ''}`} />
              <span>定时循环</span>
            </label>
            <input
              type="number"
              min={50}
              max={60000}
              value={repeatMs}
              onChange={(e) => setRepeatMs(Number(e.target.value))}
              className="h-7 w-16 rounded-full bg-[var(--md-surface-container)] px-2.5 text-right font-mono-num text-xs outline-none"
            />
            <span className="text-[var(--md-text-muted)]">ms</span>
          </div>
        </div>

        <div className="flex items-center gap-2">
          <input
            value={freeInput}
            onChange={(e) => setFreeInput(e.target.value)}
            onKeyDown={(e) =>
              e.key === 'Enter' && exec(() => api.sendCustom(sendMode, freeInput, appendCrlf))
            }
            placeholder="FRAME: 01 或 04 C0 12 FF FF  |  HEX: AA 55 00 01 C0 70"
            className="h-9 flex-1 rounded-full bg-[var(--md-surface-container)] px-4 font-mono-num text-xs outline-none focus:ring-2 focus:ring-[var(--md-primary)]"
          />
          <button
            onClick={() => exec(() => api.sendCustom(sendMode, freeInput, appendCrlf))}
            className="inline-flex h-9 items-center gap-1.5 rounded-full bg-[var(--md-primary)] px-5 text-xs font-semibold text-[var(--md-on-primary)] transition hover:opacity-90 active:scale-95"
          >
            <Send className="h-3.5 w-3.5" />
            发送
          </button>
        </div>
      </div>

      {/* Bottom: Raw TX/RX Monitor */}
      <div className="flex min-h-0 flex-1 flex-col rounded-[24px] bg-[var(--md-surface)] p-4 shadow-[0_1px_3px_rgba(0,0,0,0.06)]">
        <div className="mb-2.5 flex items-center justify-between gap-2">
          <div className="flex items-center gap-3">
            <span className="inline-flex items-center gap-1.5 text-sm font-semibold text-[var(--md-text)]">
              <Terminal className="h-4 w-4 text-[var(--md-primary)]" />
              原始收发监视器
            </span>
            <div className="inline-flex rounded-full bg-[var(--md-surface-container)] p-0.5 text-xs">
              {(['HEX', 'ASCII', 'BOTH'] as const).map((m) => (
                <button
                  key={m}
                  onClick={() => setViewMode(m)}
                  className={`rounded-full px-3 py-0.5 font-medium transition ${
                    viewMode === m
                      ? 'bg-[var(--md-primary-container)] font-semibold text-[var(--md-on-primary-container)]'
                      : 'text-[var(--md-text-muted)] hover:text-[var(--md-text)]'
                  }`}
                >
                  {m === 'BOTH' ? 'Hex + ASCII' : m}
                </button>
              ))}
            </div>
            <span className="rounded-full bg-[var(--md-surface-container)] px-2.5 py-0.5 font-mono-num text-[11px] text-[var(--md-text-muted)]">
              TX {stats.tx_bytes} B · RX {stats.rx_bytes} B
            </span>
          </div>

          <button
            onClick={onClearRawLogs}
            className="inline-flex items-center gap-1 rounded-full bg-[var(--md-surface-container)] px-3 py-1 text-xs font-medium text-[var(--md-text-muted)] hover:bg-[var(--md-surface-container-high)] hover:text-[var(--md-text)]"
          >
            <Trash2 className="h-3.5 w-3.5" />
            清空
          </button>
        </div>

        <div className="min-h-0 flex-1 overflow-y-auto rounded-[16px] bg-[var(--md-surface-container)] p-3 font-mono-num text-xs leading-relaxed">
          {rawLogs.length === 0 ? (
            <div className="text-[var(--md-text-muted)]">等待原始收发数据...</div>
          ) : (
            rawLogs.map((item, idx) => {
              const body =
                viewMode === 'HEX'
                  ? item.hex
                  : viewMode === 'ASCII'
                    ? item.ascii
                    : `${item.hex}   |   ${item.ascii}`;
              return (
                <div key={idx} className="whitespace-pre-wrap break-all">
                  <span className="text-[var(--md-text-muted)]">[{item.ts}] </span>
                  <span
                    className={
                      item.dir === 'TX'
                        ? 'text-blue-700 dark:text-sky-400'
                        : 'text-emerald-700 dark:text-emerald-400'
                    }
                  >
                    {item.dir} ({String(item.len).padStart(2, ' ')}B): {body}
                  </span>
                </div>
              );
            })
          )}
          <div ref={rawEndRef} />
        </div>
      </div>
    </div>
  );
}
