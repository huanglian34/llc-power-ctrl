export interface ConnectionStatus {
  connected: boolean;
  mode: 'serial' | 'ble';
  target: string;
  ble_available: boolean;
  ble_mtu?: number | null;
  ble_max_payload?: number;
  ble_tx_chunk?: number;
  ble_notify_uuid?: string | null;
  ble_write_uuid?: string | null;
}

export interface DeviceInfo {
  proto_ver: string;
  fw_ver: string;
  vout_min_v: number;
  vout_max_v: number;
  iout_max_a: number;
  dcv_mv: number;
  dcc_mv: number;
  izero: number;
}

export interface Telemetry {
  vout: number | null;
  iout: number | null;
  power: number | null;
  dac_cv: number | null;
  dac_cc: number | null;
  ta: number | null;
  tb: number | null;
  state_code: number;
  state: string;
  cc_mode: boolean;
  fan_manual: boolean;
  fan: number | null;
  faults: string[];
  flags: number;
}

export interface AdcRaw {
  vout: number | null;
  dac_cv: number | null;
  iout: number | null;
  dac_cc: number | null;
  temp_a: number | null;
  temp_b: number | null;
}

export interface HistoryPoint {
  t: number;
  ts: string;
  vout: number;
  iout: number;
  power: number;
  ta: number | null;
  tb: number | null;
  fan: number | null;
}

export interface ParamDef {
  id: number;
  name: string;
  default: number;
  unit: string;
}

export interface Stats {
  tx_count: number;
  rx_count: number;
  tx_bytes: number;
  rx_bytes: number;
  crc_errors: number;
}

export interface LogEntry {
  ts: string;
  msg: string;
  level: 'info' | 'ok' | 'err' | 'warn';
}

export interface RawLogEntry {
  ts: string;
  dir: 'TX' | 'RX';
  len: number;
  hex: string;
  ascii: string;
}

export interface CustomSlot {
  name: string;
  mode: 'FRAME' | 'HEX' | 'ASCII';
  data: string;
}

export interface SerialPortItem {
  device: string;
  description: string;
  label: string;
}

export interface BleMfgDataItem {
  company_id: string;
  hex: string;
  ascii: string;
  len: number;
}

export interface BleServiceDataItem {
  uuid: string;
  short_uuid: string;
  hex: string;
  ascii: string;
  len: number;
}

export interface BleDeviceItem {
  name: string;
  local_name?: string;
  address: string;
  rssi: number;
  tx_power?: number | null;
  service_uuids?: string[];
  short_uuids?: string[];
  manufacturer_data?: BleMfgDataItem[];
  service_data?: BleServiceDataItem[];
  recommended?: boolean;
  label: string;
}

export interface SweepConfig {
  channel: 'cv' | 'cc' | 'both';
  start_v: number;
  stop_v: number;
  step_v: number;
  settle_ms: number;
  samples_per_point: number;
  threshold_mv: number;
}

export interface SweepPoint {
  idx: number;
  channel: 'cv' | 'cc';
  set_v: number;
  set_mv: number;
  adc_raw: number;
  meas_mv: number;
  err_mv: number;
  passed: boolean;
}

export interface SweepSummary {
  passed: boolean;
  count: number;
  pass_count: number;
  threshold_mv: number;
  max_abs_err_mv: number;
  max_err_mv: number;
  max_err_at_v: number;
  max_err_ch: 'cv' | 'cc';
  avg_abs_err_mv: number;
  rmse_mv: number;
}

export interface SweepState {
  running: boolean;
  config: SweepConfig | null;
  progress: number;
  total: number;
  current_channel: 'cv' | 'cc' | null;
  current_set_v: number | null;
  results: SweepPoint[];
  summary: SweepSummary | null;
  error: string | null;
}

export interface AppSnapshot {
  status: ConnectionStatus;
  device_info: DeviceInfo;
  telemetry: Telemetry;
  adc_raw: AdcRaw;
  params: ParamDef[];
  param_values: Record<string, number>;
  stats: Stats;
  history: HistoryPoint[];
  logs: LogEntry[];
  raw_logs: RawLogEntry[];
  custom_slots: CustomSlot[];
  sweep?: SweepState;
}
