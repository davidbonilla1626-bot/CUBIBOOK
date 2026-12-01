import React, { useState, useEffect, useCallback, useMemo } from 'react';
import {
  getAdminLockersOverview,
  deriveLockerDisplayStatus,
  normalizePhysicalLockerStatus,
  LOCKER_PHYSICAL_STATUSES,
  LOCKER_STATUSES,
  LOCKER_STATUS_LABELS,
  TOTAL_SYSTEM_LOCKERS,
} from '../../services/lockersService';
import {
  LOCKER_MAINTENANCE_TYPES,
  LOCKER_MAINTENANCE_TYPE_OPTIONS,
  LOCKER_SHORTAGE_ALERT_STATUS,
  formatLockerMaintenanceTypeLabel,
  getAvailableLockerAdminActions,
  startLockerMaintenanceAdmin,
  markLockerOutOfServiceAdmin,
  reactivateLockerAdmin,
  getAdminLockerMaintenanceHistory,
} from '../../services/lockerMaintenanceService';
import {
  LOCKER_STATUS_FILTER_OPTIONS,
  SELECT_PLACEHOLDER_LABEL,
} from '../../constants/formCatalogs';
import {
  Lock,
  Unlock,
  CheckCircle2,
  Wrench,
  XOctagon,
  RefreshCw,
  Loader2,
  Search,
  Calendar,
  Clock,
  DoorClosed,
  Users,
  Hash,
  AlertCircle,
  AlertTriangle,
  Eye,
  RotateCcw,
  History,
  X,
  ArrowRight,
} from 'lucide-react';

function getLockerBadgeStyles(status) {
  switch (status) {
    case LOCKER_STATUSES.ASSIGNED:
      return {
        label: LOCKER_STATUS_LABELS[LOCKER_STATUSES.ASSIGNED],
        badgeClass: 'bg-[#1C22CF]/10 text-[#1C22CF] border-[#1C22CF]/25',
        cellClass: 'bg-[#EEF1F8] border-[#1C22CF] text-[#070B75] ring-1 ring-[#1C22CF]/20',
        icon: Lock,
      };
    case LOCKER_STATUSES.MAINTENANCE:
      return {
        label: LOCKER_STATUS_LABELS[LOCKER_STATUSES.MAINTENANCE],
        badgeClass: 'bg-[#D97706]/10 text-[#D97706] border-[#D97706]/25',
        cellClass: 'bg-[#D97706]/8 border-[#D97706]/35 text-[#92400E]',
        icon: Wrench,
      };
    case LOCKER_STATUSES.OUT_OF_SERVICE:
      return {
        label: LOCKER_STATUS_LABELS[LOCKER_STATUSES.OUT_OF_SERVICE],
        badgeClass: 'bg-[#DC2626]/10 text-[#DC2626] border-[#DC2626]/25',
        cellClass: 'bg-[#DC2626]/8 border-[#DC2626]/35 text-[#991B1B]',
        icon: XOctagon,
      };
    case LOCKER_STATUSES.AVAILABLE:
    default:
      return {
        label: LOCKER_STATUS_LABELS[LOCKER_STATUSES.AVAILABLE],
        badgeClass: 'bg-[#16A34A]/10 text-[#16A34A] border-[#16A34A]/25',
        cellClass: 'bg-[#FFFFFF] border-[#D9DEEA] text-[#1F2937] hover:border-[#16A34A]/50',
        icon: Unlock,
      };
  }
}

function formatDateTimeSV(iso) {
  if (!iso) return '—';
  try {
    const d = new Date(iso);
    if (Number.isNaN(d.getTime())) return String(iso);
    return new Intl.DateTimeFormat('es-SV', {
      timeZone: 'America/El_Salvador',
      year: 'numeric',
      month: '2-digit',
      day: '2-digit',
      hour: '2-digit',
      minute: '2-digit',
      hour12: false,
    }).format(d);
  } catch {
    return String(iso);
  }
}

export default function AdminLockersPage() {
  const [summary, setSummary] = useState({
    total: TOTAL_SYSTEM_LOCKERS,
    assigned_now: 0,
    available: TOTAL_SYSTEM_LOCKERS,
    maintenance: 0,
    out_of_service: 0,
    operational: TOTAL_SYSTEM_LOCKERS,
  });
  const [lockers, setLockers] = useState([]);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState(null);

  // Filtros de consulta horaria y búsqueda
  const [filterDate, setFilterDate] = useState('');
  const [filterStart, setFilterStart] = useState('');
  const [filterEnd, setFilterEnd] = useState('');
  const [statusFilter, setStatusFilter] = useState('all');
  const [searchTerm, setSearchTerm] = useState('');
  const [viewMode, setViewMode] = useState('both'); // 'both' | 'grid' | 'table'

  // Feedback de operaciones administrativas y alertas de déficit (HU045.10 - HU045.13)
  const [actionFeedback, setActionFeedback] = useState(null);
  const [shortageAlerts, setShortageAlerts] = useState([]);

  // Modales HU045: Detalle, Mantenimiento, Fuera de servicio, Reactivar e Historial global
  const [detailLocker, setDetailLocker] = useState(null);
  const [detailHistory, setDetailHistory] = useState([]);
  const [loadingDetailHistory, setLoadingDetailHistory] = useState(false);

  const [maintenanceModalLocker, setMaintenanceModalLocker] = useState(null);
  const [maintType, setMaintType] = useState('');
  const [maintReason, setMaintReason] = useState('');
  const [maintNotes, setMaintNotes] = useState('');
  const [maintStartAt, setMaintStartAt] = useState('');
  const [maintExpectedEnd, setMaintExpectedEnd] = useState('');

  const [oosModalLocker, setOosModalLocker] = useState(null);
  const [oosReason, setOosReason] = useState('');
  const [oosNotes, setOosNotes] = useState('');

  const [reactivateModalLocker, setReactivateModalLocker] = useState(null);
  const [reactivateResolution, setReactivateResolution] = useState('');

  const [modalError, setModalError] = useState(null);
  const [submittingAction, setSubmittingAction] = useState(false);

  const [historyModalOpen, setHistoryModalOpen] = useState(false);
  const [globalHistory, setGlobalHistory] = useState([]);
  const [loadingGlobalHistory, setLoadingGlobalHistory] = useState(false);

  const loadLockers = useCallback(async (overrideParams = null) => {
    setLoading(true);
    setError(null);

    const params = overrideParams || {
      fecha: filterDate || null,
      horaInicio: filterStart || null,
      horaFin: filterEnd || null,
    };

    const res = await getAdminLockersOverview(params);
    if (!res.success) {
      setError(res.error || 'No fue posible cargar el estado de los casilleros.');
    } else {
      if (res.summary) setSummary(res.summary);
      setLockers(res.lockers || []);
    }
    setLoading(false);
  }, [filterDate, filterStart, filterEnd]);

  useEffect(() => {
    loadLockers({ fecha: null, horaInicio: null, horaFin: null });
  }, []);

  const handleApplyScheduleFilter = (e) => {
    if (e) e.preventDefault();
    loadLockers({
      fecha: filterDate || null,
      horaInicio: filterStart || null,
      horaFin: filterEnd || null,
    });
  };

  const handleClearFilters = () => {
    setFilterDate('');
    setFilterStart('');
    setFilterEnd('');
    setStatusFilter('all');
    setSearchTerm('');
    loadLockers({ fecha: null, horaInicio: null, horaFin: null });
  };

  // Abrir detalle e historial individual del casillero
  const handleOpenDetail = async (locker) => {
    setDetailLocker(locker);
    setDetailHistory([]);
    setLoadingDetailHistory(true);
    const histRes = await getAdminLockerMaintenanceHistory({ lockerId: locker.id, limit: 20 });
    if (histRes.success) {
      setDetailHistory(histRes.data || []);
    }
    setLoadingDetailHistory(false);
  };

  // Abrir historial global de mantenimiento (HU045.18)
  const handleOpenGlobalHistory = async () => {
    setHistoryModalOpen(true);
    setLoadingGlobalHistory(true);
    const res = await getAdminLockerMaintenanceHistory({ limit: 80 });
    if (res.success) {
      setGlobalHistory(res.data || []);
    }
    setLoadingGlobalHistory(false);
  };

  const handleOpenMaintenanceModal = (locker) => {
    setModalError(null);
    setMaintType('');
    setMaintReason('');
    setMaintNotes('');
    setMaintStartAt('');
    setMaintExpectedEnd('');
    setMaintenanceModalLocker(locker);
  };

  const handleOpenOosModal = (locker) => {
    setModalError(null);
    setOosReason('');
    setOosNotes('');
    setOosModalLocker(locker);
  };

  const handleOpenReactivateModal = (locker) => {
    setModalError(null);
    setReactivateResolution('');
    setReactivateModalLocker(locker);
  };

  const handleConfirmMaintenance = async (e) => {
    e.preventDefault();
    if (!maintenanceModalLocker) return;
    setModalError(null);

    if (!maintType) {
      setModalError('Debes seleccionar un tipo de mantenimiento válido.');
      return;
    }

    if (maintType === LOCKER_MAINTENANCE_TYPES.OTHER && !maintNotes.trim()) {
      setModalError('Cuando seleccionas "Otro", debes proporcionar una descripción detallada.');
      return;
    }

    setSubmittingAction(true);
    const startISO = maintStartAt ? new Date(maintStartAt).toISOString() : null;
    const expectedISO = maintExpectedEnd ? new Date(maintExpectedEnd).toISOString() : null;

    const res = await startLockerMaintenanceAdmin({
      lockerId: maintenanceModalLocker.id,
      maintenanceType: maintType,
      reason: maintReason,
      notes: maintNotes || null,
      startAt: startISO,
      expectedEndAt: expectedISO,
    });

    if (!res.success) {
      setModalError(res.error);
      setSubmittingAction(false);
      return;
    }

    const code = maintenanceModalLocker.code;
    const isScheduledFuture = Boolean(res.data?.scheduled);
    const reassignedLabels = (res.reassignments || [])
      .map((r) => `${r.old_locker_code} → ${r.new_locker_code}`)
      .join(', ');

    if (isScheduledFuture) {
      setActionFeedback(
        reassignedLabels
          ? `Mantenimiento programado registrado para ${code} (sigue disponible hoy). Reservas superpuestas reasignadas: ${reassignedLabels}.`
          : `Mantenimiento programado registrado para ${code}. El casillero permanece disponible fuera del intervalo programado.`
      );
    } else {
      setActionFeedback(
        reassignedLabels
          ? `Casillero ${code} puesto en mantenimiento. Reasignación automática completada: ${reassignedLabels}.`
          : `Casillero ${code} puesto en mantenimiento correctamente.`
      );
    }
    setShortageAlerts(res.shortages || []);
    setMaintenanceModalLocker(null);
    setSubmittingAction(false);
    await loadLockers();
  };

  const handleConfirmOutOfService = async (e) => {
    e.preventDefault();
    if (!oosModalLocker) return;
    setModalError(null);

    setSubmittingAction(true);
    const res = await markLockerOutOfServiceAdmin({
      lockerId: oosModalLocker.id,
      reason: oosReason,
      notes: oosNotes || null,
    });

    if (!res.success) {
      setModalError(res.error);
      setSubmittingAction(false);
      return;
    }

    const code = oosModalLocker.code;
    const reassignedLabels = (res.reassignments || [])
      .map((r) => `${r.old_locker_code} → ${r.new_locker_code}`)
      .join(', ');

    setActionFeedback(
      reassignedLabels
        ? `Casillero ${code} marcado fuera de servicio. Reasignación automática completada: ${reassignedLabels}.`
        : `Casillero ${code} marcado fuera de servicio correctamente.`
    );
    setShortageAlerts(res.shortages || []);
    setOosModalLocker(null);
    setSubmittingAction(false);
    await loadLockers();
  };

  const handleConfirmReactivate = async (e) => {
    e.preventDefault();
    if (!reactivateModalLocker) return;
    setModalError(null);

    setSubmittingAction(true);
    const res = await reactivateLockerAdmin({
      lockerId: reactivateModalLocker.id,
      resolutionReason: reactivateResolution,
    });

    if (!res.success) {
      setModalError(res.error);
      setSubmittingAction(false);
      return;
    }

    setActionFeedback(`Casillero ${reactivateModalLocker.code} reactivado y disponible nuevamente.`);
    setReactivateModalLocker(null);
    setSubmittingAction(false);
    await loadLockers();
  };

  const filteredLockers = useMemo(() => {
    return (lockers || []).filter((item) => {
      const effectiveStatus = deriveLockerDisplayStatus(item);
      if (statusFilter !== 'all' && effectiveStatus !== statusFilter) {
        return false;
      }
      if (!searchTerm.trim()) return true;
      const q = searchTerm.trim().toLowerCase();
      const code = String(item.code || '').toLowerCase();
      const cub = String(item.active_assignment?.cubiculo_codigo || item.active_assignment?.cubiculo_nombre || '').toLowerCase();
      const student = String(item.active_assignment?.estudiante_nombre || item.active_assignment?.estudiante_codigo || '').toLowerCase();
      const reason = String(item.active_maintenance?.reason || item.active_maintenance?.maintenance_type_label || '').toLowerCase();
      return code.includes(q) || cub.includes(q) || student.includes(q) || reason.includes(q);
    });
  }, [lockers, statusFilter, searchTerm]);

  const isScheduleFiltered = Boolean(filterDate && filterStart && filterEnd);

  return (
    <div className="space-y-6 animate-fadeIn">
      {/* Encabezado */}
      <div className="bg-[#FFFFFF] rounded-2xl border border-[#E2E6F0] p-6 flex flex-col sm:flex-row sm:items-center justify-between gap-4 shadow-sm">
        <div>
          <h1 className="text-xl sm:text-2xl font-bold text-[#070B75] tracking-tight flex items-center gap-2.5">
            <Lock className="w-6 h-6 text-[#1C22CF]" />
            <span>Gestión y Mantenimiento de Casilleros</span>
          </h1>
          <p className="text-[#6B7280] text-xs sm:text-sm mt-1">
            Administra el estado operativo físico, mantenimiento, reactivación y reasignación automática de los 30 casilleros (C01–C30).
          </p>
        </div>

        <div className="flex flex-wrap items-center gap-2 self-start sm:self-auto">
          <div
            role="radiogroup"
            aria-label="Modo de visualización de casilleros"
            className="inline-flex items-center bg-[#EEF1F8] p-1 rounded-lg border border-[#D9DEEA] text-xs"
          >
            {[
              { id: 'both', label: 'Completa' },
              { id: 'grid', label: 'Matriz 5×6' },
              { id: 'table', label: 'Tabla' },
            ].map((tab) => (
              <button
                key={tab.id}
                type="button"
                role="radio"
                aria-checked={viewMode === tab.id}
                onClick={() => setViewMode(tab.id)}
                className={`px-3 py-1 rounded-md font-semibold transition-colors ${
                  viewMode === tab.id
                    ? 'bg-[#1C22CF] text-white'
                    : 'text-[#6B7280] hover:text-[#070B75]'
                }`}
              >
                {tab.label}
              </button>
            ))}
          </div>

          <button
            type="button"
            data-testid="btn-open-maintenance-history"
            onClick={handleOpenGlobalHistory}
            className="inline-flex items-center gap-1.5 px-3.5 py-2 rounded-lg bg-[#EEF1F8] hover:bg-[#E2E6F0] text-[#070B75] text-xs font-semibold border border-[#D9DEEA] transition-colors"
          >
            <History className="w-3.5 h-3.5 text-[#1C22CF]" />
            <span>Historial de mantenimiento</span>
          </button>

          <button
            type="button"
            onClick={() => loadLockers()}
            className="inline-flex items-center gap-2 px-3.5 py-2 rounded-lg bg-[#FFFFFF] hover:bg-[#EEF1F8] text-[#070B75] text-xs font-semibold border border-[#D9DEEA] transition-colors"
          >
            <RefreshCw className="w-3.5 h-3.5 text-[#1C22CF]" />
            <span>Actualizar</span>
          </button>
        </div>
      </div>

      {/* Confirmación de acción administrativa */}
      {actionFeedback && (
        <div
          data-testid="admin-lockers-feedback"
          className="bg-[#16A34A]/10 border border-[#16A34A]/25 rounded-xl p-4 flex items-center justify-between gap-3 text-[#16A34A] text-xs font-semibold"
        >
          <div className="flex items-center gap-2.5">
            <CheckCircle2 className="w-4 h-4 flex-shrink-0" />
            <span>{actionFeedback}</span>
          </div>
          <button
            type="button"
            onClick={() => setActionFeedback(null)}
            className="p-1 rounded hover:bg-[#16A34A]/10"
            aria-label="Cerrar aviso"
          >
            <X className="w-4 h-4" />
          </button>
        </div>
      )}

      {/* Alerta administrativa de déficit cuando no existe reemplazo (HU045.13) */}
      {shortageAlerts.length > 0 && (
        <div
          data-testid="locker-capacity-shortage-alert"
          className="bg-[#DC2626]/10 border border-[#DC2626]/30 rounded-xl p-4 space-y-2 text-xs text-[#991B1B]"
        >
          <div className="flex items-center justify-between gap-2">
            <span className="font-extrabold text-sm flex items-center gap-2 text-[#DC2626]">
              <AlertTriangle className="w-4 h-4 flex-shrink-0" />
              <span>{LOCKER_SHORTAGE_ALERT_STATUS}</span>
            </span>
            <button
              type="button"
              onClick={() => setShortageAlerts([])}
              className="p-1 rounded hover:bg-[#DC2626]/10 text-[#DC2626]"
              aria-label="Cerrar alerta"
            >
              <X className="w-4 h-4" />
            </button>
          </div>
          {shortageAlerts.map((al, idx) => (
            <div
              key={`${al.reservation_id}-${idx}`}
              className="bg-[#FFFFFF] border border-[#DC2626]/20 rounded-lg p-3 grid grid-cols-2 sm:grid-cols-4 gap-2 text-[#1F2937]"
            >
              <div>
                <span className="text-[11px] text-[#6B7280] block">Reserva afectada</span>
                <strong className="text-[#070B75]">
                  {al.cubiculo_codigo || 'Reserva'} ({al.fecha || ''} {al.hora_inicio || ''}-{al.hora_fin || ''})
                </strong>
              </div>
              <div>
                <span className="text-[11px] text-[#6B7280] block">Estudiantes</span>
                <strong>{al.student_count}</strong>
              </div>
              <div>
                <span className="text-[11px] text-[#6B7280] block">Casilleros requeridos</span>
                <strong>{al.required_lockers}</strong>
              </div>
              <div>
                <span className="text-[11px] text-[#6B7280] block">Casilleros operativos</span>
                <strong className="text-[#DC2626]">{al.operational_lockers}</strong>
              </div>
            </div>
          ))}
          <p className="text-[11px] font-medium">
            Las reservas afectadas NO fueron canceladas ni se redujo su cantidad de casilleros. Coordina una alternativa operativa desde Gestión de Reservas.
          </p>
        </div>
      )}

      {/* Tarjetas de KPIs */}
      <div className="grid grid-cols-2 sm:grid-cols-3 lg:grid-cols-5 gap-3.5">
        <div
          data-testid="kpi-lockers-total"
          className="bg-[#FFFFFF] rounded-xl border border-[#E2E6F0] p-4 shadow-2xs"
        >
          <div className="flex items-center justify-between text-xs font-semibold text-[#6B7280]">
            <span>Total de casilleros</span>
            <Hash className="w-4 h-4 text-[#070B75]" />
          </div>
          <div className="mt-2 text-2xl font-extrabold text-[#070B75]">{summary.total}</div>
          <p className="text-[11px] text-[#6B7280] mt-0.5">5 filas × 6 columnas (C01–C30)</p>
        </div>

        <div
          data-testid="kpi-lockers-assigned"
          className="bg-[#FFFFFF] rounded-xl border border-[#E2E6F0] p-4 shadow-2xs"
        >
          <div className="flex items-center justify-between text-xs font-semibold text-[#6B7280]">
            <span>{isScheduleFiltered ? 'Asignados en horario' : 'Asignados ahora'}</span>
            <Lock className="w-4 h-4 text-[#1C22CF]" />
          </div>
          <div className="mt-2 text-2xl font-extrabold text-[#1C22CF]">{summary.assigned_now}</div>
          <p className="text-[11px] text-[#6B7280] mt-0.5">Estado temporal calculado</p>
        </div>

        <div
          data-testid="kpi-lockers-available"
          className="bg-[#FFFFFF] rounded-xl border border-[#E2E6F0] p-4 shadow-2xs"
        >
          <div className="flex items-center justify-between text-xs font-semibold text-[#6B7280]">
            <span>Disponibles</span>
            <CheckCircle2 className="w-4 h-4 text-[#16A34A]" />
          </div>
          <div className="mt-2 text-2xl font-extrabold text-[#16A34A]">{summary.available}</div>
          <p className="text-[11px] text-[#6B7280] mt-0.5">Operativos libres</p>
        </div>

        <div
          data-testid="kpi-lockers-maintenance"
          className="bg-[#FFFFFF] rounded-xl border border-[#E2E6F0] p-4 shadow-2xs"
        >
          <div className="flex items-center justify-between text-xs font-semibold text-[#6B7280]">
            <span>En mantenimiento</span>
            <Wrench className="w-4 h-4 text-[#D97706]" />
          </div>
          <div className="mt-2 text-2xl font-extrabold text-[#D97706]">{summary.maintenance}</div>
          <p className="text-[11px] text-[#6B7280] mt-0.5">Excluidos del pool HU044</p>
        </div>

        <div
          data-testid="kpi-lockers-out-of-service"
          className="bg-[#FFFFFF] rounded-xl border border-[#E2E6F0] p-4 shadow-2xs col-span-2 sm:col-span-1"
        >
          <div className="flex items-center justify-between text-xs font-semibold text-[#6B7280]">
            <span>Fuera de servicio</span>
            <XOctagon className="w-4 h-4 text-[#DC2626]" />
          </div>
          <div className="mt-2 text-2xl font-extrabold text-[#DC2626]">{summary.out_of_service}</div>
          <p className="text-[11px] text-[#6B7280] mt-0.5">Inhabilitados operativamente</p>
        </div>
      </div>

      {/* Filtros de búsqueda y horario */}
      <div className="bg-[#FFFFFF] rounded-xl border border-[#E2E6F0] p-4 space-y-3 shadow-2xs">
        <form onSubmit={handleApplyScheduleFilter} className="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-6 gap-3 text-xs items-end">
          <div className="lg:col-span-2">
            <label
              htmlFor="lockers-search-input"
              className="block text-[11px] font-semibold text-[#070B75] uppercase tracking-wider mb-1"
            >
              Buscar casillero
            </label>
            <div className="relative">
              <Search className="w-4 h-4 absolute left-3 top-2.5 text-[#6B7280] pointer-events-none" />
              <input
                id="lockers-search-input"
                name="searchTerm"
                type="text"
                placeholder="Casillero (C01), cubículo, estudiante o motivo..."
                value={searchTerm}
                onChange={(e) => setSearchTerm(e.target.value)}
                className="w-full pl-9 pr-3 py-2 bg-[#FFFFFF] border border-[#D9DEEA] rounded-lg text-[#1F2937] placeholder-[#6B7280] focus:outline-none focus:ring-2 focus:ring-[#1C22CF]/25 focus:border-[#1C22CF]"
              />
            </div>
          </div>

          <div>
            <label
              htmlFor="lockers-status-filter"
              className="block text-[11px] font-semibold text-[#070B75] uppercase tracking-wider mb-1"
            >
              Estado
            </label>
            <select
              id="lockers-status-filter"
              name="statusFilter"
              data-testid="admin-lockers-status-filter"
              aria-label="Filtrar por estado de casillero"
              value={statusFilter}
              onChange={(e) => setStatusFilter(e.target.value)}
              className="cbk-select w-full py-2 pl-3"
            >
              {LOCKER_STATUS_FILTER_OPTIONS.map((opt) => (
                <option key={opt.value} value={opt.value}>
                  {opt.label}
                </option>
              ))}
            </select>
          </div>

          <div>
            <label
              htmlFor="lockers-filter-date"
              className="block text-[11px] font-semibold text-[#070B75] uppercase tracking-wider mb-1"
            >
              Fecha
            </label>
            <input
              id="lockers-filter-date"
              name="filterDate"
              type="date"
              aria-label="Fecha de consulta"
              value={filterDate}
              onChange={(e) => setFilterDate(e.target.value)}
              className="w-full py-2 px-3 bg-[#FFFFFF] border border-[#D9DEEA] rounded-lg text-[#1F2937] focus:outline-none focus:ring-2 focus:ring-[#1C22CF]/25 focus:border-[#1C22CF]"
            />
          </div>

          <div className="grid grid-cols-2 gap-2">
            <div>
              <label
                htmlFor="lockers-filter-start"
                className="block text-[11px] font-semibold text-[#070B75] uppercase tracking-wider mb-1"
              >
                Desde
              </label>
              <input
                id="lockers-filter-start"
                name="filterStart"
                type="time"
                aria-label="Hora inicio"
                value={filterStart}
                onChange={(e) => setFilterStart(e.target.value)}
                className="w-full py-2 px-2 bg-[#FFFFFF] border border-[#D9DEEA] rounded-lg text-[#1F2937] focus:outline-none focus:border-[#1C22CF]"
              />
            </div>
            <div>
              <label
                htmlFor="lockers-filter-end"
                className="block text-[11px] font-semibold text-[#070B75] uppercase tracking-wider mb-1"
              >
                Hasta
              </label>
              <input
                id="lockers-filter-end"
                name="filterEnd"
                type="time"
                aria-label="Hora fin"
                value={filterEnd}
                onChange={(e) => setFilterEnd(e.target.value)}
                className="w-full py-2 px-2 bg-[#FFFFFF] border border-[#D9DEEA] rounded-lg text-[#1F2937] focus:outline-none focus:border-[#1C22CF]"
              />
            </div>
          </div>

          <div className="flex items-center gap-2">
            <button
              type="submit"
              className="flex-1 py-2 px-3 rounded-lg bg-[#1C22CF] hover:bg-[#161BB0] text-white font-semibold transition-colors"
            >
              Consultar horario
            </button>
            {(filterDate || filterStart || filterEnd || statusFilter !== 'all' || searchTerm) && (
              <button
                type="button"
                onClick={handleClearFilters}
                className="py-2 px-2.5 rounded-lg bg-[#EEF1F8] hover:bg-[#E2E6F0] text-[#070B75] font-semibold transition-colors"
              >
                Limpiar
              </button>
            )}
          </div>
        </form>
      </div>

      {loading && (
        <div className="bg-[#FFFFFF] rounded-2xl border border-[#E2E6F0] p-12 text-center">
          <Loader2 className="w-8 h-8 animate-spin mx-auto text-[#1C22CF] mb-2" />
          <p className="text-xs text-[#6B7280]">Consultando estado operativo de los 30 casilleros...</p>
        </div>
      )}

      {!loading && error && (
        <div
          data-testid="admin-lockers-error"
          className="bg-[#DC2626]/10 border border-[#DC2626]/25 p-5 rounded-xl flex items-center gap-3 text-[#DC2626] text-xs font-semibold"
        >
          <AlertCircle className="w-5 h-5 flex-shrink-0" />
          <span>{error}</span>
        </div>
      )}

      {/* Matriz física 5 filas x 6 columnas (HU045.16) */}
      {!loading && !error && (viewMode === 'both' || viewMode === 'grid') && (
        <div
          data-testid="admin-lockers-matrix"
          className="bg-[#FFFFFF] rounded-2xl border border-[#E2E6F0] p-5 sm:p-6 shadow-sm space-y-4"
        >
          <div className="flex flex-col sm:flex-row sm:items-center justify-between gap-2 border-b border-[#EEF1F8] pb-3">
            <div>
              <h2 className="text-sm sm:text-base font-bold text-[#070B75]">
                Disposición Física de Casilleros (5 Filas × 6 Columnas)
              </h2>
              <p className="text-xs text-[#6B7280]">
                Cada celda distingue estado físico persistente y estado actual calculado. Haz clic para ver detalle y gestionar.
              </p>
            </div>
            <div className="flex flex-wrap items-center gap-3 text-[11px] font-semibold text-[#6B7280]">
              <span className="inline-flex items-center gap-1.5">
                <span className="w-2.5 h-2.5 rounded-full bg-[#16A34A]" /> Disponible
              </span>
              <span className="inline-flex items-center gap-1.5">
                <span className="w-2.5 h-2.5 rounded-full bg-[#1C22CF]" /> Asignado
              </span>
              <span className="inline-flex items-center gap-1.5">
                <span className="w-2.5 h-2.5 rounded-full bg-[#D97706]" /> Mantenimiento
              </span>
              <span className="inline-flex items-center gap-1.5">
                <span className="w-2.5 h-2.5 rounded-full bg-[#DC2626]" /> Fuera de servicio
              </span>
            </div>
          </div>

          <div className="grid grid-cols-2 sm:grid-cols-3 md:grid-cols-6 gap-2.5">
            {lockers.map((locker) => {
              const physStatus = normalizePhysicalLockerStatus(locker.physical_status ?? locker.status);
              const effStatus = deriveLockerDisplayStatus(locker);
              const physSt = getLockerBadgeStyles(physStatus);
              const effSt = getLockerBadgeStyles(effStatus);
              const IconComp = effSt.icon;
              const activeMaint = locker.active_maintenance;
              const futureCount = Number(
                locker.future_assignments_count ??
                  (Array.isArray(locker.future_assignments) ? locker.future_assignments.length : 0)
              );

              return (
                <button
                  key={locker.code}
                  type="button"
                  data-testid={`locker-cell-${locker.code}`}
                  onClick={() => handleOpenDetail(locker)}
                  className={`p-3 rounded-xl border text-left transition-all flex flex-col justify-between min-h-[112px] ${effSt.cellClass}`}
                >
                  <div className="flex items-center justify-between gap-1">
                    <span className="text-sm font-extrabold tracking-tight">{locker.code}</span>
                    <IconComp className="w-3.5 h-3.5 flex-shrink-0 opacity-85" />
                  </div>

                  <div className="mt-2 space-y-0.5 text-[10px]">
                    <div className="truncate">
                      <span className="opacity-75">Físico:</span>{' '}
                      <strong>{physSt.label}</strong>
                    </div>
                    <div className="truncate">
                      <span className="opacity-75">Actual:</span>{' '}
                      <strong>{effSt.label}</strong>
                    </div>

                    {locker.active_assignment ? (
                      <span className="text-[#1C22CF] font-semibold block truncate pt-0.5">
                        Reserva: {locker.active_assignment.hora_inicio}–{locker.active_assignment.hora_fin}
                      </span>
                    ) : activeMaint ? (
                      <span className="font-semibold block truncate pt-0.5" title={activeMaint.reason}>
                        Motivo: {activeMaint.maintenance_type_label || activeMaint.reason}
                      </span>
                    ) : futureCount > 0 ? (
                      <span className="text-[#070B75] font-semibold block truncate pt-0.5">
                        {futureCount} reserva(s) futura(s)
                      </span>
                    ) : (
                      <span className="text-[#6B7280] block pt-0.5">
                        F{locker.row_number}•C{locker.column_number}
                      </span>
                    )}
                  </div>
                </button>
              );
            })}
          </div>
        </div>
      )}

      {/* Tabla detallada con Estado Físico, Estado Actual Calculado y Acciones Válidas (HU045.16, HU045.17) */}
      {!loading && !error && (viewMode === 'both' || viewMode === 'table') && (
        <div className="bg-[#FFFFFF] rounded-2xl border border-[#E2E6F0] overflow-hidden shadow-sm">
          <div className="overflow-x-auto">
            <table className="w-full text-left text-xs text-[#1F2937]">
              <thead className="bg-[#F3F5FA] border-b border-[#E2E6F0] text-[11px] font-bold text-[#070B75] uppercase tracking-wider">
                <tr>
                  <th className="py-3.5 px-4">Casillero</th>
                  <th className="py-3.5 px-4">Estado Físico</th>
                  <th className="py-3.5 px-4">Estado Actual</th>
                  <th className="py-3.5 px-4">Reserva / Motivo</th>
                  <th className="py-3.5 px-4">Futuras</th>
                  <th className="py-3.5 px-4 text-right">Acciones Administrativas</th>
                </tr>
              </thead>
              <tbody className="divide-y divide-[#E2E6F0]">
                {filteredLockers.map((item) => {
                  const physStatus = normalizePhysicalLockerStatus(item.physical_status ?? item.status);
                  const effStatus = deriveLockerDisplayStatus(item);
                  const physSt = getLockerBadgeStyles(physStatus);
                  const effSt = getLockerBadgeStyles(effStatus);
                  const PhysIcon = physSt.icon;
                  const EffIcon = effSt.icon;
                  const active = item.active_assignment;
                  const activeMaint = item.active_maintenance;
                  const futureList = Array.isArray(item.future_assignments) ? item.future_assignments : [];
                  const futureCount = Number(item.future_assignments_count ?? futureList.length);
                  const allowedActions = getAvailableLockerAdminActions(item);

                  return (
                    <tr
                      key={item.code}
                      data-testid={`locker-row-${item.code}`}
                      className="hover:bg-[#F7F8FC] transition-colors"
                    >
                      <td className="py-3 px-4">
                        <div className="font-extrabold text-[#070B75] text-sm">{item.code}</div>
                        <div className="text-[11px] text-[#6B7280]">
                          Fila {item.row_number} • Col {item.column_number}
                        </div>
                      </td>

                      <td className="py-3 px-4">
                        <span
                          data-testid={`locker-physical-badge-${item.code}`}
                          className={`inline-flex items-center gap-1 px-2.5 py-0.5 rounded-full text-[11px] font-semibold border ${physSt.badgeClass}`}
                        >
                          <PhysIcon className="w-3 h-3" />
                          <span>{physSt.label}</span>
                        </span>
                      </td>

                      <td className="py-3 px-4">
                        <span
                          data-testid={`locker-effective-badge-${item.code}`}
                          className={`inline-flex items-center gap-1 px-2.5 py-0.5 rounded-full text-[11px] font-semibold border ${effSt.badgeClass}`}
                        >
                          <EffIcon className="w-3 h-3" />
                          <span>{effSt.label}</span>
                        </span>
                      </td>

                      <td className="py-3 px-4 max-w-xs">
                        {active ? (
                          <div className="space-y-0.5">
                            <div className="font-bold text-[#1F2937] flex items-center gap-1.5">
                              <DoorClosed className="w-3.5 h-3.5 text-[#1C22CF]" />
                              <span>
                                {active.cubiculo_nombre || 'Cubículo'}{' '}
                                {active.cubiculo_codigo ? `(${active.cubiculo_codigo})` : ''}
                              </span>
                            </div>
                            <div className="text-[11px] text-[#1C22CF] font-semibold">
                              {active.fecha} • {active.hora_inicio}–{active.hora_fin} hrs
                            </div>
                            {active.estudiante_nombre && (
                              <div className="text-[11px] text-[#6B7280]">{active.estudiante_nombre}</div>
                            )}
                          </div>
                        ) : activeMaint ? (
                          <div className="space-y-0.5">
                            <div className="font-bold text-[#1F2937]">
                              {activeMaint.maintenance_type_label ||
                                formatLockerMaintenanceTypeLabel(activeMaint.maintenance_type)}
                            </div>
                            <div className="text-[11px] text-[#6B7280] truncate" title={activeMaint.reason}>
                              Motivo: {activeMaint.reason}
                            </div>
                          </div>
                        ) : (
                          <span className="text-[#6B7280] italic">Sin ocupación activa</span>
                        )}
                      </td>

                      <td className="py-3 px-4">
                        {futureCount > 0 ? (
                          <span className="inline-flex items-center gap-1 px-2 py-0.5 rounded-full bg-[#EEF1F8] text-[#070B75] border border-[#D9DEEA] text-[11px] font-bold">
                            {futureCount} asociada(s)
                          </span>
                        ) : (
                          <span className="text-[#6B7280]">0</span>
                        )}
                      </td>

                      <td className="py-3 px-4 text-right">
                        <div className="inline-flex flex-wrap items-center justify-end gap-1.5">
                          <button
                            type="button"
                            data-testid={`btn-locker-detail-${item.code}`}
                            onClick={() => handleOpenDetail(item)}
                            className="inline-flex items-center gap-1 px-2.5 py-1 rounded-lg bg-[#FFFFFF] hover:bg-[#EEF1F8] text-[#070B75] border border-[#D9DEEA] text-[11px] font-semibold transition-colors"
                          >
                            <Eye className="w-3 h-3 text-[#1C22CF]" />
                            <span>Ver detalle</span>
                          </button>

                          {allowedActions.includes('maintenance') && (
                            <button
                              type="button"
                              data-testid={`btn-locker-maintenance-${item.code}`}
                              onClick={() => handleOpenMaintenanceModal(item)}
                              className="inline-flex items-center gap-1 px-2.5 py-1 rounded-lg bg-[#D97706]/10 hover:bg-[#D97706]/20 text-[#B45309] border border-[#D97706]/30 text-[11px] font-semibold transition-colors"
                            >
                              <Wrench className="w-3 h-3" />
                              <span>Mantenimiento</span>
                            </button>
                          )}

                          {allowedActions.includes('out_of_service') && (
                            <button
                              type="button"
                              data-testid={`btn-locker-oos-${item.code}`}
                              onClick={() => handleOpenOosModal(item)}
                              className="inline-flex items-center gap-1 px-2.5 py-1 rounded-lg bg-[#DC2626]/10 hover:bg-[#DC2626]/20 text-[#DC2626] border border-[#DC2626]/30 text-[11px] font-semibold transition-colors"
                            >
                              <XOctagon className="w-3 h-3" />
                              <span>Fuera de servicio</span>
                            </button>
                          )}

                          {allowedActions.includes('reactivate') && (
                            <button
                              type="button"
                              data-testid={`btn-locker-reactivate-${item.code}`}
                              onClick={() => handleOpenReactivateModal(item)}
                              className="inline-flex items-center gap-1 px-2.5 py-1 rounded-lg bg-[#16A34A] hover:opacity-90 text-white text-[11px] font-semibold transition-colors"
                            >
                              <RotateCcw className="w-3 h-3" />
                              <span>Reactivar</span>
                            </button>
                          )}
                        </div>
                      </td>
                    </tr>
                  );
                })}
              </tbody>
            </table>
          </div>
        </div>
      )}

      {/* MODAL 1: Detalle e Historial del Casillero */}
      {detailLocker && (
        <div
          data-testid="modal-locker-detail"
          className="fixed inset-0 z-50 flex items-center justify-center p-4 bg-[#070B75]/35 backdrop-blur-xs animate-fadeIn"
        >
          <div className="bg-[#FFFFFF] border border-[#D9DEEA] rounded-2xl max-w-2xl w-full max-h-[90vh] overflow-y-auto p-6 space-y-5 shadow-2xl">
            <div className="flex items-start justify-between border-b border-[#EEF1F8] pb-3">
              <div>
                <h3 className="text-lg font-extrabold text-[#070B75]">
                  Detalle del Casillero {detailLocker.code}
                </h3>
                <p className="text-xs text-[#6B7280]">
                  Fila {detailLocker.row_number} • Columna {detailLocker.column_number} • Total asignaciones históricas:{' '}
                  <strong>{detailLocker.total_assignments_count || 0}</strong>
                </p>
              </div>
              <button
                type="button"
                onClick={() => setDetailLocker(null)}
                className="text-[#6B7280] hover:text-[#070B75] p-1 rounded-lg"
                aria-label="Cerrar detalle"
              >
                <X className="w-5 h-5" />
              </button>
            </div>

            <div className="grid grid-cols-1 sm:grid-cols-2 gap-3 text-xs">
              <div className="bg-[#F7F8FC] border border-[#E2E6F0] rounded-xl p-3.5">
                <span className="text-[#6B7280] font-semibold block mb-1">Estado físico persistente</span>
                <span className="font-bold text-sm text-[#070B75]">
                  {
                    getLockerBadgeStyles(
                      normalizePhysicalLockerStatus(detailLocker.physical_status ?? detailLocker.status)
                    ).label
                  }
                </span>
              </div>

              <div className="bg-[#F7F8FC] border border-[#E2E6F0] rounded-xl p-3.5">
                <span className="text-[#6B7280] font-semibold block mb-1">Estado actual calculado</span>
                <span className="font-bold text-sm text-[#1C22CF]">
                  {getLockerBadgeStyles(deriveLockerDisplayStatus(detailLocker)).label}
                </span>
              </div>
            </div>

            {/* Reservas futuras asociadas */}
            <div className="space-y-2">
              <h4 className="text-xs font-bold uppercase tracking-wider text-[#070B75]">
                Reservas activas y futuras asociadas
              </h4>
              {Array.isArray(detailLocker.future_assignments) && detailLocker.future_assignments.length > 0 ? (
                <div className="space-y-2">
                  {detailLocker.future_assignments.map((fa) => (
                    <div
                      key={fa.id}
                      className="p-3 rounded-xl bg-[#EEF1F8]/60 border border-[#D9DEEA] flex flex-wrap items-center justify-between gap-2 text-xs"
                    >
                      <div>
                        <span className="font-bold text-[#070B75]">
                          {fa.cubiculo_nombre || 'Cubículo'} {fa.cubiculo_codigo ? `(${fa.cubiculo_codigo})` : ''}
                        </span>
                        <span className="text-[#6B7280] ml-2">• {fa.estudiante_nombre}</span>
                      </div>
                      <span className="font-semibold text-[#1C22CF]">
                        {fa.fecha} • {fa.hora_inicio}–{fa.hora_fin} hrs ({fa.cantidad_estudiantes} est.)
                      </span>
                    </div>
                  ))}
                </div>
              ) : (
                <p className="text-xs text-[#6B7280] italic bg-[#F7F8FC] p-3 rounded-xl border border-[#E2E6F0]">
                  No tiene reservas activas ni futuras asociadas.
                </p>
              )}
            </div>

            {/* Historial de mantenimiento del casillero */}
            <div className="space-y-2">
              <h4 className="text-xs font-bold uppercase tracking-wider text-[#070B75]">
                Historial operativo de {detailLocker.code}
              </h4>
              {loadingDetailHistory ? (
                <div className="py-4 text-center text-xs text-[#6B7280]">
                  <Loader2 className="w-5 h-5 animate-spin mx-auto text-[#1C22CF] mb-1" />
                  <span>Cargando historial...</span>
                </div>
              ) : detailHistory.length === 0 ? (
                <p className="text-xs text-[#6B7280] italic bg-[#F7F8FC] p-3 rounded-xl border border-[#E2E6F0]">
                  Sin registros previos de mantenimiento para este casillero.
                </p>
              ) : (
                <div className="space-y-2">
                  {detailHistory.map((h) => (
                    <div
                      key={h.id}
                      className="p-3 rounded-xl bg-[#F7F8FC] border border-[#E2E6F0] text-xs space-y-1"
                    >
                      <div className="flex items-center justify-between gap-2">
                        <span className="font-bold text-[#070B75]">
                          {h.action_category === 'out_of_service' ? 'Fuera de servicio' : h.maintenance_type_label}
                        </span>
                        <span
                          className={`px-2 py-0.5 rounded-full text-[10px] font-bold ${
                            h.completed_at
                              ? 'bg-[#16A34A]/10 text-[#16A34A]'
                              : 'bg-[#D97706]/10 text-[#D97706]'
                          }`}
                        >
                          {h.completed_at ? 'Finalizado' : 'En curso'}
                        </span>
                      </div>
                      <p className="text-[#1F2937]">Motivo: {h.reason}</p>
                      {h.notes && <p className="text-[#6B7280]">Notas: {h.notes}</p>}
                      <p className="text-[11px] text-[#6B7280]">
                        Inicio: {formatDateTimeSV(h.start_at)}
                        {h.expected_end_at ? ` • Fin estimado: ${formatDateTimeSV(h.expected_end_at)}` : ''}
                        {h.completed_at ? ` • Finalización: ${formatDateTimeSV(h.completed_at)}` : ''}
                      </p>
                      <p className="text-[11px] text-[#6B7280]">
                        Admin: {h.created_by_name || 'Administrador'}
                        {h.resolution_notes ? ` • Resultado: ${h.resolution_notes}` : ''}
                      </p>
                    </div>
                  ))}
                </div>
              )}
            </div>

            {/* Acciones rápidas contextuales desde detalle */}
            <div className="pt-3 border-t border-[#EEF1F8] flex flex-wrap items-center justify-end gap-2">
              {getAvailableLockerAdminActions(detailLocker).includes('maintenance') && (
                <button
                  type="button"
                  onClick={() => {
                    const target = detailLocker;
                    setDetailLocker(null);
                    handleOpenMaintenanceModal(target);
                  }}
                  className="px-3.5 py-2 rounded-lg bg-[#D97706] hover:opacity-90 text-white text-xs font-semibold"
                >
                  Marcar en mantenimiento
                </button>
              )}
              {getAvailableLockerAdminActions(detailLocker).includes('out_of_service') && (
                <button
                  type="button"
                  onClick={() => {
                    const target = detailLocker;
                    setDetailLocker(null);
                    handleOpenOosModal(target);
                  }}
                  className="px-3.5 py-2 rounded-lg bg-[#DC2626] hover:opacity-90 text-white text-xs font-semibold"
                >
                  Marcar fuera de servicio
                </button>
              )}
              {getAvailableLockerAdminActions(detailLocker).includes('reactivate') && (
                <button
                  type="button"
                  onClick={() => {
                    const target = detailLocker;
                    setDetailLocker(null);
                    handleOpenReactivateModal(target);
                  }}
                  className="px-3.5 py-2 rounded-lg bg-[#16A34A] hover:opacity-90 text-white text-xs font-semibold"
                >
                  Reactivar casillero
                </button>
              )}
              <button
                type="button"
                onClick={() => setDetailLocker(null)}
                className="px-3.5 py-2 rounded-lg bg-[#EEF1F8] text-[#070B75] text-xs font-semibold"
              >
                Cerrar
              </button>
            </div>
          </div>
        </div>
      )}

      {/* MODAL 2: Iniciar Mantenimiento (HU045.5, HU045.6) */}
      {maintenanceModalLocker && (
        <div
          data-testid="modal-locker-maintenance"
          className="fixed inset-0 z-50 flex items-center justify-center p-4 bg-[#070B75]/35 backdrop-blur-xs animate-fadeIn"
        >
          <form
            onSubmit={handleConfirmMaintenance}
            className="bg-[#FFFFFF] border border-[#D9DEEA] rounded-2xl max-w-md w-full p-6 space-y-4 shadow-2xl"
          >
            <div className="flex items-start justify-between border-b border-[#EEF1F8] pb-3">
              <div>
                <h3 className="text-base font-extrabold text-[#070B75]">
                  Poner {maintenanceModalLocker.code} en Mantenimiento
                </h3>
                <p className="text-xs text-[#6B7280]">
                  El casillero quedará excluido del pool y las reservas futuras se reasignarán automáticamente si hay cupo.
                </p>
              </div>
              <button
                type="button"
                onClick={() => setMaintenanceModalLocker(null)}
                className="text-[#6B7280] hover:text-[#070B75] p-1"
              >
                <X className="w-5 h-5" />
              </button>
            </div>

            {modalError && (
              <div className="p-3 rounded-lg bg-[#DC2626]/10 border border-[#DC2626]/25 text-[#DC2626] text-xs font-semibold">
                {modalError}
              </div>
            )}

            <div className="space-y-3 text-xs">
              <div>
                <label htmlFor="maint-type" className="block font-bold text-[#070B75] mb-1">
                  Tipo de mantenimiento *
                </label>
                <select
                  id="maint-type"
                  name="maintenance_type"
                  data-testid="locker-maint-type-select"
                  required
                  value={maintType}
                  onChange={(e) => {
                    setMaintType(e.target.value);
                    setModalError(null);
                  }}
                  className="cbk-select w-full py-2 pl-3"
                >
                  <option value="">{SELECT_PLACEHOLDER_LABEL}</option>
                  {LOCKER_MAINTENANCE_TYPE_OPTIONS.map((opt) => (
                    <option key={opt.value} value={opt.value}>
                      {opt.label}
                    </option>
                  ))}
                </select>
              </div>

              <div>
                <label htmlFor="maint-reason" className="block font-bold text-[#070B75] mb-1">
                  Motivo *
                </label>
                <input
                  id="maint-reason"
                  name="reason"
                  type="text"
                  required
                  value={maintReason}
                  onChange={(e) => setMaintReason(e.target.value)}
                  placeholder="Ej. Cerradura trabada en puerta frontal"
                  className="w-full py-2 px-3 bg-[#FFFFFF] border border-[#D9DEEA] rounded-lg text-[#1F2937] focus:outline-none focus:border-[#1C22CF] focus:ring-2 focus:ring-[#1C22CF]/20"
                />
              </div>

              <div>
                <label htmlFor="maint-notes" className="block font-bold text-[#070B75] mb-1">
                  {maintType === LOCKER_MAINTENANCE_TYPES.OTHER
                    ? 'Especifique el motivo *'
                    : 'Descripción / Notas (opcional)'}
                </label>
                <textarea
                  id="maint-notes"
                  name="notes"
                  data-testid="locker-maint-notes-input"
                  rows={2}
                  required={maintType === LOCKER_MAINTENANCE_TYPES.OTHER}
                  value={maintNotes}
                  onChange={(e) => setMaintNotes(e.target.value)}
                  placeholder={
                    maintType === LOCKER_MAINTENANCE_TYPES.OTHER
                      ? 'Especifique el motivo detallado del mantenimiento...'
                      : 'Observaciones técnicas adicionales...'
                  }
                  className="w-full p-2.5 bg-[#FFFFFF] border border-[#D9DEEA] rounded-lg text-[#1F2937] focus:outline-none focus:border-[#1C22CF] focus:ring-2 focus:ring-[#1C22CF]/20 resize-none"
                />
              </div>

              <div className="grid grid-cols-1 sm:grid-cols-2 gap-3">
                <div>
                  <label htmlFor="maint-start-at" className="block font-bold text-[#070B75] mb-1">
                    Inicio (vacío = ahora)
                  </label>
                  <input
                    id="maint-start-at"
                    type="datetime-local"
                    value={maintStartAt}
                    onChange={(e) => setMaintStartAt(e.target.value)}
                    className="w-full py-2 px-3 bg-[#FFFFFF] border border-[#D9DEEA] rounded-lg text-[#1F2937] focus:outline-none focus:border-[#1C22CF]"
                  />
                </div>

                <div>
                  <label htmlFor="maint-expected-end" className="block font-bold text-[#070B75] mb-1">
                    Finalización estimada (opcional)
                  </label>
                  <input
                    id="maint-expected-end"
                    type="datetime-local"
                    value={maintExpectedEnd}
                    onChange={(e) => setMaintExpectedEnd(e.target.value)}
                    className="w-full py-2 px-3 bg-[#FFFFFF] border border-[#D9DEEA] rounded-lg text-[#1F2937] focus:outline-none focus:border-[#1C22CF]"
                  />
                </div>
              </div>
            </div>

            <div className="pt-3 border-t border-[#EEF1F8] flex items-center justify-end gap-2">
              <button
                type="button"
                onClick={() => setMaintenanceModalLocker(null)}
                className="px-3.5 py-2 rounded-lg bg-[#EEF1F8] text-[#070B75] text-xs font-semibold"
              >
                Cancelar
              </button>
              <button
                type="submit"
                data-testid="confirm-locker-maintenance-btn"
                disabled={submittingAction}
                className="inline-flex items-center gap-1.5 px-4 py-2 rounded-lg bg-[#D97706] hover:opacity-90 text-white text-xs font-semibold disabled:opacity-60"
              >
                {submittingAction && <Loader2 className="w-3.5 h-3.5 animate-spin" />}
                <span>Confirmar mantenimiento</span>
              </button>
            </div>
          </form>
        </div>
      )}

      {/* MODAL 3: Marcar Fuera de Servicio (HU045.7) */}
      {oosModalLocker && (
        <div
          data-testid="modal-locker-oos"
          className="fixed inset-0 z-50 flex items-center justify-center p-4 bg-[#070B75]/35 backdrop-blur-xs animate-fadeIn"
        >
          <form
            onSubmit={handleConfirmOutOfService}
            className="bg-[#FFFFFF] border border-[#D9DEEA] rounded-2xl max-w-md w-full p-6 space-y-4 shadow-2xl"
          >
            <div className="flex items-start justify-between border-b border-[#EEF1F8] pb-3">
              <div>
                <h3 className="text-base font-extrabold text-[#DC2626]">
                  Marcar {oosModalLocker.code} Fuera de Servicio
                </h3>
                <p className="text-xs text-[#6B7280]">
                  Inhabilita operativamente el casillero hasta nueva orden administrativa y reasigna reservas afectadas.
                </p>
              </div>
              <button
                type="button"
                onClick={() => setOosModalLocker(null)}
                className="text-[#6B7280] hover:text-[#070B75] p-1"
              >
                <X className="w-5 h-5" />
              </button>
            </div>

            {modalError && (
              <div className="p-3 rounded-lg bg-[#DC2626]/10 border border-[#DC2626]/25 text-[#DC2626] text-xs font-semibold">
                {modalError}
              </div>
            )}

            <div className="space-y-3 text-xs">
              <div>
                <label htmlFor="oos-reason" className="block font-bold text-[#070B75] mb-1">
                  Motivo de baja operativa *
                </label>
                <input
                  id="oos-reason"
                  type="text"
                  required
                  value={oosReason}
                  onChange={(e) => setOosReason(e.target.value)}
                  placeholder="Ej. Puerta desprendida pendiente de reemplazo"
                  className="w-full py-2 px-3 bg-[#FFFFFF] border border-[#D9DEEA] rounded-lg text-[#1F2937] focus:outline-none focus:border-[#1C22CF]"
                />
              </div>

              <div>
                <label htmlFor="oos-notes" className="block font-bold text-[#070B75] mb-1">
                  Notas adicionales (opcional)
                </label>
                <textarea
                  id="oos-notes"
                  rows={2}
                  value={oosNotes}
                  onChange={(e) => setOosNotes(e.target.value)}
                  placeholder="Detalles para seguimiento administrativo..."
                  className="w-full p-2.5 bg-[#FFFFFF] border border-[#D9DEEA] rounded-lg text-[#1F2937] focus:outline-none focus:border-[#1C22CF] resize-none"
                />
              </div>
            </div>

            <div className="pt-3 border-t border-[#EEF1F8] flex items-center justify-end gap-2">
              <button
                type="button"
                onClick={() => setOosModalLocker(null)}
                className="px-3.5 py-2 rounded-lg bg-[#EEF1F8] text-[#070B75] text-xs font-semibold"
              >
                Cancelar
              </button>
              <button
                type="submit"
                data-testid="confirm-locker-oos-btn"
                disabled={submittingAction}
                className="inline-flex items-center gap-1.5 px-4 py-2 rounded-lg bg-[#DC2626] hover:opacity-90 text-white text-xs font-semibold disabled:opacity-60"
              >
                {submittingAction && <Loader2 className="w-3.5 h-3.5 animate-spin" />}
                <span>Confirmar fuera de servicio</span>
              </button>
            </div>
          </form>
        </div>
      )}

      {/* MODAL 4: Reactivar Casillero (HU045.8) */}
      {reactivateModalLocker && (
        <div
          data-testid="modal-locker-reactivate"
          className="fixed inset-0 z-50 flex items-center justify-center p-4 bg-[#070B75]/35 backdrop-blur-xs animate-fadeIn"
        >
          <form
            onSubmit={handleConfirmReactivate}
            className="bg-[#FFFFFF] border border-[#D9DEEA] rounded-2xl max-w-md w-full p-6 space-y-4 shadow-2xl"
          >
            <div className="flex items-start justify-between border-b border-[#EEF1F8] pb-3">
              <div>
                <h3 className="text-base font-extrabold text-[#070B75]">
                  Reactivar Casillero {reactivateModalLocker.code}
                </h3>
                <p className="text-xs text-[#6B7280]">
                  Reincorpora el casillero al estado físico disponible para asignación automática en reservas.
                </p>
              </div>
              <button
                type="button"
                onClick={() => setReactivateModalLocker(null)}
                className="text-[#6B7280] hover:text-[#070B75] p-1"
              >
                <X className="w-5 h-5" />
              </button>
            </div>

            {modalError && (
              <div className="p-3 rounded-lg bg-[#DC2626]/10 border border-[#DC2626]/25 text-[#DC2626] text-xs font-semibold">
                {modalError}
              </div>
            )}

            <div className="space-y-2 text-xs">
              <div className="flex items-center gap-2 font-semibold text-[#1F2937] bg-[#F7F8FC] p-3 rounded-lg border border-[#E2E6F0]">
                <span>
                  {
                    getLockerBadgeStyles(
                      normalizePhysicalLockerStatus(
                        reactivateModalLocker.physical_status ?? reactivateModalLocker.status
                      )
                    ).label
                  }
                </span>
                <ArrowRight className="w-3.5 h-3.5 text-[#1C22CF]" />
                <span className="text-[#16A34A] font-bold">Disponible</span>
              </div>

              <div>
                <label htmlFor="reactivate-resolution" className="block font-bold text-[#070B75] mb-1">
                  Motivo o resolución de reactivación *
                </label>
                <input
                  id="reactivate-resolution"
                  type="text"
                  required
                  value={reactivateResolution}
                  onChange={(e) => setReactivateResolution(e.target.value)}
                  placeholder="Ej. Cerradura reparada y verificada"
                  className="w-full py-2 px-3 bg-[#FFFFFF] border border-[#D9DEEA] rounded-lg text-[#1F2937] focus:outline-none focus:border-[#1C22CF]"
                />
              </div>
            </div>

            <div className="pt-3 border-t border-[#EEF1F8] flex items-center justify-end gap-2">
              <button
                type="button"
                onClick={() => setReactivateModalLocker(null)}
                className="px-3.5 py-2 rounded-lg bg-[#EEF1F8] text-[#070B75] text-xs font-semibold"
              >
                Cancelar
              </button>
              <button
                type="submit"
                data-testid="confirm-locker-reactivate-btn"
                disabled={submittingAction}
                className="inline-flex items-center gap-1.5 px-4 py-2 rounded-lg bg-[#16A34A] hover:opacity-90 text-white text-xs font-semibold disabled:opacity-60"
              >
                {submittingAction && <Loader2 className="w-3.5 h-3.5 animate-spin" />}
                <span>Reactivar ahora</span>
              </button>
            </div>
          </form>
        </div>
      )}

      {/* MODAL 5: Historial Global de Mantenimiento (HU045.18) */}
      {historyModalOpen && (
        <div
          data-testid="locker-maintenance-history-modal"
          className="fixed inset-0 z-50 flex items-center justify-center p-4 bg-[#070B75]/35 backdrop-blur-xs animate-fadeIn"
        >
          <div className="bg-[#FFFFFF] border border-[#D9DEEA] rounded-2xl max-w-4xl w-full max-h-[90vh] overflow-y-auto p-6 space-y-4 shadow-2xl">
            <div className="flex items-start justify-between border-b border-[#EEF1F8] pb-3">
              <div>
                <h3 className="text-lg font-extrabold text-[#070B75] flex items-center gap-2">
                  <History className="w-5 h-5 text-[#1C22CF]" />
                  <span>Historial de Mantenimiento y Estado Operativo</span>
                </h3>
                <p className="text-xs text-[#6B7280]">
                  Registro permanente e inmutable de intervenciones técnicas, bajas operativas y reactivaciones.
                </p>
              </div>
              <button
                type="button"
                onClick={() => setHistoryModalOpen(false)}
                className="text-[#6B7280] hover:text-[#070B75] p-1"
                aria-label="Cerrar historial"
              >
                <X className="w-5 h-5" />
              </button>
            </div>

            {loadingGlobalHistory ? (
              <div className="py-10 text-center text-xs text-[#6B7280]">
                <Loader2 className="w-6 h-6 animate-spin mx-auto text-[#1C22CF] mb-2" />
                <span>Consultando historial de mantenimiento...</span>
              </div>
            ) : globalHistory.length === 0 ? (
              <div className="py-10 text-center text-xs text-[#6B7280] bg-[#F7F8FC] rounded-xl border border-[#E2E6F0]">
                No se han registrado mantenimientos ni bajas operativas en los casilleros.
              </div>
            ) : (
              <div className="overflow-x-auto border border-[#E2E6F0] rounded-xl">
                <table className="w-full text-left text-xs text-[#1F2937]">
                  <thead className="bg-[#F3F5FA] border-b border-[#E2E6F0] text-[11px] font-bold text-[#070B75] uppercase">
                    <tr>
                      <th className="py-3 px-3">Casillero</th>
                      <th className="py-3 px-3">Tipo</th>
                      <th className="py-3 px-3">Motivo</th>
                      <th className="py-3 px-3">Inicio / Fin estimado</th>
                      <th className="py-3 px-3">Finalización</th>
                      <th className="py-3 px-3">Administrador</th>
                      <th className="py-3 px-3">Resultado</th>
                    </tr>
                  </thead>
                  <tbody className="divide-y divide-[#E2E6F0]">
                    {globalHistory.map((item) => (
                      <tr key={item.id} className="hover:bg-[#F7F8FC]">
                        <td className="py-2.5 px-3 font-extrabold text-[#070B75]">
                          {item.locker_code}
                        </td>
                        <td className="py-2.5 px-3 font-semibold">
                          {item.action_category === 'out_of_service'
                            ? 'Fuera de servicio'
                            : item.maintenance_type_label}
                        </td>
                        <td className="py-2.5 px-3">
                          <div>{item.reason}</div>
                          {item.notes && <div className="text-[11px] text-[#6B7280]">{item.notes}</div>}
                        </td>
                        <td className="py-2.5 px-3 text-[11px]">
                          <div>{formatDateTimeSV(item.start_at)}</div>
                          {item.expected_end_at && (
                            <div className="text-[#6B7280]">Est.: {formatDateTimeSV(item.expected_end_at)}</div>
                          )}
                        </td>
                        <td className="py-2.5 px-3 text-[11px]">
                          {item.completed_at ? formatDateTimeSV(item.completed_at) : '—'}
                        </td>
                        <td className="py-2.5 px-3 text-[11px]">
                          <div>{item.created_by_name || 'Administrador'}</div>
                          {item.completed_by_name && (
                            <div className="text-[#6B7280]">Cierre: {item.completed_by_name}</div>
                          )}
                        </td>
                        <td className="py-2.5 px-3">
                          {item.completed_at ? (
                            <span className="text-[#16A34A] font-semibold">
                              {item.resolution_notes || 'Completado'}
                            </span>
                          ) : (
                            <span className="px-2 py-0.5 rounded-full bg-[#D97706]/10 text-[#D97706] font-bold text-[10px]">
                              Activo
                            </span>
                          )}
                        </td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              </div>
            )}
          </div>
        </div>
      )}
    </div>
  );
}
