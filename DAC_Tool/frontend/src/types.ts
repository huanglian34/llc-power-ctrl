export interface ConnectionStatus {
  connected: boolean;
  mode: 'serial' | 'ble';
  target: string;
  ble_available: boolean;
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

export interface BleDeviceItem {
  name: string;
  address: string;
  rssi: number;
  label: string;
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
}
