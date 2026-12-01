import React, { useState, useMemo, useEffect } from 'react';
import {
  Calendar as CalendarIcon,
  ChevronLeft,
  ChevronRight,
  Clock,
  DoorClosed,
  Users,
  CheckCircle2,
  XCircle,
  Check,
  X,
  Loader2,
  MapPin,
  User,
  FileDown,
  ShieldCheck,
  Lock,
} from 'lucide-react';
import {
  getElSalvadorDateISO,
  mapReservasToCalendarEvents,
  generateReservationReceiptPDF,
  RESERVATION_STATUS_LABELS,
  DEFAULT_LIBRARY_OPERATING_HOURS,
  OPERATING_HOURS_UPDATED_EVENT,
  getLibraryOperatingHoursPolicy,
  getDayOperatingSchedule,
  formatOperatingHoursSummary,
} from '../services/reservasService';

const MONTH_NAMES_ES = [
  'Enero', 'Febrero', 'Marzo', 'Abril', 'Mayo', 'Junio',
  'Julio', 'Agosto', 'Septiembre', 'Octubre', 'Noviembre', 'Diciembre',
];

const WEEKDAYS_SHORT_ES = ['Lun', 'Mar', 'Mié', 'Jue', 'Vie', 'Sáb', 'Dom'];

/**
 * Parsea YYYY-MM-DD en partes numéricas { year, month, day } sin conversión UTC
 */
export function parseLocalISODate(dateStr) {
  const clean = String(dateStr || '').substring(0, 10);
  const [y, m, d] = clean.split('-').map((n) => Number.parseInt(n, 10));
  if (!y || !m || !d) {
    const today = getElSalvadorDateISO();
    const [ty, tm, td] = today.split('-').map((n) => Number.parseInt(n, 10));
    return { year: ty, month: tm, day: td };
  }
  return { year: y, month: m, day: d };
}

export function formatISODate({ year, month, day }) {
  return `${String(year).padStart(4, '0')}-${String(month).padStart(2, '0')}-${String(day).padStart(2, '0')}`;
}

export function shiftISODate(dateStr, deltaDays) {
  const { year, month, day } = parseLocalISODate(dateStr);
  const utcDate = new Date(Date.UTC(year, month - 1, day + deltaDays));
  return formatISODate({
    year: utcDate.getUTCFullYear(),
    month: utcDate.getUTCMonth() + 1,
    day: utcDate.getUTCDate(),
  });
}

export function shiftISOMonth(dateStr, deltaMonths) {
  const { year, month } = parseLocalISODate(dateStr);
  const utcDate = new Date(Date.UTC(year, month - 1 + deltaMonths, 1));
  return formatISODate({
    year: utcDate.getUTCFullYear(),
    month: utcDate.getUTCMonth() + 1,
    day: 1,
  });
}

/**
 * Obtiene los 7 días (Lunes a Domingo) de la semana que contiene a dateStr
 */
export function getWeekDatesISO(dateStr) {
  const { year, month, day } = parseLocalISODate(dateStr);
  const utcDate = new Date(Date.UTC(year, month - 1, day));
  const dayOfWeek = utcDate.getUTCDay(); // 0=Dom, 1=Lun ... 6=Sáb
  const diffToMonday = dayOfWeek === 0 ? -6 : 1 - dayOfWeek;

  return Array.from({ length: 7 }, (_, idx) => shiftISODate(dateStr, diffToMonday + idx));
}

/**
 * Construye la cuadrícula de celdas para el mes de dateStr
 */
export function getMonthGridCells(dateStr) {
  const { year, month } = parseLocalISODate(dateStr);
  const firstDayUTC = new Date(Date.UTC(year, month - 1, 1));
  const lastDayUTC = new Date(Date.UTC(year, month, 0));
  const daysInMonth = lastDayUTC.getUTCDate();

  const startWeekday = firstDayUTC.getUTCDay(); // 0=Dom .. 6=Sáb
  const leadingEmptyCount = startWeekday === 0 ? 6 : startWeekday - 1;

  const cells = [];
  for (let i = 0; i < leadingEmptyCount; i += 1) {
    cells.push(null);
  }
  for (let d = 1; d <= daysInMonth; d += 1) {
    cells.push(formatISODate({ year, month, day: d }));
  }
  return cells;
}

/**
 * Estilos visuales de cada evento según su estado (Puntos 6, 7, 8 y 32)
 */
function getEventStatusStyles(estado, isDark = false) {
  switch (estado) {
    case 'confirmed':
      return {
        label: RESERVATION_STATUS_LABELS.confirmed,
        cardClass: isDark
          ? 'bg-[#16A34A]/10 text-[#16A34A] border-[#16A34A]/25 hover:bg-[#16A34A]/15'
          : 'bg-emerald-50 text-emerald-800 border-emerald-200 hover:bg-emerald-100/80',
        badgeClass: isDark
          ? 'bg-[#16A34A]/15 text-[#16A34A] border-[#16A34A]/30'
          : 'bg-emerald-100 text-emerald-800 border-emerald-300',
        icon: CheckCircle2,
      };
    case 'cancelled':
      return {
        label: RESERVATION_STATUS_LABELS.cancelled,
        cardClass: isDark
          ? 'bg-[#DC2626]/10 text-[#DC2626] border-[#DC2626]/25 opacity-80 hover:opacity-100'
          : 'bg-rose-50/70 text-rose-800/80 border-rose-200 opacity-75 hover:opacity-100',
        badgeClass: isDark
          ? 'bg-[#DC2626]/15 text-[#DC2626] border-[#DC2626]/30'
          : 'bg-rose-100 text-rose-800 border-rose-300',
        textStrike: 'line-through',
        icon: XCircle,
      };
    case 'completed':
      return {
        label: RESERVATION_STATUS_LABELS.completed,
        cardClass: isDark
          ? 'bg-[#EEF1F8] text-[#1F2937] border-[#D9DEEA] hover:bg-[#E2E6F0]'
          : 'bg-[#EEF1F8] text-[#070B75] border-[#D9DEEA] hover:bg-[#E2E6F0]',
        badgeClass: isDark
          ? 'bg-[#EEF1F8] text-[#6B7280] border-[#D9DEEA]'
          : 'bg-[#FFFFFF] text-[#6B7280] border-[#D9DEEA]',
        icon: Check,
      };
    case 'pending':
    default:
      return {
        label: RESERVATION_STATUS_LABELS.pending,
        cardClass: isDark
          ? 'bg-[#D97706]/10 text-[#D97706] border-[#D97706]/25 hover:bg-[#D97706]/15'
          : 'bg-amber-50 text-amber-900 border-amber-200 hover:bg-amber-100/80',
        badgeClass: isDark
          ? 'bg-[#D97706]/15 text-[#D97706] border-[#D97706]/30'
          : 'bg-amber-100 text-amber-800 border-amber-300',
        icon: Clock,
      };
  }
}

export default function ReservationsCalendar({
  reservas = [],
  variant = 'light', // 'light' (Estudiante) | 'dark' (Admin)
  isAdminView = false,
  initialDate = null,
  initialView = 'month', // 'month' | 'week' | 'day'
  onCancelReservation = null,
  onConfirmReservation = null,
  operatingId = null,
  emptyPeriodMessage = 'No tienes reservas para este período.',
  operatingHoursPolicy = null,
}) {
  const todayISO = useMemo(() => getElSalvadorDateISO(), []);
  const [cursorDate, setCursorDate] = useState(initialDate || todayISO);
  const [viewMode, setViewMode] = useState(initialView); // 'month' | 'week' | 'day'
  const [selectedEvent, setSelectedEvent] = useState(null);
  const [downloadingReceiptId, setDownloadingReceiptId] = useState(null);
  const [receiptModalError, setReceiptModalError] = useState(null);
  const [liveHoursPolicy, setLiveHoursPolicy] = useState(
    operatingHoursPolicy || DEFAULT_LIBRARY_OPERATING_HOURS
  );

  useEffect(() => {
    if (operatingHoursPolicy) {
      setLiveHoursPolicy(operatingHoursPolicy);
      return undefined;
    }
    let mounted = true;
    getLibraryOperatingHoursPolicy().then((res) => {
      if (mounted && res?.success && res.policy) {
        setLiveHoursPolicy(res.policy);
      }
    });
    const handleHoursUpdated = (ev) => {
      if (ev?.detail) setLiveHoursPolicy(ev.detail);
    };
    if (typeof window !== 'undefined') {
      window.addEventListener(OPERATING_HOURS_UPDATED_EVENT, handleHoursUpdated);
    }
    return () => {
      mounted = false;
      if (typeof window !== 'undefined') {
        window.removeEventListener(OPERATING_HOURS_UPDATED_EVENT, handleHoursUpdated);
      }
    };
  }, [operatingHoursPolicy]);

  const activeHoursPolicy = operatingHoursPolicy || liveHoursPolicy;
  const hoursSummary = useMemo(
    () => formatOperatingHoursSummary(activeHoursPolicy),
    [activeHoursPolicy]
  );
  const cursorDaySchedule = useMemo(
    () => getDayOperatingSchedule(cursorDate, activeHoursPolicy),
    [cursorDate, activeHoursPolicy]
  );

  const handleDownloadEventReceipt = async (eventItem) => {
    if (!eventItem?.id) return;
    setDownloadingReceiptId(eventItem.id);
    setReceiptModalError(null);
    const res = await generateReservationReceiptPDF(eventItem.id, {
      userId: eventItem.user_id || null,
    });
    if (!res.success) {
      setReceiptModalError(res.error || 'No fue posible generar el comprobante.');
    }
    setDownloadingReceiptId(null);
  };

  const isDark = variant === 'dark';

  // Transformar y deduplicar reservas por reserva.id
  const events = useMemo(() => mapReservasToCalendarEvents(reservas), [reservas]);

  // Agrupar eventos por fecha YYYY-MM-DD para acceso O(1)
  const eventsByDate = useMemo(() => {
    const map = new Map();
    events.forEach((ev) => {
      if (!map.has(ev.fecha)) {
        map.set(ev.fecha, []);
      }
      map.get(ev.fecha).push(ev);
    });
    return map;
  }, [events]);

  const { year: curYear, month: curMonth, day: curDay } = parseLocalISODate(cursorDate);
  const monthPrefix = `${String(curYear).padStart(4, '0')}-${String(curMonth).padStart(2, '0')}`;
  const weekDates = useMemo(() => getWeekDatesISO(cursorDate), [cursorDate]);
  const monthCells = useMemo(() => getMonthGridCells(cursorDate), [cursorDate]);

  // Eventos visibles en el período actual (mes, semana o día)
  const visiblePeriodEvents = useMemo(() => {
    if (viewMode === 'month') {
      return events.filter((ev) => ev.fecha.startsWith(monthPrefix));
    }
    if (viewMode === 'week') {
      const set = new Set(weekDates);
      return events.filter((ev) => set.has(ev.fecha));
    }
    return events.filter((ev) => ev.fecha === cursorDate);
  }, [events, viewMode, monthPrefix, weekDates, cursorDate]);

  // Navegación entre fechas (Anterior, Siguiente, Hoy)
  const handlePrev = () => {
    if (viewMode === 'month') {
      setCursorDate((prev) => shiftISOMonth(prev, -1));
    } else if (viewMode === 'week') {
      setCursorDate((prev) => shiftISODate(prev, -7));
    } else {
      setCursorDate((prev) => shiftISODate(prev, -1));
    }
  };

  const handleNext = () => {
    if (viewMode === 'month') {
      setCursorDate((prev) => shiftISOMonth(prev, 1));
    } else if (viewMode === 'week') {
      setCursorDate((prev) => shiftISODate(prev, 7));
    } else {
      setCursorDate((prev) => shiftISODate(prev, 1));
    }
  };

  const handleToday = () => {
    setCursorDate(getElSalvadorDateISO());
  };

  const periodTitle = useMemo(() => {
    const monthName = MONTH_NAMES_ES[curMonth - 1] || '';
    if (viewMode === 'month') {
      return `${monthName} ${curYear}`;
    }
    if (viewMode === 'week') {
      const first = weekDates[0];
      const last = weekDates[6];
      return `Semana del ${first} al ${last}`;
    }
    return `${ String(curDay).padStart(2, '0') } de ${monthName} de ${curYear}`;
  }, [viewMode, curYear, curMonth, curDay, weekDates]);

  const renderEventPill = (ev, detailed = false) => {
    const st = getEventStatusStyles(ev.estado, isDark);
    const IconComp = st.icon;

    return (
      <button
        key={ev.id}
        type="button"
        data-testid={`calendar-event-${ev.id}`}
        onClick={() => setSelectedEvent(ev)}
        className={`w-full text-left px-2 py-1.5 rounded-lg border text-[11px] transition-all focus:outline-none focus:ring-2 focus:ring-[#1C22CF]/30 ${st.cardClass}`}
      >
        <div className="flex items-center justify-between gap-1">
          <span className={`font-bold truncate ${st.textStrike || ''}`}>
            {ev.cubicleCode} • {ev.startTime} - {ev.endTime}
          </span>
          <span
            className={`inline-flex items-center gap-0.5 px-1.5 py-0.2 rounded text-[9px] font-bold border flex-shrink-0 ${st.badgeClass}`}
          >
            <IconComp className="w-2.5 h-2.5" />
            <span>{st.label}</span>
          </span>
        </div>

        {(detailed || isAdminView) && ev.studentName && (
          <div className="text-[10px] opacity-85 truncate mt-0.5">
            👤 {ev.studentName}
          </div>
        )}
      </button>
    );
  };

  // Mantener sincronizado el modal si el evento cambia de estado (ej. al cancelar)
  const currentSelectedEvent = useMemo(() => {
    if (!selectedEvent) return null;
    return events.find((e) => e.id === selectedEvent.id) || selectedEvent;
  }, [events, selectedEvent]);

  return (
    <div className="space-y-4">
      {/* Barra de controles del calendario: Navegación (Anterior, Hoy, Siguiente) y Vistas (Mes, Semana, Día) */}
      <div
        className={`rounded-xl border p-4 flex flex-col sm:flex-row sm:items-center justify-between gap-3 shadow-sm ${
          isDark ? 'bg-[#FFFFFF] border-[#E2E6F0]' : 'bg-[#FFFFFF] border-[#E2E6F0]'
        }`}
      >
        <div className="flex items-center gap-2 flex-wrap">
          <div className={`inline-flex items-center rounded-lg border overflow-hidden shadow-2xs ${isDark ? 'border-[#D9DEEA]' : 'border-[#D9DEEA]'}`}>
            <button
              type="button"
              onClick={handlePrev}
              aria-label="Período anterior"
              className={`p-2 transition-colors ${
                isDark
                  ? 'bg-[#FFFFFF] hover:bg-[#EEF1F8] text-[#070B75] border-r border-[#D9DEEA]'
                  : 'bg-[#FFFFFF] hover:bg-[#EEF1F8] text-[#070B75] border-r border-[#D9DEEA]'
              }`}
            >
              <ChevronLeft className="w-4 h-4" />
            </button>
            <button
              type="button"
              onClick={handleToday}
              className={`px-3 py-1.5 text-xs font-semibold transition-colors ${
                isDark
                  ? 'bg-[#FFFFFF] hover:bg-[#EEF1F8] text-[#070B75] border-r border-[#D9DEEA]'
                  : 'bg-[#FFFFFF] hover:bg-[#EEF1F8] text-[#070B75] border-r border-[#D9DEEA]'
              }`}
            >
              Hoy
            </button>
            <button
              type="button"
              onClick={handleNext}
              aria-label="Período siguiente"
              className={`p-2 transition-colors ${
                isDark
                  ? 'bg-[#FFFFFF] hover:bg-[#EEF1F8] text-[#070B75]'
                  : 'bg-[#FFFFFF] hover:bg-[#EEF1F8] text-[#070B75]'
              }`}
            >
              <ChevronRight className="w-4 h-4" />
            </button>
          </div>

          <h2
            data-testid="calendar-period-title"
            className={`text-sm sm:text-base font-bold ml-1 ${
              isDark ? 'text-[#070B75]' : 'text-[#070B75]'
            }`}
          >
            {periodTitle}
          </h2>
          <span
            data-testid="calendar-operating-hours-badge"
            className="inline-flex items-center gap-1.5 px-2.5 py-1 rounded-full text-[11px] font-semibold bg-[#F7F8FC] text-[#070B75] border border-[#D9DEEA]"
          >
            <Clock className="w-3 h-3 text-[#1C22CF]" />
            <span>{hoursSummary.compactBadgeLabel}</span>
          </span>
        </div>

        {/* Selector de Vista: Mes / Semana / Día */}
        <div
          className={`inline-flex items-center gap-1 p-1 rounded-lg border self-start sm:self-auto ${
            isDark ? 'bg-[#EEF1F8] border-[#D9DEEA]' : 'bg-[#EEF1F8] border-[#D9DEEA]'
          }`}
        >
          {[
            { id: 'month', label: 'Mes' },
            { id: 'week', label: 'Semana' },
            { id: 'day', label: 'Día' },
          ].map((v) => (
            <button
              key={v.id}
              type="button"
              onClick={() => setViewMode(v.id)}
              className={`px-3 py-1 rounded-md text-xs font-semibold transition-colors ${
                viewMode === v.id
                  ? isDark
                    ? 'bg-[#1C22CF] text-white shadow-xs'
                    : 'bg-[#1C22CF] text-white shadow-xs'
                  : isDark
                  ? 'text-[#6B7280] hover:text-[#070B75]'
                  : 'text-[#6B7280] hover:text-[#070B75]'
              }`}
            >
              {v.label}
            </button>
          ))}
        </div>
      </div>

      {/* Aviso informativo cuando no hay reservas en el período visible (Punto 29) */}
      {visiblePeriodEvents.length === 0 && (
        <div
          data-testid="calendar-empty-period"
          className={`rounded-xl border px-4 py-3 text-xs flex items-center justify-between gap-2 ${
            isDark
              ? 'bg-[#EEF1F8] border-[#D9DEEA] text-[#070B75]'
              : 'bg-[#EEF1F8] border-[#D9DEEA] text-[#070B75]'
          }`}
        >
          <div className="flex items-center gap-2 font-medium">
            <CalendarIcon className={`w-4 h-4 flex-shrink-0 ${isDark ? 'text-[#1C22CF]' : 'text-[#1C22CF]'}`} />
            <span>{emptyPeriodMessage}</span>
          </div>
          <span className="text-[11px] opacity-75">Zona horaria: America/El_Salvador</span>
        </div>
      )}

      {/* 1. VISTA MES */}
      {viewMode === 'month' && (
        <div
          className={`rounded-xl border overflow-hidden shadow-sm ${
            isDark ? 'bg-[#FFFFFF] border-[#E2E6F0]' : 'bg-[#FFFFFF] border-[#E2E6F0]'
          }`}
        >
          <div className="overflow-x-auto">
            <div className="min-w-[280px]">
              {/* Encabezado de días de la semana */}
              <div
                className={`grid grid-cols-7 border-b text-center text-[10px] sm:text-[11px] font-bold uppercase tracking-wider ${
                  isDark
                    ? 'bg-[#F3F5FA] border-[#E2E6F0] text-[#070B75]'
                    : 'bg-[#EEF1F8] border-[#E2E6F0] text-[#070B75]'
                }`}
              >
                {WEEKDAYS_SHORT_ES.map((wd) => (
                  <div key={wd} className="py-2 sm:py-2.5 px-0.5 sm:px-1">
                    {wd}
                  </div>
                ))}
              </div>

              {/* Celdas del mes */}
              <div className={`grid grid-cols-7 divide-x divide-y ${isDark ? 'divide-[#E2E6F0]' : 'divide-[#E2E6F0]'}`}>
                {monthCells.map((cellDateISO, idx) => {
                  if (!cellDateISO) {
                    return (
                      <div
                        key={`empty-${idx}`}
                        className={`min-h-[68px] sm:min-h-[105px] p-1 sm:p-2 ${
                          isDark ? 'bg-[#F7F8FC]' : 'bg-[#F7F8FC]'
                        }`}
                      />
                    );
                  }

                  const dayNum = Number.parseInt(cellDateISO.slice(-2), 10);
                  const isToday = cellDateISO === todayISO;
                  const dayEvents = eventsByDate.get(cellDateISO) || [];
                  const cellSchedule = getDayOperatingSchedule(cellDateISO, activeHoursPolicy);

                  return (
                    <div
                      key={cellDateISO}
                      data-testid={`calendar-day-${cellDateISO}`}
                      className={`min-h-[72px] sm:min-h-[115px] p-1 sm:p-2 flex flex-col justify-between min-w-0 transition-colors ${
                        isDark ? 'bg-[#FFFFFF] hover:bg-[#F7F8FC]' : 'bg-[#FFFFFF] hover:bg-[#F7F8FC]'
                      }`}
                    >
                      <div className="min-w-0">
                        <div className="flex items-center justify-between mb-1 sm:mb-1.5">
                          <button
                            type="button"
                            onClick={() => {
                              setCursorDate(cellDateISO);
                              setViewMode('day');
                            }}
                            className={`w-6 h-6 rounded-full text-xs font-bold flex items-center justify-center transition-colors ${
                              isToday
                                ? isDark
                                  ? 'bg-[#1C22CF] text-white shadow-xs'
                                  : 'bg-[#1C22CF] text-white shadow-xs'
                                : isDark
                                ? 'text-[#1F2937] hover:bg-[#EEF1F8]'
                                : 'text-[#1F2937] hover:bg-[#EEF1F8]'
                            }`}
                          >
                            {dayNum}
                          </button>
                          {dayEvents.length > 0 && (
                            <span
                              className={`text-[10px] font-semibold px-1.5 py-0.2 rounded-full ${
                                isDark ? 'bg-[#1C22CF]/10 text-[#1C22CF]' : 'bg-[#EEF1F8] text-[#1C22CF]'
                              }`}
                            >
                              {dayEvents.length}
                            </span>
                          )}
                        </div>

                        {!cellSchedule.isOpenDay && (
                          <div
                            data-testid={`calendar-closed-${cellDateISO}`}
                            className="mb-1 text-[10px] font-semibold text-[#6B7280] bg-[#EEF1F8] border border-[#E2E6F0] rounded px-1.5 py-0.5 truncate"
                            title={cellSchedule.reason || 'Biblioteca cerrada'}
                          >
                            {cellSchedule.isHoliday
                              ? `Feriado: ${cellSchedule.holidayName}`
                              : 'Cerrado'}
                          </div>
                        )}

                        <div className="space-y-1">
                          {dayEvents.map((ev) => renderEventPill(ev, false))}
                        </div>
                      </div>
                    </div>
                  );
                })}
              </div>
            </div>
          </div>
        </div>
      )}

      {/* 2. VISTA SEMANA */}
      {viewMode === 'week' && (
        <div className="grid grid-cols-1 md:grid-cols-7 gap-3">
          {weekDates.map((dISO, idx) => {
            const isToday = dISO === todayISO;
            const dayEvents = eventsByDate.get(dISO) || [];
            const dayNum = dISO.slice(-2);

            return (
              <div
                key={dISO}
                className={`rounded-xl border p-3 flex flex-col justify-between min-h-[180px] ${
                  isDark ? 'bg-[#FFFFFF] border-[#E2E6F0]' : 'bg-[#FFFFFF] border-[#E2E6F0]'
                } ${isToday ? (isDark ? 'ring-2 ring-[#1C22CF]' : 'ring-2 ring-[#1C22CF]') : ''}`}
              >
                <div>
                  <div className={`flex items-center justify-between border-b pb-2 mb-2.5 ${isDark ? 'border-[#E2E6F0]' : 'border-[#E2E6F0]'}`}>
                    <div>
                      <span
                        className={`text-[11px] font-bold uppercase block ${
                          isDark ? 'text-[#6B7280]' : 'text-[#6B7280]'
                        }`}
                      >
                        {WEEKDAYS_SHORT_ES[idx]}
                      </span>
                      <span
                        className={`text-base font-extrabold ${
                          isDark ? 'text-[#070B75]' : 'text-[#070B75]'
                        }`}
                      >
                        {dayNum}
                      </span>
                    </div>
                    {isToday && (
                      <span className={`text-[10px] font-bold px-2 py-0.5 rounded-full text-white ${isDark ? 'bg-[#1C22CF]' : 'bg-[#1C22CF]'}`}>
                        Hoy
                      </span>
                    )}
                  </div>

                  {dayEvents.length === 0 ? (
                    <p className="text-[11px] text-[#6B7280] italic py-4 text-center">Sin reservas</p>
                  ) : (
                    <div className="space-y-2">
                      {dayEvents.map((ev) => renderEventPill(ev, true))}
                    </div>
                  )}
                </div>
              </div>
            );
          })}
        </div>
      )}

      {/* 3. VISTA DÍA */}
      {viewMode === 'day' && (
        <div
          className={`rounded-xl border p-5 shadow-sm ${
            isDark ? 'bg-[#FFFFFF] border-[#E2E6F0]' : 'bg-[#FFFFFF] border-[#E2E6F0]'
          }`}
        >
          <div className={`flex items-center justify-between border-b pb-3 mb-4 ${isDark ? 'border-[#E2E6F0]' : 'border-[#E2E6F0]'}`}>
            <div>
              <h3 className={`text-sm font-bold ${isDark ? 'text-[#070B75]' : 'text-[#070B75]'}`}>
                Agenda del día ({cursorDate})
              </h3>
              <p className="text-xs text-[#6B7280]" data-testid="calendar-day-operating-status">
                {cursorDaySchedule.isOpenDay
                  ? `Horario operativo: ${cursorDaySchedule.open} – ${cursorDaySchedule.close} (America/El_Salvador)`
                  : cursorDaySchedule.reason || 'Biblioteca cerrada en esta fecha (America/El_Salvador)'}
              </p>
            </div>
            <span className={`text-xs font-semibold ${isDark ? 'text-[#1C22CF]' : 'text-[#1C22CF]'}`}>
              {visiblePeriodEvents.length} {visiblePeriodEvents.length === 1 ? 'reserva' : 'reservas'}
            </span>
          </div>

          {visiblePeriodEvents.length === 0 ? (
            <div className="py-8 text-center text-xs text-[#6B7280]">
              {emptyPeriodMessage}
            </div>
          ) : (
            <div className="space-y-2.5">
              {visiblePeriodEvents.map((ev) => renderEventPill(ev, true))}
            </div>
          )}
        </div>
      )}

      {/* Modal de Detalle de Reserva al pulsar un evento (Puntos 9, 10 y 13) */}
      {currentSelectedEvent && (
        <div
          data-testid="calendar-event-modal"
          className={`fixed inset-0 z-50 flex items-center justify-center p-4 backdrop-blur-xs animate-fadeIn ${
            isDark ? 'bg-[#070B75]/35' : 'bg-[#070B75]/30'
          }`}
        >
          <div
            className={`rounded-2xl border max-w-md w-full max-h-[90vh] overflow-y-auto p-5 sm:p-6 space-y-4 shadow-2xl ${
              isDark
                ? 'bg-[#FFFFFF] border-[#E2E6F0] text-[#1F2937]'
                : 'bg-[#FFFFFF] border-[#D9DEEA] text-[#1F2937]'
            }`}
          >
            <div className={`flex items-start justify-between border-b pb-3 ${isDark ? 'border-[#E2E6F0]' : 'border-[#E2E6F0]'}`}>
              <div className="flex items-center gap-3">
                <div
                  className={`w-10 h-10 rounded-xl border flex items-center justify-center ${
                    isDark
                      ? 'bg-[#1C22CF]/10 border-[#1C22CF]/20 text-[#1C22CF]'
                      : 'bg-[#EEF1F8] border-[#D9DEEA] text-[#1C22CF]'
                  }`}
                >
                  <DoorClosed className="w-5 h-5" />
                </div>
                <div>
                  <h3 className={`text-base font-bold ${isDark ? 'text-[#070B75]' : 'text-[#070B75]'}`}>
                    {currentSelectedEvent.cubicleName}
                  </h3>
                  <span className="text-xs text-[#6B7280]">
                    Código: {currentSelectedEvent.cubicleCode}
                  </span>
                </div>
              </div>
              <button
                type="button"
                aria-label="Cerrar detalle"
                onClick={() => setSelectedEvent(null)}
                className="text-[#6B7280] hover:text-[#070B75] p-1 rounded-lg"
              >
                <X className="w-5 h-5" />
              </button>
            </div>

            {/* Datos de la reserva */}
            <div className="space-y-3 text-xs">
              <div className="flex items-center justify-between">
                <span className="text-[#6B7280] font-medium">Estado:</span>
                <span
                  data-testid="modal-event-status"
                  className={`inline-flex items-center gap-1 px-2.5 py-0.5 rounded-full font-bold border ${
                    getEventStatusStyles(currentSelectedEvent.estado, isDark).badgeClass
                  }`}
                >
                  {currentSelectedEvent.statusLabel}
                </span>
              </div>

              <div className="flex items-center justify-between">
                <span className="text-[#6B7280] font-medium">Fecha:</span>
                <span className="font-bold">{currentSelectedEvent.fecha}</span>
              </div>

              <div className="flex items-center justify-between">
                <span className="text-[#6B7280] font-medium">Horario (El Salvador):</span>
                <span className="font-bold">
                  {currentSelectedEvent.startTime} - {currentSelectedEvent.endTime} hrs
                </span>
              </div>

              {currentSelectedEvent.cantidad_estudiantes && (
                <div className="flex items-center justify-between">
                  <span className="text-[#6B7280] font-medium">Cantidad de estudiantes:</span>
                  <span className="font-semibold flex items-center gap-1">
                    <Users className="w-3.5 h-3.5" />
                    <span>
                      {currentSelectedEvent.cantidad_estudiantes}{' '}
                      {Number(currentSelectedEvent.cantidad_estudiantes) === 1
                        ? 'estudiante'
                        : 'estudiantes'}
                    </span>
                  </span>
                </div>
              )}

              {(Array.isArray(currentSelectedEvent.locker_codes) &&
                currentSelectedEvent.locker_codes.length > 0) ||
              currentSelectedEvent.estado === 'pending' ||
              currentSelectedEvent.estado === 'confirmed' ? (
                <div
                  data-testid="modal-event-lockers"
                  className="flex items-center justify-between gap-2"
                >
                  <span className="text-[#6B7280] font-medium flex items-center gap-1">
                    <Lock className="w-3.5 h-3.5 text-[#1C22CF]" />
                    <span>Casilleros asignados:</span>
                  </span>
                  <span className="font-mono font-bold text-[#070B75]">
                    {Array.isArray(currentSelectedEvent.locker_codes) &&
                    currentSelectedEvent.locker_codes.length > 0
                      ? currentSelectedEvent.locker_codes.join(', ')
                      : `${currentSelectedEvent.cantidad_estudiantes || 1} vinculado(s)`}
                  </span>
                </div>
              ) : null}

              {currentSelectedEvent.cubiculos?.ubicacion && (
                <div className="flex items-center justify-between">
                  <span className="text-[#6B7280] font-medium">Ubicación:</span>
                  <span className="font-medium flex items-center gap-1">
                    <MapPin className="w-3.5 h-3.5" />
                    <span>{currentSelectedEvent.cubiculos.ubicacion}</span>
                  </span>
                </div>
              )}

              {isAdminView && currentSelectedEvent.studentName && (
                <div className="flex items-center justify-between">
                  <span className="text-[#6B7280] font-medium">Estudiante:</span>
                  <span className="font-semibold flex items-center gap-1">
                    <User className="w-3.5 h-3.5" />
                    <span>{currentSelectedEvent.studentName}</span>
                  </span>
                </div>
              )}

              {currentSelectedEvent.motivo && (
                <div
                  className={`p-3 rounded-lg border ${
                    isDark ? 'bg-[#F7F8FC] border-[#E2E6F0]' : 'bg-[#F7F8FC] border-[#E2E6F0]'
                  }`}
                >
                  <span className="font-semibold block mb-0.5">Motivo:</span>
                  <p className="italic">"{currentSelectedEvent.motivo}"</p>
                </div>
              )}

              {currentSelectedEvent.estado === 'cancelled' && (
                <div
                  data-testid="modal-cancellation-details"
                  className={`p-3 rounded-lg border space-y-1 ${
                    isDark
                      ? 'bg-[#DC2626]/10 border-[#DC2626]/25 text-[#DC2626]'
                      : 'bg-[#DC2626]/10 border-[#DC2626]/25 text-[#DC2626]'
                  }`}
                >
                  <div className="flex items-center justify-between gap-2">
                    <span className="font-bold">
                      {currentSelectedEvent.cancelled_by_label || 'Reserva cancelada'}
                    </span>
                  </div>
                  {currentSelectedEvent.cancellation_reason_label && (
                    <p>
                      <span className="font-semibold">Motivo de cancelación:</span>{' '}
                      {currentSelectedEvent.cancellation_reason_label}
                    </p>
                  )}
                  {(isAdminView || currentSelectedEvent.cancelled_by_role !== 'admin') &&
                    currentSelectedEvent.cancellation_note && (
                      <p className="italic opacity-90">
                        Nota: "{currentSelectedEvent.cancellation_note}"
                      </p>
                    )}
                </div>
              )}

              {currentSelectedEvent.codigo_validacion && (
                <div
                  data-testid="modal-validation-code"
                  className={`p-2.5 rounded-lg border flex items-center justify-between gap-2 ${
                    isDark
                      ? 'bg-[#16A34A]/10 border-[#16A34A]/25 text-[#16A34A]'
                      : 'bg-emerald-50/70 border-emerald-200 text-emerald-900'
                  }`}
                >
                  <span className="font-semibold flex items-center gap-1.5">
                    <ShieldCheck className="w-3.5 h-3.5 flex-shrink-0" />
                    <span>Código de validación:</span>
                  </span>
                  <span className="font-mono font-bold tracking-wider">
                    {currentSelectedEvent.codigo_validacion}
                  </span>
                </div>
              )}

              {receiptModalError && (
                <div
                  data-testid="modal-receipt-error"
                  className="p-2.5 rounded-lg border bg-[#DC2626]/10 border-[#DC2626]/25 text-[#DC2626] text-xs font-medium"
                >
                  {receiptModalError}
                </div>
              )}
            </div>

            {/* Acciones en el modal (Descargar comprobante en confirmadas HU019, Cancelar reserva si está activa) */}
            <div className={`pt-3 border-t flex flex-wrap items-center justify-end gap-2 ${isDark ? 'border-[#E2E6F0]' : 'border-[#E2E6F0]'}`}>
              {!isAdminView && currentSelectedEvent.estado === 'confirmed' && (
                <button
                  type="button"
                  data-testid="modal-download-receipt-btn"
                  disabled={downloadingReceiptId === currentSelectedEvent.id}
                  onClick={() => handleDownloadEventReceipt(currentSelectedEvent)}
                  className="inline-flex items-center gap-1.5 px-3.5 py-2 rounded-lg text-xs font-semibold text-[#FFFFFF] bg-[#1C22CF] hover:bg-[#161BB0] transition-colors disabled:opacity-50"
                >
                  {downloadingReceiptId === currentSelectedEvent.id ? (
                    <Loader2 className="w-3.5 h-3.5 animate-spin" />
                  ) : (
                    <FileDown className="w-3.5 h-3.5 text-[#DDE2FF]" />
                  )}
                  <span>Descargar comprobante</span>
                </button>
              )}
              {isAdminView &&
                onConfirmReservation &&
                currentSelectedEvent.estado === 'pending' && (
                  <button
                    type="button"
                    disabled={operatingId === currentSelectedEvent.id}
                    onClick={() => onConfirmReservation(currentSelectedEvent.id)}
                    className="inline-flex items-center gap-1.5 px-3.5 py-2 rounded-lg text-xs font-semibold text-white bg-[#16A34A] hover:opacity-90 transition-colors disabled:opacity-50"
                  >
                    {operatingId === currentSelectedEvent.id && (
                      <Loader2 className="w-3.5 h-3.5 animate-spin" />
                    )}
                    <CheckCircle2 className="w-3.5 h-3.5" />
                    <span>Confirmar reserva</span>
                  </button>
                )}

              {onCancelReservation &&
                (currentSelectedEvent.estado === 'pending' ||
                  currentSelectedEvent.estado === 'confirmed') && (
                  <button
                    type="button"
                    data-testid="modal-cancel-reservation-btn"
                    disabled={operatingId === currentSelectedEvent.id}
                    onClick={() => onCancelReservation(currentSelectedEvent)}
                    className="inline-flex items-center gap-1.5 px-3.5 py-2 rounded-lg text-xs font-semibold text-white bg-[#DC2626] hover:opacity-90 transition-colors disabled:opacity-50"
                  >
                    {operatingId === currentSelectedEvent.id && (
                      <Loader2 className="w-3.5 h-3.5 animate-spin" />
                    )}
                    <XCircle className="w-3.5 h-3.5" />
                    <span>Cancelar reserva</span>
                  </button>
                )}

              <button
                type="button"
                onClick={() => setSelectedEvent(null)}
                className={`px-4 py-2 rounded-lg text-xs font-semibold transition-colors ${
                  isDark
                    ? 'bg-[#FFFFFF] hover:bg-[#EEF1F8] text-[#070B75] border border-[#D9DEEA]'
                    : 'bg-[#FFFFFF] hover:bg-[#EEF1F8] text-[#070B75] border border-[#D9DEEA]'
                }`}
              >
                Cerrar
              </button>
            </div>
          </div>
        </div>
      )}
    </div>
  );
}
