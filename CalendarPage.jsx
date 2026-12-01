import React, { useState, useEffect, useCallback } from 'react';
import { Link } from 'react-router-dom';
import { useAuth } from '../context/AuthContext';
import {
  getMyCalendarReservas,
  cancelMyReservation,
  CALENDAR_LOAD_ERROR_MESSAGE,
} from '../services/reservasService';
import ReservationsCalendar from '../components/ReservationsCalendar';
import ReservationCancelModal from '../components/ReservationCancelModal';
import {
  Calendar,
  CalendarPlus,
  Loader2,
  AlertCircle,
  RefreshCw,
} from 'lucide-react';

export default function CalendarPage() {
  const { user } = useAuth();
  const [reservas, setReservas] = useState([]);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState(null);
  const [cancellingId, setCancellingId] = useState(null);
  const [cancelModalEvent, setCancelModalEvent] = useState(null);
  const [cancelModalError, setCancelModalError] = useState(null);

  const fetchCalendarData = useCallback(async () => {
    if (!user?.id) return;
    setLoading(true);
    setError(null);

    const result = await getMyCalendarReservas(user.id);
    if (!result.success) {
      setError(result.error || CALENDAR_LOAD_ERROR_MESSAGE);
    } else {
      setReservas(result.data || []);
    }
    setLoading(false);
  }, [user?.id]);

  useEffect(() => {
    fetchCalendarData();
  }, [fetchCalendarData]);

  const handleOpenCancelFromCalendar = (eventItem) => {
    if (!eventItem?.id) return;
    setCancelModalError(null);
    setCancelModalEvent(eventItem);
  };

  const handleConfirmCancelFromCalendar = async ({ reservaId, reason, note }) => {
    const targetId = reservaId || cancelModalEvent?.id;
    if (!targetId || !user?.id) return;
    setCancellingId(targetId);
    setCancelModalError(null);

    const res = await cancelMyReservation({
      reservaId: targetId,
      reason,
      note,
    });
    if (res.success) {
      setCancelModalEvent(null);
      await fetchCalendarData();
    } else {
      setCancelModalError(res.error || 'No fue posible cancelar la reserva.');
    }
    setCancellingId(null);
  };

  return (
    <div className="space-y-6 animate-fadeIn">
      {/* Header Banner */}
      <div className="bg-[#FFFFFF] rounded-xl border border-[#E2E6F0] p-6 sm:p-8 shadow-sm">
        <div className="flex flex-col sm:flex-row sm:items-center sm:justify-between gap-4">
          <div className="flex items-center gap-4">
            <div className="w-12 h-12 rounded-xl bg-[#EEF1F8] text-[#1C22CF] border border-[#D9DEEA] flex items-center justify-center flex-shrink-0">
              <Calendar className="w-6 h-6 text-[#1C22CF]" />
            </div>
            <div>
              <h1 className="text-xl sm:text-2xl font-bold text-[#070B75] tracking-tight">
                Calendario de Mis Reservas
              </h1>
              <p className="mt-1 text-xs sm:text-sm text-[#6B7280]">
                Visualiza tus reservas pasadas, actuales y programadas por mes, semana o día.
              </p>
            </div>
          </div>

          <div className="flex items-center gap-2.5 self-start sm:self-auto">
            <Link
              to="/cubiculos"
              className="inline-flex items-center gap-1.5 px-3.5 py-2 bg-[#1C22CF] hover:bg-[#161BB0] text-[#FFFFFF] text-xs font-semibold rounded-lg transition-colors shadow-xs"
            >
              <CalendarPlus className="w-3.5 h-3.5 text-[#DDE2FF]" />
              <span>Reservar cubículo</span>
            </Link>

            <button
              type="button"
              onClick={fetchCalendarData}
              className="inline-flex items-center gap-1.5 px-3 py-2 bg-[#FFFFFF] hover:bg-[#EEF1F8] text-[#070B75] border border-[#D9DEEA] text-xs font-semibold rounded-lg transition-colors"
            >
              <RefreshCw className="w-3.5 h-3.5 text-[#1C22CF]" />
              <span>Actualizar</span>
            </button>
          </div>
        </div>
      </div>

      {/* Estado de Carga (Punto 28) */}
      {loading && (
        <div className="bg-[#FFFFFF] rounded-xl border border-[#E2E6F0] p-12 text-center shadow-sm">
          <Loader2 className="w-8 h-8 mx-auto text-[#1C22CF] animate-spin mb-3" />
          <p className="text-sm font-semibold text-[#070B75]">Cargando calendario de reservas...</p>
          <p className="text-xs text-[#6B7280] mt-1">Consultando tus horarios en Supabase</p>
        </div>
      )}

      {/* Estado de Error (Punto 30) */}
      {!loading && error && (
        <div className="bg-[#FFFFFF] rounded-xl border border-[#DC2626]/30 p-8 text-center shadow-sm max-w-lg mx-auto">
          <div className="w-12 h-12 mx-auto rounded-full bg-[#DC2626]/10 text-[#DC2626] border border-[#DC2626]/25 flex items-center justify-center mb-3">
            <AlertCircle className="w-6 h-6" />
          </div>
          <h3 className="text-base font-bold text-[#070B75]">{CALENDAR_LOAD_ERROR_MESSAGE}</h3>
          <p className="text-xs text-[#6B7280] mt-1 mb-5">{error}</p>
          <button
            type="button"
            onClick={fetchCalendarData}
            className="inline-flex items-center gap-2 px-4 py-2 bg-[#1C22CF] text-[#FFFFFF] text-xs font-semibold rounded-lg hover:bg-[#161BB0] transition-colors shadow-sm"
          >
            <RefreshCw className="w-3.5 h-3.5" />
            <span>Reintentar</span>
          </button>
        </div>
      )}

      {/* Calendario Interactivo */}
      {!loading && !error && (
        <ReservationsCalendar
          reservas={reservas}
          variant="light"
          isAdminView={false}
          onCancelReservation={handleOpenCancelFromCalendar}
          operatingId={cancellingId}
          emptyPeriodMessage="No tienes reservas para este período."
        />
      )}

      <ReservationCancelModal
        reserva={cancelModalEvent}
        isOpen={Boolean(cancelModalEvent)}
        isAdmin={false}
        isSubmitting={Boolean(cancellingId)}
        externalError={cancelModalError}
        onClose={() => {
          setCancelModalEvent(null);
          setCancelModalError(null);
        }}
        onConfirm={handleConfirmCancelFromCalendar}
      />
    </div>
  );
}
