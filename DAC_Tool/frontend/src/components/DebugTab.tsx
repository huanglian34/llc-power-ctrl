import { useEffect, useMemo, useRef, useState } from 'react';
import {
  Check,
  Copy,
  Pause,
  Play,
  Plus,
  Repeat,
  Save,
  Send,
  Terminal,
  Trash2,
} from 'lucide-react';
import { api } from '../api';
import type { CustomSlot, LogEntry, RawLogEntry, Stats } from '../types';

interface Props {
  connected: boolean;
  slots: CustomSlot[];
  rawLogs: RawLogEntry[];
  logs: LogEntry[];
  stats: Stats;
  onSlotsChange: (slots: CustomSlot[]) => void;
  onClearRawLogs: () => void;
  onClearLogs: () => void;
  notify: (msg: string, type?: 'ok' | 'err') => void;
}

function crc16Modbus(bytes: number[]): number {
  let crc = 0xffff;
  for (const b of bytes) {
    crc ^= b & 0xff;
    for (let i = 0; i < 8; i++) {
      if ((crc & 1) !== 0) {
        crc = (crc >> 1) ^ 0xa001;
      } else {
        crc >>= 1;
      }
    }
  }
  return crc & 0xffff;
}

function parseHexBytes(text: string): number[] | null {
  const clean = text.replace(/,/g, ' ').trim();
  if (!clean) return [];
  const tokens = clean.split(/\s+/);
  const out: number[] = [];
  for (const tok of tokens) {
    if (!/^[0-9a-fA-F]+$/.test(tok) || tok.length % 2 !== 0) return null;
    for (let i = 0; i < tok.length; i += 2) {
      out.push(parseInt(tok.slice(i, i + 2), 16));
    }
  }
  return out;
}

function toHex(bytes: number[]): string {
  return bytes.map((b) => b.toString(16).padStart(2, '0').toUpperCase()).join(' ');
}

interface QuickGroup {
  title: string;
  items: Array<{
    label: string;
    tone?: 'default' | 'green' | 'red' | 'primary';
    run: () => Promise<unknown>;
  }>;
}

const QUICK_GROUPS: QuickGroup[] = [
  {
    title: '电源与保护',
    items: [
      { label: '开启 ON', tone: 'green', run: () => api.setPower(true) },
      { label: '关闭 OFF', tone: 'red', run: () => api.setPower(false) },
      { label: '清故障', run: () => api.sysAction(1) },
      { label: '电流校零', run: () => api.sysAction(2) },
    ],
  },
  {
    title: '查询与推送',
    items: [
      { label: '查遥测', tone: 'primary', run: () => api.queryTelemetry() },
      { label: '读 ADC', run: () => api.sysAction(4) },
      { label: '设备信息', run: () => api.sysAction(3) },
      { label: '推 250ms', run: () => api.setStream(250) },
      { label: '停推 0ms', run: () => api.setStream(0) },
    ],
  },
  {
    title: '风扇与存储',
    items: [
      { label: '风扇自动', run: () => api.setFan(false, 0) },
      { label: '风扇 50%', run: () => api.setFan(true, 50) },
      { label: '校准存 Flash', run: () => api.sysAction(5) },
    ],
  },
];

export function DebugTab({
  connected,
  slots,
  rawLogs,
  logs,
  stats,
  onSlotsChange,
  onClearRawLogs,
  onClearLogs,
  notify,
}: Props) {
  const [localSlots, setLocalSlots] = useState<CustomSlot[]>(slots);
  const [sendMode, setSendMode] = useState<'FRAME' | 'HEX' | 'ASCII'>('FRAME');
  const [appendCrlf, setAppendCrlf] = useState(true);
  const [freeInput, setFreeInput] = useState('01');
  const [repeatEn, setRepeatEn] = useState(false);
  const [repeatMs, setRepeatMs] = useState(500);

  // Monitor state
  const [monitorTab, setMonitorTab] = useState<'raw' | 'event'>('raw');
  const [viewMode, setViewMode] = useState<'HEX' | 'ASCII' | 'BOTH'>('HEX');
  const [dirFilter, setDirFilter] = useState<'ALL' | 'TX' | 'RX'>('ALL');
  const [paused, setPaused] = useState(false);
  const [copied, setCopied] = useState(false);

  // Send history (Up/Down arrow)
  const [history, setHistory] = useState<string[]>([]);
  const [histIdx, setHistIdx] = useState(-1);

  const monitorBoxRef = useRef<HTMLDivElement | null>(null);

  useEffect(() => {
    setLocalSlots(slots);
  }, [slots]);

  const filteredRawLogs = useMemo(() => {
    if (dirFilter === 'ALL') return rawLogs;
    return rawLogs.filter((item) => item.dir === dirFilter);
  }, [rawLogs, dirFilter]);

  useEffect(() => {
    if (!paused && monitorBoxRef.current) {
      monitorBoxRef.current.scrollTop = monitorBoxRef.current.scrollHeight;
    }
  }, [filteredRawLogs.length, logs.length, monitorTab, paused]);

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

  // Live packet preview (with auto CRC16 calculation in FRAME mode)
  const preview = useMemo(() => {
    const text = freeInput.trim();
    if (!text) return { ok: false, info: '输入要发送的内容...', hex: '', len: 0 };

    if (sendMode === 'ASCII') {
      const bytes = Array.from(new TextEncoder().encode(text + (appendCrlf ? '\r\n' : '')));
      return {
        ok: true,
        info: `ASCII (${bytes.length} B)`,
        hex: toHex(bytes),
        len: bytes.length,
      };
    }

    const parsed = parseHexBytes(text);
    if (parsed === null || parsed.length === 0) {
      return { ok: false, info: '十六进制格式有误（需偶数位 0-9 / A-F，空格分隔）', hex: '', len: 0 };
    }

    if (sendMode === 'HEX') {
      return {
        ok: true,
        info: `原始 Hex (${parsed.length} B)`,
        hex: toHex(parsed),
        len: parsed.length,
      };
    }

    // FRAME mode: CMD + PAYLOAD (max 14B) -> AA 55 LEN CMD PAYLOAD CRC_L CRC_H
    const payloadLen = parsed.length - 1;
    if (payloadLen > 14) {
      return {
        ok: false,
        info: `Payload 超出 14 字节上限（当前 ${payloadLen} B，全帧将超 20 B）`,
        hex: '',
        len: 0,
      };
    }
    const body = [payloadLen, ...parsed];
    const crc = crc16Modbus(body);
    const frame = [0xaa, 0x55, ...body, crc & 0xff, (crc >> 8) & 0xff];
    return {
      ok: true,
      info: `完整帧 (${frame.length}/20 B · CRC=0x${crc.toString(16).padStart(4, '0').toUpperCase()})`,
      hex: toHex(frame),
      len: frame.length,
    };
  }, [freeInput, sendMode, appendCrlf]);

  const exec = async (fn: () => Promise<unknown>, okMsg?: string) => {
    try {
      await fn();
      if (okMsg) notify(okMsg, 'ok');
    } catch (e) {
      notify(e instanceof Error ? e.message : String(e), 'err');
    }
  };

  const sendFree = () => {
    const trimmed = freeInput.trim();
    if (!trimmed) return notify('发送内容不能为空', 'err');
    setHistory((prev) => (prev[0] === trimmed ? prev : [trimmed, ...prev].slice(0, 30)));
    setHistIdx(-1);
    void exec(() => api.sendCustom(sendMode, freeInput, appendCrlf));
  };

  const updateSlot = (idx: number, patch: Partial<CustomSlot>) => {
    setLocalSlots((prev) => prev.map((s, i) => (i === idx ? { ...s, ...patch } : s)));
  };

  const saveSlots = () => {
    void exec(async () => {
      const res = await api.saveCustomSlots(localSlots);
      onSlotsChange(res.slots);
    }, '自定义命令槽已保存到本地 config.json');
  };

  const copyLogs = async () => {
    const text =
      monitorTab === 'raw'
        ? filteredRawLogs
            .map((item) => `[${item.ts}] ${item.dir}(${item.len}B): ${viewMode === 'ASCII' ? item.ascii : item.hex}`)
            .join('\n')
        : logs.map((item) => `[${item.ts}] ${item.msg}`).join('\n');
    if (!text) return notify('当前没有可复制的日志', 'err');
    try {
      await navigator.clipboard.writeText(text);
      setCopied(true);
      notify('日志已复制到剪贴板', 'ok');
      window.setTimeout(() => setCopied(false), 1500);
    } catch {
      notify('复制失败', 'err');
    }
  };

  return (
    <div className="grid h-full min-h-0 grid-cols-12 gap-3.5">
      {/* ================= LEFT STAGE (7 cols): Live Monitor + Smart Frame Composer ================= */}
      <div className="col-span-12 flex min-h-0 flex-col gap-3.5 lg:col-span-7">
        {/* 1. Raw TX/RX & Event Monitor */}
        <div className="flex min-h-0 flex-1 flex-col rounded-[24px] bg-[var(--md-surface)] p-4 shadow-[0_1px_3px_rgba(0,0,0,0.06)]">
          <div className="mb-2.5 flex flex-wrap items-center justify-between gap-2">
            <div className="flex flex-wrap items-center gap-2">
              <span className="inline-flex items-center gap-1.5 text-sm font-bold text-[var(--md-text)]">
                <Terminal className="h-4 w-4 text-[var(--md-primary)]" />
                协议监视器
              </span>

              <div className="inline-flex rounded-full bg-[var(--md-surface-container)] p-0.5 text-xs">
                {(
                  [
                    ['raw', '原始收发'],
                    ['event', '系统事件 / ACK'],
                  ] as const
                ).map(([k, label]) => (
                  <button
                    key={k}
                    type="button"
                    onClick={() => setMonitorTab(k)}
                    className={`cursor-pointer rounded-full px-3 py-0.5 font-medium transition ${
                      monitorTab === k
                        ? 'bg-[var(--md-primary-container)] font-semibold text-[var(--md-on-primary-container)]'
                        : 'text-[var(--md-text-muted)] hover:text-[var(--md-text)]'
                    }`}
                  >
                    {label}
                  </button>
                ))}
              </div>

              {monitorTab === 'raw' && (
                <>
                  <div className="inline-flex rounded-full bg-[var(--md-surface-container)] p-0.5 text-xs">
                    {(['ALL', 'TX', 'RX'] as const).map((d) => (
                      <button
                        key={d}
                        type="button"
                        onClick={() => setDirFilter(d)}
                        className={`cursor-pointer rounded-full px-2.5 py-0.5 font-medium transition ${
                          dirFilter === d
                            ? 'bg-[var(--md-surface)] font-semibold text-[var(--md-text)] shadow-xs'
                            : 'text-[var(--md-text-muted)] hover:text-[var(--md-text)]'
                        }`}
                      >
                        {d === 'ALL' ? '全部' : `仅 ${d}`}
                      </button>
                    ))}
                  </div>

                  <div className="inline-flex rounded-full bg-[var(--md-surface-container)] p-0.5 text-xs">
                    {(['HEX', 'ASCII', 'BOTH'] as const).map((m) => (
                      <button
                        key={m}
                        type="button"
                        onClick={() => setViewMode(m)}
                        className={`cursor-pointer rounded-full px-2.5 py-0.5 font-medium transition ${
                          viewMode === m
                            ? 'bg-[var(--md-surface)] font-semibold text-[var(--md-text)] shadow-xs'
                            : 'text-[var(--md-text-muted)] hover:text-[var(--md-text)]'
                        }`}
                      >
                        {m === 'BOTH' ? 'Hex+Asc' : m}
                      </button>
                    ))}
                  </div>
                </>
              )}
            </div>

            <div className="flex items-center gap-1.5">
              <span className="rounded-full bg-[var(--md-surface-container)] px-2.5 py-1 font-mono-num text-[11px] text-[var(--md-text-muted)]">
                TX {stats.tx_count}({stats.tx_bytes}B) · RX {stats.rx_count}({stats.rx_bytes}B) · CRC错{' '}
                {stats.crc_errors}
              </span>
              <button
                type="button"
                onClick={() => setPaused((p) => !p)}
                className={`inline-flex cursor-pointer items-center gap-1 rounded-full px-2.5 py-1 text-xs font-medium transition ${
                  paused
                    ? 'bg-amber-500/20 text-amber-700 dark:text-amber-300'
                    : 'bg-[var(--md-surface-container)] text-[var(--md-text)] hover:bg-[var(--md-surface-container-high)]'
                }`}
              >
                {paused ? <Play className="h-3 w-3" /> : <Pause className="h-3 w-3" />}
                {paused ? '继续' : '暂停'}
              </button>
              <button
                type="button"
                onClick={() => void copyLogs()}
                className="inline-flex cursor-pointer items-center gap-1 rounded-full bg-[var(--md-surface-container)] px-2.5 py-1 text-xs font-medium text-[var(--md-text)] hover:bg-[var(--md-surface-container-high)]"
                title="复制当前日志"
              >
                {copied ? <Check className="h-3 w-3 text-emerald-600" /> : <Copy className="h-3 w-3" />}
                复制
              </button>
              <button
                type="button"
                onClick={() => (monitorTab === 'raw' ? onClearRawLogs() : onClearLogs())}
                className="inline-flex cursor-pointer items-center gap-1 rounded-full bg-[var(--md-surface-container)] px-2.5 py-1 text-xs font-medium text-[var(--md-text-muted)] hover:bg-rose-500/15 hover:text-rose-600"
              >
                <Trash2 className="h-3 w-3" />
                清空
              </button>
            </div>
          </div>

          <div
            ref={monitorBoxRef}
            className="min-h-0 flex-1 space-y-1 overflow-y-auto rounded-[16px] bg-[var(--md-surface-container)] p-3 font-mono-num text-xs leading-relaxed"
          >
            {monitorTab === 'raw' ? (
              filteredRawLogs.length === 0 ? (
                <div className="text-[var(--md-text-muted)]">等待串口/蓝牙收发数据...</div>
              ) : (
                filteredRawLogs.map((item, idx) => {
                  const body =
                    viewMode === 'HEX'
                      ? item.hex
                      : viewMode === 'ASCII'
                        ? item.ascii
                        : `${item.hex}   |   ${item.ascii}`;
                  return (
                    <div key={idx} className="flex items-start gap-1.5 break-all">
                      <span className="shrink-0 text-[var(--md-text-muted)]">[{item.ts}]</span>
                      <span
                        className={`mt-0.5 shrink-0 rounded px-1.5 py-0 text-[10px] font-bold ${
                          item.dir === 'TX'
                            ? 'bg-blue-500/15 text-blue-700 dark:text-sky-300'
                            : 'bg-emerald-500/15 text-emerald-700 dark:text-emerald-300'
                        }`}
                      >
                        {item.dir} {item.len}B
                      </span>
                      <span
                        className={
                          item.dir === 'TX'
                            ? 'text-blue-800 dark:text-sky-300'
                            : 'text-[var(--md-text)]'
                        }
                      >
                        {body}
                      </span>
                    </div>
                  );
                })
              )
            ) : logs.length === 0 ? (
              <div className="text-[var(--md-text-muted)]">暂无系统事件或 ACK 记录...</div>
            ) : (
              logs.map((item, idx) => (
                <div key={idx} className="break-all">
                  <span className="text-[var(--md-text-muted)]">[{item.ts}] </span>
                  <span
                    className={
                      item.level === 'ok'
                        ? 'text-emerald-700 dark:text-emerald-400'
                        : item.level === 'err'
                          ? 'text-rose-600 dark:text-rose-400'
                          : item.level === 'warn'
                            ? 'text-amber-700 dark:text-amber-400'
                            : 'text-[var(--md-text)]'
                    }
                  >
                    {item.msg}
                  </span>
                </div>
              ))
            )}
          </div>
        </div>

        {/* 2. Smart Free-form Sender with Live CRC16 Frame Preview */}
        <div className="shrink-0 rounded-[24px] bg-[var(--md-surface)] p-4 shadow-[0_1px_3px_rgba(0,0,0,0.06)]">
          <div className="mb-2.5 flex flex-wrap items-center justify-between gap-2 text-xs">
            <div className="flex flex-wrap items-center gap-2">
              <span className="text-sm font-bold text-[var(--md-text)]">自由发送</span>
              <div className="inline-flex rounded-full bg-[var(--md-surface-container)] p-0.5">
                {(['FRAME', 'HEX', 'ASCII'] as const).map((m) => (
                  <button
                    key={m}
                    type="button"
                    onClick={() => setSendMode(m)}
                    className={`cursor-pointer rounded-full px-3 py-0.5 text-xs font-medium transition ${
                      sendMode === m
                        ? 'bg-[var(--md-primary-container)] font-semibold text-[var(--md-on-primary-container)]'
                        : 'text-[var(--md-text-muted)] hover:text-[var(--md-text)]'
                    }`}
                  >
                    {m === 'FRAME' ? '自动封帧' : m === 'HEX' ? '原始 Hex' : 'ASCII'}
                  </button>
                ))}
              </div>

              {sendMode === 'ASCII' && (
                <label className="inline-flex cursor-pointer items-center gap-1 text-[var(--md-text-muted)]">
                  <input
                    type="checkbox"
                    checked={appendCrlf}
                    onChange={(e) => setAppendCrlf(e.target.checked)}
                    className="accent-[var(--md-primary)]"
                  />
                  <span>追加 \r\n</span>
                </label>
              )}
            </div>

            <div className="flex items-center gap-1.5">
              <label className="inline-flex cursor-pointer items-center gap-1 font-medium text-[var(--md-text)]">
                <input
                  type="checkbox"
                  checked={repeatEn}
                  onChange={(e) => setRepeatEn(e.target.checked)}
                  className="accent-[var(--md-primary)]"
                />
                <Repeat
                  className={`h-3.5 w-3.5 ${repeatEn ? 'animate-spin text-[var(--md-primary)]' : 'text-[var(--md-text-muted)]'}`}
                />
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

          <div className="mb-2 flex items-center gap-2">
            <input
              value={freeInput}
              onChange={(e) => setFreeInput(e.target.value)}
              onKeyDown={(e) => {
                if (e.key === 'Enter') {
                  sendFree();
                } else if (e.key === 'ArrowUp' && history.length > 0) {
                  e.preventDefault();
                  const next = Math.min(history.length - 1, histIdx + 1);
                  setHistIdx(next);
                  setFreeInput(history[next]);
                } else if (e.key === 'ArrowDown' && histIdx >= 0) {
                  e.preventDefault();
                  const next = histIdx - 1;
                  setHistIdx(next);
                  setFreeInput(next >= 0 ? history[next] : '');
                }
              }}
              placeholder="FRAME: 01 或 04 C0 12 FF FF (↑↓历史)  |  HEX: AA 55 00 01 C0 70"
              className="h-9 min-w-0 flex-1 rounded-full bg-[var(--md-surface-container)] px-4 font-mono-num text-xs font-semibold text-[var(--md-text)] outline-none focus:ring-2 focus:ring-[var(--md-primary)]"
            />
            <button
              type="button"
              disabled={!connected || !preview.ok}
              onClick={sendFree}
              className="inline-flex h-9 shrink-0 cursor-pointer items-center gap-1.5 rounded-full bg-[var(--md-primary)] px-5 text-xs font-semibold text-[var(--md-on-primary)] transition hover:opacity-90 disabled:opacity-45"
            >
              <Send className="h-3.5 w-3.5" />
              发送
            </button>
          </div>

          {/* Live Frame / CRC16 Preview Strip */}
          <div className="flex flex-wrap items-center justify-between gap-2 rounded-[12px] bg-[var(--md-surface-container)]/75 px-3 py-1.5 font-mono-num text-[11px]">
            <span
              className={
                preview.ok
                  ? 'font-medium text-emerald-700 dark:text-emerald-400'
                  : 'font-medium text-rose-600 dark:text-rose-400'
              }
            >
              {preview.info}
            </span>
            {preview.hex && (
              <span className="truncate text-[var(--md-text)]" title={preview.hex}>
                {preview.hex}
              </span>
            )}
          </div>
        </div>
      </div>

      {/* ================= RIGHT DOCK (5 cols): Grouped Quick Commands + Custom Command Slots ================= */}
      <div className="col-span-12 flex min-h-0 flex-col gap-3.5 lg:col-span-5">
        {/* 1. Grouped Quick Protocol Commands */}
        <div className="shrink-0 rounded-[24px] bg-[var(--md-surface)] p-4 shadow-[0_1px_3px_rgba(0,0,0,0.06)]">
          <div className="mb-2.5 flex items-center justify-between">
            <span className="text-sm font-bold text-[var(--md-text)]">快捷协议命令 (v1.0)</span>
            <span className="text-[11px] text-[var(--md-text-muted)]">点击即发</span>
          </div>

          <div className="space-y-2.5">
            {QUICK_GROUPS.map((group) => (
              <div key={group.title}>
                <div className="mb-1 text-[11px] font-medium text-[var(--md-text-muted)]">
                  {group.title}
                </div>
                <div className="flex flex-wrap gap-1.5">
                  {group.items.map((item) => {
                    const toneCls =
                      item.tone === 'green'
                        ? 'bg-emerald-500/15 text-emerald-700 hover:bg-emerald-500/25 dark:text-emerald-300'
                        : item.tone === 'red'
                          ? 'bg-rose-500/15 text-rose-700 hover:bg-rose-500/25 dark:text-rose-300'
                          : item.tone === 'primary'
                            ? 'bg-[var(--md-primary-container)] text-[var(--md-on-primary-container)] hover:opacity-90'
                            : 'bg-[var(--md-surface-container)] text-[var(--md-text)] hover:bg-[var(--md-surface-container-high)]';
                    return (
                      <button
                        key={item.label}
                        type="button"
                        disabled={!connected}
                        onClick={() => void exec(item.run)}
                        className={`cursor-pointer rounded-full px-3 py-1 text-xs font-semibold transition disabled:opacity-45 ${toneCls}`}
                      >
                        {item.label}
                      </button>
                    );
                  })}
                </div>
              </div>
            ))}
          </div>
        </div>

        {/* 2. Custom Command Slots (Fills Remaining Height Cleanly) */}
        <div className="flex min-h-0 flex-1 flex-col rounded-[24px] bg-[var(--md-surface)] p-4 shadow-[0_1px_3px_rgba(0,0,0,0.06)]">
          <div className="mb-2.5 flex items-center justify-between">
            <span className="text-sm font-bold text-[var(--md-text)]">
              自定义命令槽 ({localSlots.length})
            </span>
            <div className="flex items-center gap-1.5">
              <button
                type="button"
                onClick={() =>
                  setLocalSlots((prev) => [...prev, { name: '新命令', mode: 'FRAME', data: '01' }])
                }
                className="inline-flex cursor-pointer items-center gap-1 rounded-full bg-[var(--md-surface-container)] px-2.5 py-1 text-xs font-medium text-[var(--md-text)] hover:bg-[var(--md-surface-container-high)]"
              >
                <Plus className="h-3.5 w-3.5" />
                新增
              </button>
              <button
                type="button"
                onClick={saveSlots}
                className="inline-flex cursor-pointer items-center gap-1 rounded-full bg-[var(--md-primary)] px-3 py-1 text-xs font-semibold text-[var(--md-on-primary)] hover:opacity-90"
              >
                <Save className="h-3.5 w-3.5" />
                保存
              </button>
            </div>
          </div>

          <div className="min-h-0 flex-1 space-y-2 overflow-y-auto pr-0.5">
            {localSlots.map((slot, idx) => (
              <div
                key={idx}
                className="flex items-center gap-1.5 rounded-[14px] bg-[var(--md-surface-container)]/55 p-1.5"
              >
                <input
                  value={slot.name}
                  onChange={(e) => updateSlot(idx, { name: e.target.value })}
                  placeholder="名称"
                  className="h-7 w-24 shrink-0 rounded-full bg-[var(--md-surface)] px-2.5 text-xs font-medium text-[var(--md-text)] outline-none focus:ring-2 focus:ring-[var(--md-primary)]"
                />
                <select
                  value={slot.mode}
                  onChange={(e) =>
                    updateSlot(idx, { mode: e.target.value as 'FRAME' | 'HEX' | 'ASCII' })
                  }
                  className="h-7 w-18 shrink-0 rounded-full bg-[var(--md-surface)] px-1.5 font-mono-num text-[11px] font-semibold text-[var(--md-text)] outline-none"
                >
                  <option value="FRAME" className="bg-[var(--md-surface)]">FRAME</option>
                  <option value="HEX" className="bg-[var(--md-surface)]">HEX</option>
                  <option value="ASCII" className="bg-[var(--md-surface)]">ASCII</option>
                </select>
                <input
                  value={slot.data}
                  onChange={(e) => updateSlot(idx, { data: e.target.value })}
                  placeholder="数据"
                  className="h-7 min-w-0 flex-1 rounded-full bg-[var(--md-surface)] px-2.5 font-mono-num text-xs text-[var(--md-text)] outline-none focus:ring-2 focus:ring-[var(--md-primary)]"
                />
                <button
                  type="button"
                  disabled={!connected}
                  onClick={() => void exec(() => api.sendCustom(slot.mode, slot.data, appendCrlf))}
                  className="h-7 shrink-0 cursor-pointer rounded-full bg-[var(--md-primary-container)] px-2.5 text-xs font-semibold text-[var(--md-on-primary-container)] transition hover:opacity-90 disabled:opacity-45"
                >
                  发
                </button>
                <button
                  type="button"
                  onClick={() => setLocalSlots((prev) => prev.filter((_, i) => i !== idx))}
                  className="shrink-0 cursor-pointer rounded-full p-1 text-[var(--md-text-muted)] transition hover:bg-rose-500/15 hover:text-rose-500"
                  title="删除"
                >
                  <Trash2 className="h-3.5 w-3.5" />
                </button>
              </div>
            ))}
          </div>
        </div>
      </div>
    </div>
  );
}
