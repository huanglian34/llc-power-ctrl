import type { BleDeviceItem, CustomSlot, SerialPortItem, SweepConfig, SweepState } from './types';

async function request<T>(url: string, options?: RequestInit): Promise<T> {
  const res = await fetch(url, {
    headers: { 'Content-Type': 'application/json' },
    ...options,
  });
  if (!res.ok) {
    let detail = `HTTP ${res.status}`;
    try {
      const data = await res.json();
      if (data?.detail) detail = String(data.detail);
    } catch {
      // ignore
    }
    throw new Error(detail);
  }
  return res.json() as Promise<T>;
}

export const api = {
  listPorts: () => request<{ ports: SerialPortItem[] }>('/api/ports'),
  scanBle: (timeout = 3.0) =>
    request<{ devices: BleDeviceItem[] }>(`/api/ble/scan?timeout=${timeout}`, { method: 'POST' }),
  getBleMtu: () =>
    request<{ ble_mtu: number; ble_max_payload: number; ble_tx_chunk: number }>('/api/ble/mtu'),
  negotiateBleMtu: (target_mtu?: number) =>
    request<{ ble_mtu: number; ble_max_payload: number; ble_tx_chunk: number; clamped: boolean }>(
      '/api/ble/mtu',
      { method: 'POST', body: JSON.stringify({ target_mtu: target_mtu ?? null }) }
    ),
  connect: (mode: 'serial' | 'ble', target: string, baudrate = 115200) =>
    request('/api/connect', {
      method: 'POST',
      body: JSON.stringify({ mode, target, baudrate }),
    }),
  disconnect: () => request('/api/disconnect', { method: 'POST' }),

  queryTelemetry: () => request('/api/cmd/telemetry', { method: 'POST' }),
  setPower: (on: boolean) =>
    request('/api/cmd/power', { method: 'POST', body: JSON.stringify({ on }) }),
  setVi: (vout?: number, iout?: number) =>
    request('/api/cmd/vi', { method: 'POST', body: JSON.stringify({ vout, iout }) }),
  setDac: (cv?: number, cc?: number) =>
    request('/api/cmd/dac', { method: 'POST', body: JSON.stringify({ cv, cc }) }),
  setFan: (manual: boolean, duty: number) =>
    request('/api/cmd/fan', { method: 'POST', body: JSON.stringify({ manual, duty }) }),
  sysAction: (action: number) =>
    request('/api/cmd/action', { method: 'POST', body: JSON.stringify({ action }) }),
  setStream: (interval_ms: number) =>
    request('/api/cmd/stream', { method: 'POST', body: JSON.stringify({ interval_ms }) }),
  paramGet: (paramId: number) => request(`/api/cmd/param/${paramId}`),
  paramSet: (param_id: number, value: number) =>
    request('/api/cmd/param', { method: 'POST', body: JSON.stringify({ param_id, value }) }),
  sendCustom: (mode: string, text: string, append_crlf = true) =>
    request('/api/cmd/custom', {
      method: 'POST',
      body: JSON.stringify({ mode, text, append_crlf }),
    }),
  saveCustomSlots: (slots: CustomSlot[]) =>
    request<{ slots: CustomSlot[] }>('/api/custom-slots', {
      method: 'PUT',
      body: JSON.stringify({ slots }),
    }),
  clearHistory: () => request('/api/history/clear', { method: 'POST' }),
  clearLogs: (target: 'main' | 'raw') =>
    request('/api/logs/clear', { method: 'POST', body: JSON.stringify({ target }) }),
  startSweep: (cfg: SweepConfig) =>
    request<SweepState>('/api/sweep/start', { method: 'POST', body: JSON.stringify(cfg) }),
  stopSweep: () => request<SweepState>('/api/sweep/stop', { method: 'POST' }),
};
