import { useCallback, useEffect, useRef, useState } from 'react';
import {
  Activity,
  Bluetooth,
  Info,
  Moon,
  Plug,
  RefreshCw,
  Sun,
  Terminal,
  Unplug,
  Usb,
  Wrench,
  Zap,
} from 'lucide-react';
import { api } from './api';
import { BleDevicePicker } from './components/BleDevicePicker';
import { CalibTab } from './components/CalibTab';
import { DashboardTab } from './components/DashboardTab';
import { DebugTab } from './components/DebugTab';
import type {
  AdcRaw,
  AppSnapshot,
  BleDeviceItem,
  ConnectionStatus,
  CustomSlot,
  DeviceInfo,
  LogEntry,
  ParamDef,
  RawLogEntry,
  SerialPortItem,
  Stats,
  SweepState,
  Telemetry,
} from './types';

type SeedTheme = 'blue' | 'teal' | 'amber' | 'violet';

const SEED_OPTIONS: Array<{ id: SeedTheme; color: string; title: string }> = [
  { id: 'blue', color: '#1A73E8', title: '科技蓝' },
  { id: 'teal', color: '#006C51', title: '仪器绿' },
  { id: 'amber', color: '#B55400', title: '暖陶橙' },
  { id: 'violet', color: '#6750A4', title: '紫罗兰' },
];

const DEFAULT_TELEMETRY: Telemetry = {
  vout: null,
  iout: null,
  power: null,
  dac_cv: null,
  dac_cc: null,
  ta: null,
  tb: null,
  state_code: 0,
  state: 'STANDBY',
  cc_mode: false,
  fan_manual: false,
  fan: null,
  faults: [],
  flags: 0,
};

const DEFAULT_ADC_RAW: AdcRaw = {
  vout: null,
  dac_cv: null,
  iout: null,
  dac_cc: null,
  temp_a: null,
  temp_b: null,
};

const DEFAULT_DEVICE_INFO: DeviceInfo = {
  proto_ver: '--',
  fw_ver: '--',
  vout_min_v: 39.27,
  vout_max_v: 79.6,
  iout_max_a: 25.0,
  dcv_mv: 0,
  dcc_mv: 0,
  izero: 0,
};

const DEFAULT_SWEEP: SweepState = {
  running: false,
  config: null,
  progress: 0,
  total: 0,
  current_channel: null,
  current_set_v: null,
  results: [],
  summary: null,
  error: null,
};

export function App() {
  const [dark, setDark] = useState<boolean>(() => {
    const saved = localStorage.getItem('llc_m3_dark');
    return saved ? saved === 'dark' : false;
  });

  const [seed, setSeed] = useState<SeedTheme>(() => {
    const saved = localStorage.getItem('llc_m3_seed') as SeedTheme | null;
    return saved && ['blue', 'teal', 'amber', 'violet'].includes(saved) ? saved : 'blue';
  });

  const [activeTab, setActiveTab] = useState<'dashboard' | 'calib' | 'debug'>('dashboard');
  const [wsOnline, setWsOnline] = useState(false);

  const [mode, setMode] = useState<'serial' | 'ble'>('serial');
  const [ports, setPorts] = useState<SerialPortItem[]>([]);
  const [bleDevices, setBleDevices] = useState<BleDeviceItem[]>([]);
  const [selectedTarget, setSelectedTarget] = useState('');
  const [scanning, setScanning] = useState(false);
  const [connecting, setConnecting] = useState(false);

  const [status, setStatus] = useState<ConnectionStatus>({
    connected: false,
    mode: 'serial',
    target: '',
    ble_available: true,
  });
  const [deviceInfo, setDeviceInfo] = useState<DeviceInfo>(DEFAULT_DEVICE_INFO);
  const [telemetry, setTelemetry] = useState<Telemetry>(DEFAULT_TELEMETRY);
  const [adcRaw, setAdcRaw] = useState<AdcRaw>(DEFAULT_ADC_RAW);
  const [params, setParams] = useState<ParamDef[]>([]);
  const [paramValues, setParamValues] = useState<Record<string, number>>({});
  const [stats, setStats] = useState<Stats>({
    tx_count: 0,
    rx_count: 0,
    tx_bytes: 0,
    rx_bytes: 0,
    crc_errors: 0,
  });
  const [logs, setLogs] = useState<LogEntry[]>([]);
  const [rawLogs, setRawLogs] = useState<RawLogEntry[]>([]);
  const [customSlots, setCustomSlots] = useState<CustomSlot[]>([]);
  const [sweepState, setSweepState] = useState<SweepState>(DEFAULT_SWEEP);

  const [toast, setToast] = useState<{ msg: string; type: 'ok' | 'err' } | null>(null);
  const toastTimer = useRef<number | null>(null);

  const notify = useCallback((msg: string, type: 'ok' | 'err' = 'ok') => {
    setToast({ msg, type });
    if (toastTimer.current) window.clearTimeout(toastTimer.current);
    toastTimer.current = window.setTimeout(() => setToast(null), 2600);
  }, []);

  useEffect(() => {
    document.documentElement.classList.toggle('dark', dark);
    localStorage.setItem('llc_m3_dark', dark ? 'dark' : 'light');
  }, [dark]);

  useEffect(() => {
    document.documentElement.setAttribute('data-seed', seed);
    localStorage.setItem('llc_m3_seed', seed);
  }, [seed]);

  const refreshPorts = useCallback(async () => {
    try {
      const res = await api.listPorts();
      setPorts(res.ports);
      if (res.ports.length > 0) {
        setSelectedTarget((prev) =>
          res.ports.some((p) => p.device === prev) ? prev : res.ports[0].device
        );
      } else {
        setSelectedTarget('');
      }
    } catch (e) {
      notify(e instanceof Error ? e.message : '刷新串口失败', 'err');
    }
  }, [notify]);

  const scanBle = useCallback(async () => {
    setScanning(true);
    try {
      const res = await api.scanBle(3.0);
      setBleDevices(res.devices);
      if (res.devices.length > 0) {
        setSelectedTarget(res.devices[0].address);
      } else {
        setSelectedTarget('');
      }
      notify(`发现 ${res.devices.length} 个 BLE 设备`, 'ok');
    } catch (e) {
      notify(e instanceof Error ? e.message : 'BLE 扫描失败', 'err');
    } finally {
      setScanning(false);
    }
  }, [notify]);

  useEffect(() => {
    refreshPorts();
  }, [refreshPorts]);

  useEffect(() => {
    let ws: WebSocket | null = null;
    let closed = false;
    let reconnectTimer: number | null = null;

    const connectWs = () => {
      if (closed) return;
      const proto = window.location.protocol === 'https:' ? 'wss:' : 'ws:';
      const url = `${proto}//${window.location.host}/ws`;
      ws = new WebSocket(url);

      ws.onopen = () => setWsOnline(true);

      ws.onmessage = (evt) => {
        try {
          const { event, data } = JSON.parse(evt.data);
          if (event === 'snapshot') {
            const snap = data as AppSnapshot;
            setStatus(snap.status);
            setDeviceInfo(snap.device_info);
            setTelemetry(snap.telemetry);
            if (snap.adc_raw) setAdcRaw(snap.adc_raw);
            setParams(snap.params);
            setParamValues(snap.param_values);
            setStats(snap.stats);
            setLogs(snap.logs);
            setRawLogs(snap.raw_logs);
            setCustomSlots(snap.custom_slots);
            if (snap.sweep) setSweepState(snap.sweep);
          } else if (event === 'status') {
            setStatus(data as ConnectionStatus);
          } else if (event === 'telemetry') {
            setTelemetry(data.telemetry as Telemetry);
          } else if (event === 'adc_raw') {
            setAdcRaw(data as AdcRaw);
          } else if (event === 'device_info') {
            setDeviceInfo(data as DeviceInfo);
          } else if (event === 'param') {
            setParamValues((prev) => ({ ...prev, [String(data.id)]: data.value }));
          } else if (event === 'stats') {
            setStats(data as Stats);
          } else if (event === 'log') {
            setLogs((prev) => {
              const next = [...prev, data as LogEntry];
              return next.length > 400 ? next.slice(-300) : next;
            });
          } else if (event === 'raw') {
            setRawLogs((prev) => {
              const next = [...prev, data as RawLogEntry];
              return next.length > 400 ? next.slice(-300) : next;
            });
          } else if (event === 'sweep') {
            setSweepState(data as SweepState);
          }
        } catch {
          // ignore
        }
      };

      ws.onclose = () => {
        setWsOnline(false);
        if (!closed) {
          reconnectTimer = window.setTimeout(connectWs, 1200);
        }
      };

      ws.onerror = () => ws?.close();
    };

    connectWs();
    return () => {
      closed = true;
      if (reconnectTimer) window.clearTimeout(reconnectTimer);
      ws?.close();
    };
  }, []);

  const handleModeChange = async (nextMode: 'serial' | 'ble') => {
    if (status.connected) {
      await api.disconnect().catch(() => {});
    }
    setMode(nextMode);
    setSelectedTarget('');
    if (nextMode === 'serial') {
      refreshPorts();
    } else {
      scanBle();
    }
  };

  const handleQuickConnectBle = async (address: string) => {
    if (status.connected || connecting) return;
    setSelectedTarget(address);
    setConnecting(true);
    try {
      await api.connect('ble', address);
      notify(`已连接 ${address}`, 'ok');
    } catch (e) {
      notify(e instanceof Error ? e.message : '连接失败', 'err');
    } finally {
      setConnecting(false);
    }
  };

  const handleToggleConnect = async () => {
    if (status.connected) {
      await api.disconnect().catch(() => {});
      return;
    }
    if (!selectedTarget) {
      notify('请先选择串口或扫描 BLE 设备', 'err');
      return;
    }
    setConnecting(true);
    try {
      await api.connect(mode, selectedTarget);
      notify(`已连接 ${selectedTarget}`, 'ok');
    } catch (e) {
      notify(e instanceof Error ? e.message : '连接失败', 'err');
    } finally {
      setConnecting(false);
    }
  };

  return (
    <div className="flex h-screen w-screen overflow-hidden bg-[var(--md-bg)] text-[var(--md-text)] transition-colors duration-200">
      {/* ================= M3 Left Navigation Rail (72px) ================= */}
      <aside className="flex w-[72px] shrink-0 flex-col items-center justify-between bg-[var(--md-surface)] py-3.5 shadow-[1px_0_0_var(--md-outline)]">
        {/* Top Brand FAB + Nav Destinations */}
        <div className="flex flex-col items-center gap-5">
          <div
            className="flex h-11 w-11 items-center justify-center rounded-[16px] bg-[var(--md-primary-container)] text-[var(--md-on-primary-container)] shadow-sm"
            title="LLC 数控电源控制台"
          >
            <Zap className="h-5 w-5" />
          </div>

          <nav className="flex flex-col items-center gap-3">
            <button
              onClick={() => setActiveTab('dashboard')}
              className="group flex flex-col items-center gap-1"
            >
              <span
                className={`flex h-8 w-14 items-center justify-center rounded-full transition-all ${
                  activeTab === 'dashboard'
                    ? 'bg-[var(--md-primary-container)] text-[var(--md-on-primary-container)]'
                    : 'text-[var(--md-text-muted)] group-hover:bg-[var(--md-surface-container)]'
                }`}
              >
                <Activity className="h-4 w-4" />
              </span>
              <span
                className={`text-[11px] font-medium ${
                  activeTab === 'dashboard'
                    ? 'font-semibold text-[var(--md-text)]'
                    : 'text-[var(--md-text-muted)]'
                }`}
              >
                监控台
              </span>
            </button>

            <button
              onClick={() => setActiveTab('calib')}
              className="group flex flex-col items-center gap-1"
            >
              <span
                className={`flex h-8 w-14 items-center justify-center rounded-full transition-all ${
                  activeTab === 'calib'
                    ? 'bg-[var(--md-primary-container)] text-[var(--md-on-primary-container)]'
                    : 'text-[var(--md-text-muted)] group-hover:bg-[var(--md-surface-container)]'
                }`}
              >
                <Wrench className="h-4 w-4" />
              </span>
              <span
                className={`text-[11px] font-medium ${
                  activeTab === 'calib'
                    ? 'font-semibold text-[var(--md-text)]'
                    : 'text-[var(--md-text-muted)]'
                }`}
              >
                校准
              </span>
            </button>

            <button
              onClick={() => setActiveTab('debug')}
              className="group flex flex-col items-center gap-1"
            >
              <span
                className={`flex h-8 w-14 items-center justify-center rounded-full transition-all ${
                  activeTab === 'debug'
                    ? 'bg-[var(--md-primary-container)] text-[var(--md-on-primary-container)]'
                    : 'text-[var(--md-text-muted)] group-hover:bg-[var(--md-surface-container)]'
                }`}
              >
                <Terminal className="h-4 w-4" />
              </span>
              <span
                className={`text-[11px] font-medium ${
                  activeTab === 'debug'
                    ? 'font-semibold text-[var(--md-text)]'
                    : 'text-[var(--md-text-muted)]'
                }`}
              >
                调试
              </span>
            </button>
          </nav>
        </div>

        {/* Bottom: Dynamic Seed Color Dots + Light/Dark Toggle */}
        <div className="flex flex-col items-center gap-3">
          <div className="flex flex-col items-center gap-1.5 rounded-full bg-[var(--md-surface-container)] p-1.5">
            {SEED_OPTIONS.map((opt) => (
              <button
                key={opt.id}
                onClick={() => setSeed(opt.id)}
                title={`动态配色：${opt.title}`}
                className={`h-4 w-4 rounded-full transition-transform ${
                  seed === opt.id ? 'scale-110 ring-2 ring-[var(--md-text)] ring-offset-2 ring-offset-[var(--md-surface-container)]' : 'opacity-70 hover:opacity-100'
                }`}
                style={{ backgroundColor: opt.color }}
              />
            ))}
          </div>

          <button
            onClick={() => setDark((d) => !d)}
            className="flex h-10 w-10 items-center justify-center rounded-full bg-[var(--md-surface-container)] text-[var(--md-text)] transition hover:bg-[var(--md-surface-container-high)] active:scale-95"
            title={dark ? '切换到浅色模式' : '切换到深色模式'}
          >
            {dark ? <Sun className="h-4 w-4" /> : <Moon className="h-4 w-4" />}
          </button>
        </div>
      </aside>

      {/* ================= Right Main Area ================= */}
      <div className="flex min-w-0 flex-1 flex-col">
        {/* M3 Top App Bar */}
        <header className="flex h-14 shrink-0 items-center justify-between gap-3 px-4">
          <div className="flex items-center gap-2.5">
            <h1 className="text-base font-bold tracking-tight text-[var(--md-text)]">
              LLC 数控电源控制台
            </h1>
            <span
              className={`inline-flex items-center gap-1.5 rounded-full px-3 py-1 text-xs font-medium ${
                status.connected
                  ? 'bg-emerald-500/15 text-emerald-700 dark:text-emerald-300'
                  : 'bg-[var(--md-surface-container)] text-[var(--md-text-muted)]'
              }`}
            >
              <span
                className={`h-2 w-2 rounded-full ${
                  status.connected ? 'animate-pulse bg-emerald-500' : 'bg-[var(--md-text-muted)]/50'
                }`}
              />
              {status.connected ? status.target : wsOnline ? '未连接' : '重连中'}
            </span>
            {status.connected && status.mode === 'ble' && status.ble_mtu && (
              <span
                className="hidden rounded-full bg-[var(--md-primary-container)] px-2.5 py-1 font-mono-num text-[11px] font-semibold text-[var(--md-on-primary-container)] sm:inline-flex"
                title={`设备 ATT_MTU=${status.ble_mtu}B · 最大载荷=${status.ble_max_payload ?? 20}B · 当前发送分片=${status.ble_tx_chunk ?? 20}B`}
              >
                MTU {status.ble_mtu} ({status.ble_tx_chunk ?? status.ble_max_payload ?? 20}B)
              </span>
            )}
          </div>

          {/* Unified M3 Pill Connection Bar */}
          <div className="flex max-w-2xl flex-1 items-center gap-1.5 rounded-full bg-[var(--md-surface)] p-1.5 shadow-[0_1px_3px_rgba(0,0,0,0.06)]">
            <div className="inline-flex rounded-full bg-[var(--md-surface-container)] p-0.5">
              <button
                onClick={() => handleModeChange('serial')}
                className={`inline-flex items-center gap-1 rounded-full px-3 py-1 text-xs font-medium transition ${
                  mode === 'serial'
                    ? 'bg-[var(--md-primary-container)] font-semibold text-[var(--md-on-primary-container)]'
                    : 'text-[var(--md-text-muted)] hover:text-[var(--md-text)]'
                }`}
              >
                <Usb className="h-3.5 w-3.5" />
                串口
              </button>
              <button
                onClick={() => handleModeChange('ble')}
                className={`inline-flex items-center gap-1 rounded-full px-3 py-1 text-xs font-medium transition ${
                  mode === 'ble'
                    ? 'bg-[var(--md-primary-container)] font-semibold text-[var(--md-on-primary-container)]'
                    : 'text-[var(--md-text-muted)] hover:text-[var(--md-text)]'
                }`}
              >
                <Bluetooth className="h-3.5 w-3.5" />
                BLE
              </button>
            </div>

            {mode === 'serial' ? (
              <select
                value={selectedTarget}
                onChange={(e) => setSelectedTarget(e.target.value)}
                disabled={status.connected}
                className="min-w-0 flex-1 bg-transparent px-2 py-1 text-xs font-medium text-[var(--md-text)] outline-none disabled:opacity-60"
              >
                {ports.length === 0 ? (
                  <option value="" className="bg-[var(--md-surface)]">未检测到串口</option>
                ) : (
                  ports.map((p) => (
                    <option key={p.device} value={p.device} className="bg-[var(--md-surface)]">
                      {p.label}
                    </option>
                  ))
                )}
              </select>
            ) : (
              <BleDevicePicker
                devices={bleDevices}
                selectedAddress={selectedTarget}
                onSelect={(addr) => setSelectedTarget(addr)}
                onQuickConnect={handleQuickConnectBle}
                onScan={scanBle}
                scanning={scanning}
                status={status}
                notify={notify}
              />
            )}

            <button
              onClick={mode === 'serial' ? refreshPorts : scanBle}
              disabled={scanning || status.connected}
              className="flex h-8 w-8 items-center justify-center rounded-full bg-[var(--md-surface-container)] text-[var(--md-text)] transition hover:bg-[var(--md-surface-container-high)] disabled:opacity-40"
              title={mode === 'serial' ? '刷新串口' : '扫描 BLE 设备'}
            >
              <RefreshCw className={`h-3.5 w-3.5 ${scanning ? 'animate-spin' : ''}`} />
            </button>

            <button
              onClick={handleToggleConnect}
              disabled={connecting}
              className={`inline-flex h-8 items-center gap-1.5 rounded-full px-4 text-xs font-semibold transition active:scale-95 disabled:opacity-50 ${
                status.connected
                  ? 'bg-rose-600 text-white hover:bg-rose-500'
                  : 'bg-[var(--md-primary)] text-[var(--md-on-primary)] hover:opacity-90'
              }`}
            >
              {status.connected ? (
                <>
                  <Unplug className="h-3.5 w-3.5" />
                  断开
                </>
              ) : (
                <>
                  <Plug className="h-3.5 w-3.5" />
                  {connecting ? '连接中' : '连接'}
                </>
              )}
            </button>
          </div>

          {/* Quick Actions */}
          <div className="flex items-center gap-1.5">
            <button
              onClick={() => api.queryTelemetry().catch((e) => notify(e.message, 'err'))}
              className="rounded-full bg-[var(--md-surface)] px-3.5 py-1.5 text-xs font-medium text-[var(--md-text)] shadow-[0_1px_3px_rgba(0,0,0,0.06)] transition hover:bg-[var(--md-surface-container)] active:scale-95"
            >
              查遥测
            </button>
            <button
              onClick={() => api.sysAction(3).catch((e) => notify(e.message, 'err'))}
              className="flex h-8 w-8 items-center justify-center rounded-full bg-[var(--md-surface)] text-[var(--md-text)] shadow-[0_1px_3px_rgba(0,0,0,0.06)] transition hover:bg-[var(--md-surface-container)] active:scale-95"
              title="设备诊断"
            >
              <Info className="h-4 w-4" />
            </button>
          </div>
        </header>

        {/* Full-Viewport Workspace */}
        <main className="min-h-0 flex-1 px-4 pb-4">
          {activeTab === 'dashboard' ? (
            <DashboardTab
              status={status}
              telemetry={telemetry}
              adcRaw={adcRaw}
              deviceInfo={deviceInfo}
              params={params}
              paramValues={paramValues}
              stats={stats}
              logs={logs}
              rawLogs={rawLogs}
              dark={dark}
              notify={notify}
              onOpenCalib={() => setActiveTab('calib')}
              onClearLogs={() => {
                setLogs([]);
                api.clearLogs('main').catch(() => {});
              }}
              onClearRawLogs={() => {
                setRawLogs([]);
                api.clearLogs('raw').catch(() => {});
              }}
            />
          ) : activeTab === 'calib' ? (
            <CalibTab
              status={status}
              telemetry={telemetry}
              adcRaw={adcRaw}
              deviceInfo={deviceInfo}
              paramValues={paramValues}
              sweepState={sweepState}
              dark={dark}
              notify={notify}
            />
          ) : (
            <DebugTab
              connected={status.connected}
              slots={customSlots}
              rawLogs={rawLogs}
              logs={logs}
              stats={stats}
              onSlotsChange={setCustomSlots}
              onClearRawLogs={() => {
                setRawLogs([]);
                api.clearLogs('raw').catch(() => {});
              }}
              onClearLogs={() => {
                setLogs([]);
                api.clearLogs('main').catch(() => {});
              }}
              notify={notify}
            />
          )}
        </main>
      </div>

      {/* M3 Snackbar Toast */}
      {toast && (
        <div
          className={`pointer-events-none fixed bottom-5 left-1/2 z-50 -translate-x-1/2 rounded-full px-4 py-2 text-xs font-medium shadow-lg ${
            toast.type === 'err'
              ? 'bg-rose-600 text-white'
              : 'bg-[var(--md-text)] text-[var(--md-bg)]'
          }`}
        >
          {toast.msg}
        </div>
      )}
    </div>
  );
}

export default App;
