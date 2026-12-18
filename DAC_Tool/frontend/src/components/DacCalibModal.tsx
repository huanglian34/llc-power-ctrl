import { useEffect, useMemo, useState } from 'react';
import { AlertTriangle, CheckCircle2, RotateCcw, Save, Send, X } from 'lucide-react';
import { api } from '../api';

interface DacCalibModalProps {
  open: boolean;
  onClose: () => void;
  isStandby: boolean;
  adcCvMv: number | null;
  adcCcMv: number | null;
  paramValues: Record<string, number>;
  notify: (msg: string, type?: 'ok' | 'err') => void;
}

const PARAM_DAC_CV_GAIN = 0x06;
const PARAM_DAC_CV_OFFSET = 0x07;
const PARAM_DAC_CC_GAIN = 0x08;
const PARAM_DAC_CC_OFFSET = 0x09;
const SYS_ACT_SAVE_CALIB = 0x05;
const SYS_ACT_RESET_CALIB = 0x06;

interface ChannelDraft {
  setLowStr: string;
  measLowStr: string;
  setHighStr: string;
  measHighStr: string;
  activePoint: 'low' | 'high' | null;
  rawResetDone: boolean;
  savedOnce: boolean;
}

const createDefaultDraft = (): ChannelDraft => ({
  setLowStr: '0.2500',
  measLowStr: '',
  setHighStr: '2.2500',
  measHighStr: '',
  activePoint: null,
  rawResetDone: false,
  savedOnce: false,
});

export function DacCalibModal({
  open,
  onClose,
  isStandby,
  adcCvMv,
  adcCcMv,
  paramValues,
  notify,
}: DacCalibModalProps) {
  const [ch, setCh] = useState<'cv' | 'cc'>('cv');
  const [drafts, setDrafts] = useState<Record<'cv' | 'cc', ChannelDraft>>({
    cv: createDefaultDraft(),
    cc: createDefaultDraft(),
  });
  const [busy, setBusy] = useState(false);

  const cur = drafts[ch];
  const updateCur = (patch: Partial<ChannelDraft>) => {
    setDrafts((prev) => ({
      ...prev,
      [ch]: { ...prev[ch], ...patch },
    }));
  };

  const gainId = ch === 'cv' ? PARAM_DAC_CV_GAIN : PARAM_DAC_CC_GAIN;
  const offId = ch === 'cv' ? PARAM_DAC_CV_OFFSET : PARAM_DAC_CC_OFFSET;
  const curGain = paramValues[String(gainId)] ?? 10000;
  const curOffset = paramValues[String(offId)] ?? 0;
  const curAdcMv = ch === 'cv' ? adcCvMv : adcCcMv;

  // Read current calibration params from MCU whenever modal opens or channel switches
  useEffect(() => {
    if (!open) return;
    void api.paramGet(gainId).catch(() => {});
    void api.paramGet(offId).catch(() => {});
  }, [open, ch, gainId, offId]);

  const calc = useMemo(() => {
    const s1 = parseFloat(cur.setLowStr);
    const m1 = parseFloat(cur.measLowStr);
    const s2 = parseFloat(cur.setHighStr);
    const m2 = parseFloat(cur.measHighStr);
    if (
      Number.isNaN(s1) ||
      Number.isNaN(m1) ||
      Number.isNaN(s2) ||
      Number.isNaN(m2) ||
      s1 < 0 ||
      s2 > 2.5 ||
      s2 - s1 < 0.2 ||
      m2 - m1 < 0.2
    ) {
      return null;
    }

    const set1 = s1 * 10000;
    const set2 = s2 * 10000;
    const meas1 = m1 * 10000;
    const meas2 = m2 * 10000;

    // Hardware actual slope & error
    const hwSlope = (meas2 - meas1) / (set2 - set1);
    const hwErrPct = (hwSlope - 1) * 100;

    // Inverse compensation for firmware: V_cmd = V_target * gain_x10000 / 10000 + offset_01mv
    const gainX10000 = Math.round(((set2 - set1) / (meas2 - meas1)) * 10000);
    const offset01Mv = Math.round(set1 - (gainX10000 / 10000) * meas1);
    const valid =
      gainX10000 >= 8500 &&
      gainX10000 <= 11500 &&
      offset01Mv >= -2000 &&
      offset01Mv <= 2000;

    return { hwErrPct, gainX10000, offset01Mv, valid };
  }, [cur.setLowStr, cur.measLowStr, cur.setHighStr, cur.measHighStr]);

  if (!open) return null;

  const outputPoint = async (which: 'low' | 'high') => {
    if (!isStandby) {
      notify('请先关闭主输出进入 STANDBY 待机态再校准', 'err');
      return;
    }
    const rawStr = which === 'low' ? cur.setLowStr : cur.setHighStr;
    const v = parseFloat(rawStr);
    if (Number.isNaN(v) || v < 0 || v > 2.5) {
      notify('设定值必须在 0 ~ 2.5 V 之间', 'err');
      return;
    }
    setBusy(true);
    try {
      // First time outputting a calibration point, temporarily clear gain/offset to measure raw hardware
      if (!cur.rawResetDone) {
        await api.paramSet(gainId, 10000);
        await api.paramSet(offId, 0);
      }
      if (ch === 'cv') {
        await api.setDac(v, undefined);
      } else {
        await api.setDac(undefined, v);
      }
      updateCur({ rawResetDone: true, activePoint: which, savedOnce: false });
      notify(`已输出 ${v.toFixed(4)} V（原始未校准态），请用万用表测量并填入右侧`, 'ok');
    } catch (e) {
      notify(e instanceof Error ? e.message : String(e), 'err');
    } finally {
      setBusy(false);
    }
  };

  const applyAndSave = async () => {
    if (!isStandby) {
      notify('请先关闭主输出进入 STANDBY 待机态再保存 Flash', 'err');
      return;
    }
    if (!calc || !calc.valid) {
      notify('计算出的系数超出安全范围 (Gain 0.85~1.15, Offset ±200mV)，请检查万用表读数', 'err');
      return;
    }
    setBusy(true);
    try {
      await api.paramSet(gainId, calc.gainX10000);
      await api.paramSet(offId, calc.offset01Mv);
      await api.sysAction(SYS_ACT_SAVE_CALIB);
      await api.paramGet(gainId);
      await new Promise((r) => setTimeout(r, 60));
      await api.paramGet(offId);
      updateCur({ savedOnce: true, rawResetDone: false });
      notify(
        `DAC_${ch.toUpperCase()} 校准已保存 Flash (G=${(calc.gainX10000 / 10000).toFixed(4)}, O=${(calc.offset01Mv / 10).toFixed(1)}mV)，请用下方「抽检」按钮复测`,
        'ok'
      );
    } catch (e) {
      notify(e instanceof Error ? e.message : String(e), 'err');
    } finally {
      setBusy(false);
    }
  };

  const verifyPoint = async (v: number) => {
    setBusy(true);
    try {
      if (ch === 'cv') await api.setDac(v, undefined);
      else await api.setDac(undefined, v);
      notify(`已输出验证点 ${v.toFixed(2)} V，请核对万用表读数`, 'ok');
    } catch (e) {
      notify(e instanceof Error ? e.message : String(e), 'err');
    } finally {
      setBusy(false);
    }
  };

  const resetDefaults = async () => {
    if (!isStandby) {
      notify('请先关闭主输出进入 STANDBY 待机态再恢复默认', 'err');
      return;
    }
    setBusy(true);
    try {
      await api.sysAction(SYS_ACT_RESET_CALIB);
      await api.paramGet(PARAM_DAC_CV_GAIN);
      await api.paramGet(PARAM_DAC_CV_OFFSET);
      await api.paramGet(PARAM_DAC_CC_GAIN);
      await api.paramGet(PARAM_DAC_CC_OFFSET);
      setDrafts({ cv: createDefaultDraft(), cc: createDefaultDraft() });
      notify('已恢复 DAC 出厂默认校准并保存到 Flash', 'ok');
    } catch (e) {
      notify(e instanceof Error ? e.message : String(e), 'err');
    } finally {
      setBusy(false);
    }
  };

  return (
    <div
      className="fixed inset-0 z-50 flex items-center justify-center bg-black/45 p-4 backdrop-blur-[2px]"
      onMouseDown={(e) => {
        if (e.target === e.currentTarget) onClose();
      }}
    >
      <div className="w-full max-w-[540px] rounded-[24px] bg-[var(--md-surface)] p-5 shadow-2xl">
        {/* Header */}
        <div className="mb-4 flex items-center justify-between">
          <div>
            <h2 className="text-base font-bold text-[var(--md-text)]">DAC 两点线性校准</h2>
            <p className="mt-0.5 text-xs text-[var(--md-text-muted)]">
              按「输出设定值 → 填入万用表实测值」两步完成线性误差补偿并掉电保存
            </p>
          </div>
          <button
            type="button"
            onClick={onClose}
            className="flex h-8 w-8 cursor-pointer items-center justify-center rounded-full bg-[var(--md-surface-container)] text-[var(--md-text-muted)] hover:bg-[var(--md-surface-container-high)] hover:text-[var(--md-text)]"
          >
            <X className="h-4 w-4" />
          </button>
        </div>

        {/* Channel Switcher + Current MCU Calib Info */}
        <div className="mb-3 flex flex-wrap items-center justify-between gap-2 rounded-[16px] bg-[var(--md-surface-container)] p-2">
          <div className="inline-flex rounded-full bg-[var(--md-surface)] p-0.5 text-xs">
            {(
              [
                ['cv', 'DAC_CV (PA8 / 电压)'],
                ['cc', 'DAC_CC (PA9 / 限流)'],
              ] as const
            ).map(([k, title]) => (
              <button
                key={k}
                type="button"
                onClick={() => setCh(k)}
                className={`cursor-pointer rounded-full px-3 py-1 font-semibold transition ${
                  ch === k
                    ? 'bg-[var(--md-primary)] text-[var(--md-on-primary)]'
                    : 'text-[var(--md-text-muted)] hover:text-[var(--md-text)]'
                }`}
              >
                {title}
              </button>
            ))}
          </div>
          <div className="px-2 font-mono-num text-[11px] text-[var(--md-text-muted)]">
            当前已存: <strong className="text-[var(--md-text)]">G={(curGain / 10000).toFixed(4)}</strong> ·{' '}
            <strong className="text-[var(--md-text)]">O={(curOffset / 10).toFixed(1)}mV</strong>
          </div>
        </div>

        {/* Standby Warning */}
        {!isStandby && (
          <div className="mb-3 flex items-center gap-2 rounded-[14px] bg-amber-500/15 px-3 py-2 text-xs font-medium text-amber-700 dark:text-amber-300">
            <AlertTriangle className="h-4 w-4 shrink-0" />
            <span>请先点击主界面的「关闭输出 OFF」进入 STANDBY 待机态，再执行校准和写 Flash。</span>
          </div>
        )}

        {/* Two-Point Table: Setting Value <-> Multimeter Actual Value */}
        <div className="mb-3 overflow-hidden rounded-[16px] border border-[var(--md-outline)]">
          <div className="grid grid-cols-12 bg-[var(--md-surface-container)] px-3 py-2 text-[11px] font-semibold text-[var(--md-text-muted)]">
            <div className="col-span-2">校准点</div>
            <div className="col-span-3">设定值 (V)</div>
            <div className="col-span-2 text-center">下发</div>
            <div className="col-span-5">万用表实测值 (V)</div>
          </div>

          {/* Row 1: Low Point */}
          <div
            className={`grid grid-cols-12 items-center gap-2 border-t border-[var(--md-outline)] px-3 py-2.5 ${
              cur.activePoint === 'low' ? 'bg-emerald-500/8' : ''
            }`}
          >
            <div className="col-span-2 text-xs font-semibold text-[var(--md-text)]">
              第 1 点
              <div className="text-[10px] font-normal text-[var(--md-text-muted)]">低点</div>
            </div>
            <div className="col-span-3">
              <input
                type="text"
                inputMode="decimal"
                value={cur.setLowStr}
                onChange={(e) => updateCur({ setLowStr: e.target.value })}
                className="h-8 w-full rounded-full bg-[var(--md-surface-container)] px-3 text-right font-mono-num text-xs font-semibold text-[var(--md-text)] outline-none focus:ring-2 focus:ring-[var(--md-primary)]"
              />
            </div>
            <div className="col-span-2 flex justify-center">
              <button
                type="button"
                disabled={busy || !isStandby}
                onClick={() => void outputPoint('low')}
                className="inline-flex h-8 cursor-pointer items-center gap-1 rounded-full bg-[var(--md-primary-container)] px-3 text-xs font-semibold text-[var(--md-on-primary-container)] transition hover:opacity-90 disabled:opacity-45"
              >
                <Send className="h-3 w-3" />
                输出
              </button>
            </div>
            <div className="col-span-5 flex items-center gap-1.5">
              <input
                type="text"
                inputMode="decimal"
                value={cur.measLowStr}
                onChange={(e) => updateCur({ measLowStr: e.target.value })}
                placeholder="输入万用表读数"
                className="h-8 min-w-0 flex-1 rounded-full bg-[var(--md-surface-container)] px-3 text-right font-mono-num text-xs font-semibold text-[var(--md-text)] outline-none focus:ring-2 focus:ring-[var(--md-primary)]"
              />
              <button
                type="button"
                disabled={curAdcMv === null}
                onClick={() =>
                  curAdcMv !== null && updateCur({ measLowStr: (curAdcMv / 1000).toFixed(4) })
                }
                className="h-8 shrink-0 cursor-pointer rounded-full bg-[var(--md-surface-container)] px-2 text-[10px] font-medium text-[var(--md-text-muted)] hover:bg-[var(--md-surface-container-high)] hover:text-[var(--md-text)] disabled:opacity-40"
                title={curAdcMv !== null ? `当前片内 ADC 回采: ${(curAdcMv / 1000).toFixed(3)}V` : '无回采数据'}
              >
                填回采
              </button>
            </div>
          </div>

          {/* Row 2: High Point */}
          <div
            className={`grid grid-cols-12 items-center gap-2 border-t border-[var(--md-outline)] px-3 py-2.5 ${
              cur.activePoint === 'high' ? 'bg-emerald-500/8' : ''
            }`}
          >
            <div className="col-span-2 text-xs font-semibold text-[var(--md-text)]">
              第 2 点
              <div className="text-[10px] font-normal text-[var(--md-text-muted)]">高点</div>
            </div>
            <div className="col-span-3">
              <input
                type="text"
                inputMode="decimal"
                value={cur.setHighStr}
                onChange={(e) => updateCur({ setHighStr: e.target.value })}
                className="h-8 w-full rounded-full bg-[var(--md-surface-container)] px-3 text-right font-mono-num text-xs font-semibold text-[var(--md-text)] outline-none focus:ring-2 focus:ring-[var(--md-primary)]"
              />
            </div>
            <div className="col-span-2 flex justify-center">
              <button
                type="button"
                disabled={busy || !isStandby}
                onClick={() => void outputPoint('high')}
                className="inline-flex h-8 cursor-pointer items-center gap-1 rounded-full bg-[var(--md-primary-container)] px-3 text-xs font-semibold text-[var(--md-on-primary-container)] transition hover:opacity-90 disabled:opacity-45"
              >
                <Send className="h-3 w-3" />
                输出
              </button>
            </div>
            <div className="col-span-5 flex items-center gap-1.5">
              <input
                type="text"
                inputMode="decimal"
                value={cur.measHighStr}
                onChange={(e) => updateCur({ measHighStr: e.target.value })}
                placeholder="输入万用表读数"
                className="h-8 min-w-0 flex-1 rounded-full bg-[var(--md-surface-container)] px-3 text-right font-mono-num text-xs font-semibold text-[var(--md-text)] outline-none focus:ring-2 focus:ring-[var(--md-primary)]"
              />
              <button
                type="button"
                disabled={curAdcMv === null}
                onClick={() =>
                  curAdcMv !== null && updateCur({ measHighStr: (curAdcMv / 1000).toFixed(4) })
                }
                className="h-8 shrink-0 cursor-pointer rounded-full bg-[var(--md-surface-container)] px-2 text-[10px] font-medium text-[var(--md-text-muted)] hover:bg-[var(--md-surface-container-high)] hover:text-[var(--md-text)] disabled:opacity-40"
                title={curAdcMv !== null ? `当前片内 ADC 回采: ${(curAdcMv / 1000).toFixed(3)}V` : '无回采数据'}
              >
                填回采
              </button>
            </div>
          </div>
        </div>

        {/* Calculation Result Preview */}
        <div className="mb-3 rounded-[16px] bg-[var(--md-surface-container)] px-3.5 py-2.5 text-xs">
          {calc ? (
            <div className="flex flex-wrap items-center justify-between gap-2">
              <div>
                <span className="text-[var(--md-text-muted)]">测得线性偏差：</span>
                <span className="font-mono-num font-bold text-[var(--md-text)]">
                  {calc.hwErrPct >= 0 ? '+' : ''}
                  {calc.hwErrPct.toFixed(2)}%
                </span>
              </div>
              <div className="font-mono-num">
                <span className="text-[var(--md-text-muted)]">补偿系数：</span>
                <span className={calc.valid ? 'font-bold text-emerald-700 dark:text-emerald-400' : 'font-bold text-rose-600'}>
                  Gain = {(calc.gainX10000 / 10000).toFixed(4)} ({calc.gainX10000})，Offset ={' '}
                  {calc.offset01Mv >= 0 ? '+' : ''}
                  {(calc.offset01Mv / 10).toFixed(1)} mV
                </span>
              </div>
              {!calc.valid && (
                <div className="w-full text-[11px] font-medium text-rose-600">
                  系数超出安全限幅 (Gain 0.85~1.15，Offset ±200mV)，请检查设定值与万用表单位是否为 V。
                </div>
              )}
            </div>
          ) : (
            <div className="text-[var(--md-text-muted)]">
              操作提示：先点第 1 点「输出」→ 填入万用表实测电压 → 再点第 2 点「输出」→ 填入实测电压，即可自动算出补偿系数。
            </div>
          )}
        </div>

        {/* Post-calibration quick verification */}
        {cur.savedOnce && (
          <div className="mb-3 flex flex-wrap items-center justify-between gap-2 rounded-[14px] bg-emerald-500/12 px-3 py-2 text-xs">
            <span className="inline-flex items-center gap-1.5 font-semibold text-emerald-700 dark:text-emerald-300">
              <CheckCircle2 className="h-4 w-4" />
              校准已生效！用此处抽检复测（勿再点上方「输出」）：
            </span>
            <div className="flex flex-wrap items-center gap-1.5">
              {[0.25, 0.5, 1.25, 2.0, 2.25].map((v) => (
                <button
                  key={v}
                  type="button"
                  disabled={busy}
                  onClick={() => void verifyPoint(v)}
                  className="cursor-pointer rounded-full bg-[var(--md-surface)] px-2.5 py-0.5 font-mono-num text-xs font-semibold text-[var(--md-text)] shadow-xs hover:bg-[var(--md-primary-container)]"
                >
                  测 {v.toFixed(2)}V
                </button>
              ))}
            </div>
          </div>
        )}

        {/* Footer Actions */}
        <div className="flex items-center justify-between pt-1">
          <button
            type="button"
            disabled={busy || !isStandby}
            onClick={() => void resetDefaults()}
            className="inline-flex h-9 cursor-pointer items-center gap-1.5 rounded-full bg-[var(--md-surface-container)] px-3.5 text-xs font-medium text-[var(--md-text-muted)] transition hover:bg-rose-500/15 hover:text-rose-600 disabled:opacity-45"
          >
            <RotateCcw className="h-3.5 w-3.5" />
            恢复出厂默认
          </button>

          <div className="flex items-center gap-2">
            <button
              type="button"
              onClick={onClose}
              className="h-9 cursor-pointer rounded-full bg-[var(--md-surface-container)] px-4 text-xs font-medium text-[var(--md-text)] hover:bg-[var(--md-surface-container-high)]"
            >
              关闭
            </button>
            <button
              type="button"
              disabled={busy || !isStandby || !calc || !calc.valid}
              onClick={() => void applyAndSave()}
              className="inline-flex h-9 cursor-pointer items-center gap-1.5 rounded-full bg-[var(--md-primary)] px-4 text-xs font-semibold text-[var(--md-on-primary)] transition hover:opacity-90 disabled:opacity-45"
            >
              <Save className="h-3.5 w-3.5" />
              写入并存 Flash
            </button>
          </div>
        </div>
      </div>
    </div>
  );
}
