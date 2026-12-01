import React, { useState, useEffect } from 'react';
import { Link } from 'react-router-dom';
import { useAuth } from '../context/AuthContext';
import {
  getMyActiveReservas,
  cancelMyReservation,
  generateReservationReceiptPDF,
  extractReservationLockerCodes,
} from '../services/reservasService';
import ReservationCancelModal from '../components/ReservationCancelModal';
import IncidentReportModal from '../components/IncidentReportModal';
import { createIncident } from '../services/incidentsService';
import {
  getMyWaitlistEntries,
  cancelMyWaitlistEntry,
  claimWaitlistSlot,
  WAITLIST_STATUS_LABELS,
} from '../services/waitlistService';
import { ACTIVE_RESERVATION_STATUS_FILTER_OPTIONS } from '../constants/formCatalogs';
import {
  CalendarCheck2,
  DoorClosed,
  MapPin,
  Calendar,
  Clock,
  Users,
  AlertCircle,
  Loader2,
  RefreshCw,
  CheckCircle2,
  XCircle,
  AlertTriangle,
  FileDown,
  ShieldCheck,
  X,
  Lock,
} from 'lucide-react';

export default function MyBookingsPage() {
  const { user } = useAuth();
  const [reservas, setReservas] = useState([]);
  const [statusFilter, setStatusFilter] = useState('all');
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState(null);

  // Estados para modal de cancelación
  const [cancelModalReserva, setCancelModalReserva] = useState(null);
  const [isCancelling, setIsCancelling] = useState(false);
  const [cancelError, setCancelError] = useState(null);

  // Estados para descarga de comprobante PDF (HU019)
  const [downloadingId, setDownloadingId] = useState(null);
  const [receiptError, setReceiptError] = useState(null);

  // Estados para Lista de Espera (HU027.14)
  const [waitlistEntries, setWaitlistEntries] = useState([]);
  const [processingWaitlistId, setProcessingWaitlistId] = useState(null);
  const [waitlistMessage, setWaitlistMessage] = useState(null);
  const [waitlistError, setWaitlistError] = useState(null);

  // Estados para reporte de incidencia sobre reserva (HU039.7, HU039.16)
  const [incidentReserva, setIncidentReserva] = useState(null);
  const [submittingIncident, setSubmittingIncident] = useState(false);
  const [incidentError, setIncidentError] = useState(null);
  const [incidentSuccess, setIncidentSuccess] = useState(null);

  const handleReportReservaIncident = async (payload) => {
    setSubmittingIncident(true);
    setIncidentError(null);
    setIncidentSuccess(null);

    const res = await createIncident(payload);
    if (!res.success) {
      setIncidentError(res.error || 'No fue posible registrar la incidencia.');
    } else {
      setIncidentReserva(null);
      setIncidentSuccess('Tu incidencia vinculada a la reserva fue reportada a administración.');
    }
    setSubmittingIncident(false);
  };

  const handleDownloadReceipt = async (reserva) => {
    if (!reserva?.id || !user?.id) return;
    setDownloadingId(reserva.id);
    setReceiptError(null);

    const res = await generateReservationReceiptPDF(reserva.id, { userId: user.id });
    if (!res.success) {
      setReceiptError(res.error || 'No fue posible generar el comprobante.');
    }
    setDownloadingId(null);
  };

  const fetchReservas = async () => {
    if (!user?.id) return;
    setLoading(true);
    setError(null);
    const [result, waitlistRes] = await Promise.all([
      getMyActiveReservas(user.id),
      getMyWaitlistEntries(),
    ]);
    if (!result.success) {
      setError(result.error);
    } else {
      setReservas(result.data || []);
    }
    if (waitlistRes?.success && Array.isArray(waitlistRes.data)) {
      setWaitlistEntries(waitlistRes.data);
    }
    setLoading(false);
  };

  const handleCancelWaitlist = async (waitlistId) => {
    if (!waitlistId) return;
    setProcessingWaitlistId(waitlistId);
    setWaitlistError(null);
    setWaitlistMessage(null);

    const res = await cancelMyWaitlistEntry(waitlistId);
    if (!res.success) {
      setWaitlistError(res.error || 'No fue posible cancelar la entrada de lista de espera.');
    } else {
      setWaitlistMessage('Tu entrada en la lista de espera fue cancelada.');
      await fetchReservas();
    }
    setProcessingWaitlistId(null);
  };

  const handleClaimWaitlist = async (waitlistId) => {
    if (!waitlistId) return;
    setProcessingWaitlistId(waitlistId);
    setWaitlistError(null);
    setWaitlistMessage(null);

    const res = await claimWaitlistSlot(waitlistId);
    if (!res.success) {
      setWaitlistError(res.error || 'No fue posible reclamar el horario.');
    } else {
      setWaitlistMessage('Horario reclamado exitosamente. Tu reserva ha sido registrada.');
      await fetchReservas();
    }
    setProcessingWaitlistId(null);
  };

  useEffect(() => {
    fetchReservas();
  }, [user?.id]);

  const handleConfirmCancel = async ({ reservaId, reason, note }) => {
    if (!cancelModalReserva || !user?.id) return;
    setIsCancelling(true);
    setCancelError(null);

    const result = await cancelMyReservation({
      reservaId: reservaId || cancelModalReserva.id,
      reason,
      note,
    });
    if (result.success) {
      setCancelModalReserva(null);
      await fetchReservas();
    } else {
      setCancelError(result.error || 'No fue posible cancelar la reserva.');
    }
    setIsCancelling(false);
  };

  // Formateador de fecha amigable (ej: "Sábado, 29 de agosto de 2026")
  const formatDateSpanish = (dateStr) => {
    if (!dateStr) return '';
    try {
      const [year, month, day] = dateStr.split('-');
      const dateObj = new Date(year, Number.parseInt(month, 10) - 1, day);
      const formatted = new Intl.DateTimeFormat('es-ES', {
        weekday: 'long',
        day: 'numeric',
        month: 'long',
        year: 'numeric'
      }).format(dateObj);
      return formatted.charAt(0).toUpperCase() + formatted.slice(1);
    } catch {
      return dateStr;
    }
  };

  // Formateador de hora (HH:MM)
  const formatTimeRange = (start, end) => {
    const s = start ? start.substring(0, 5) : '--:--';
    const e = end ? end.substring(0, 5) : '--:--';
    return `${s} - ${e} hrs`;
  };

  return (
    <div className="space-y-6 animate-fadeIn">
      {/* Header Banner */}
      <div className="bg-[#FFFFFF] rounded-xl border border-[#E2E6F0] p-6 sm:p-8 shadow-sm">
        <div className="flex flex-col sm:flex-row sm:items-center sm:justify-between gap-4">
          <div className="flex items-center gap-4">
            <div className="w-12 h-12 rounded-xl bg-[#EEF1F8] text-[#1C22CF] border border-[#D9DEEA] flex items-center justify-center flex-shrink-0">
              <CalendarCheck2 className="w-6 h-6 text-[#1C22CF]" />
            </div>
            <div>
              <h1 className="text-xl sm:text-2xl font-bold text-[#070B75] tracking-tight">
                Mis Reservas Activas
              </h1>
              <p className="mt-1 text-xs sm:text-sm text-[#6B7280]">
                Consulta el estado y horario de tus solicitudes vigentes de cubículos en biblioteca.
              </p>
            </div>
          </div>

          {!loading && !error && (
            <div className="flex flex-wrap items-center gap-2.5 self-start sm:self-auto">
              {reservas.length > 0 && (
                <div className="flex items-center gap-2">
                  <label
                    htmlFor="my-bookings-status-filter"
                    className="text-xs font-semibold text-[#070B75]"
                  >
                    Estado:
                  </label>
                  <select
                    id="my-bookings-status-filter"
                    name="statusFilter"
                    data-testid="my-bookings-status-filter"
                    value={statusFilter}
                    onChange={(e) => setStatusFilter(e.target.value)}
                    className="cbk-select text-xs py-1.5 pl-3"
                  >
                    {ACTIVE_RESERVATION_STATUS_FILTER_OPTIONS.map((opt) => (
                      <option key={opt.value} value={opt.value}>
                        {opt.label}
                      </option>
                    ))}
                  </select>
                </div>
              )}
              <div className="inline-flex items-center gap-2 px-3 py-1.5 bg-[#F7F8FC] border border-[#D9DEEA] rounded-lg text-xs font-semibold text-[#070B75]">
                <span className="w-2 h-2 rounded-full bg-[#1C22CF]"></span>
                <span>{reservas.length} {reservas.length === 1 ? 'reserva activa' : 'reservas activas'}</span>
              </div>
            </div>
          )}
        </div>
      </div>

      {/* Estado de Carga */}
      {loading && (
        <div className="bg-[#FFFFFF] rounded-xl border border-[#E2E6F0] p-12 text-center shadow-sm">
          <Loader2 className="w-8 h-8 mx-auto text-[#1C22CF] animate-spin mb-3" />
          <p className="text-sm font-semibold text-[#070B75]">Cargando reservas...</p>
          <p className="text-xs text-[#6B7280] mt-1">Consultando tus solicitudes registradas en Supabase</p>
        </div>
      )}

      {/* Estado de Error */}
      {!loading && error && (
        <div className="bg-[#FFFFFF] rounded-xl border border-[#DC2626]/30 p-8 text-center shadow-sm max-w-lg mx-auto">
          <div className="w-12 h-12 mx-auto rounded-full bg-[#DC2626]/10 text-[#DC2626] border border-[#DC2626]/25 flex items-center justify-center mb-3">
            <AlertCircle className="w-6 h-6" />
          </div>
          <h3 className="text-base font-bold text-[#070B75]">No fue posible cargar tus reservas</h3>
          <p className="text-xs text-[#6B7280] mt-1 mb-5">
            Ocurrió un error de conexión con la base de datos. Intenta nuevamente.
          </p>
          <button
            type="button"
            onClick={fetchReservas}
            className="inline-flex items-center gap-2 px-4 py-2 bg-[#1C22CF] text-[#FFFFFF] text-xs font-semibold rounded-lg hover:bg-[#161BB0] transition-colors shadow-sm"
          >
            <RefreshCw className="w-3.5 h-3.5" />
            <span>Reintentar</span>
          </button>
        </div>
      )}

      {/* Estado Sin Reservas (Empty State) */}
      {!loading && !error && reservas.length === 0 && (
        <div className="bg-[#FFFFFF] rounded-xl border border-[#E2E6F0] p-10 text-center shadow-sm max-w-md mx-auto my-6">
          <div className="w-14 h-14 mx-auto rounded-full bg-[#EEF1F8] text-[#1C22CF] border border-[#D9DEEA] flex items-center justify-center mb-4">
            <CalendarCheck2 className="w-7 h-7" />
          </div>
          <h3 className="text-lg font-bold text-[#070B75]">
            No tienes reservas activas.
          </h3>
          <p className="text-xs text-[#6B7280] mt-1 mb-6">
            Explora los cubículos disponibles y realiza una nueva reserva.
          </p>
          <Link
            to="/cubiculos"
            className="inline-flex items-center gap-2 bg-[#1C22CF] hover:bg-[#161BB0] text-[#FFFFFF] text-xs font-semibold px-5 py-2.5 rounded-lg transition-colors shadow-sm"
          >
            <DoorClosed className="w-4 h-4" />
            <span>Ver cubículos disponibles</span>
          </Link>
        </div>
      )}

      {/* Banner de error al generar comprobante PDF (HU019) */}
      {receiptError && (
        <div
          data-testid="receipt-download-error"
          className="bg-rose-50 border border-rose-200 rounded-xl p-4 flex items-center justify-between gap-3 text-rose-800 text-xs shadow-xs animate-fadeIn"
        >
          <div className="flex items-center gap-2.5">
            <AlertCircle className="w-4 h-4 text-rose-600 flex-shrink-0" />
            <span className="font-medium">{receiptError}</span>
          </div>
          <button
            type="button"
            onClick={() => setReceiptError(null)}
            className="text-rose-500 hover:text-rose-700 p-1 rounded"
            aria-label="Cerrar aviso"
          >
            <X className="w-4 h-4" />
          </button>
        </div>
      )}

      {/* Lista de Tarjetas de Reservas Activas */}
      {!loading && !error && reservas.length > 0 && (
        <div className="grid grid-cols-1 md:grid-cols-2 gap-5">
          {reservas
            .filter((r) => {
              if (statusFilter === 'all') return true;
              const norm = (r.estado || '').toLowerCase().trim();
              if (statusFilter === 'confirmed') return norm === 'confirmed' || norm === 'confirmada';
              if (statusFilter === 'pending') return norm === 'pending' || norm === 'pendiente';
              return norm === statusFilter;
            })
            .map((r) => {
            const normEstado = (r.estado || '').toLowerCase().trim();
            const isConfirmed = normEstado === 'confirmada' || normEstado === 'confirmed';
            const cubiculoInfo = r.cubiculos || {};
            const buildingName = cubiculoInfo.buildings?.nombre || 'Biblioteca Central';
            const floorName = cubiculoInfo.floors?.nombre || (cubiculoInfo.floor_id ? `Piso ${cubiculoInfo.floors?.numero || ''}` : 'Planta Principal');
            const lockerCodes = extractReservationLockerCodes(r);

            return (
              <div
                key={r.id}
                className="bg-[#FFFFFF] rounded-xl border border-[#E2E6F0] p-6 shadow-sm hover:border-[#D9DEEA] transition-all flex flex-col justify-between"
              >
                <div>
                  {/* Encabezado de la Reserva */}
                  <div className="flex items-start justify-between gap-3 border-b border-[#EEF1F8] pb-4 mb-4">
                    <div className="flex items-center gap-3">
                      <div className="w-10 h-10 rounded-lg bg-[#EEF1F8] text-[#1C22CF] border border-[#D9DEEA] flex items-center justify-center flex-shrink-0">
                        <DoorClosed className="w-5 h-5 text-[#1C22CF]" />
                      </div>
                      <div>
                        <div className="flex items-center gap-2">
                          <h2 className="text-base font-bold text-[#070B75]">
                            {cubiculoInfo.nombre || 'Cubículo'}
                          </h2>
                          {cubiculoInfo.codigo && (
                            <span className="text-[10px] font-bold px-2 py-0.5 rounded bg-[#EEF1F8] text-[#070B75] border border-[#D9DEEA]">
                              {cubiculoInfo.codigo}
                            </span>
                          )}
                        </div>
                        <div className="flex items-center gap-1.5 text-xs text-[#6B7280] mt-1">
                          <MapPin className="w-3.5 h-3.5 text-[#6B7280] flex-shrink-0" />
                          <span>{buildingName} • {floorName}</span>
                        </div>
                      </div>
                    </div>

                    {/* Badge de Estado */}
                    {isConfirmed ? (
                      <span className="inline-flex items-center gap-1 px-2.5 py-1 rounded-full text-xs font-semibold bg-emerald-50 text-emerald-700 border border-emerald-200">
                        <CheckCircle2 className="w-3.5 h-3.5" />
                        Confirmada
                      </span>
                    ) : (
                      <span className="inline-flex items-center gap-1 px-2.5 py-1 rounded-full text-xs font-semibold bg-amber-50 text-amber-700 border border-amber-200">
                        <Clock className="w-3.5 h-3.5" />
                        Pendiente
                      </span>
                    )}
                  </div>

                  {/* Datos Clave: Fecha, Horario y Cantidad */}
                  <div className="grid grid-cols-1 sm:grid-cols-2 gap-3 mb-4">
                    <div className="bg-[#F7F8FC] p-3 rounded-lg border border-[#E2E6F0]">
                      <div className="flex items-center gap-1.5 text-[11px] font-semibold text-[#6B7280] uppercase tracking-wider mb-1">
                        <Calendar className="w-3.5 h-3.5 text-[#1C22CF]" />
                        <span>Fecha</span>
                      </div>
                      <p className="text-xs font-bold text-[#1F2937]">
                        {formatDateSpanish(r.fecha)}
                      </p>
                    </div>

                    <div className="bg-[#F7F8FC] p-3 rounded-lg border border-[#E2E6F0]">
                      <div className="flex items-center gap-1.5 text-[11px] font-semibold text-[#6B7280] uppercase tracking-wider mb-1">
                        <Clock className="w-3.5 h-3.5 text-[#1C22CF]" />
                        <span>Horario</span>
                      </div>
                      <p className="text-xs font-bold text-[#1F2937]">
                        {formatTimeRange(r.hora_inicio, r.hora_fin)}
                      </p>
                    </div>
                  </div>

                  {/* Cantidad, Casilleros Asignados (HU044) y Motivo */}
                  <div className="space-y-2 mb-2">
                    <div className="flex items-center gap-2 text-xs text-[#1F2937] font-medium">
                      <Users className="w-3.5 h-3.5 text-[#1C22CF]" />
                      <span>
                        {r.cantidad_estudiantes}{' '}
                        {Number(r.cantidad_estudiantes) === 1
                          ? 'estudiante registrado'
                          : 'estudiantes registrados'}
                      </span>
                    </div>

                    <div
                      data-testid={`reservation-lockers-${r.id}`}
                      className="bg-[#EEF1F8]/70 border border-[#D9DEEA] rounded-lg p-2.5 text-xs flex flex-wrap items-center justify-between gap-2"
                    >
                      <span className="font-semibold text-[#070B75] inline-flex items-center gap-1.5">
                        <Lock className="w-3.5 h-3.5 text-[#1C22CF] flex-shrink-0" />
                        <span>Casilleros asignados:</span>
                      </span>
                      {lockerCodes.length > 0 ? (
                        <div className="flex flex-wrap items-center gap-1">
                          {lockerCodes.map((code) => (
                            <span
                              key={code}
                              className="px-2 py-0.5 rounded bg-[#FFFFFF] text-[#070B75] border border-[#D9DEEA] font-mono font-bold text-[11px]"
                            >
                              {code}
                            </span>
                          ))}
                        </div>
                      ) : (
                        <span className="text-[11px] font-semibold text-[#6B7280]">
                          {r.cantidad_estudiantes || 1} vinculado(s) a reserva
                        </span>
                      )}
                    </div>

                    {r.motivo && (
                      <div className="text-xs text-[#6B7280] bg-[#F7F8FC] p-3 rounded-lg border border-[#E2E6F0]">
                        <span className="font-semibold text-[#1F2937] block mb-0.5">Motivo:</span>
                        <p className="italic">"{r.motivo}"</p>
                      </div>
                    )}

                    {/* Código único de validación de solo lectura si la reserva está confirmada (HU019) */}
                    {isConfirmed && r.codigo_validacion && (
                      <div
                        data-testid={`validation-code-badge-${r.id}`}
                        className="text-xs bg-emerald-50/70 border border-emerald-200 rounded-lg p-2.5 flex items-center justify-between gap-2"
                      >
                        <span className="font-semibold text-emerald-800 flex items-center gap-1.5">
                          <ShieldCheck className="w-3.5 h-3.5 text-emerald-600 flex-shrink-0" />
                          <span>Código de validación:</span>
                        </span>
                        <span className="font-mono font-bold text-[#070B75] tracking-wider text-xs">
                          {r.codigo_validacion}
                        </span>
                      </div>
                    )}
                  </div>
                </div>

                {/* Pie de tarjeta con descarga de comprobante (solo confirmadas - HU019) y acción de cancelación */}
                <div className="pt-3 border-t border-[#EEF1F8] flex flex-wrap items-center justify-between gap-2 text-[11px] text-[#6B7280] mt-2">
                  <span>ID: #{r.id?.substring(0, 8)}</span>

                  <div className="flex flex-wrap items-center gap-3">
                    {isConfirmed && (
                      <button
                        type="button"
                        data-testid={`download-receipt-btn-${r.id}`}
                        disabled={downloadingId === r.id}
                        onClick={() => handleDownloadReceipt(r)}
                        className="inline-flex items-center gap-1.5 px-3 py-1.5 rounded-lg text-xs font-semibold bg-[#1C22CF] hover:bg-[#161BB0] text-[#FFFFFF] transition-colors shadow-2xs disabled:opacity-50"
                      >
                        {downloadingId === r.id ? (
                          <Loader2 className="w-3.5 h-3.5 animate-spin" />
                        ) : (
                          <FileDown className="w-3.5 h-3.5 text-[#DDE2FF]" />
                        )}
                        <span>Descargar comprobante</span>
                      </button>
                    )}

                    <button
                      type="button"
                      data-testid={`report-reservation-incident-btn-${r.id}`}
                      onClick={() => {
                        setIncidentError(null);
                        setIncidentReserva(r);
                      }}
                      className="inline-flex items-center gap-1.5 text-xs text-amber-700 hover:text-amber-800 font-semibold focus:outline-none hover:underline"
                    >
                      <AlertTriangle className="w-3.5 h-3.5" />
                      <span>Reportar incidencia</span>
                    </button>

                    <button
                      type="button"
                      onClick={() => setCancelModalReserva(r)}
                      className="inline-flex items-center gap-1.5 text-xs text-[#DC2626] hover:opacity-80 font-semibold focus:outline-none hover:underline"
                    >
                      <XCircle className="w-3.5 h-3.5" />
                      <span>Cancelar reserva</span>
                    </button>
                  </div>
                </div>
              </div>
            );
          })}
        </div>
      )}

      {/* Modal de Confirmación de Cancelación con Motivo Controlado (HU037.11) */}
      <ReservationCancelModal
        reserva={cancelModalReserva}
        isOpen={Boolean(cancelModalReserva)}
        isAdmin={false}
        isSubmitting={isCancelling}
        externalError={cancelError}
        onClose={() => {
          setCancelModalReserva(null);
          setCancelError(null);
        }}
        onConfirm={handleConfirmCancel}
      />

      {incidentSuccess && (
        <div
          data-testid="reservation-incident-success"
          className="p-4 rounded-xl bg-emerald-50 border border-emerald-200 text-emerald-800 text-xs font-semibold flex items-center gap-2"
        >
          <CheckCircle2 className="w-4 h-4 text-emerald-600 flex-shrink-0" />
          <span>{incidentSuccess}</span>
        </div>
      )}

      {/* Modal de Reporte de Incidencia de Reserva (HU039.7, HU039.16) */}
      <IncidentReportModal
        isOpen={Boolean(incidentReserva)}
        cubiculo={incidentReserva?.cubiculos || null}
        reserva={incidentReserva}
        isSubmitting={submittingIncident}
        externalError={incidentError}
        onClose={() => {
          setIncidentReserva(null);
          setIncidentError(null);
        }}
        onSubmit={handleReportReservaIncident}
      />

      {/* Sección: Lista de espera (HU027.14) */}
      {!loading && (waitlistEntries.length > 0 || waitlistMessage || waitlistError) && (
        <div
          data-testid="my-bookings-waitlist-section"
          className="bg-[#FFFFFF] rounded-xl border border-[#E2E6F0] p-6 sm:p-8 shadow-sm space-y-4"
        >
          <div className="flex items-center justify-between border-b border-[#EEF1F8] pb-4">
            <div className="flex items-center gap-3">
              <div className="w-10 h-10 rounded-lg bg-amber-50 text-amber-700 border border-amber-200 flex items-center justify-center flex-shrink-0">
                <Clock className="w-5 h-5" />
              </div>
              <div>
                <h2 className="text-lg font-bold text-[#070B75]">Lista de espera</h2>
                <p className="text-xs text-[#6B7280]">
                  Turnos en los que estás inscrito esperando liberación de horario (no cuentan como reservas activas).
                </p>
              </div>
            </div>
            <span className="px-2.5 py-1 rounded-full text-xs font-semibold bg-[#EEF1F8] text-[#070B75] border border-[#D9DEEA]">
              {waitlistEntries.length} {waitlistEntries.length === 1 ? 'en espera' : 'en espera'}
            </span>
          </div>

          {waitlistMessage && (
            <div
              data-testid="waitlist-action-success"
              className="p-3 rounded-lg bg-emerald-50 border border-emerald-200 text-emerald-800 text-xs flex items-center gap-2"
            >
              <CheckCircle2 className="w-4 h-4 text-emerald-600 flex-shrink-0" />
              <span className="font-semibold">{waitlistMessage}</span>
            </div>
          )}

          {waitlistError && (
            <div
              data-testid="waitlist-action-error"
              className="p-3 rounded-lg bg-rose-50 border border-rose-200 text-rose-800 text-xs flex items-center gap-2"
            >
              <AlertCircle className="w-4 h-4 text-rose-600 flex-shrink-0" />
              <span className="font-semibold">{waitlistError}</span>
            </div>
          )}

          <div className="grid grid-cols-1 md:grid-cols-2 gap-4">
            {waitlistEntries.map((item) => {
              const isNotified = item.status === 'notified';
              const statusLabel = WAITLIST_STATUS_LABELS[item.status] || item.status;

              return (
                <div
                  key={item.id}
                  data-testid={`waitlist-card-${item.id}`}
                  className={`rounded-xl border p-4 flex flex-col justify-between gap-3 ${
                    isNotified
                      ? 'bg-emerald-50/40 border-emerald-300'
                      : 'bg-[#F7F8FC] border-[#E2E6F0]'
                  }`}
                >
                  <div className="space-y-2">
                    <div className="flex items-start justify-between gap-2">
                      <div>
                        <h3 className="text-sm font-bold text-[#070B75]">
                          {item.cubiculo_nombre || 'Cubículo'}{' '}
                          {item.cubiculo_codigo ? `(${item.cubiculo_codigo})` : ''}
                        </h3>
                        <p className="text-xs text-[#6B7280]">
                          {item.fecha} • {formatTimeRange(item.hora_inicio, item.hora_fin)}
                        </p>
                      </div>
                      <span
                        data-testid={`waitlist-position-${item.id}`}
                        className="px-2.5 py-0.5 rounded-full text-xs font-bold bg-[#EEF1F8] text-[#1C22CF] border border-[#D9DEEA]"
                      >
                        Posición: {item.position ?? 1}
                      </span>
                    </div>

                    <div className="text-xs">
                      <span
                        className={`inline-flex items-center gap-1 px-2 py-0.5 rounded-full font-semibold ${
                          isNotified
                            ? 'bg-emerald-100 text-emerald-800'
                            : 'bg-amber-100 text-amber-800'
                        }`}
                      >
                        {statusLabel}
                      </span>
                    </div>
                  </div>

                  <div className="pt-2 border-t border-[#E2E6F0] flex flex-wrap items-center justify-end gap-2">
                    {isNotified && (
                      <button
                        type="button"
                        data-testid={`claim-waitlist-btn-${item.id}`}
                        disabled={processingWaitlistId === item.id}
                        onClick={() => handleClaimWaitlist(item.id)}
                        className="inline-flex items-center gap-1.5 px-3 py-1.5 rounded-lg text-xs font-semibold bg-emerald-600 hover:bg-emerald-700 text-white transition-colors shadow-xs disabled:opacity-50"
                      >
                        <CheckCircle2 className="w-3.5 h-3.5" />
                        <span>Reservar ahora</span>
                      </button>
                    )}

                    <button
                      type="button"
                      data-testid={`cancel-waitlist-btn-${item.id}`}
                      disabled={processingWaitlistId === item.id}
                      onClick={() => handleCancelWaitlist(item.id)}
                      className="inline-flex items-center gap-1.5 px-3 py-1.5 rounded-lg text-xs font-semibold text-rose-600 hover:bg-rose-50 border border-rose-200 transition-colors disabled:opacity-50"
                    >
                      <XCircle className="w-3.5 h-3.5" />
                      <span>Cancelar</span>
                    </button>
                  </div>
                </div>
              );
            })}
          </div>
        </div>
      )}
    </div>
  );
}
