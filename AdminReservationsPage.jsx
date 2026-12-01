import React, { useState, useEffect } from 'react';
import {
  getAllReservationsAdmin,
  updateReservationStatusAdmin,
  adminCancelReservation,
  formatCancellationReasonLabel,
  resolveCancellationActorLabel,
  getAllCubiclesAdmin
} from '../../services/adminService';
import ReservationsCalendar from '../../components/ReservationsCalendar';
import ReservationCancelModal from '../../components/ReservationCancelModal';
import { RESERVATION_STATUS_FILTER_OPTIONS } from '../../constants/formCatalogs';
import {
  CalendarCheck2,
  Clock,
  CheckCircle2,
  XCircle,
  Filter,
  Search,
  RefreshCw,
  Loader2,
  DoorClosed,
  Users,
  Calendar,
  AlertCircle,
  Check
} from 'lucide-react';

export default function AdminReservationsPage({ defaultView = 'table' }) {
  const [reservas, setReservas] = useState([]);
  const [cubiculos, setCubiculos] = useState([]);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState(null);
  const [operatingId, setOperatingId] = useState(null);
  const [displayMode, setDisplayMode] = useState(defaultView); // 'table' | 'calendar'

  // HU037: Modal de cancelación administrativa con motivo controlado
  const [cancelTargetReserva, setCancelTargetReserva] = useState(null);
  const [cancelModalError, setCancelModalError] = useState(null);

  // Filtros
  const [selectedStatus, setSelectedStatus] = useState('all');
  const [selectedDate, setSelectedDate] = useState('');
  const [selectedCubicleId, setSelectedCubicleId] = useState('');
  const [searchTerm, setSearchTerm] = useState('');

  const loadData = async () => {
    setLoading(true);
    setError(null);
    try {
      const [resList, cubList] = await Promise.all([
        getAllReservationsAdmin({
          estado: selectedStatus,
          fecha: selectedDate || null,
          cubiculoId: selectedCubicleId || null,
        }),
        getAllCubiclesAdmin(),
      ]);

      if (resList.success) setReservas(resList.data);
      if (cubList.success) setCubiculos(cubList.data);
    } catch (err) {
      setError('Error al cargar la lista de reservas.');
    } finally {
      setLoading(false);
    }
  };

  useEffect(() => {
    loadData();
  }, [selectedStatus, selectedDate, selectedCubicleId]);

  const handleStatusChange = async (reservaId, newStatus) => {
    setOperatingId(reservaId);
    const res = await updateReservationStatusAdmin(reservaId, newStatus);
    if (res.success) {
      await loadData();
    } else {
      alert(res.error || 'Error al actualizar el estado.');
    }
    setOperatingId(null);
  };

  const handleOpenAdminCancelModal = (reservaObj) => {
    if (!reservaObj) return;
    setCancelModalError(null);
    setCancelTargetReserva(reservaObj);
  };

  const handleConfirmAdminCancel = async ({ reservaId, reason, note }) => {
    const targetId = reservaId || cancelTargetReserva?.id;
    if (!targetId) return;
    setOperatingId(targetId);
    setCancelModalError(null);

    const res = await adminCancelReservation({
      reservaId: targetId,
      reason,
      note,
    });

    if (res.success) {
      setCancelTargetReserva(null);
      await loadData();
    } else {
      setCancelModalError(res.error || 'No fue posible cancelar la reserva.');
    }
    setOperatingId(null);
  };

  // Filtrado en memoria por término de búsqueda (estudiante o cubículo)
  const filteredReservas = reservas.filter((r) => {
    if (!searchTerm.trim()) return true;
    const term = searchTerm.toLowerCase();
    const studentName = (r.profiles?.nombre || r.profiles?.nombres || '').toLowerCase();
    const studentCode = (r.profiles?.codigo || '').toLowerCase();
    const studentEmail = (r.profiles?.email || '').toLowerCase();
    const cubName = (r.cubiculos?.nombre || '').toLowerCase();
    const cubCode = (r.cubiculos?.codigo || '').toLowerCase();

    return (
      studentName.includes(term) ||
      studentCode.includes(term) ||
      studentEmail.includes(term) ||
      cubName.includes(term) ||
      cubCode.includes(term)
    );
  });

  const renderBadge = (estado) => {
    const norm = (estado || '').toLowerCase().trim();
    if (norm === 'confirmed' || norm === 'confirmada') {
      return (
        <span className="inline-flex items-center gap-1 px-2.5 py-0.5 rounded-full text-xs font-semibold bg-[#16A34A]/10 text-[#16A34A] border border-[#16A34A]/25">
          <CheckCircle2 className="w-3 h-3" />
          <span>Confirmada</span>
        </span>
      );
    }
    if (norm === 'pending' || norm === 'pendiente') {
      return (
        <span className="inline-flex items-center gap-1 px-2.5 py-0.5 rounded-full text-xs font-semibold bg-[#D97706]/10 text-[#D97706] border border-[#D97706]/25">
          <Clock className="w-3 h-3" />
          <span>Pendiente</span>
        </span>
      );
    }
    if (norm === 'cancelled' || norm === 'cancelada') {
      return (
        <span className="inline-flex items-center gap-1 px-2.5 py-0.5 rounded-full text-xs font-semibold bg-[#DC2626]/10 text-[#DC2626] border border-[#DC2626]/25">
          <XCircle className="w-3 h-3" />
          <span>Cancelada</span>
        </span>
      );
    }
    return (
      <span className="inline-flex items-center gap-1 px-2.5 py-0.5 rounded-full text-xs font-semibold bg-[#EEF1F8] text-[#6B7280] border border-[#D9DEEA]">
        <Check className="w-3 h-3" />
        <span>Completada</span>
      </span>
    );
  };

  return (
    <div className="space-y-6 animate-fadeIn">
      {/* Banner */}
      <div className="bg-[#FFFFFF] rounded-2xl border border-[#E2E6F0] p-6 flex flex-col sm:flex-row sm:items-center justify-between gap-4 shadow-sm">
        <div>
          <h1 className="text-xl sm:text-2xl font-bold text-[#070B75] tracking-tight flex items-center gap-2.5">
            <CalendarCheck2 className="w-6 h-6 text-[#1C22CF]" />
            <span>Gestión General de Reservas</span>
          </h1>
          <p className="text-[#6B7280] text-xs sm:text-sm mt-1">
            Supervisa, aprueba, reprograma y audita todas las solicitudes de cubículos universitarios.
          </p>
        </div>

        <div className="flex items-center gap-2 self-start sm:self-auto">
          <div
            role="radiogroup"
            aria-label="Modo de vista de reservas"
            className="inline-flex items-center bg-[#EEF1F8] p-1 rounded-lg border border-[#D9DEEA] text-xs"
          >
            <button
              type="button"
              role="radio"
              aria-checked={displayMode === 'table'}
              onClick={() => setDisplayMode('table')}
              className={`px-3 py-1 rounded-md font-semibold transition-colors ${
                displayMode === 'table'
                  ? 'bg-[#1C22CF] text-white'
                  : 'text-[#6B7280] hover:text-[#070B75]'
              }`}
            >
              Tabla
            </button>
            <button
              type="button"
              role="radio"
              aria-checked={displayMode === 'calendar'}
              onClick={() => setDisplayMode('calendar')}
              className={`px-3 py-1 rounded-md font-semibold transition-colors ${
                displayMode === 'calendar'
                  ? 'bg-[#1C22CF] text-white'
                  : 'text-[#6B7280] hover:text-[#070B75]'
              }`}
            >
              Calendario
            </button>
          </div>

          <button
            onClick={loadData}
            className="inline-flex items-center gap-2 px-3.5 py-2 rounded-lg bg-[#FFFFFF] hover:bg-[#EEF1F8] text-[#070B75] text-xs font-semibold border border-[#D9DEEA] transition-colors"
          >
            <RefreshCw className="w-3.5 h-3.5 text-[#1C22CF]" />
            <span>Actualizar</span>
          </button>
        </div>
      </div>

      {/* Barra de Filtros y Búsqueda */}
      <div className="bg-[#FFFFFF] rounded-xl border border-[#E2E6F0] p-4 space-y-3 shadow-2xs">
        <div className="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-4 gap-3 text-xs">
          {/* Búsqueda por texto */}
          <div>
            <label
              htmlFor="admin-reservations-search"
              className="block text-[11px] font-semibold text-[#070B75] uppercase tracking-wider mb-1"
            >
              Buscar
            </label>
            <div className="relative">
              <Search className="w-4 h-4 absolute left-3 top-2.5 text-[#6B7280] pointer-events-none" />
              <input
                id="admin-reservations-search"
                name="searchTerm"
                type="text"
                placeholder="Buscar estudiante, código..."
                value={searchTerm}
                onChange={(e) => setSearchTerm(e.target.value)}
                className="w-full pl-9 pr-3 py-2 bg-[#FFFFFF] border border-[#D9DEEA] rounded-lg text-[#1F2937] placeholder-[#6B7280] focus:outline-none focus:ring-2 focus:ring-[#1C22CF]/30 focus:border-[#1C22CF]"
              />
            </div>
          </div>

          {/* Filtro de Estado */}
          <div>
            <label
              htmlFor="admin-reservations-status-filter"
              className="block text-[11px] font-semibold text-[#070B75] uppercase tracking-wider mb-1"
            >
              Estado
            </label>
            <select
              id="admin-reservations-status-filter"
              name="selectedStatus"
              data-testid="admin-reservations-status-filter"
              value={selectedStatus}
              onChange={(e) => setSelectedStatus(e.target.value)}
              className="cbk-select w-full py-2 pl-3"
            >
              {RESERVATION_STATUS_FILTER_OPTIONS.map((opt) => (
                <option key={opt.value} value={opt.value}>
                  {opt.label}
                </option>
              ))}
            </select>
          </div>

          {/* Filtro de Fecha */}
          <div>
            <label
              htmlFor="admin-reservations-date-filter"
              className="block text-[11px] font-semibold text-[#070B75] uppercase tracking-wider mb-1"
            >
              Fecha
            </label>
            <input
              id="admin-reservations-date-filter"
              name="selectedDate"
              type="date"
              value={selectedDate}
              onChange={(e) => setSelectedDate(e.target.value)}
              className="w-full py-2 px-3 bg-[#FFFFFF] border border-[#D9DEEA] rounded-lg text-[#1F2937] focus:outline-none focus:ring-2 focus:ring-[#1C22CF]/30 focus:border-[#1C22CF]"
            />
          </div>

          {/* Filtro de Cubículo */}
          <div>
            <label
              htmlFor="admin-reservations-cubicle-filter"
              className="block text-[11px] font-semibold text-[#070B75] uppercase tracking-wider mb-1"
            >
              Cubículo
            </label>
            <select
              id="admin-reservations-cubicle-filter"
              name="selectedCubicleId"
              data-testid="admin-reservations-cubicle-filter"
              value={selectedCubicleId}
              onChange={(e) => setSelectedCubicleId(e.target.value)}
              className="cbk-select w-full py-2 pl-3"
            >
              <option value="">Todos los cubículos</option>
              {cubiculos.map((c) => (
                <option key={c.id} value={c.id}>
                  {c.nombre} {c.codigo ? `(${c.codigo})` : ''}
                </option>
              ))}
            </select>
          </div>
        </div>

        {(selectedStatus !== 'all' || selectedDate || selectedCubicleId || searchTerm) && (
          <div className="flex items-center justify-between pt-2 border-t border-[#E2E6F0] text-[11px] text-[#6B7280]">
            <span>Resultados: {filteredReservas.length} reservas encontradas</span>
            <button
              onClick={() => {
                setSelectedStatus('all');
                setSelectedDate('');
                setSelectedCubicleId('');
                setSearchTerm('');
              }}
              className="text-[#1C22CF] hover:text-[#161BB0] font-semibold"
            >
              Limpiar todos los filtros
            </button>
          </div>
        )}
      </div>

      {loading && (
        <div className="text-center py-12 text-[#6B7280]">
          <Loader2 className="w-8 h-8 animate-spin mx-auto text-[#1C22CF] mb-2" />
          <p className="text-xs">Cargando registros de reservas...</p>
        </div>
      )}

      {!loading && error && (
        <div className="bg-[#DC2626]/10 border border-[#DC2626]/25 p-6 rounded-xl text-center text-[#DC2626] text-xs font-semibold">
          <p>{error}</p>
        </div>
      )}

      {/* Vista de Calendario Administrativo (HU014) */}
      {!loading && !error && displayMode === 'calendar' && (
        <ReservationsCalendar
          reservas={filteredReservas}
          variant="dark"
          isAdminView={true}
          onConfirmReservation={(id) => handleStatusChange(id, 'confirmed')}
          onCancelReservation={(ev) => handleOpenAdminCancelModal(ev)}
          operatingId={operatingId}
          emptyPeriodMessage="No hay reservas registradas para este período con los filtros actuales."
        />
      )}

      {/* Tabla de Reservas */}
      {!loading && !error && displayMode === 'table' && (
        <div className="bg-[#FFFFFF] rounded-2xl border border-[#E2E6F0] overflow-hidden shadow-sm">
          {filteredReservas.length === 0 ? (
            <div className="p-12 text-center text-[#6B7280]">
              <CalendarCheck2 className="w-8 h-8 mx-auto text-[#1C22CF]/40 mb-2" />
              <p className="text-sm font-semibold text-[#070B75]">No se encontraron reservas</p>
              <p className="text-xs text-[#6B7280] mt-1">Intenta ajustando los filtros de fecha o estado.</p>
            </div>
          ) : (
            <div className="overflow-x-auto">
              <table className="w-full text-left text-xs text-[#1F2937]">
                <thead className="bg-[#F3F5FA] border-b border-[#E2E6F0] text-[11px] font-bold text-[#070B75] uppercase tracking-wider">
                  <tr>
                    <th className="py-3.5 px-4">Estudiante</th>
                    <th className="py-3.5 px-4">Cubículo</th>
                    <th className="py-3.5 px-4">Fecha y Horario</th>
                    <th className="py-3.5 px-4">Capacidad / Motivo</th>
                    <th className="py-3.5 px-4">Estado</th>
                    <th className="py-3.5 px-4 text-right">Gestión</th>
                  </tr>
                </thead>
                <tbody className="divide-y divide-[#E2E6F0]">
                  {filteredReservas.map((r) => {
                    const isOperating = operatingId === r.id;
                    const studentName = r.profiles?.nombre || r.profiles?.nombres || 'Estudiante';
                    const studentCode = r.profiles?.codigo || '--';
                    const studentEmail = r.profiles?.email || '';
                    const cubName = r.cubiculos?.nombre || 'Cubículo';
                    const cubCode = r.cubiculos?.codigo || '';
                    const normEstado = (r.estado || '').toLowerCase().trim();

                    return (
                      <tr key={r.id} className="hover:bg-[#F7F8FC] transition-colors">
                        {/* Estudiante */}
                        <td className="py-3.5 px-4">
                          <div className="font-bold text-[#1F2937] text-sm">{studentName}</div>
                          <div className="text-[11px] text-[#6B7280]">
                            Código: <span className="text-[#070B75] font-semibold">{studentCode}</span>
                          </div>
                          <div className="text-[10px] text-[#6B7280]">{studentEmail}</div>
                        </td>

                        {/* Cubículo */}
                        <td className="py-3.5 px-4">
                          <div className="font-semibold text-[#1F2937]">{cubName}</div>
                          {cubCode && (
                            <span className="text-[10px] font-bold px-1.5 py-0.5 rounded bg-[#EEF1F8] text-[#070B75] border border-[#D9DEEA]">
                              {cubCode}
                            </span>
                          )}
                          <div className="text-[10px] text-[#6B7280] mt-0.5">
                            {r.cubiculos?.buildings?.nombre || 'Biblioteca Central'}
                          </div>
                        </td>

                        {/* Fecha y Horario */}
                        <td className="py-3.5 px-4">
                          <div className="font-bold text-[#1F2937]">📅 {r.fecha}</div>
                          <div className="text-xs text-[#1C22CF] font-semibold mt-0.5">
                            ⏰ {r.hora_inicio?.slice(0, 5)} - {r.hora_fin?.slice(0, 5)} hrs
                          </div>
                        </td>

                        {/* Capacidad, Casilleros y Motivo */}
                        <td className="py-3.5 px-4 max-w-xs">
                          <div className="flex items-center gap-1 text-[#1F2937] font-medium">
                            <Users className="w-3.5 h-3.5 text-[#1C22CF]" />
                            <span>{r.cantidad_estudiantes} estudiantes</span>
                          </div>
                          {Array.isArray(r.locker_codes) && r.locker_codes.length > 0 && (
                            <div className="text-[11px] font-semibold text-[#070B75] mt-0.5">
                              🔒 Casilleros: {r.locker_codes.join(', ')}
                            </div>
                          )}
                          {r.motivo && (
                            <p className="text-[11px] text-[#6B7280] italic truncate mt-0.5" title={r.motivo}>
                              "{r.motivo}"
                            </p>
                          )}
                        </td>

                        {/* Estado y Asistencia (HU021 / HU022) */}
                        <td className="py-3.5 px-4">
                          <div className="flex flex-col items-start gap-1">
                            {renderBadge(r.estado)}
                            {r.no_show_at && (
                              <span
                                data-testid={`attendance-badge-${r.id}`}
                                className="inline-flex items-center gap-1 px-2 py-0.5 rounded-full text-[10px] font-bold bg-[#DC2626]/10 text-[#DC2626] border border-[#DC2626]/25"
                              >
                                <XCircle className="w-2.5 h-2.5" />
                                <span>No asistió</span>
                              </span>
                            )}
                            {!r.no_show_at && r.checked_out_at && (
                              <span
                                data-testid={`attendance-badge-${r.id}`}
                                className="inline-flex items-center gap-1 px-2 py-0.5 rounded-full text-[10px] font-bold bg-[#2563EB]/10 text-[#2563EB] border border-[#2563EB]/25"
                              >
                                <Check className="w-2.5 h-2.5" />
                                <span>Uso completado</span>
                              </span>
                            )}
                            {!r.no_show_at && !r.checked_out_at && r.checked_in_at && (
                              <span
                                data-testid={`attendance-badge-${r.id}`}
                                className="inline-flex items-center gap-1 px-2 py-0.5 rounded-full text-[10px] font-bold bg-[#16A34A]/10 text-[#16A34A] border border-[#16A34A]/25"
                              >
                                <CheckCircle2 className="w-2.5 h-2.5" />
                                <span>Asistió</span>
                              </span>
                            )}
                            {(normEstado === 'cancelled' || normEstado === 'cancelada') && (
                              <div
                                data-testid={`cancellation-info-${r.id}`}
                                className="mt-1 text-[11px] space-y-0.5"
                              >
                                <span className="inline-block px-2 py-0.5 rounded bg-[#DC2626]/10 text-[#DC2626] border border-[#DC2626]/25 font-semibold text-[10px]">
                                  {resolveCancellationActorLabel(r) || 'Cancelada'}
                                </span>
                                {r.cancellation_reason && (
                                  <div className="text-[#1F2937]">
                                    Motivo:{' '}
                                    <strong>
                                      {formatCancellationReasonLabel(r.cancellation_reason)}
                                    </strong>
                                  </div>
                                )}
                                {r.cancellation_note && (
                                  <div className="text-[#6B7280] italic">
                                    Nota: "{r.cancellation_note}"
                                  </div>
                                )}
                              </div>
                            )}
                          </div>
                        </td>

                        {/* Acciones */}
                        <td className="py-3.5 px-4 text-right">
                          <div className="flex items-center justify-end gap-1.5">
                            {(normEstado === 'pending' || normEstado === 'pendiente') && (
                              <>
                                <button
                                  type="button"
                                  disabled={isOperating}
                                  onClick={() => handleStatusChange(r.id, 'confirmed')}
                                  className="px-2.5 py-1 rounded bg-[#16A34A] hover:opacity-90 text-white text-[11px] font-semibold transition-colors disabled:opacity-50 inline-flex items-center gap-1"
                                  title="Aprobar reserva"
                                >
                                  <CheckCircle2 className="w-3 h-3" />
                                  <span>Aprobar</span>
                                </button>
                                <button
                                  type="button"
                                  data-testid={`btn-admin-cancel-${r.id}`}
                                  disabled={isOperating}
                                  onClick={() => handleOpenAdminCancelModal(r)}
                                  className="px-2.5 py-1 rounded bg-[#DC2626]/10 hover:bg-[#DC2626]/20 text-[#DC2626] border border-[#DC2626]/25 text-[11px] font-semibold transition-colors disabled:opacity-50 inline-flex items-center gap-1"
                                  title="Rechazar reserva"
                                >
                                  <XCircle className="w-3 h-3" />
                                  <span>Rechazar</span>
                                </button>
                              </>
                            )}

                            {(normEstado === 'confirmed' || normEstado === 'confirmada') && (
                              <>
                                <button
                                  type="button"
                                  disabled={isOperating}
                                  onClick={() => handleStatusChange(r.id, 'completed')}
                                  className="px-2.5 py-1 rounded bg-[#1C22CF] hover:bg-[#161BB0] text-white text-[11px] font-semibold transition-colors disabled:opacity-50 inline-flex items-center gap-1"
                                  title="Marcar como cumplida/finalizada"
                                >
                                  <Check className="w-3 h-3" />
                                  <span>Finalizar</span>
                                </button>
                                <button
                                  type="button"
                                  data-testid={`btn-admin-cancel-${r.id}`}
                                  disabled={isOperating}
                                  onClick={() => handleOpenAdminCancelModal(r)}
                                  className="px-2 py-1 rounded bg-[#FFFFFF] hover:bg-[#EEF1F8] text-[#DC2626] border border-[#D9DEEA] text-[11px] font-semibold transition-colors disabled:opacity-50"
                                  title="Cancelar reserva"
                                >
                                  Cancelar
                                </button>
                              </>
                            )}

                            {(normEstado === 'cancelled' || normEstado === 'completed') && (
                              <span className="text-[11px] text-[#6B7280] italic">Cerrada</span>
                            )}
                          </div>
                        </td>
                      </tr>
                    );
                  })}
                </tbody>
              </table>
            </div>
          )}
        </div>
      )}

      {/* Modal de Cancelación Administrativa con Motivo Controlado (HU037.12) */}
      <ReservationCancelModal
        reserva={cancelTargetReserva}
        isOpen={Boolean(cancelTargetReserva)}
        isAdmin={true}
        isSubmitting={Boolean(operatingId)}
        externalError={cancelModalError}
        onClose={() => {
          setCancelTargetReserva(null);
          setCancelModalError(null);
        }}
        onConfirm={handleConfirmAdminCancel}
      />
    </div>
  );
}
