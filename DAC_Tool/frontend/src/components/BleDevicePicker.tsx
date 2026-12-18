import { useEffect, useMemo, useRef, useState } from 'react';
import {
  Bluetooth,
  Check,
  ChevronDown,
  ChevronRight,
  Copy,
  Radio,
  RefreshCw,
  Search,
  X,
} from 'lucide-react';
import type { BleDeviceItem, ConnectionStatus } from '../types';

interface BleDevicePickerProps {
  devices: BleDeviceItem[];
  selectedAddress: string;
  onSelect: (address: string) => void;
  onQuickConnect: (address: string) => void;
  onScan: () => void;
  scanning: boolean;
  status: ConnectionStatus;
  notify: (msg: string, type?: 'ok' | 'err') => void;
}

function shortUuid(uuid?: string | null): string {
  if (!uuid) return '--';
  const u = uuid.trim().toLowerCase();
  if (u.length === 36 && u.startsWith('0000') && u.endsWith('-0000-1000-8000-00805f9b34fb')) {
    return u.slice(4, 8).toUpperCase();
  }
  return u.slice(0, 8).toUpperCase();
}

function rssiLevel(rssi: number): { bars: number; color: string; bg: string } {
  if (rssi >= -60) {
    return {
      bars: 4,
      color: 'text-emerald-600 dark:text-emerald-400',
      bg: 'bg-emerald-500',
    };
  }
  if (rssi >= -72) {
    return {
      bars: 3,
      color: 'text-sky-600 dark:text-sky-400',
      bg: 'bg-sky-500',
    };
  }
  if (rssi >= -84) {
    return {
      bars: 2,
      color: 'text-amber-600 dark:text-amber-400',
      bg: 'bg-amber-500',
    };
  }
  return {
    bars: 1,
    color: 'text-rose-600 dark:text-rose-400',
    bg: 'bg-rose-500',
  };
}

function SignalBars({ rssi }: { rssi: number }) {
  const { bars, bg } = rssiLevel(rssi);
  const heights = ['h-1.5', 'h-2', 'h-2.5', 'h-3'];
  return (
    <span className="inline-flex items-end gap-[2px]" aria-label={`信号 ${rssi} dBm`}>
      {heights.map((h, idx) => (
        <span
          key={idx}
          className={`w-[3px] rounded-full ${h} ${
            idx < bars ? bg : 'bg-[var(--md-text-muted)]/25'
          }`}
        />
      ))}
    </span>
  );
}

export function BleDevicePicker({
  devices,
  selectedAddress,
  onSelect,
  onQuickConnect,
  onScan,
  scanning,
  status,
  notify,
}: BleDevicePickerProps) {
  const [open, setOpen] = useState(false);
  const [query, setQuery] = useState('');
  const [hideUnknown, setHideUnknown] = useState(false);
  const [onlyRecommended, setOnlyRecommended] = useState(false);
  const [expanded, setExpanded] = useState<Record<string, boolean>>({});
  const rootRef = useRef<HTMLDivElement | null>(null);

  const isBleConnected = status.connected && status.mode === 'ble';

  const selectedDevice = useMemo(() => {
    const addr = (isBleConnected ? status.target : selectedAddress).toLowerCase();
    return devices.find((d) => d.address.toLowerCase() === addr) ?? null;
  }, [devices, isBleConnected, status.target, selectedAddress]);

  const filteredDevices = useMemo(() => {
    const q = query.trim().toLowerCase();
    return devices.filter((d) => {
      if (hideUnknown && d.name.toLowerCase() === 'unknown') return false;
      if (onlyRecommended && !d.recommended) return false;
      if (!q) return true;
      if (d.name.toLowerCase().includes(q)) return true;
      if (d.address.toLowerCase().includes(q)) return true;
      if ((d.local_name ?? '').toLowerCase().includes(q)) return true;
      if ((d.service_uuids ?? []).some((u) => u.toLowerCase().includes(q))) return true;
      if ((d.short_uuids ?? []).some((u) => u.toLowerCase().includes(q))) return true;
      if ((d.manufacturer_data ?? []).some((m) => m.company_id.toLowerCase().includes(q))) {
        return true;
      }
      return false;
    });
  }, [devices, query, hideUnknown, onlyRecommended]);

  useEffect(() => {
    if (!open) return;
    const onPointerDown = (e: MouseEvent) => {
      if (rootRef.current && !rootRef.current.contains(e.target as Node)) {
        setOpen(false);
      }
    };
    const onKeyDown = (e: KeyboardEvent) => {
      if (e.key === 'Escape') setOpen(false);
    };
    document.addEventListener('mousedown', onPointerDown);
    document.addEventListener('keydown', onKeyDown);
    return () => {
      document.removeEventListener('mousedown', onPointerDown);
      document.removeEventListener('keydown', onKeyDown);
    };
  }, [open]);

  const toggleExpand = (addr: string) => {
    setExpanded((prev) => ({ ...prev, [addr]: !prev[addr] }));
  };

  const copyText = (text: string, label: string) => {
    navigator.clipboard
      .writeText(text)
      .then(() => notify(`已复制 ${label}`, 'ok'))
      .catch(() => notify('复制失败', 'err'));
  };

  const hasAdvPayload = (d: BleDeviceItem) =>
    (d.service_uuids?.length ?? 0) > 0 ||
    (d.manufacturer_data?.length ?? 0) > 0 ||
    (d.service_data?.length ?? 0) > 0 ||
    d.tx_power !== null && d.tx_power !== undefined ||
    Boolean(d.local_name);

  return (
    <div ref={rootRef} className="relative min-w-0 flex-1">
      {/* Top Bar Display Trigger */}
      <button
        type="button"
        onClick={() => setOpen((v) => !v)}
        className={`flex w-full min-w-0 items-center justify-between gap-2 rounded-full px-2.5 py-1 text-left text-xs transition ${
          open
            ? 'bg-[var(--md-surface-container)] text-[var(--md-text)]'
            : 'hover:bg-[var(--md-surface-container)]/70 text-[var(--md-text)]'
        }`}
        title={
          selectedDevice
            ? `${selectedDevice.name} [${selectedDevice.address}] (${selectedDevice.rssi} dBm) · 点击查看广播与特征`
            : '点击展开 BLE 设备列表与广播数据'
        }
      >
        <div className="flex min-w-0 flex-1 items-center gap-2">
          {selectedDevice ? (
            <>
              <span className="truncate font-semibold text-[var(--md-text)]">
                {selectedDevice.name}
              </span>
              <span className="hidden shrink-0 font-mono-num text-[11px] text-[var(--md-text-muted)] md:inline">
                {selectedDevice.address}
              </span>
              <span className="inline-flex shrink-0 items-center gap-1 rounded-full bg-[var(--md-surface-container)] px-1.5 py-0.5 font-mono-num text-[10px] font-semibold">
                <SignalBars rssi={selectedDevice.rssi} />
                <span className={rssiLevel(selectedDevice.rssi).color}>
                  {selectedDevice.rssi}dBm
                </span>
              </span>
              {isBleConnected && status.ble_notify_uuid && status.ble_write_uuid && (
                <span className="hidden shrink-0 rounded-full bg-emerald-500/12 px-2 py-0.5 font-mono-num text-[10px] font-semibold text-emerald-700 dark:text-emerald-300 xl:inline">
                  RX:{shortUuid(status.ble_notify_uuid)} / TX:{shortUuid(status.ble_write_uuid)}
                </span>
              )}
            </>
          ) : isBleConnected ? (
            <>
              <span className="truncate font-mono-num font-semibold text-[var(--md-text)]">
                {status.target}
              </span>
              {status.ble_notify_uuid && status.ble_write_uuid && (
                <span className="hidden shrink-0 rounded-full bg-emerald-500/12 px-2 py-0.5 font-mono-num text-[10px] font-semibold text-emerald-700 dark:text-emerald-300 lg:inline">
                  RX:{shortUuid(status.ble_notify_uuid)} / TX:{shortUuid(status.ble_write_uuid)}
                </span>
              )}
            </>
          ) : (
            <span className="truncate text-[var(--md-text-muted)]">
              {scanning
                ? '正在扫描周围 BLE 蓝牙设备...'
                : devices.length === 0
                  ? '点击右侧刷新图标扫描 BLE 设备'
                  : '选择 BLE 蓝牙设备'}
            </span>
          )}
        </div>

        <ChevronDown
          className={`h-3.5 w-3.5 shrink-0 text-[var(--md-text-muted)] transition-transform duration-150 ${
            open ? 'rotate-180' : ''
          }`}
        />
      </button>

      {/* Rich Floating Popover (Tab A: Device List + Broadcast Data + Active RX/TX Strip) */}
      {open && (
        <div className="absolute right-0 top-[calc(100%+8px)] z-50 w-[540px] max-w-[92vw] overflow-hidden rounded-2xl border border-[var(--md-outline)] bg-[var(--md-surface)] shadow-[0_12px_36px_rgba(0,0,0,0.16)]">
          {/* Header */}
          <div className="flex items-center justify-between gap-2 border-b border-[var(--md-outline)] bg-[var(--md-surface-container)]/50 px-3.5 py-2.5">
            <div className="flex items-center gap-2">
              <Bluetooth className="h-4 w-4 text-[var(--md-primary)]" />
              <span className="text-xs font-bold text-[var(--md-text)]">
                BLE 蓝牙设备与广播数据
              </span>
              <span className="rounded-full bg-[var(--md-surface-container-high)] px-2 py-0.5 font-mono-num text-[10px] font-semibold text-[var(--md-text-muted)]">
                {filteredDevices.length}/{devices.length}
              </span>
            </div>
            <div className="flex items-center gap-1.5">
              <button
                type="button"
                onClick={onScan}
                disabled={scanning || status.connected}
                className="inline-flex items-center gap-1 rounded-full bg-[var(--md-primary-container)] px-2.5 py-1 text-[11px] font-semibold text-[var(--md-on-primary-container)] transition hover:opacity-90 disabled:opacity-40"
              >
                <RefreshCw className={`h-3 w-3 ${scanning ? 'animate-spin' : ''}`} />
                {scanning ? '扫描中...' : '重新扫描'}
              </button>
              <button
                type="button"
                onClick={() => setOpen(false)}
                className="flex h-6 w-6 items-center justify-center rounded-full text-[var(--md-text-muted)] hover:bg-[var(--md-surface-container-high)] hover:text-[var(--md-text)]"
                title="关闭"
              >
                <X className="h-3.5 w-3.5" />
              </button>
            </div>
          </div>

          {/* Connected Active Characteristics Summary Strip */}
          {isBleConnected && (
            <div className="flex flex-wrap items-center justify-between gap-2 border-b border-[var(--md-outline)] bg-emerald-500/8 px-3.5 py-2 text-[11px]">
              <div className="flex items-center gap-1.5 font-medium text-emerald-700 dark:text-emerald-300">
                <span className="h-2 w-2 rounded-full bg-emerald-500" />
                <span>当前已连接透传通道</span>
              </div>
              <div className="flex flex-wrap items-center gap-1.5 font-mono-num text-[10px]">
                <span
                  className="rounded-md bg-emerald-500/15 px-1.5 py-0.5 font-semibold text-emerald-800 dark:text-emerald-200"
                  title={status.ble_notify_uuid ?? ''}
                >
                  RX(Notify): {shortUuid(status.ble_notify_uuid)}
                </span>
                <span
                  className="rounded-md bg-sky-500/15 px-1.5 py-0.5 font-semibold text-sky-800 dark:text-sky-200"
                  title={status.ble_write_uuid ?? ''}
                >
                  TX(Write): {shortUuid(status.ble_write_uuid)}
                </span>
                {status.ble_mtu && (
                  <span className="rounded-md bg-[var(--md-surface-container)] px-1.5 py-0.5 font-semibold text-[var(--md-text-muted)]">
                    MTU {status.ble_mtu}
                  </span>
                )}
              </div>
            </div>
          )}

          {/* Search & Quick Filters */}
          <div className="flex flex-wrap items-center gap-2 border-b border-[var(--md-outline)] px-3.5 py-2">
            <div className="relative flex-1 min-w-[180px]">
              <Search className="pointer-events-none absolute left-2.5 top-1/2 h-3.5 w-3.5 -translate-y-1/2 text-[var(--md-text-muted)]" />
              <input
                type="text"
                value={query}
                onChange={(e) => setQuery(e.target.value)}
                placeholder="搜索名称 / MAC / UUID / 厂商ID..."
                className="w-full rounded-full bg-[var(--md-surface-container)] py-1.5 pl-8 pr-7 text-xs text-[var(--md-text)] placeholder:text-[var(--md-text-muted)] outline-none focus:ring-1 focus:ring-[var(--md-primary)]"
              />
              {query && (
                <button
                  type="button"
                  onClick={() => setQuery('')}
                  className="absolute right-2 top-1/2 -translate-y-1/2 text-[var(--md-text-muted)] hover:text-[var(--md-text)]"
                >
                  <X className="h-3 w-3" />
                </button>
              )}
            </div>

            <button
              type="button"
              onClick={() => setHideUnknown((v) => !v)}
              className={`rounded-full px-2.5 py-1 text-[11px] font-medium transition ${
                hideUnknown
                  ? 'bg-[var(--md-primary-container)] font-semibold text-[var(--md-on-primary-container)]'
                  : 'bg-[var(--md-surface-container)] text-[var(--md-text-muted)] hover:text-[var(--md-text)]'
              }`}
            >
              隐藏无名
            </button>
            <button
              type="button"
              onClick={() => setOnlyRecommended((v) => !v)}
              className={`rounded-full px-2.5 py-1 text-[11px] font-medium transition ${
                onlyRecommended
                  ? 'bg-emerald-500/18 font-semibold text-emerald-700 dark:text-emerald-300'
                  : 'bg-[var(--md-surface-container)] text-[var(--md-text-muted)] hover:text-[var(--md-text)]'
              }`}
            >
              仅看透传
            </button>
          </div>

          {/* Device List */}
          <div className="max-h-[420px] overflow-y-auto divide-y divide-[var(--md-outline)]/60">
            {filteredDevices.length === 0 ? (
              <div className="flex flex-col items-center justify-center gap-2 py-10 text-xs text-[var(--md-text-muted)]">
                <Radio className="h-6 w-6 opacity-40" />
                <span>
                  {scanning
                    ? '正在扫描周围蓝牙设备...'
                    : devices.length === 0
                      ? '暂无扫描结果，请点击右上角「重新扫描」'
                      : '当前筛选条件下无匹配设备'}
                </span>
              </div>
            ) : (
              filteredDevices.map((d) => {
                const isSelected = d.address.toLowerCase() === selectedAddress.toLowerCase();
                const isCurrentConnected =
                  isBleConnected && d.address.toLowerCase() === status.target.toLowerCase();
                const isExp = Boolean(expanded[d.address]);
                const rssiMeta = rssiLevel(d.rssi);
                const shortUuids = d.short_uuids ?? [];
                const mfgList = d.manufacturer_data ?? [];
                const svcDataList = d.service_data ?? [];

                return (
                  <div
                    key={d.address}
                    className={`transition ${
                      isCurrentConnected
                        ? 'bg-emerald-500/8'
                        : isSelected
                          ? 'bg-[var(--md-primary-container)]/35'
                          : 'hover:bg-[var(--md-surface-container)]/60'
                    }`}
                  >
                    {/* Main Row */}
                    <div
                      onClick={() => {
                        if (!status.connected) {
                          onSelect(d.address);
                          setOpen(false);
                        } else {
                          toggleExpand(d.address);
                        }
                      }}
                      onDoubleClick={() => {
                        if (!status.connected) {
                          onSelect(d.address);
                          setOpen(false);
                          onQuickConnect(d.address);
                        }
                      }}
                      className="flex cursor-pointer items-start justify-between gap-2 px-3.5 py-2.5"
                    >
                      <div className="min-w-0 flex-1">
                        {/* Row 1: Name + Badges */}
                        <div className="flex items-center gap-1.5">
                          <span className="flex h-4 w-4 shrink-0 items-center justify-center">
                            {isCurrentConnected || isSelected ? (
                              <Check className="h-3.5 w-3.5 text-[var(--md-primary)]" />
                            ) : (
                              <span className="h-1.5 w-1.5 rounded-full bg-[var(--md-text-muted)]/35" />
                            )}
                          </span>
                          <span className="truncate text-xs font-semibold text-[var(--md-text)]">
                            {d.name}
                          </span>
                          {d.recommended && (
                            <span className="shrink-0 rounded-full bg-emerald-500/15 px-1.5 py-0.5 text-[10px] font-semibold text-emerald-700 dark:text-emerald-300">
                              推荐
                            </span>
                          )}
                          {isCurrentConnected && (
                            <span className="shrink-0 rounded-full bg-emerald-600 px-1.5 py-0.5 text-[10px] font-semibold text-white">
                              已连接
                            </span>
                          )}
                        </div>

                        {/* Row 2: MAC + Advertised Feature/Service Pills */}
                        <div className="mt-1 flex flex-wrap items-center gap-1.5 pl-5 text-[11px]">
                          <span className="font-mono-num text-[var(--md-text-muted)]">
                            {d.address}
                          </span>
                          {shortUuids.slice(0, 3).map((su, idx) => (
                            <span
                              key={`${su}-${idx}`}
                              className="rounded bg-indigo-500/12 px-1.5 py-0.5 font-mono-num text-[10px] font-semibold text-indigo-700 dark:text-indigo-300"
                              title={d.service_uuids?.[idx] ?? su}
                            >
                              UUID:{su}
                            </span>
                          ))}
                          {shortUuids.length > 3 && (
                            <span className="rounded bg-[var(--md-surface-container-high)] px-1.5 py-0.5 font-mono-num text-[10px] text-[var(--md-text-muted)]">
                              +{shortUuids.length - 3}
                            </span>
                          )}
                          {mfgList.map((m, idx) => (
                            <span
                              key={`${m.company_id}-${idx}`}
                              className="rounded bg-amber-500/12 px-1.5 py-0.5 font-mono-num text-[10px] font-semibold text-amber-700 dark:text-amber-300"
                            >
                              Mfg:{m.company_id} ({m.len}B)
                            </span>
                          ))}
                          {svcDataList.length > 0 && (
                            <span className="rounded bg-cyan-500/12 px-1.5 py-0.5 font-mono-num text-[10px] font-semibold text-cyan-700 dark:text-cyan-300">
                              SvcData×{svcDataList.length}
                            </span>
                          )}
                          {d.tx_power !== null && d.tx_power !== undefined && (
                            <span className="rounded bg-[var(--md-surface-container-high)] px-1.5 py-0.5 font-mono-num text-[10px] text-[var(--md-text-muted)]">
                              TX:{d.tx_power > 0 ? `+${d.tx_power}` : d.tx_power}dBm
                            </span>
                          )}
                        </div>
                      </div>

                      {/* Right: RSSI + Expand Broadcast Button */}
                      <div className="flex shrink-0 items-center gap-2 pt-0.5">
                        <span className="inline-flex items-center gap-1.5 font-mono-num text-[11px] font-semibold">
                          <SignalBars rssi={d.rssi} />
                          <span className={rssiMeta.color}>{d.rssi} dBm</span>
                        </span>
                        <button
                          type="button"
                          onClick={(e) => {
                            e.stopPropagation();
                            toggleExpand(d.address);
                          }}
                          className={`inline-flex items-center gap-0.5 rounded-full px-2 py-0.5 text-[10px] font-medium transition ${
                            isExp
                              ? 'bg-[var(--md-primary-container)] text-[var(--md-on-primary-container)]'
                              : 'bg-[var(--md-surface-container)] text-[var(--md-text-muted)] hover:text-[var(--md-text)]'
                          }`}
                          title="展开/收起广播数据与特征 UUID"
                        >
                          广播
                          {isExp ? (
                            <ChevronDown className="h-3 w-3" />
                          ) : (
                            <ChevronRight className="h-3 w-3" />
                          )}
                        </button>
                      </div>
                    </div>

                    {/* Expanded Broadcast Data Drawer */}
                    {isExp && (
                      <div
                        onClick={(e) => e.stopPropagation()}
                        className="mx-3.5 mb-2.5 rounded-xl border border-[var(--md-outline)] bg-[var(--md-surface-container)]/55 p-2.5 text-[11px] space-y-2"
                      >
                        {!hasAdvPayload(d) ? (
                          <div className="text-[var(--md-text-muted)]">
                            该设备未携带额外广播特征或厂商数据（仅基础广播包）。
                          </div>
                        ) : (
                          <>
                            {/* Local Name & TX Power */}
                            {(d.local_name || (d.tx_power !== null && d.tx_power !== undefined)) && (
                              <div className="flex flex-wrap items-center gap-x-4 gap-y-1 text-[var(--md-text-muted)]">
                                {d.local_name && (
                                  <span>
                                    广播名:{' '}
                                    <strong className="text-[var(--md-text)]">{d.local_name}</strong>
                                  </span>
                                )}
                                {d.tx_power !== null && d.tx_power !== undefined && (
                                  <span>
                                    TX Power:{' '}
                                    <strong className="font-mono-num text-[var(--md-text)]">
                                      {d.tx_power > 0 ? `+${d.tx_power}` : d.tx_power} dBm
                                    </strong>
                                  </span>
                                )}
                              </div>
                            )}

                            {/* Advertised Service UUIDs */}
                            {(d.service_uuids?.length ?? 0) > 0 && (
                              <div>
                                <div className="mb-1 text-[10px] font-semibold uppercase tracking-wide text-[var(--md-text-muted)]">
                                  广播服务 / 特征 UUID ({d.service_uuids?.length})
                                </div>
                                <div className="space-y-1">
                                  {d.service_uuids?.map((u, idx) => (
                                    <div
                                      key={`${u}-${idx}`}
                                      className="flex items-center justify-between gap-2 rounded-lg bg-[var(--md-surface)] px-2 py-1 font-mono-num text-[10px]"
                                    >
                                      <span className="truncate text-[var(--md-text)]">
                                        <span className="mr-1.5 rounded bg-indigo-500/15 px-1 py-0.5 font-semibold text-indigo-700 dark:text-indigo-300">
                                          {d.short_uuids?.[idx] ?? shortUuid(u)}
                                        </span>
                                        {u}
                                      </span>
                                      <button
                                        type="button"
                                        onClick={() => copyText(u, 'UUID')}
                                        className="shrink-0 text-[var(--md-text-muted)] hover:text-[var(--md-text)]"
                                        title="复制 UUID"
                                      >
                                        <Copy className="h-3 w-3" />
                                      </button>
                                    </div>
                                  ))}
                                </div>
                              </div>
                            )}

                            {/* Manufacturer Data */}
                            {mfgList.length > 0 && (
                              <div>
                                <div className="mb-1 text-[10px] font-semibold uppercase tracking-wide text-[var(--md-text-muted)]">
                                  厂商广播数据 Manufacturer Data ({mfgList.length})
                                </div>
                                <div className="space-y-1">
                                  {mfgList.map((m, idx) => (
                                    <div
                                      key={`${m.company_id}-${idx}`}
                                      className="rounded-lg bg-[var(--md-surface)] px-2 py-1.5 font-mono-num text-[10px]"
                                    >
                                      <div className="flex items-center justify-between gap-2">
                                        <span className="font-semibold text-amber-700 dark:text-amber-300">
                                          Company {m.company_id} · {m.len} B
                                        </span>
                                        <button
                                          type="button"
                                          onClick={() => copyText(m.hex, '厂商广播 HEX')}
                                          className="inline-flex items-center gap-1 text-[var(--md-text-muted)] hover:text-[var(--md-text)]"
                                          title="复制 HEX"
                                        >
                                          <Copy className="h-3 w-3" />
                                          复制
                                        </button>
                                      </div>
                                      <div className="mt-1 break-all text-[var(--md-text)]">
                                        {m.hex || '(空)'}
                                      </div>
                                      {m.ascii && (
                                        <div className="mt-0.5 break-all text-[var(--md-text-muted)]">
                                          ASCII: {m.ascii}
                                        </div>
                                      )}
                                    </div>
                                  ))}
                                </div>
                              </div>
                            )}

                            {/* Service Data */}
                            {svcDataList.length > 0 && (
                              <div>
                                <div className="mb-1 text-[10px] font-semibold uppercase tracking-wide text-[var(--md-text-muted)]">
                                  服务广播数据 Service Data ({svcDataList.length})
                                </div>
                                <div className="space-y-1">
                                  {svcDataList.map((s, idx) => (
                                    <div
                                      key={`${s.uuid}-${idx}`}
                                      className="rounded-lg bg-[var(--md-surface)] px-2 py-1.5 font-mono-num text-[10px]"
                                    >
                                      <div className="flex items-center justify-between gap-2">
                                        <span className="font-semibold text-cyan-700 dark:text-cyan-300">
                                          {s.short_uuid} ({s.len} B)
                                        </span>
                                        <button
                                          type="button"
                                          onClick={() => copyText(s.hex, '服务广播 HEX')}
                                          className="inline-flex items-center gap-1 text-[var(--md-text-muted)] hover:text-[var(--md-text)]"
                                          title="复制 HEX"
                                        >
                                          <Copy className="h-3 w-3" />
                                          复制
                                        </button>
                                      </div>
                                      <div className="mt-1 break-all text-[var(--md-text)]">
                                        {s.hex || '(空)'}
                                      </div>
                                    </div>
                                  ))}
                                </div>
                              </div>
                            )}
                          </>
                        )}
                      </div>
                    )}
                  </div>
                );
              })
            )}
          </div>

          {/* Footer Hint */}
          <div className="flex items-center justify-between border-t border-[var(--md-outline)] bg-[var(--md-surface-container)]/40 px-3.5 py-1.5 text-[10px] text-[var(--md-text-muted)]">
            <span>
              {status.connected
                ? '已连接状态下可展开查看广播数据，断开后可切换设备'
                : '单击选中设备 · 双击卡片直接连接 · 点「广播」查看详细载荷'}
            </span>
          </div>
        </div>
      )}
    </div>
  );
}
