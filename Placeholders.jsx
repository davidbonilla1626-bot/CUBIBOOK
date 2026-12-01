import React, { useState, useEffect, useCallback } from 'react';
import {
  History,
  Bell,
  User,
  Calendar,
  Clock,
  CheckCircle2,
  XCircle,
  Loader2,
  RefreshCw,
  Search,
} from 'lucide-react';
import { useAuth } from '../context/AuthContext';
import {
  getMyCalendarReservas,
  formatCancellationReasonLabel,
  resolveCancellationActorLabel,
  resolveCancellationActorRole,
  extractReservationLockerCodes,
} from '../services/reservasService';
import { RESERVATION_STATUS_FILTER_OPTIONS } from '../constants/formCatalogs';


function PlaceholderCard({ title, subtitle, icon: Icon, badge, children }) {
  return (
    <div className="space-y-6">
      {/* Header section of placeholder */}
      <div className="bg-[#FFFFFF] rounded-xl border border-[#E2E6F0] p-6 sm:p-8 shadow-sm">
        <div className="flex items-start justify-between">
          <div className="flex items-center gap-4">
            <div className="w-12 h-12 rounded-xl bg-[#EEF1F8] text-[#1C22CF] border border-[#D9DEEA] flex items-center justify-center">
              <Icon className="w-6 h-6" />
            </div>
            <div>
              <div className="flex items-center gap-2">
                <h1 className="text-xl sm:text-2xl font-bold text-[#070B75]">
                  {title}
                </h1>
                {badge && (
                  <span className="text-[11px] font-semibold px-2.5 py-0.5 rounded-full bg-[#EEF1F8] text-[#070B75] border border-[#D9DEEA]">
                    {badge}
                  </span>
                )}
              </div>
              <p className="mt-1 text-sm text-[#6B7280]">
                {subtitle}
              </p>
            </div>
          </div>
        </div>
      </div>

      {/* Content body placeholder */}
      {children}
    </div>
  );
}





export function HistoryPage() {
  const { user } = useAuth();
  const [reservas, setReservas] = useState([]);
  const [statusFilter, setStatusFilter] = useState('all');
  const [searchTerm, setSearchTerm] = useState('');
  const [loading, setLoading] = useState(false);

  const loadHistory = useCallback(async () => {
    if (!user?.id) return;
    setLoading(true);
    try {
      const res = await getMyCalendarReservas(user.id);
      if (res?.success && Array.isArray(res.data)) {
        const sorted = [...res.data].sort((a, b) => {
          const cmpDate = String(b.fecha || '').localeCompare(String(a.fecha || ''));
          if (cmpDate !== 0) return cmpDate;
          return String(b.hora_inicio || '').localeCompare(String(a.hora_inicio || ''));
        });
        setReservas(sorted);
      }
    } catch {
      // fallback to empty
    }
    setLoading(false);
  }, [user?.id]);

  useEffect(() => {
    loadHistory();
  }, [loadHistory]);

  return (
    <PlaceholderCard
      title="Historial de Uso"
      subtitle="Registro de reservas anteriores, estados y motivos de cancelación (HU008 / HU037)."
      icon={History}
      badge="Historial Estudiantil"
    >
      {loading ? (
        <div className="bg-[#FFFFFF] rounded-xl border border-[#E2E6F0] p-10 text-center">
          <Loader2 className="w-7 h-7 mx-auto text-[#1C22CF] animate-spin mb-2" />
          <p className="text-xs text-[#6B7280]">Consultando tu historial de reservas...</p>
        </div>
      ) : reservas.length === 0 ? (
        <div className="bg-[#FFFFFF] rounded-xl border border-[#E2E6F0] p-8 text-center max-w-2xl mx-auto my-8">
          <div className="w-14 h-14 mx-auto rounded-full bg-[#EEF1F8] text-[#1C22CF] border border-[#D9DEEA] flex items-center justify-center mb-4">
            <History className="w-7 h-7" />
          </div>
          <h3 className="text-lg font-bold text-[#070B75]">
            Historial Académico de Préstamos
          </h3>
          <p className="mt-2 text-sm text-[#6B7280] max-w-md mx-auto">
            Aún no registras reservas en tu historial académico.
          </p>
          <button
            type="button"
            onClick={loadHistory}
            className="mt-4 inline-flex items-center gap-1.5 px-3 py-1.5 rounded-lg bg-[#FFFFFF] hover:bg-[#EEF1F8] border border-[#D9DEEA] text-xs font-semibold text-[#070B75] transition-colors"
          >
            <RefreshCw className="w-3.5 h-3.5 text-[#1C22CF]" />
            <span>Actualizar</span>
          </button>
        </div>
      ) : (
        <div className="space-y-4">
          <div className="bg-[#FFFFFF] rounded-xl border border-[#E2E6F0] p-4 flex flex-col sm:flex-row sm:items-end justify-between gap-3 shadow-2xs text-xs">
            <div className="flex-1 min-w-0">
              <label
                htmlFor="history-search-input"
                className="block text-[11px] font-semibold text-[#070B75] uppercase tracking-wider mb-1"
              >
                Buscar en historial
              </label>
              <div className="relative">
                <Search className="w-4 h-4 absolute left-3 top-2.5 text-[#6B7280] pointer-events-none" />
                <input
                  id="history-search-input"
                  name="searchTerm"
                  type="text"
                  placeholder="Cubículo, fecha o propósito..."
                  value={searchTerm}
                  onChange={(e) => setSearchTerm(e.target.value)}
                  className="w-full pl-9 pr-3 py-2 bg-[#FFFFFF] border border-[#D9DEEA] rounded-lg text-[#1F2937] placeholder-[#6B7280] focus:outline-none focus:border-[#1C22CF] focus:ring-2 focus:ring-[#1C22CF]/20"
                />
              </div>
            </div>

            <div className="sm:w-56">
              <label
                htmlFor="history-status-filter"
                className="block text-[11px] font-semibold text-[#070B75] uppercase tracking-wider mb-1"
              >
                Estado de reserva
              </label>
              <select
                id="history-status-filter"
                name="statusFilter"
                data-testid="history-status-filter"
                value={statusFilter}
                onChange={(e) => setStatusFilter(e.target.value)}
                className="cbk-select w-full py-2 pl-3 text-xs"
              >
                {RESERVATION_STATUS_FILTER_OPTIONS.map((opt) => (
                  <option key={opt.value} value={opt.value}>
                    {opt.label}
                  </option>
                ))}
              </select>
            </div>
          </div>

          <div
            data-testid="student-history-list"
            className="bg-[#FFFFFF] rounded-xl border border-[#E2E6F0] overflow-hidden shadow-sm"
          >
            <div className="overflow-x-auto">
              <table className="w-full text-left text-xs text-[#1F2937]">
                <thead className="bg-[#EEF1F8] border-b border-[#D9DEEA] text-[11px] font-bold text-[#070B75] uppercase">
                  <tr>
                    <th className="py-3 px-4">Cubículo</th>
                    <th className="py-3 px-4">Fecha y Horario</th>
                    <th className="py-3 px-4">Propósito</th>
                    <th className="py-3 px-4">Estado</th>
                    <th className="py-3 px-4">Detalle de Cancelación (HU037)</th>
                  </tr>
                </thead>
                <tbody className="divide-y divide-[#E2E6F0]">
                  {reservas
                    .filter((r) => {
                      const normEstado = String(r.estado || 'pending').toLowerCase().trim();
                      const mappedEstado =
                        normEstado === 'confirmada'
                          ? 'confirmed'
                          : normEstado === 'cancelada'
                          ? 'cancelled'
                          : normEstado === 'completada'
                          ? 'completed'
                          : normEstado === 'pendiente'
                          ? 'pending'
                          : normEstado;
                      if (statusFilter !== 'all' && mappedEstado !== statusFilter) {
                        return false;
                      }
                      if (!searchTerm.trim()) return true;
                      const q = searchTerm.toLowerCase().trim();
                      const cub = `${r.cubiculos?.nombre || ''} ${r.cubiculos?.codigo || ''}`.toLowerCase();
                      const mot = String(r.motivo || '').toLowerCase();
                      const dt = String(r.fecha || '').toLowerCase();
                      return cub.includes(q) || mot.includes(q) || dt.includes(q);
                    })
                    .map((r) => {
                  const normEstado = String(r.estado || 'pending').toLowerCase().trim();
                  const reasonLabel =
                    r.cancellation_reason_label ||
                    (r.cancellation_reason
                      ? formatCancellationReasonLabel(r.cancellation_reason)
                      : null);
                  const actorLabel = resolveCancellationActorLabel(r);
                  const actorRole = resolveCancellationActorRole(r);

                  return (
                    <tr key={r.id} data-testid={`student-history-row-${r.id}`} className="hover:bg-[#F7F8FC] transition-colors">
                      <td className="py-3 px-4 font-bold text-[#070B75]">
                        {r.cubiculos?.nombre || 'Cubículo'}{' '}
                        {r.cubiculos?.codigo ? `(${r.cubiculos.codigo})` : ''}
                      </td>
                      <td className="py-3 px-4">
                        <span className="font-semibold flex items-center gap-1 text-[#1F2937]">
                          <Calendar className="w-3.5 h-3.5 text-[#1C22CF]" />
                          {r.fecha}
                        </span>
                        <span className="text-[#6B7280] flex items-center gap-1 mt-0.5">
                          <Clock className="w-3.5 h-3.5 text-[#6B7280]" />
                          {String(r.hora_inicio || '').slice(0, 5)} -{' '}
                          {String(r.hora_fin || '').slice(0, 5)} hrs
                        </span>
                      </td>
                      <td className="py-3 px-4">
                        <div className="italic text-[#6B7280]">{r.motivo || '—'}</div>
                        {extractReservationLockerCodes(r, { includeReleased: true }).length > 0 && (
                          <div className="mt-1 text-[11px] font-semibold text-[#070B75] not-italic">
                            Casilleros: {extractReservationLockerCodes(r, { includeReleased: true }).join(', ')}
                          </div>
                        )}
                      </td>
                      <td className="py-3 px-4">
                        {normEstado === 'confirmed' ? (
                          <span className="inline-flex items-center gap-1 px-2.5 py-0.5 rounded-full font-semibold bg-emerald-50 text-emerald-700 border border-emerald-200">
                            <CheckCircle2 className="w-3 h-3" />
                            <span>Confirmada</span>
                          </span>
                        ) : normEstado === 'cancelled' ? (
                          <span className="inline-flex items-center gap-1 px-2.5 py-0.5 rounded-full font-semibold bg-rose-50 text-rose-700 border border-rose-200">
                            <XCircle className="w-3 h-3" />
                            <span>Cancelada</span>
                          </span>
                        ) : normEstado === 'completed' ? (
                          <span className="inline-flex items-center gap-1 px-2.5 py-0.5 rounded-full font-semibold bg-[#EEF1F8] text-[#070B75] border border-[#D9DEEA]">
                            <span>Completada</span>
                          </span>
                        ) : (
                          <span className="inline-flex items-center gap-1 px-2.5 py-0.5 rounded-full font-semibold bg-amber-50 text-amber-800 border border-amber-200">
                            <span>Pendiente</span>
                          </span>
                        )}
                      </td>
                      <td className="py-3 px-4">
                        {normEstado === 'cancelled' ? (
                          <div className="space-y-0.5">
                            <span className="font-semibold text-[#DC2626] block">
                              {actorLabel || 'Cancelada'}
                            </span>
                            {reasonLabel && (
                              <span className="text-[#1F2937] block">
                                Motivo: <strong>{reasonLabel}</strong>
                              </span>
                            )}
                            {actorRole !== 'admin' && r.cancellation_note && (
                              <span className="text-[#6B7280] italic block">
                                Nota: "{r.cancellation_note}"
                              </span>
                            )}
                          </div>
                        ) : (
                          <span className="text-[#6B7280]">—</span>
                        )}
                      </td>
                    </tr>
                  );
                })}
              </tbody>
            </table>
          </div>
          </div>
        </div>
      )}
    </PlaceholderCard>
  );
}

export function NotificationsPage() {
  return (
    <PlaceholderCard
      title="Notificaciones"
      subtitle="Avisos sobre confirmaciones, recordatorios de inicio y novedades de biblioteca."
      icon={Bell}
      badge="Fase 1: Vista Previa"
    >
      <div className="bg-[#FFFFFF] rounded-xl border border-[#E2E6F0] p-8 text-center max-w-2xl mx-auto my-8">
        <div className="w-14 h-14 mx-auto rounded-full bg-[#EEF1F8] text-[#1C22CF] border border-[#D9DEEA] flex items-center justify-center mb-4">
          <Bell className="w-7 h-7" />
        </div>
        <h3 className="text-lg font-bold text-[#070B75]">
          Bandeja de Notificaciones y Recordatorios
        </h3>
        <p className="mt-2 text-sm text-[#6B7280] max-w-md mx-auto">
          Recibe alertas previas al inicio de tu reserva, cambios de estado y avisos del personal de biblioteca.
        </p>
        <div className="mt-6 inline-flex items-center gap-2 px-3 py-1.5 rounded-md bg-[#F7F8FC] text-[#6B7280] text-xs font-medium border border-[#D9DEEA]">
          <span>El sistema de alertas y notificaciones se implementará en su respectiva fase.</span>
        </div>
      </div>
    </PlaceholderCard>
  );
}

export function ProfilePage() {
  return (
    <PlaceholderCard
      title="Perfil de Usuario"
      subtitle="Datos del estudiante y configuración de la cuenta universitaria."
      icon={User}
      badge="Fase 1: Vista Previa"
    >
      <div className="bg-[#FFFFFF] rounded-xl border border-[#E2E6F0] p-8 text-center max-w-2xl mx-auto my-8">
        <div className="w-14 h-14 mx-auto rounded-full bg-[#EEF1F8] text-[#1C22CF] border border-[#D9DEEA] flex items-center justify-center mb-4">
          <User className="w-7 h-7" />
        </div>
        <h3 className="text-lg font-bold text-[#070B75]">
          Información del Estudiante
        </h3>
        <p className="mt-2 text-sm text-[#6B7280] max-w-md mx-auto">
          Visualización de carnet institucional, carrera, facultad y preferencias de reserva.
        </p>
        <div className="mt-6 inline-flex items-center gap-2 px-3 py-1.5 rounded-md bg-[#F7F8FC] text-[#6B7280] text-xs font-medium border border-[#D9DEEA]">
          <span>Se vinculará con la autenticación de usuarios en la siguiente etapa.</span>
        </div>
      </div>
    </PlaceholderCard>
  );
}
