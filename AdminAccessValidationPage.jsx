import React, { useState } from 'react';
import {
  validateReservationAccessCodeAdmin,
  registerReservationCheckInAdmin,
  registerReservationCheckOutAdmin,
  formatAttendanceTimeElSalvador,
  normalizeValidationCode,
  ACCESS_VALIDATION_ERROR_MESSAGE,
  ATTENDANCE_OPERATION_ERROR_MESSAGE,
} from '../../services/adminService';
import {
  ShieldCheck,
  Search,
  CheckCircle2,
  XCircle,
  Clock,
  AlertTriangle,
  RotateCcw,
  Loader2,
  User,
  Hash,
  DoorClosed,
  MapPin,
  Calendar,
  KeyRound,
  LogIn,
  LogOut,
} from 'lucide-react';

const STATUS_LABELS_ES = {
  confirmed: 'Confirmada',
  pending: 'Pendiente',
  cancelled: 'Cancelada',
  completed: 'Completada',
};

const ACCESS_REASON_TITLES = {
  valid_now: 'Acceso autorizado.',
  invalid_format: 'Formato de código incorrecto',
  not_found: 'Código inexistente',
  cancelled: 'Reserva cancelada',
  completed: 'Reserva histórica / completada',
  pending: 'Reserva pendiente de confirmación',
  future_date: 'Fecha no corresponde al día actual (reserva futura)',
  past_date: 'Fecha no corresponde al día actual (horario finalizado)',
  too_early: 'Acceso todavía no autorizado.',
  expired: 'Horario de reserva finalizado',
  no_show: 'Reserva finalizada sin asistencia',
};

export default function AdminAccessValidationPage() {
  const [codeInput, setCodeInput] = useState('');
  const [validating, setValidating] = useState(false);
  const [result, setResult] = useState(null);
  const [serviceError, setServiceError] = useState(null);

  // Estados para Check-in / Check-out (HU021)
  const [attendanceLoading, setAttendanceLoading] = useState(false);
  const [attendanceFeedback, setAttendanceFeedback] = useState(null);
  const [attendanceError, setAttendanceError] = useState(null);

  const handleSubmit = async (e) => {
    if (e) e.preventDefault();
    if (validating) return;

    setValidating(true);
    setServiceError(null);
    setAttendanceFeedback(null);
    setAttendanceError(null);

    const normalized = normalizeValidationCode(codeInput);
    setCodeInput(normalized);

    const res = await validateReservationAccessCodeAdmin(normalized);

    if (!res.success) {
      setResult(null);
      setServiceError(res.error || ACCESS_VALIDATION_ERROR_MESSAGE);
    } else {
      setResult(res);
    }

    setValidating(false);
  };

  const handleCheckIn = async () => {
    const targetCode = result?.reservation?.codigo_validacion || result?.normalizedCode || codeInput;
    if (!targetCode || attendanceLoading) return;

    setAttendanceLoading(true);
    setAttendanceFeedback(null);
    setAttendanceError(null);

    const res = await registerReservationCheckInAdmin(targetCode);

    if (!res.success) {
      setAttendanceError(res.error || res.message || ATTENDANCE_OPERATION_ERROR_MESSAGE);
    } else {
      setAttendanceFeedback(res.message || 'Ingreso registrado correctamente.');
      setResult((prev) => {
        if (!prev) return prev;
        return {
          ...prev,
          attendance_status: 'checked_in',
          checked_in_at: res.checked_in_at,
          reservation: prev.reservation
            ? {
                ...prev.reservation,
                checked_in_at: res.checked_in_at,
                attendance_status: 'checked_in',
              }
            : null,
        };
      });
    }

    setAttendanceLoading(false);
  };

  const handleCheckOut = async () => {
    const targetCode = result?.reservation?.codigo_validacion || result?.normalizedCode || codeInput;
    if (!targetCode || attendanceLoading) return;

    setAttendanceLoading(true);
    setAttendanceFeedback(null);
    setAttendanceError(null);

    const res = await registerReservationCheckOutAdmin(targetCode);

    if (!res.success) {
      setAttendanceError(res.error || res.message || ATTENDANCE_OPERATION_ERROR_MESSAGE);
    } else {
      setAttendanceFeedback(res.message || 'Salida registrada correctamente.');
      setResult((prev) => {
        if (!prev) return prev;
        return {
          ...prev,
          attendance_status: 'checked_out',
          checked_in_at: res.checked_in_at || prev.checked_in_at,
          checked_out_at: res.checked_out_at,
          reservation: prev.reservation
            ? {
                ...prev.reservation,
                checked_in_at: res.checked_in_at || prev.reservation.checked_in_at,
                checked_out_at: res.checked_out_at,
                attendance_status: 'checked_out',
              }
            : null,
        };
      });
    }

    setAttendanceLoading(false);
  };

  const handleClear = () => {
    setCodeInput('');
    setResult(null);
    setServiceError(null);
    setAttendanceFeedback(null);
    setAttendanceError(null);
  };

  const isValidNow = result?.access_status === 'valid_now' && result?.is_valid_for_access;
  const isWarningTiming =
    result?.access_status === 'too_early' || result?.access_status === 'future_date';
  const reservation = result?.reservation || null;

  const checkedInAt = result?.checked_in_at ?? reservation?.checked_in_at ?? null;
  const checkedOutAt = result?.checked_out_at ?? reservation?.checked_out_at ?? null;
  const noShowAt = result?.no_show_at ?? reservation?.no_show_at ?? null;
  const checkedInTimeSV = formatAttendanceTimeElSalvador(checkedInAt);
  const checkedOutTimeSV = formatAttendanceTimeElSalvador(checkedOutAt);

  const attendanceVisualState = noShowAt
    ? {
        key: 'no_show',
        label: 'No asistió',
        badgeClass: 'bg-[#DC2626]/10 text-[#DC2626] border-[#DC2626]/25',
      }
    : checkedOutAt
    ? {
        key: 'checked_out',
        label: 'Salida registrada',
        badgeClass: 'bg-[#2563EB]/10 text-[#2563EB] border-[#2563EB]/25',
      }
    : checkedInAt
    ? {
        key: 'checked_in',
        label: 'Ingreso registrado',
        badgeClass: 'bg-[#16A34A]/10 text-[#16A34A] border-[#16A34A]/25',
      }
    : {
        key: 'not_checked_in',
        label: 'Sin ingreso registrado',
        badgeClass: 'bg-[#EEF1F8] text-[#6B7280] border-[#D9DEEA]',
      };

  return (
    <div className="space-y-6 max-w-3xl mx-auto animate-fadeIn">
      {/* Encabezado de la vista */}
      <div className="bg-[#FFFFFF] rounded-2xl border border-[#E2E6F0] p-5 sm:p-6 shadow-sm">
        <div className="flex items-start gap-3.5">
          <div className="w-11 h-11 rounded-xl bg-[#1C22CF]/10 border border-[#1C22CF]/20 flex items-center justify-center text-[#1C22CF] flex-shrink-0">
            <KeyRound className="w-5 h-5" />
          </div>
          <div className="min-w-0">
            <h1 className="text-lg sm:text-2xl font-bold text-[#070B75] tracking-tight">
              Validación de Acceso por Código Único
            </h1>
            <p className="text-xs sm:text-sm text-[#6B7280] mt-1">
              Ingresa el código único del comprobante del estudiante para verificar en tiempo real si la reserva autoriza el uso del cubículo y registrar su ingreso o salida.
            </p>
          </div>
        </div>
      </div>

      {/* Formulario de ingreso manual del código (Responsive HU018) */}
      <div className="bg-[#FFFFFF] rounded-2xl border border-[#E2E6F0] p-5 sm:p-6 shadow-sm">
        <form onSubmit={handleSubmit} className="space-y-4">
          <div>
            <label
              htmlFor="access-code-input"
              className="block text-xs font-bold text-[#070B75] uppercase tracking-wider mb-2"
            >
              Código de validación
            </label>
            <div className="flex flex-col sm:flex-row items-stretch sm:items-center gap-3">
              <div className="relative flex-1 min-w-0">
                <Search className="w-4 h-4 text-[#6B7280] absolute left-3.5 top-3.5 pointer-events-none" />
                <input
                  id="access-code-input"
                  data-testid="access-code-input"
                  type="text"
                  autoComplete="off"
                  spellCheck="false"
                  placeholder="CBK-XXXX"
                  value={codeInput}
                  onChange={(e) => setCodeInput(e.target.value)}
                  disabled={validating || attendanceLoading}
                  className="w-full pl-10 pr-4 py-2.5 bg-[#FFFFFF] border border-[#D9DEEA] rounded-xl text-sm sm:text-base font-mono font-bold text-[#1F2937] placeholder-[#6B7280] uppercase tracking-wider focus:outline-none focus:ring-2 focus:ring-[#1C22CF]/30 focus:border-[#1C22CF] disabled:opacity-60"
                />
              </div>

              <div className="flex flex-col sm:flex-row items-stretch sm:items-center gap-2">
                <button
                  type="submit"
                  data-testid="validate-code-submit-btn"
                  disabled={validating || attendanceLoading}
                  className="w-full sm:w-auto inline-flex items-center justify-center gap-2 px-5 py-2.5 rounded-xl bg-[#1C22CF] hover:bg-[#161BB0] text-white text-xs sm:text-sm font-bold transition-colors shadow-sm disabled:opacity-60 disabled:cursor-not-allowed"
                >
                  {validating ? (
                    <>
                      <Loader2 className="w-4 h-4 animate-spin" />
                      <span>Validando reserva...</span>
                    </>
                  ) : (
                    <>
                      <ShieldCheck className="w-4 h-4" />
                      <span>Validar reserva</span>
                    </>
                  )}
                </button>

                {(result || serviceError || codeInput) && (
                  <button
                    type="button"
                    data-testid="clear-validation-btn"
                    disabled={validating || attendanceLoading}
                    onClick={handleClear}
                    className="w-full sm:w-auto inline-flex items-center justify-center gap-1.5 px-4 py-2.5 rounded-xl bg-[#FFFFFF] hover:bg-[#EEF1F8] text-[#070B75] text-xs sm:text-sm font-semibold border border-[#D9DEEA] transition-colors"
                  >
                    <RotateCcw className="w-3.5 h-3.5" />
                    <span>Nueva validación</span>
                  </button>
                )}
              </div>
            </div>
            <p className="text-[11px] text-[#6B7280] mt-2">
              Formato esperado: <span className="font-mono text-[#070B75] font-semibold">CBK-XXXX</span> (ej. CBK-A7F2; se normaliza automáticamente a mayúsculas).
            </p>
          </div>
        </form>
      </div>

      {/* Error de comunicación o permisos (Punto 22) */}
      {serviceError && (
        <div
          data-testid="validation-service-error"
          className="bg-[#DC2626]/10 border border-[#DC2626]/25 rounded-2xl p-5 flex items-start gap-3.5 text-[#DC2626] animate-fadeIn"
        >
          <XCircle className="w-6 h-6 text-[#DC2626] flex-shrink-0 mt-0.5" />
          <div className="min-w-0">
            <h2 className="text-sm sm:text-base font-bold text-[#DC2626]">
              Error de validación
            </h2>
            <p className="text-xs sm:text-sm mt-1">{serviceError}</p>
          </div>
        </div>
      )}

      {/* Tarjeta de Resultado de Validación y Control de Asistencia (HU020 + HU021) */}
      {result && (
        <div
          data-testid="validation-result-card"
          className={`rounded-2xl border bg-[#FFFFFF] p-5 sm:p-6 space-y-5 shadow-md animate-fadeIn ${
            isValidNow
              ? 'border-[#16A34A]/40 border-t-4 border-t-[#16A34A]'
              : isWarningTiming
              ? 'border-[#D97706]/40 border-t-4 border-t-[#D97706]'
              : 'border-[#DC2626]/40 border-t-4 border-t-[#DC2626]'
          }`}
        >
          {/* Cabecera del resultado con texto explícito */}
          <div className="flex flex-col sm:flex-row sm:items-center justify-between gap-3 border-b pb-4 border-[#E2E6F0]">
            <div className="flex items-start sm:items-center gap-3.5">
              <div
                className={`w-12 h-12 rounded-xl flex items-center justify-center flex-shrink-0 border ${
                  isValidNow
                    ? 'bg-[#16A34A]/10 border-[#16A34A]/30 text-[#16A34A]'
                    : isWarningTiming
                    ? 'bg-[#D97706]/10 border-[#D97706]/30 text-[#D97706]'
                    : 'bg-[#DC2626]/10 border-[#DC2626]/30 text-[#DC2626]'
                }`}
              >
                {isValidNow ? (
                  <CheckCircle2 className="w-7 h-7" />
                ) : isWarningTiming ? (
                  <Clock className="w-7 h-7" />
                ) : (
                  <XCircle className="w-7 h-7" />
                )}
              </div>

              <div className="min-w-0">
                <div className="flex flex-wrap items-center gap-2 mb-1">
                  <span
                    data-testid="validation-result-heading"
                    className={`inline-block text-xs font-extrabold uppercase tracking-wider px-2.5 py-0.5 rounded-full border ${
                      isValidNow
                        ? 'bg-[#16A34A]/10 text-[#16A34A] border-[#16A34A]/25'
                        : isWarningTiming
                        ? 'bg-[#D97706]/10 text-[#D97706] border-[#D97706]/25'
                        : 'bg-[#DC2626]/10 text-[#DC2626] border-[#DC2626]/25'
                    }`}
                  >
                    {isValidNow ? 'RESERVA VÁLIDA' : 'RESERVA NO VÁLIDA PARA ACCESO'}
                  </span>

                  {reservation && (
                    <span
                      data-testid="attendance-status-badge"
                      className={`inline-block text-xs font-bold px-2.5 py-0.5 rounded-full border ${attendanceVisualState.badgeClass}`}
                    >
                      {attendanceVisualState.label}
                    </span>
                  )}
                </div>

                <h2
                  data-testid="validation-result-subtitle"
                  className="text-base sm:text-lg font-bold text-[#070B75]"
                >
                  {ACCESS_REASON_TITLES[result.access_status] || 'Reserva no válida'}
                </h2>

                <p
                  data-testid="validation-result-message"
                  className={`text-xs sm:text-sm mt-1 font-medium ${
                    isValidNow
                      ? 'text-[#16A34A]'
                      : isWarningTiming
                      ? 'text-[#D97706]'
                      : 'text-[#DC2626]'
                  }`}
                >
                  {result.message}
                </p>
              </div>
            </div>
          </div>

          {/* Avisos de éxito o error al registrar Check-in / Check-out (HU021) */}
          {attendanceFeedback && (
            <div
              data-testid="attendance-feedback-banner"
              className="p-3.5 rounded-xl bg-[#16A34A]/10 border border-[#16A34A]/25 text-[#16A34A] text-xs sm:text-sm font-semibold flex items-center gap-2.5"
            >
              <CheckCircle2 className="w-4 h-4 text-[#16A34A] flex-shrink-0" />
              <span>{attendanceFeedback}</span>
            </div>
          )}

          {attendanceError && (
            <div
              data-testid="attendance-error-banner"
              className="p-3.5 rounded-xl bg-[#DC2626]/10 border border-[#DC2626]/25 text-[#DC2626] text-xs sm:text-sm font-semibold flex items-center gap-2.5"
            >
              <XCircle className="w-4 h-4 text-[#DC2626] flex-shrink-0" />
              <span>{attendanceError}</span>
            </div>
          )}

          {/* Panel de Acciones de Check-in / Check-out (HU021 - Puntos 18, 19 y 20) */}
          {reservation && (isValidNow || checkedInAt) && (
            <div
              data-testid="attendance-action-panel"
              className="bg-[#EEF1F8] border border-[#D9DEEA] rounded-xl p-4 flex flex-col sm:flex-row sm:items-center justify-between gap-4"
            >
              <div className="space-y-1">
                <span className="text-xs font-bold uppercase tracking-wider text-[#070B75] block">
                  Control de Asistencia (Check-in / Check-out)
                </span>
                <div className="flex flex-wrap items-center gap-4 text-xs text-[#6B7280]">
                  <span>
                    Ingreso:{' '}
                    <strong className="text-[#1F2937]" data-testid="attendance-checkin-time">
                      {checkedInTimeSV || 'Sin registrar'}
                    </strong>
                  </span>
                  <span>
                    Salida:{' '}
                    <strong className="text-[#1F2937]" data-testid="attendance-checkout-time">
                      {checkedOutTimeSV || 'Sin registrar'}
                    </strong>
                  </span>
                </div>
              </div>

              <div className="flex flex-col sm:flex-row items-stretch sm:items-center gap-2.5">
                {isValidNow && !checkedInAt && (
                  <button
                    type="button"
                    data-testid="register-checkin-btn"
                    disabled={attendanceLoading}
                    onClick={handleCheckIn}
                    className="w-full sm:w-auto inline-flex items-center justify-center gap-2 px-4 py-2.5 rounded-xl bg-[#16A34A] hover:opacity-90 text-white text-xs sm:text-sm font-bold transition-colors shadow-sm disabled:opacity-60"
                  >
                    {attendanceLoading ? (
                      <Loader2 className="w-4 h-4 animate-spin" />
                    ) : (
                      <LogIn className="w-4 h-4" />
                    )}
                    <span>Registrar ingreso</span>
                  </button>
                )}

                {checkedInAt && !checkedOutAt && (
                  <button
                    type="button"
                    data-testid="register-checkout-btn"
                    disabled={attendanceLoading}
                    onClick={handleCheckOut}
                    className="w-full sm:w-auto inline-flex items-center justify-center gap-2 px-4 py-2.5 rounded-xl bg-[#D97706] hover:opacity-90 text-white text-xs sm:text-sm font-bold transition-colors shadow-sm disabled:opacity-60"
                  >
                    {attendanceLoading ? (
                      <Loader2 className="w-4 h-4 animate-spin" />
                    ) : (
                      <LogOut className="w-4 h-4" />
                    )}
                    <span>Registrar salida</span>
                  </button>
                )}

                {checkedInAt && checkedOutAt && (
                  <span
                    data-testid="attendance-completed-badge"
                    className="w-full sm:w-auto inline-flex items-center justify-center gap-1.5 px-4 py-2 rounded-xl bg-[#2563EB]/10 border border-[#2563EB]/25 text-[#2563EB] text-xs sm:text-sm font-bold"
                  >
                    <CheckCircle2 className="w-4 h-4" />
                    <span>Uso completado</span>
                  </span>
                )}
              </div>
            </div>
          )}

          {/* Datos de la reserva si fue encontrada en Supabase (Puntos 6, 11 y 26) */}
          {reservation && (
            <div
              data-testid="validation-reservation-details"
              className="grid grid-cols-1 sm:grid-cols-2 gap-3.5 text-xs"
            >
              <div className="bg-[#F7F8FC] border border-[#E2E6F0] rounded-xl p-3.5">
                <span className="text-[#6B7280] font-semibold flex items-center gap-1.5 mb-1">
                  <User className="w-3.5 h-3.5 text-[#1C22CF]" />
                  <span>Estudiante</span>
                </span>
                <p className="text-sm font-bold text-[#1F2937] break-words">
                  {reservation.estudiante}
                </p>
              </div>

              <div className="bg-[#F7F8FC] border border-[#E2E6F0] rounded-xl p-3.5">
                <span className="text-[#6B7280] font-semibold flex items-center gap-1.5 mb-1">
                  <Hash className="w-3.5 h-3.5 text-[#1C22CF]" />
                  <span>Carnet / Código institucional</span>
                </span>
                <p className="text-sm font-bold text-[#1F2937] break-words">
                  {reservation.carnet}
                </p>
              </div>

              <div className="bg-[#F7F8FC] border border-[#E2E6F0] rounded-xl p-3.5">
                <span className="text-[#6B7280] font-semibold flex items-center gap-1.5 mb-1">
                  <DoorClosed className="w-3.5 h-3.5 text-[#1C22CF]" />
                  <span>Cubículo</span>
                </span>
                <p className="text-sm font-bold text-[#1F2937] break-words">
                  {reservation.cubiculo}
                </p>
              </div>

              <div className="bg-[#F7F8FC] border border-[#E2E6F0] rounded-xl p-3.5">
                <span className="text-[#6B7280] font-semibold flex items-center gap-1.5 mb-1">
                  <MapPin className="w-3.5 h-3.5 text-[#1C22CF]" />
                  <span>Ubicación</span>
                </span>
                <p className="text-sm font-bold text-[#1F2937] break-words">
                  {reservation.ubicacion}
                </p>
              </div>

              <div className="bg-[#F7F8FC] border border-[#E2E6F0] rounded-xl p-3.5">
                <span className="text-[#6B7280] font-semibold flex items-center gap-1.5 mb-1">
                  <Calendar className="w-3.5 h-3.5 text-[#1C22CF]" />
                  <span>Fecha de reserva</span>
                </span>
                <p className="text-sm font-bold text-[#1F2937]">
                  {reservation.fecha}
                </p>
              </div>

              <div className="bg-[#F7F8FC] border border-[#E2E6F0] rounded-xl p-3.5">
                <span className="text-[#6B7280] font-semibold flex items-center gap-1.5 mb-1">
                  <Clock className="w-3.5 h-3.5 text-[#1C22CF]" />
                  <span>Horario reservado</span>
                </span>
                <p className="text-sm font-bold text-[#1F2937]">
                  {reservation.hora_inicio} - {reservation.hora_fin} hrs
                </p>
              </div>

              <div className="bg-[#F7F8FC] border border-[#E2E6F0] rounded-xl p-3.5">
                <span className="text-[#6B7280] font-semibold flex items-center gap-1.5 mb-1">
                  <AlertTriangle className="w-3.5 h-3.5 text-[#1C22CF]" />
                  <span>Estado en el sistema</span>
                </span>
                <p className="text-sm font-bold text-[#1F2937]">
                  {STATUS_LABELS_ES[reservation.estado] || reservation.estado}
                </p>
              </div>

              <div className="bg-[#F7F8FC] border border-[#E2E6F0] rounded-xl p-3.5">
                <span className="text-[#6B7280] font-semibold flex items-center gap-1.5 mb-1">
                  <KeyRound className="w-3.5 h-3.5 text-[#1C22CF]" />
                  <span>Código único</span>
                </span>
                <p className="text-sm font-mono font-bold text-[#070B75] tracking-wider">
                  {reservation.codigo_validacion}
                </p>
              </div>
              {Array.isArray(reservation.locker_codes) && reservation.locker_codes.length > 0 && (
                <div className="bg-[#EEF1F8]/70 border border-[#D9DEEA] rounded-xl p-3.5 sm:col-span-2">
                  <span className="text-[#070B75] font-semibold flex items-center gap-1.5 mb-1">
                    <KeyRound className="w-3.5 h-3.5 text-[#1C22CF]" />
                    <span>Casilleros asignados ({reservation.locker_codes.length})</span>
                  </span>
                  <p className="text-sm font-mono font-bold text-[#070B75] tracking-wide">
                    {reservation.locker_codes.join(', ')}
                  </p>
                </div>
              )}
            </div>
          )}
        </div>
      )}
    </div>
  );
}
