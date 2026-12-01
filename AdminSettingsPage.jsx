import React, { useState, useEffect } from 'react';
import {
  Sliders,
  Save,
  RefreshCw,
  Loader2,
  CheckCircle2,
  AlertCircle,
  AlertTriangle,
  Clock,
  ShieldAlert,
  CalendarCheck2,
  CalendarOff,
  Plus,
  Trash2,
} from 'lucide-react';
import {
  getAdminSystemSettings,
  updateSystemSetting,
  groupSystemSettingsByCategory,
  DEFAULT_LIBRARY_OPERATING_HOURS,
  normalizeLibraryOperatingHoursPolicy,
  updateLibraryOperatingHours,
} from '../../services/systemSettingsService';

/**
 * Vista Administrativa: Reglas Configurables del Sistema (/admin/settings) (HU040.10)
 * - Agrupa las reglas operativas en: Reservas, No-Show y Restricciones, y Lista de espera.
 * - Muestra etiqueta amigable, descripción, rango permitido, valor actual e input numérico.
 * - No expone claves técnicas como elemento principal ni almacena secretos (HU040.10, HU040.15).
 */
export default function AdminSettingsPage() {
  const [settings, setSettings] = useState([]);
  const [draftValues, setDraftValues] = useState({});
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState(null);
  const [savingKey, setSavingKey] = useState(null);
  const [feedback, setFeedback] = useState(null);

  // Estado de Horario Operativo de Biblioteca y Feriados (Mejora HU040)
  const [operatingHours, setOperatingHours] = useState(() =>
    normalizeLibraryOperatingHoursPolicy(DEFAULT_LIBRARY_OPERATING_HOURS)
  );
  const [newHolidayDate, setNewHolidayDate] = useState('');
  const [newHolidayName, setNewHolidayName] = useState('');
  const [savingHours, setSavingHours] = useState(false);
  const [hoursFeedback, setHoursFeedback] = useState(null);
  const [affectedReservationsInfo, setAffectedReservationsInfo] = useState(null);

  const loadSettings = async () => {
    setLoading(true);
    setError(null);
    const res = await getAdminSystemSettings();

    if (!res.success) {
      setError(res.error || 'No fue posible cargar las reglas configurables del sistema.');
    } else {
      const list = res.data || [];
      setSettings(list);
      const nextDrafts = {};
      list.forEach((item) => {
        nextDrafts[item.key] = String(item.value);
      });
      setDraftValues(nextDrafts);
      if (res.operatingHours) {
        setOperatingHours(normalizeLibraryOperatingHoursPolicy(res.operatingHours));
      }
    }
    setLoading(false);
  };

  useEffect(() => {
    loadSettings();
  }, []);

  const currentSettingsMap = settings.reduce((acc, item) => {
    acc[item.key] = item.value;
    return acc;
  }, {});

  const handleSaveSetting = async (item) => {
    if (!item?.key) return;
    setSavingKey(item.key);
    setFeedback(null);

    const rawInput = draftValues[item.key];
    const res = await updateSystemSetting(item.key, rawInput, {
      ...currentSettingsMap,
      [item.key]: rawInput,
    });

    if (!res.success) {
      setFeedback({
        type: 'error',
        key: item.key,
        message: res.error || 'No fue posible guardar la configuración.',
      });
    } else {
      const updatedItem = res.data;
      setSettings((prev) =>
        prev.map((s) => (s.key === item.key ? { ...s, ...updatedItem } : s))
      );
      setDraftValues((prev) => ({
        ...prev,
        [item.key]: String(updatedItem.value),
      }));
      setFeedback({
        type: 'success',
        key: item.key,
        message: `Se actualizó "${item.label}" a ${updatedItem.value} ${item.unit}.`,
      });
    }
    setSavingKey(null);
  };

  const groupedCategories = groupSystemSettingsByCategory(settings);

  const handleDayScheduleChange = (dayKey, field, value) => {
    setOperatingHours((prev) => ({
      ...prev,
      [dayKey]: {
        ...prev[dayKey],
        [field]: value,
      },
    }));
    setHoursFeedback(null);
  };

  const handleAddHoliday = () => {
    const cleanDate = String(newHolidayDate || '').trim();
    const cleanName = String(newHolidayName || '').trim();
    if (!cleanDate || !cleanName) {
      setHoursFeedback({
        type: 'error',
        message: 'Indica la fecha y el motivo del feriado o cierre especial antes de agregarlo.',
      });
      return;
    }
    if (cleanName.length < 2) {
      setHoursFeedback({
        type: 'error',
        message: 'El motivo del feriado debe tener al menos 2 caracteres.',
      });
      return;
    }
    setOperatingHours((prev) => {
      const filtered = (prev.holidays || []).filter((h) => h.date !== cleanDate);
      const nextHolidays = [...filtered, { date: cleanDate, name: cleanName }].sort((a, b) =>
        a.date.localeCompare(b.date)
      );
      return {
        ...prev,
        holidays: nextHolidays,
      };
    });
    setNewHolidayDate('');
    setNewHolidayName('');
    setHoursFeedback(null);
  };

  const handleRemoveHoliday = (dateToRemove) => {
    setOperatingHours((prev) => ({
      ...prev,
      holidays: (prev.holidays || []).filter((h) => h.date !== dateToRemove),
    }));
    setHoursFeedback(null);
  };

  const handleSaveOperatingHours = async () => {
    setSavingHours(true);
    setHoursFeedback(null);
    setAffectedReservationsInfo(null);

    const res = await updateLibraryOperatingHours(operatingHours, currentSettingsMap);

    if (!res.success) {
      setHoursFeedback({
        type: 'error',
        message: res.error || 'No fue posible guardar el horario operativo de la biblioteca.',
      });
    } else {
      setOperatingHours(res.data);
      setHoursFeedback({
        type: 'success',
        message:
          'Se actualizó correctamente el horario operativo de biblioteca y el registro de feriados.',
      });
      if (res.affected_reservations_count > 0) {
        setAffectedReservationsInfo({
          count: res.affected_reservations_count,
          items: res.affected_reservations || [],
        });
      }
    }
    setSavingHours(false);
  };

  const getCategoryIcon = (categoryId) => {
    if (categoryId === 'reservations') return <CalendarCheck2 className="w-5 h-5 text-[#1C22CF]" />;
    if (categoryId === 'no_show') return <ShieldAlert className="w-5 h-5 text-[#DC2626]" />;
    return <Clock className="w-5 h-5 text-[#D97706]" />;
  };

  return (
    <div className="space-y-6 animate-fadeIn">
      {/* Encabezado */}
      <div className="bg-[#FFFFFF] rounded-2xl border border-[#E2E6F0] p-6 flex flex-col sm:flex-row sm:items-center justify-between gap-4 shadow-sm">
        <div>
          <h1 className="text-xl sm:text-2xl font-bold text-[#070B75] tracking-tight flex items-center gap-2.5">
            <Sliders className="w-6 h-6 text-[#1C22CF]" />
            <span>Reglas del Sistema</span>
          </h1>
          <p className="text-[#6B7280] text-xs sm:text-sm mt-1">
            Parametrización operativa en tiempo real para reservas, control de inasistencias (No-Show) y lista de espera.
          </p>
        </div>

        <button
          type="button"
          onClick={loadSettings}
          className="inline-flex items-center gap-2 px-3.5 py-2 rounded-lg bg-[#FFFFFF] hover:bg-[#EEF1F8] text-[#070B75] text-xs font-semibold border border-[#D9DEEA] transition-colors self-start sm:self-auto"
        >
          <RefreshCw className="w-3.5 h-3.5 text-[#1C22CF]" />
          <span>Recargar valores</span>
        </button>
      </div>

      {feedback && (
        <div
          data-testid={`setting-feedback-${feedback.type}`}
          className={`p-4 rounded-xl border text-xs font-semibold flex items-center gap-2 ${
            feedback.type === 'success'
              ? 'bg-[#16A34A]/10 border-[#16A34A]/25 text-[#16A34A]'
              : 'bg-[#DC2626]/10 border-[#DC2626]/25 text-[#DC2626]'
          }`}
        >
          {feedback.type === 'success' ? (
            <CheckCircle2 className="w-4 h-4 flex-shrink-0" />
          ) : (
            <AlertCircle className="w-4 h-4 flex-shrink-0" />
          )}
          <span>{feedback.message}</span>
        </div>
      )}

      {loading ? (
        <div className="py-12 text-center text-[#6B7280] text-xs">
          <Loader2 className="w-8 h-8 animate-spin mx-auto text-[#1C22CF] mb-2" />
          <p>Cargando reglas operativas del sistema...</p>
        </div>
      ) : error ? (
        <div
          data-testid="admin-settings-error"
          className="bg-[#DC2626]/10 border border-[#DC2626]/25 p-6 rounded-xl text-center text-[#DC2626] text-xs font-semibold"
        >
          {error}
        </div>
      ) : (
        <div className="space-y-6">
          {groupedCategories.map((group) => (
            <div
              key={group.id}
              data-testid={`settings-category-${group.id}`}
              className="bg-[#FFFFFF] rounded-2xl border border-[#E2E6F0] p-6 space-y-4 shadow-sm"
            >
              <div className="border-b border-[#E2E6F0] pb-3 flex items-start gap-3">
                <div className="w-9 h-9 rounded-xl bg-[#EEF1F8] border border-[#D9DEEA] flex items-center justify-center flex-shrink-0">
                  {getCategoryIcon(group.id)}
                </div>
                <div>
                  <h2 className="text-base font-bold text-[#070B75]">{group.title}</h2>
                  <p className="text-xs text-[#6B7280] mt-0.5">{group.description}</p>
                </div>
              </div>

              <div className="divide-y divide-[#E2E6F0]">
                {group.items.map((item) => {
                  const draftVal = draftValues[item.key] ?? String(item.value);
                  const isSaving = savingKey === item.key;

                  return (
                    <div
                      key={item.key}
                      data-testid={`setting-row-${item.key}`}
                      className="py-4 first:pt-1 last:pb-1 flex flex-col md:flex-row md:items-center justify-between gap-4"
                    >
                      <div className="space-y-1 max-w-2xl">
                        <h3 className="text-sm font-bold text-[#1F2937]">{item.label}</h3>
                        <p className="text-xs text-[#6B7280]">{item.description}</p>
                        <div className="flex flex-wrap items-center gap-3 text-[11px] text-[#6B7280] pt-0.5">
                          <span>
                            Rango permitido: {item.min} – {item.max} {item.unit}
                          </span>
                          <span>•</span>
                          <span className="text-[#070B75] font-semibold">Valor actual: {item.value} {item.unit}</span>
                          {item.updated_at_sv && (
                            <>
                              <span>•</span>
                              <span>Última actualización: {item.updated_at_sv}</span>
                            </>
                          )}
                        </div>
                      </div>

                      <div className="flex items-center gap-2.5 flex-shrink-0">
                        <div className="flex items-center gap-1.5">
                          <input
                            type="number"
                            data-testid={`setting-input-${item.key}`}
                            aria-label={item.label}
                            min={item.min}
                            max={item.max}
                            step={1}
                            value={draftVal}
                            onChange={(e) =>
                              setDraftValues((prev) => ({
                                ...prev,
                                [item.key]: e.target.value,
                              }))
                            }
                            className="w-24 px-3 py-2 rounded-lg bg-[#FFFFFF] border border-[#D9DEEA] text-[#1F2937] text-xs font-bold text-right focus:outline-none focus:ring-2 focus:ring-[#1C22CF]/30 focus:border-[#1C22CF]"
                          />
                          <span className="text-xs text-[#6B7280] font-medium min-w-14">
                            {item.unit}
                          </span>
                        </div>

                        <button
                          type="button"
                          data-testid={`setting-save-btn-${item.key}`}
                          disabled={isSaving}
                          onClick={() => handleSaveSetting(item)}
                          className="inline-flex items-center gap-1.5 px-3.5 py-2 rounded-lg bg-[#1C22CF] hover:bg-[#161BB0] text-white text-xs font-semibold transition-colors disabled:opacity-50"
                        >
                          {isSaving ? (
                            <Loader2 className="w-3.5 h-3.5 animate-spin" />
                          ) : (
                            <Save className="w-3.5 h-3.5" />
                          )}
                          <span>Guardar</span>
                        </button>
                      </div>
                    </div>
                  );
                })}
              </div>
            </div>
          ))}

          {/* Sección HU040: Horario Operativo de Biblioteca y Feriados */}
          <div
            data-testid="settings-category-operating_hours"
            className="bg-[#FFFFFF] rounded-2xl border border-[#E2E6F0] p-6 space-y-5 shadow-sm"
          >
            <div className="border-b border-[#E2E6F0] pb-3 flex flex-col sm:flex-row sm:items-center justify-between gap-3">
              <div className="flex items-start gap-3">
                <div className="w-9 h-9 rounded-xl bg-[#EEF1F8] border border-[#D9DEEA] flex items-center justify-center flex-shrink-0">
                  <Clock className="w-5 h-5 text-[#1C22CF]" />
                </div>
                <div>
                  <h2 className="text-base font-bold text-[#070B75]">
                    Horario Operativo de Biblioteca y Feriados
                  </h2>
                  <p className="text-xs text-[#6B7280] mt-0.5">
                    Define los intervalos reservables en zona horaria America/El_Salvador y los cierres de jornada completa por feriado. Las reservas existentes nunca se cancelan automáticamente.
                  </p>
                </div>
              </div>

              <button
                type="button"
                data-testid="save-operating-hours-btn"
                disabled={savingHours}
                onClick={handleSaveOperatingHours}
                className="inline-flex items-center gap-1.5 px-4 py-2 rounded-lg bg-[#1C22CF] hover:bg-[#161BB0] text-white text-xs font-semibold transition-colors disabled:opacity-50 self-start sm:self-auto"
              >
                {savingHours ? (
                  <Loader2 className="w-3.5 h-3.5 animate-spin" />
                ) : (
                  <Save className="w-3.5 h-3.5" />
                )}
                <span>Guardar horario y feriados</span>
              </button>
            </div>

            {hoursFeedback && (
              <div
                data-testid={`operating-hours-feedback-${hoursFeedback.type}`}
                className={`p-3.5 rounded-xl border text-xs font-semibold flex items-center gap-2 ${
                  hoursFeedback.type === 'success'
                    ? 'bg-[#16A34A]/10 border-[#16A34A]/25 text-[#16A34A]'
                    : 'bg-[#DC2626]/10 border-[#DC2626]/25 text-[#DC2626]'
                }`}
              >
                {hoursFeedback.type === 'success' ? (
                  <CheckCircle2 className="w-4 h-4 flex-shrink-0" />
                ) : (
                  <AlertCircle className="w-4 h-4 flex-shrink-0" />
                )}
                <span>{hoursFeedback.message}</span>
              </div>
            )}

            {affectedReservationsInfo && affectedReservationsInfo.count > 0 && (
              <div
                data-testid="operating-hours-affected-warning"
                className="p-4 rounded-xl bg-amber-50 border border-amber-200 text-amber-900 text-xs space-y-2"
              >
                <div className="flex items-start gap-2.5">
                  <AlertTriangle className="w-4 h-4 text-amber-600 mt-0.5 flex-shrink-0" />
                  <div>
                    <p className="font-bold">
                      Atención: existen {affectedReservationsInfo.count}{' '}
                      {affectedReservationsInfo.count === 1
                        ? 'reserva activa afectada'
                        : 'reservas activas afectadas'}{' '}
                      por el nuevo horario o feriado.
                    </p>
                    <p className="text-amber-800 mt-0.5">
                      Conforme a las reglas operativas, ninguna reserva existente fue cancelada ni modificada automáticamente. Revísalas desde Gestión de Reservas si requieren coordinación.
                    </p>
                  </div>
                </div>
                {affectedReservationsInfo.items.length > 0 && (
                  <ul className="pl-6 list-disc space-y-1 text-[11px] text-amber-900">
                    {affectedReservationsInfo.items.slice(0, 5).map((r) => (
                      <li key={r.id}>
                        <strong>{r.codigo_validacion || r.id}</strong> — {r.cubiculo_nombre || r.cubiculo_codigo || 'Cubículo'} ({r.fecha} {r.hora_inicio}–{r.hora_fin})
                      </li>
                    ))}
                  </ul>
                )}
              </div>
            )}

            {/* Bloques por tipo de día */}
            <div className="divide-y divide-[#E2E6F0]">
              {[
                {
                  key: 'weekdays',
                  title: 'Lunes a viernes',
                  subtitle: 'Jornada ordinaria entre semana',
                },
                {
                  key: 'saturday',
                  title: 'Sábados',
                  subtitle: 'Jornada sabatina de biblioteca',
                },
                {
                  key: 'sunday',
                  title: 'Domingos',
                  subtitle: 'Por defecto cerrado para reservas',
                },
              ].map((dayItem) => {
                const cfg = operatingHours[dayItem.key] || DEFAULT_LIBRARY_OPERATING_HOURS[dayItem.key];
                return (
                  <div
                    key={dayItem.key}
                    data-testid={`operating-day-row-${dayItem.key}`}
                    className="py-3.5 flex flex-col sm:flex-row sm:items-center justify-between gap-3"
                  >
                    <div>
                      <h3 className="text-sm font-bold text-[#1F2937]">{dayItem.title}</h3>
                      <p className="text-xs text-[#6B7280]">{dayItem.subtitle}</p>
                    </div>

                    <div className="flex flex-wrap items-center gap-3">
                      <label className="inline-flex items-center gap-2 text-xs font-semibold text-[#070B75] cursor-pointer">
                        <input
                          type="checkbox"
                          data-testid={`operating-enabled-${dayItem.key}`}
                          checked={Boolean(cfg.enabled)}
                          onChange={(e) =>
                            handleDayScheduleChange(dayItem.key, 'enabled', e.target.checked)
                          }
                          className="rounded border-[#D9DEEA] text-[#1C22CF] focus:ring-[#1C22CF]"
                        />
                        <span>{cfg.enabled ? 'Abierto' : 'Cerrado'}</span>
                      </label>

                      {cfg.enabled && (
                        <div className="flex items-center gap-2">
                          <label className="text-[11px] text-[#6B7280] font-medium">
                            Apertura
                            <input
                              type="time"
                              data-testid={`operating-open-${dayItem.key}`}
                              aria-label={`Apertura ${dayItem.title}`}
                              value={cfg.open}
                              onChange={(e) =>
                                handleDayScheduleChange(dayItem.key, 'open', e.target.value)
                              }
                              className="ml-1.5 px-2.5 py-1.5 rounded-lg bg-[#FFFFFF] border border-[#D9DEEA] text-[#1F2937] text-xs font-semibold focus:outline-none focus:border-[#1C22CF]"
                            />
                          </label>
                          <span className="text-xs text-[#6B7280]">–</span>
                          <label className="text-[11px] text-[#6B7280] font-medium">
                            Cierre
                            <input
                              type="time"
                              data-testid={`operating-close-${dayItem.key}`}
                              aria-label={`Cierre ${dayItem.title}`}
                              value={cfg.close}
                              onChange={(e) =>
                                handleDayScheduleChange(dayItem.key, 'close', e.target.value)
                              }
                              className="ml-1.5 px-2.5 py-1.5 rounded-lg bg-[#FFFFFF] border border-[#D9DEEA] text-[#1F2937] text-xs font-semibold focus:outline-none focus:border-[#1C22CF]"
                            />
                          </label>
                        </div>
                      )}
                    </div>
                  </div>
                );
              })}
            </div>

            {/* Feriados y cierres especiales de día completo */}
            <div className="pt-4 border-t border-[#E2E6F0] space-y-3">
              <div className="flex flex-col sm:flex-row sm:items-center justify-between gap-2">
                <div>
                  <h3 className="text-sm font-bold text-[#070B75] flex items-center gap-1.5">
                    <CalendarOff className="w-4 h-4 text-[#1C22CF]" />
                    <span>Feriados y cierres especiales (día completo)</span>
                  </h3>
                  <p className="text-xs text-[#6B7280] mt-0.5">
                    Para bloqueos parciales de horas o cubículos específicos reutiliza{' '}
                    <strong className="text-[#070B75] font-semibold">
                      Bloqueos de horario (HU034 en Gestión de Cubículos)
                    </strong>.
                  </p>
                </div>
              </div>

              <div className="grid grid-cols-1 sm:grid-cols-12 gap-2.5 items-end">
                <div className="sm:col-span-4">
                  <label
                    htmlFor="holiday-date-input"
                    className="block text-[11px] font-semibold text-[#1F2937] mb-1"
                  >
                    Fecha del feriado
                  </label>
                  <input
                    id="holiday-date-input"
                    data-testid="holiday-date-input"
                    type="date"
                    value={newHolidayDate}
                    onChange={(e) => setNewHolidayDate(e.target.value)}
                    className="w-full px-3 py-2 rounded-lg bg-[#FFFFFF] border border-[#D9DEEA] text-xs text-[#1F2937] focus:outline-none focus:border-[#1C22CF]"
                  />
                </div>
                <div className="sm:col-span-6">
                  <label
                    htmlFor="holiday-name-input"
                    className="block text-[11px] font-semibold text-[#1F2937] mb-1"
                  >
                    Motivo o festividad
                  </label>
                  <input
                    id="holiday-name-input"
                    data-testid="holiday-name-input"
                    type="text"
                    maxLength={120}
                    placeholder="Ej. Día de la Independencia / Pausa académica"
                    value={newHolidayName}
                    onChange={(e) => setNewHolidayName(e.target.value)}
                    className="w-full px-3 py-2 rounded-lg bg-[#FFFFFF] border border-[#D9DEEA] text-xs text-[#1F2937] focus:outline-none focus:border-[#1C22CF]"
                  />
                </div>
                <div className="sm:col-span-2">
                  <button
                    type="button"
                    data-testid="add-holiday-btn"
                    onClick={handleAddHoliday}
                    className="w-full inline-flex items-center justify-center gap-1.5 px-3 py-2 rounded-lg bg-[#EEF1F8] hover:bg-[#E2E6F0] text-[#070B75] border border-[#D9DEEA] text-xs font-semibold transition-colors"
                  >
                    <Plus className="w-3.5 h-3.5 text-[#1C22CF]" />
                    <span>Agregar</span>
                  </button>
                </div>
              </div>

              {(operatingHours.holidays || []).length === 0 ? (
                <p className="text-xs text-[#6B7280] italic pt-1">
                  No hay feriados o cierres especiales registrados actualmente.
                </p>
              ) : (
                <div className="flex flex-wrap gap-2 pt-1" data-testid="holidays-list">
                  {operatingHours.holidays.map((hol) => (
                    <span
                      key={hol.date}
                      data-testid={`holiday-chip-${hol.date}`}
                      className="inline-flex items-center gap-2 px-3 py-1.5 rounded-full bg-[#F7F8FC] border border-[#D9DEEA] text-xs text-[#1F2937]"
                    >
                      <strong className="text-[#070B75]">{hol.date}</strong>
                      <span>· {hol.name}</span>
                      <button
                        type="button"
                        data-testid={`remove-holiday-${hol.date}`}
                        aria-label={`Eliminar feriado ${hol.date}`}
                        onClick={() => handleRemoveHoliday(hol.date)}
                        className="text-[#DC2626] hover:opacity-75 p-0.5"
                      >
                        <Trash2 className="w-3.5 h-3.5" />
                      </button>
                    </span>
                  ))}
                </div>
              )}
            </div>
          </div>
        </div>
      )}
    </div>
  );
}
