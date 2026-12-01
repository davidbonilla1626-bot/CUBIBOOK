import React, { useState, useEffect, useCallback } from 'react';
import {
  getAdminAuditLogs,
  formatLogDateTimeElSalvador,
  ADMIN_LOG_ACTIONS,
  ACTIVITY_ACTOR_TYPES,
  ACTIVITY_ACTOR_TYPE_LABELS,
  ACTIVITY_ACTION_LABELS,
  ACTIVITY_ENTITY_LABELS,
  formatActivityActionLabel,
  formatActivityEntityLabel,
} from '../../services/adminService';
import {
  ScrollText,
  RefreshCw,
  Loader2,
  User,
  Shield,
  Cpu,
  Database,
  Search,
  Eye,
  X,
  ChevronLeft,
  ChevronRight,
  ArrowRight,
  Code,
} from 'lucide-react';

const ACTION_OPTIONS = [
  { value: 'all', label: 'Todas las acciones' },
  {
    value: ADMIN_LOG_ACTIONS.USER_CREATED_RESERVATION,
    label: `${ACTIVITY_ACTION_LABELS[ADMIN_LOG_ACTIONS.USER_CREATED_RESERVATION]} (${ADMIN_LOG_ACTIONS.USER_CREATED_RESERVATION})`,
  },
  {
    value: ADMIN_LOG_ACTIONS.CONFIRMED_RESERVATION,
    label: `${ACTIVITY_ACTION_LABELS[ADMIN_LOG_ACTIONS.CONFIRMED_RESERVATION]} (${ADMIN_LOG_ACTIONS.CONFIRMED_RESERVATION})`,
  },
  {
    value: ADMIN_LOG_ACTIONS.CANCELLED_RESERVATION,
    label: `${ACTIVITY_ACTION_LABELS[ADMIN_LOG_ACTIONS.CANCELLED_RESERVATION]} (${ADMIN_LOG_ACTIONS.CANCELLED_RESERVATION})`,
  },
  {
    value: ADMIN_LOG_ACTIONS.USER_CANCELLED_RESERVATION,
    label: `${ACTIVITY_ACTION_LABELS[ADMIN_LOG_ACTIONS.USER_CANCELLED_RESERVATION]} (${ADMIN_LOG_ACTIONS.USER_CANCELLED_RESERVATION})`,
  },
  {
    value: ADMIN_LOG_ACTIONS.CHECKED_IN_RESERVATION,
    label: `${ACTIVITY_ACTION_LABELS[ADMIN_LOG_ACTIONS.CHECKED_IN_RESERVATION]} (${ADMIN_LOG_ACTIONS.CHECKED_IN_RESERVATION})`,
  },
  {
    value: ADMIN_LOG_ACTIONS.CHECKED_OUT_RESERVATION,
    label: `${ACTIVITY_ACTION_LABELS[ADMIN_LOG_ACTIONS.CHECKED_OUT_RESERVATION]} (${ADMIN_LOG_ACTIONS.CHECKED_OUT_RESERVATION})`,
  },
  {
    value: ADMIN_LOG_ACTIONS.SYSTEM_MARKED_NO_SHOW,
    label: `${ACTIVITY_ACTION_LABELS[ADMIN_LOG_ACTIONS.SYSTEM_MARKED_NO_SHOW]} (${ADMIN_LOG_ACTIONS.SYSTEM_MARKED_NO_SHOW})`,
  },
  {
    value: ADMIN_LOG_ACTIONS.SYSTEM_ASSIGNED_RESERVATION_LOCKERS,
    label: `${ACTIVITY_ACTION_LABELS[ADMIN_LOG_ACTIONS.SYSTEM_ASSIGNED_RESERVATION_LOCKERS]} (${ADMIN_LOG_ACTIONS.SYSTEM_ASSIGNED_RESERVATION_LOCKERS})`,
  },
  {
    value: ADMIN_LOG_ACTIONS.SYSTEM_RELEASED_RESERVATION_LOCKERS,
    label: `${ACTIVITY_ACTION_LABELS[ADMIN_LOG_ACTIONS.SYSTEM_RELEASED_RESERVATION_LOCKERS]} (${ADMIN_LOG_ACTIONS.SYSTEM_RELEASED_RESERVATION_LOCKERS})`,
  },
  {
    value: ADMIN_LOG_ACTIONS.STARTED_LOCKER_MAINTENANCE,
    label: `${ACTIVITY_ACTION_LABELS[ADMIN_LOG_ACTIONS.STARTED_LOCKER_MAINTENANCE]} (${ADMIN_LOG_ACTIONS.STARTED_LOCKER_MAINTENANCE})`,
  },
  {
    value: ADMIN_LOG_ACTIONS.COMPLETED_LOCKER_MAINTENANCE,
    label: `${ACTIVITY_ACTION_LABELS[ADMIN_LOG_ACTIONS.COMPLETED_LOCKER_MAINTENANCE]} (${ADMIN_LOG_ACTIONS.COMPLETED_LOCKER_MAINTENANCE})`,
  },
  {
    value: ADMIN_LOG_ACTIONS.MARKED_LOCKER_OUT_OF_SERVICE,
    label: `${ACTIVITY_ACTION_LABELS[ADMIN_LOG_ACTIONS.MARKED_LOCKER_OUT_OF_SERVICE]} (${ADMIN_LOG_ACTIONS.MARKED_LOCKER_OUT_OF_SERVICE})`,
  },
  {
    value: ADMIN_LOG_ACTIONS.REACTIVATED_LOCKER,
    label: `${ACTIVITY_ACTION_LABELS[ADMIN_LOG_ACTIONS.REACTIVATED_LOCKER]} (${ADMIN_LOG_ACTIONS.REACTIVATED_LOCKER})`,
  },
  {
    value: ADMIN_LOG_ACTIONS.SYSTEM_REASSIGNED_RESERVATION_LOCKER,
    label: `${ACTIVITY_ACTION_LABELS[ADMIN_LOG_ACTIONS.SYSTEM_REASSIGNED_RESERVATION_LOCKER]} (${ADMIN_LOG_ACTIONS.SYSTEM_REASSIGNED_RESERVATION_LOCKER})`,
  },
  {
    value: ADMIN_LOG_ACTIONS.SYSTEM_DETECTED_LOCKER_CAPACITY_SHORTAGE,
    label: `${ACTIVITY_ACTION_LABELS[ADMIN_LOG_ACTIONS.SYSTEM_DETECTED_LOCKER_CAPACITY_SHORTAGE]} (${ADMIN_LOG_ACTIONS.SYSTEM_DETECTED_LOCKER_CAPACITY_SHORTAGE})`,
  },
  {
    value: ADMIN_LOG_ACTIONS.SYSTEM_CREATED_RESTRICTION,
    label: `${ACTIVITY_ACTION_LABELS[ADMIN_LOG_ACTIONS.SYSTEM_CREATED_RESTRICTION]} (${ADMIN_LOG_ACTIONS.SYSTEM_CREATED_RESTRICTION})`,
  },
  {
    value: ADMIN_LOG_ACTIONS.CREATED_USER_SANCTION,
    label: `${ACTIVITY_ACTION_LABELS[ADMIN_LOG_ACTIONS.CREATED_USER_SANCTION]} (${ADMIN_LOG_ACTIONS.CREATED_USER_SANCTION})`,
  },
  {
    value: ADMIN_LOG_ACTIONS.REVOKED_USER_SANCTION,
    label: `${ACTIVITY_ACTION_LABELS[ADMIN_LOG_ACTIONS.REVOKED_USER_SANCTION]} (${ADMIN_LOG_ACTIONS.REVOKED_USER_SANCTION})`,
  },
  {
    value: ADMIN_LOG_ACTIONS.USER_JOINED_WAITLIST,
    label: `${ACTIVITY_ACTION_LABELS[ADMIN_LOG_ACTIONS.USER_JOINED_WAITLIST]} (${ADMIN_LOG_ACTIONS.USER_JOINED_WAITLIST})`,
  },
  {
    value: ADMIN_LOG_ACTIONS.USER_CANCELLED_WAITLIST,
    label: `${ACTIVITY_ACTION_LABELS[ADMIN_LOG_ACTIONS.USER_CANCELLED_WAITLIST]} (${ADMIN_LOG_ACTIONS.USER_CANCELLED_WAITLIST})`,
  },
  {
    value: ADMIN_LOG_ACTIONS.SYSTEM_NOTIFIED_WAITLIST_USER,
    label: `${ACTIVITY_ACTION_LABELS[ADMIN_LOG_ACTIONS.SYSTEM_NOTIFIED_WAITLIST_USER]} (${ADMIN_LOG_ACTIONS.SYSTEM_NOTIFIED_WAITLIST_USER})`,
  },
  {
    value: ADMIN_LOG_ACTIONS.USER_CONVERTED_WAITLIST_TO_RESERVATION,
    label: `${ACTIVITY_ACTION_LABELS[ADMIN_LOG_ACTIONS.USER_CONVERTED_WAITLIST_TO_RESERVATION]} (${ADMIN_LOG_ACTIONS.USER_CONVERTED_WAITLIST_TO_RESERVATION})`,
  },
  {
    value: ADMIN_LOG_ACTIONS.SYSTEM_EXPIRED_WAITLIST_ENTRY,
    label: `${ACTIVITY_ACTION_LABELS[ADMIN_LOG_ACTIONS.SYSTEM_EXPIRED_WAITLIST_ENTRY]} (${ADMIN_LOG_ACTIONS.SYSTEM_EXPIRED_WAITLIST_ENTRY})`,
  },
  {
    value: ADMIN_LOG_ACTIONS.CREATED_CUBICLE,
    label: `${ACTIVITY_ACTION_LABELS[ADMIN_LOG_ACTIONS.CREATED_CUBICLE]} (${ADMIN_LOG_ACTIONS.CREATED_CUBICLE})`,
  },
  {
    value: ADMIN_LOG_ACTIONS.UPDATED_CUBICLE,
    label: `${ACTIVITY_ACTION_LABELS[ADMIN_LOG_ACTIONS.UPDATED_CUBICLE]} (${ADMIN_LOG_ACTIONS.UPDATED_CUBICLE})`,
  },
  {
    value: ADMIN_LOG_ACTIONS.CHANGED_CUBICLE_STATUS,
    label: `${ACTIVITY_ACTION_LABELS[ADMIN_LOG_ACTIONS.CHANGED_CUBICLE_STATUS]} (${ADMIN_LOG_ACTIONS.CHANGED_CUBICLE_STATUS})`,
  },
  {
    value: ADMIN_LOG_ACTIONS.DISABLED_CUBICLE,
    label: `${ACTIVITY_ACTION_LABELS[ADMIN_LOG_ACTIONS.DISABLED_CUBICLE]} (${ADMIN_LOG_ACTIONS.DISABLED_CUBICLE})`,
  },
  {
    value: ADMIN_LOG_ACTIONS.DELETED_CUBICLE,
    label: `${ACTIVITY_ACTION_LABELS[ADMIN_LOG_ACTIONS.DELETED_CUBICLE]} (${ADMIN_LOG_ACTIONS.DELETED_CUBICLE})`,
  },
  {
    value: ADMIN_LOG_ACTIONS.CREATED_CUBICLE_MAINTENANCE,
    label: `${ACTIVITY_ACTION_LABELS[ADMIN_LOG_ACTIONS.CREATED_CUBICLE_MAINTENANCE]} (${ADMIN_LOG_ACTIONS.CREATED_CUBICLE_MAINTENANCE})`,
  },
  {
    value: ADMIN_LOG_ACTIONS.CANCELLED_CUBICLE_MAINTENANCE,
    label: `${ACTIVITY_ACTION_LABELS[ADMIN_LOG_ACTIONS.CANCELLED_CUBICLE_MAINTENANCE]} (${ADMIN_LOG_ACTIONS.CANCELLED_CUBICLE_MAINTENANCE})`,
  },
  {
    value: ADMIN_LOG_ACTIONS.CREATED_CUBICLE_BLOCK,
    label: `${ACTIVITY_ACTION_LABELS[ADMIN_LOG_ACTIONS.CREATED_CUBICLE_BLOCK]} (${ADMIN_LOG_ACTIONS.CREATED_CUBICLE_BLOCK})`,
  },
  {
    value: ADMIN_LOG_ACTIONS.CANCELLED_CUBICLE_BLOCK,
    label: `${ACTIVITY_ACTION_LABELS[ADMIN_LOG_ACTIONS.CANCELLED_CUBICLE_BLOCK]} (${ADMIN_LOG_ACTIONS.CANCELLED_CUBICLE_BLOCK})`,
  },
  {
    value: ADMIN_LOG_ACTIONS.CREATED_RESOURCE,
    label: `${ACTIVITY_ACTION_LABELS[ADMIN_LOG_ACTIONS.CREATED_RESOURCE]} (${ADMIN_LOG_ACTIONS.CREATED_RESOURCE})`,
  },
  {
    value: ADMIN_LOG_ACTIONS.UPDATED_RESOURCE,
    label: `${ACTIVITY_ACTION_LABELS[ADMIN_LOG_ACTIONS.UPDATED_RESOURCE]} (${ADMIN_LOG_ACTIONS.UPDATED_RESOURCE})`,
  },
  {
    value: ADMIN_LOG_ACTIONS.ASSIGNED_RESOURCE_TO_CUBICLE,
    label: `${ACTIVITY_ACTION_LABELS[ADMIN_LOG_ACTIONS.ASSIGNED_RESOURCE_TO_CUBICLE]} (${ADMIN_LOG_ACTIONS.ASSIGNED_RESOURCE_TO_CUBICLE})`,
  },
  {
    value: ADMIN_LOG_ACTIONS.REMOVED_RESOURCE_FROM_CUBICLE,
    label: `${ACTIVITY_ACTION_LABELS[ADMIN_LOG_ACTIONS.REMOVED_RESOURCE_FROM_CUBICLE]} (${ADMIN_LOG_ACTIONS.REMOVED_RESOURCE_FROM_CUBICLE})`,
  },
  {
    value: ADMIN_LOG_ACTIONS.USER_CREATED_INCIDENT,
    label: `${ACTIVITY_ACTION_LABELS[ADMIN_LOG_ACTIONS.USER_CREATED_INCIDENT]} (${ADMIN_LOG_ACTIONS.USER_CREATED_INCIDENT})`,
  },
  {
    value: ADMIN_LOG_ACTIONS.ASSIGNED_INCIDENT,
    label: `${ACTIVITY_ACTION_LABELS[ADMIN_LOG_ACTIONS.ASSIGNED_INCIDENT]} (${ADMIN_LOG_ACTIONS.ASSIGNED_INCIDENT})`,
  },
  {
    value: ADMIN_LOG_ACTIONS.CHANGED_INCIDENT_PRIORITY,
    label: `${ACTIVITY_ACTION_LABELS[ADMIN_LOG_ACTIONS.CHANGED_INCIDENT_PRIORITY]} (${ADMIN_LOG_ACTIONS.CHANGED_INCIDENT_PRIORITY})`,
  },
  {
    value: ADMIN_LOG_ACTIONS.STARTED_INCIDENT,
    label: `${ACTIVITY_ACTION_LABELS[ADMIN_LOG_ACTIONS.STARTED_INCIDENT]} (${ADMIN_LOG_ACTIONS.STARTED_INCIDENT})`,
  },
  {
    value: ADMIN_LOG_ACTIONS.RESOLVED_INCIDENT,
    label: `${ACTIVITY_ACTION_LABELS[ADMIN_LOG_ACTIONS.RESOLVED_INCIDENT]} (${ADMIN_LOG_ACTIONS.RESOLVED_INCIDENT})`,
  },
  {
    value: ADMIN_LOG_ACTIONS.CLOSED_INCIDENT,
    label: `${ACTIVITY_ACTION_LABELS[ADMIN_LOG_ACTIONS.CLOSED_INCIDENT]} (${ADMIN_LOG_ACTIONS.CLOSED_INCIDENT})`,
  },
  {
    value: ADMIN_LOG_ACTIONS.UPDATED_SYSTEM_SETTING,
    label: `${ACTIVITY_ACTION_LABELS[ADMIN_LOG_ACTIONS.UPDATED_SYSTEM_SETTING]} (${ADMIN_LOG_ACTIONS.UPDATED_SYSTEM_SETTING})`,
  },
  {
    value: ADMIN_LOG_ACTIONS.EXPORTED_REPORT_PDF,
    label: `${ACTIVITY_ACTION_LABELS[ADMIN_LOG_ACTIONS.EXPORTED_REPORT_PDF]} (${ADMIN_LOG_ACTIONS.EXPORTED_REPORT_PDF})`,
  },
  {
    value: ADMIN_LOG_ACTIONS.EXPORTED_REPORT_CSV,
    label: `${ACTIVITY_ACTION_LABELS[ADMIN_LOG_ACTIONS.EXPORTED_REPORT_CSV]} (${ADMIN_LOG_ACTIONS.EXPORTED_REPORT_CSV})`,
  },
];

const ENTITY_OPTIONS = [
  { value: 'all', label: 'Todas las entidades' },
  ...Object.entries(ACTIVITY_ENTITY_LABELS).map(([key, label]) => ({
    value: key,
    label,
  })),
];

const ACTOR_TYPE_OPTIONS = [
  { value: 'all', label: 'Todos los actores' },
  { value: ACTIVITY_ACTOR_TYPES.USER, label: 'Estudiante (USER)' },
  { value: ACTIVITY_ACTOR_TYPES.ADMIN, label: 'Administrador (ADMIN)' },
  { value: ACTIVITY_ACTOR_TYPES.SYSTEM, label: 'Sistema (SYSTEM)' },
];

const DETAIL_FIELD_LABELS = {
  cubiculo_codigo: 'Código de cubículo',
  codigo: 'Código',
  nombre: 'Nombre',
  capacidad: 'Capacidad',
  estado: 'Estado',
  fecha: 'Fecha',
  hora_inicio: 'Hora de inicio',
  hora_fin: 'Hora de fin',
  cantidad_estudiantes: 'Cantidad de estudiantes',
  student_count: 'Cantidad de estudiantes',
  locker_codes: 'Casilleros asignados',
  locker_code: 'Casillero',
  old_locker_code: 'Casillero anterior',
  new_locker_code: 'Casillero nuevo',
  maintenance_type_label: 'Tipo de mantenimiento',
  resolution_notes: 'Resolución',
  required_lockers: 'Casilleros requeridos',
  operational_lockers: 'Casilleros operativos',
  release_reason: 'Motivo de liberación',
  motivo: 'Motivo',
  reason: 'Motivo',
  cancellation_reason_label: 'Motivo de cancelación',
  revocation_reason: 'Motivo de revocación',
  resolution_note: 'Nota de resolución',
  tipo_label: 'Tipo',
  type_label: 'Tipo de sanción',
  source: 'Origen',
  duration_days: 'Duración (días)',
  no_show_count: 'Inasistencias acumuladas',
  threshold: 'Umbral configurado',
  restriction_days: 'Días de restricción',
  claim_window_minutes: 'Ventana de reclamo (min)',
  key: 'Clave de configuración',
  label: 'Regla',
  category: 'Categoría',
  format: 'Formato exportado',
  start_date: 'Fecha inicial',
  end_date: 'Fecha final',
  student_name: 'Estudiante afectado',
  estudiante: 'Estudiante',
  titulo: 'Título',
  prioridad: 'Prioridad',
};

const HIDDEN_PRIMARY_DETAIL_KEYS = new Set([
  'description',
  'old_value',
  'new_value',
  'old_status',
  'new_status',
  'old_prioridad',
  'new_prioridad',
  'old_activo',
  'new_activo',
]);

function formatDetailVal(val) {
  if (val === null || val === undefined || val === '') return '—';
  if (typeof val === 'boolean') return val ? 'Sí' : 'No';
  if (typeof val === 'object') return JSON.stringify(val);
  return String(val);
}

export default function AdminLogsPage() {
  const [logs, setLogs] = useState([]);
  const [summary, setSummary] = useState({
    total: 0,
    user_actions: 0,
    admin_actions: 0,
    system_actions: 0,
  });
  const [pagination, setPagination] = useState({
    limit: 50,
    offset: 0,
    returned: 0,
    has_more: false,
  });
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState(null);

  // Filtros HU043.10 y paginación HU043.11
  const [selectedAction, setSelectedAction] = useState('all');
  const [selectedEntity, setSelectedEntity] = useState('all');
  const [selectedActorType, setSelectedActorType] = useState('all');
  const [startDate, setStartDate] = useState('');
  const [endDate, setEndDate] = useState('');
  const [searchTerm, setSearchTerm] = useState('');
  const [limit, setLimit] = useState(50);
  const [offset, setOffset] = useState(0);

  // Modal de detalle de evento (HU043.18)
  const [selectedLog, setSelectedLog] = useState(null);
  const [showTechnicalJson, setShowTechnicalJson] = useState(false);

  const loadLogs = useCallback(async () => {
    setLoading(true);
    setError(null);
    const res = await getAdminAuditLogs({
      action: selectedAction !== 'all' ? selectedAction : null,
      entity: selectedEntity !== 'all' ? selectedEntity : null,
      actorType: selectedActorType !== 'all' ? selectedActorType : null,
      startDate: startDate || null,
      endDate: endDate || null,
      search: searchTerm.trim() || null,
      limit,
      offset,
    });

    if (res.success) {
      setLogs(res.logs || res.data || []);
      setSummary(
        res.summary || {
          total: 0,
          user_actions: 0,
          admin_actions: 0,
          system_actions: 0,
        }
      );
      setPagination(
        res.pagination || {
          limit,
          offset,
          returned: (res.logs || res.data || []).length,
          has_more: false,
        }
      );
    } else {
      setError(res.error || 'No fue posible consultar el registro de actividad.');
      setLogs([]);
    }
    setLoading(false);
  }, [selectedAction, selectedEntity, selectedActorType, startDate, endDate, searchTerm, limit, offset]);

  useEffect(() => {
    loadLogs();
  }, [loadLogs]);

  const handleClearFilters = () => {
    setSelectedAction('all');
    setSelectedEntity('all');
    setSelectedActorType('all');
    setStartDate('');
    setEndDate('');
    setSearchTerm('');
    setOffset(0);
  };

  const hasActiveFilters =
    selectedAction !== 'all' ||
    selectedEntity !== 'all' ||
    selectedActorType !== 'all' ||
    Boolean(startDate) ||
    Boolean(endDate) ||
    Boolean(searchTerm.trim());

  const getActionBadgeStyle = (action) => {
    if (
      action?.includes('CREATED') ||
      action?.includes('CONFIRMED') ||
      action?.includes('CHECKED_IN') ||
      action?.includes('RESOLVED')
    ) {
      return 'bg-[#16A34A]/10 text-[#16A34A] border-[#16A34A]/25';
    }
    if (action?.includes('CHECKED_OUT') || action?.includes('CONVERTED') || action?.includes('CLOSED')) {
      return 'bg-[#2563EB]/10 text-[#2563EB] border-[#2563EB]/25';
    }
    if (
      action?.includes('DELETED') ||
      action?.includes('CANCELLED') ||
      action?.includes('DISABLED') ||
      action?.includes('NO_SHOW') ||
      action?.includes('RESTRICTION') ||
      action?.includes('SANCTION') ||
      action?.includes('EXPIRED')
    ) {
      return 'bg-[#DC2626]/10 text-[#DC2626] border-[#DC2626]/25';
    }
    if (
      action?.includes('STATUS') ||
      action?.includes('UPDATED') ||
      action?.includes('PRIORITY') ||
      action?.includes('ASSIGNED') ||
      action?.includes('STARTED')
    ) {
      return 'bg-[#D97706]/10 text-[#D97706] border-[#D97706]/25';
    }
    return 'bg-[#1C22CF]/10 text-[#1C22CF] border-[#1C22CF]/20';
  };

  const renderActorBadge = (actorType) => {
    if (actorType === ACTIVITY_ACTOR_TYPES.SYSTEM) {
      return (
        <span className="inline-flex items-center gap-1 px-2 py-0.5 rounded-full text-[10px] font-bold bg-[#EEF1F8] text-[#070B75] border border-[#D9DEEA]">
          <Cpu className="w-3 h-3 text-[#2563EB]" />
          <span>SISTEMA</span>
        </span>
      );
    }
    if (actorType === ACTIVITY_ACTOR_TYPES.USER) {
      return (
        <span className="inline-flex items-center gap-1 px-2 py-0.5 rounded-full text-[10px] font-bold bg-[#2563EB]/10 text-[#2563EB] border border-[#2563EB]/25">
          <User className="w-3 h-3" />
          <span>Estudiante</span>
        </span>
      );
    }
    return (
      <span className="inline-flex items-center gap-1 px-2 py-0.5 rounded-full text-[10px] font-bold bg-[#1C22CF]/10 text-[#1C22CF] border border-[#1C22CF]/20">
        <Shield className="w-3 h-3" />
        <span>Admin</span>
      </span>
    );
  };

  const rangeStart = summary.total === 0 ? 0 : pagination.offset + 1;
  const rangeEnd = Math.min(summary.total, pagination.offset + logs.length);

  return (
    <div className="space-y-6 animate-fadeIn">
      {/* Encabezado */}
      <div className="bg-[#FFFFFF] rounded-2xl border border-[#E2E6F0] p-6 flex flex-col sm:flex-row sm:items-center justify-between gap-4 shadow-sm">
        <div>
          <h1 className="text-xl sm:text-2xl font-bold text-[#070B75] tracking-tight flex items-center gap-2.5">
            <ScrollText className="w-6 h-6 text-[#1C22CF]" />
            <span>Registro de Auditoría y Trazabilidad (HU043)</span>
          </h1>
          <p className="text-[#6B7280] text-xs sm:text-sm mt-1">
            Historial inmutable y trazable de acciones de estudiantes, administradores y procesos del sistema (Zona horaria: America/El_Salvador).
          </p>
        </div>

        <button
          type="button"
          onClick={loadLogs}
          className="inline-flex items-center gap-2 px-3.5 py-2 rounded-lg bg-[#FFFFFF] hover:bg-[#EEF1F8] text-[#070B75] text-xs font-semibold border border-[#D9DEEA] transition-colors self-start sm:self-auto"
        >
          <RefreshCw className="w-3.5 h-3.5 text-[#1C22CF]" />
          <span>Actualizar</span>
        </button>
      </div>

      {/* KPIs Resumen del conjunto filtrado (HU043.12, HU043.23) */}
      <div className="grid grid-cols-2 sm:grid-cols-4 gap-4">
        <div className="bg-[#FFFFFF] rounded-xl border border-[#E2E6F0] p-4 shadow-2xs">
          <span className="text-[11px] font-bold text-[#6B7280] uppercase">Total de eventos</span>
          <p data-testid="audit-kpi-total" className="text-2xl font-extrabold text-[#070B75] mt-1">
            {summary.total}
          </p>
        </div>
        <div className="bg-[#FFFFFF] rounded-xl border border-[#2563EB]/25 p-4 shadow-2xs">
          <span className="text-[11px] font-bold text-[#2563EB] uppercase">Acciones de usuarios</span>
          <p data-testid="audit-kpi-user" className="text-2xl font-extrabold text-[#2563EB] mt-1">
            {summary.user_actions}
          </p>
        </div>
        <div className="bg-[#FFFFFF] rounded-xl border border-[#1C22CF]/25 p-4 shadow-2xs">
          <span className="text-[11px] font-bold text-[#1C22CF] uppercase">Acciones administrativas</span>
          <p data-testid="audit-kpi-admin" className="text-2xl font-extrabold text-[#1C22CF] mt-1">
            {summary.admin_actions}
          </p>
        </div>
        <div className="bg-[#FFFFFF] rounded-xl border border-[#E2E6F0] p-4 shadow-2xs">
          <span className="text-[11px] font-bold text-[#6B7280] uppercase">Eventos del sistema</span>
          <p data-testid="audit-kpi-system" className="text-2xl font-extrabold text-[#070B75] mt-1">
            {summary.system_actions}
          </p>
        </div>
      </div>

      {/* Barra de Filtros y Búsqueda (HU043.10) */}
      <div className="bg-[#FFFFFF] rounded-xl border border-[#E2E6F0] p-4 space-y-3 shadow-2xs">
        <div className="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-3 gap-3 text-xs">
          {/* Búsqueda libre */}
          <div>
            <label
              htmlFor="audit-search-input"
              className="block text-[11px] font-semibold text-[#070B75] uppercase tracking-wider mb-1"
            >
              Búsqueda libre
            </label>
            <div className="relative">
              <Search className="w-4 h-4 absolute left-3 top-2.5 text-[#6B7280] pointer-events-none" />
              <input
                id="audit-search-input"
                name="searchTerm"
                type="text"
                data-testid="audit-search-input"
                placeholder="Correo, nombre, acción, entidad, ID o descripción..."
                value={searchTerm}
                onChange={(e) => {
                  setSearchTerm(e.target.value);
                  setOffset(0);
                }}
                className="w-full pl-9 pr-3 py-2 bg-[#FFFFFF] border border-[#D9DEEA] rounded-lg text-[#1F2937] placeholder-[#6B7280] focus:outline-none focus:ring-2 focus:ring-[#1C22CF]/30 focus:border-[#1C22CF]"
              />
            </div>
          </div>

          {/* Filtro por tipo de acción */}
          <div>
            <label
              htmlFor="audit-filter-action"
              className="block text-[11px] font-semibold text-[#070B75] uppercase tracking-wider mb-1"
            >
              Acción
            </label>
            <select
              id="audit-filter-action"
              name="selectedAction"
              data-testid="audit-filter-action"
              value={selectedAction}
              onChange={(e) => {
                setSelectedAction(e.target.value);
                setOffset(0);
              }}
              aria-label="Filtrar por tipo de acción"
              className="cbk-select w-full py-2 pl-3"
            >
              {ACTION_OPTIONS.map((opt) => (
                <option key={opt.value} value={opt.value}>
                  {opt.label}
                </option>
              ))}
            </select>
          </div>

          {/* Filtro por entidad */}
          <div>
            <label
              htmlFor="audit-filter-entity"
              className="block text-[11px] font-semibold text-[#070B75] uppercase tracking-wider mb-1"
            >
              Entidad
            </label>
            <select
              id="audit-filter-entity"
              name="selectedEntity"
              data-testid="audit-filter-entity"
              value={selectedEntity}
              onChange={(e) => {
                setSelectedEntity(e.target.value);
                setOffset(0);
              }}
              aria-label="Filtrar por entidad"
              className="cbk-select w-full py-2 pl-3"
            >
              {ENTITY_OPTIONS.map((opt) => (
                <option key={opt.value} value={opt.value}>
                  {opt.label}
                </option>
              ))}
            </select>
          </div>

          {/* Filtro por tipo de actor */}
          <div>
            <label
              htmlFor="audit-filter-actor-type"
              className="block text-[11px] font-semibold text-[#070B75] uppercase tracking-wider mb-1"
            >
              Actor
            </label>
            <select
              id="audit-filter-actor-type"
              name="selectedActorType"
              data-testid="audit-filter-actor-type"
              value={selectedActorType}
              onChange={(e) => {
                setSelectedActorType(e.target.value);
                setOffset(0);
              }}
              aria-label="Filtrar por tipo de actor"
              className="cbk-select w-full py-2 pl-3"
            >
              {ACTOR_TYPE_OPTIONS.map((opt) => (
                <option key={opt.value} value={opt.value}>
                  {opt.label}
                </option>
              ))}
            </select>
          </div>

          {/* Fecha desde */}
          <div>
            <label
              htmlFor="audit-filter-start-date"
              className="block text-[11px] font-semibold text-[#070B75] uppercase tracking-wider mb-1"
            >
              Fecha desde
            </label>
            <input
              id="audit-filter-start-date"
              name="startDate"
              type="date"
              data-testid="audit-filter-start-date"
              value={startDate}
              onChange={(e) => {
                setStartDate(e.target.value);
                setOffset(0);
              }}
              aria-label="Filtrar por fecha"
              title="Fecha desde"
              className="w-full py-2 px-3 bg-[#FFFFFF] border border-[#D9DEEA] rounded-lg text-[#1F2937] focus:outline-none focus:ring-2 focus:ring-[#1C22CF]/30 focus:border-[#1C22CF]"
            />
          </div>

          {/* Fecha hasta */}
          <div>
            <label
              htmlFor="audit-filter-end-date"
              className="block text-[11px] font-semibold text-[#070B75] uppercase tracking-wider mb-1"
            >
              Fecha hasta
            </label>
            <input
              id="audit-filter-end-date"
              name="endDate"
              type="date"
              data-testid="audit-filter-end-date"
              value={endDate}
              onChange={(e) => {
                setEndDate(e.target.value);
                setOffset(0);
              }}
              aria-label="Fecha hasta"
              title="Fecha hasta"
              className="w-full py-2 px-3 bg-[#FFFFFF] border border-[#D9DEEA] rounded-lg text-[#1F2937] focus:outline-none focus:ring-2 focus:ring-[#1C22CF]/30 focus:border-[#1C22CF]"
            />
          </div>
        </div>

        <div className="flex flex-wrap items-center justify-between gap-2 pt-2 border-t border-[#E2E6F0] text-[11px] text-[#6B7280]">
          <span>
            {summary.total > 0
              ? `Mostrando ${rangeStart} - ${rangeEnd} de ${summary.total} registros`
              : 'Mostrando 0 registros'}
          </span>

          <div className="flex items-center gap-3">
            <label htmlFor="audit-page-size-select" className="inline-flex items-center gap-1.5">
              <span>Por página:</span>
              <select
                id="audit-page-size-select"
                name="limit"
                data-testid="audit-page-size-select"
                value={limit}
                onChange={(e) => {
                  setLimit(Number(e.target.value));
                  setOffset(0);
                }}
                className="cbk-select pl-2.5 py-1 text-xs"
              >
                <option value={10}>10</option>
                <option value={25}>25</option>
                <option value={50}>50</option>
                <option value={100}>100</option>
              </select>
            </label>

            {hasActiveFilters && (
              <button
                type="button"
                data-testid="audit-clear-filters-btn"
                onClick={handleClearFilters}
                className="text-[#1C22CF] hover:text-[#161BB0] font-semibold"
              >
                Limpiar filtros
              </button>
            )}
          </div>
        </div>
      </div>

      {loading && (
        <div className="text-center py-12 text-[#6B7280]">
          <Loader2 className="w-8 h-8 animate-spin mx-auto text-[#1C22CF] mb-2" />
          <p className="text-xs">Consultando eventos de auditoría...</p>
        </div>
      )}

      {!loading && error && (
        <div
          data-testid="audit-error-banner"
          className="bg-[#DC2626]/10 border border-[#DC2626]/25 p-6 rounded-xl text-center text-[#DC2626] text-xs font-semibold"
        >
          <p>{error}</p>
        </div>
      )}

      {!loading && !error && (
        <div className="bg-[#FFFFFF] rounded-2xl border border-[#E2E6F0] overflow-hidden shadow-sm">
          {logs.length === 0 ? (
            <div data-testid="audit-empty-state" className="p-12 text-center text-[#6B7280]">
              <Database className="w-8 h-8 mx-auto text-[#1C22CF]/40 mb-2" />
              <p className="text-sm font-semibold text-[#070B75]">Sin eventos de auditoría registrados</p>
              <p className="text-xs text-[#6B7280] mt-1">
                Las acciones generadas en el sistema se registrarán aquí automáticamente.
              </p>
            </div>
          ) : (
            <>
              <div className="overflow-x-auto">
                <table className="w-full text-left text-xs text-[#1F2937]">
                  <thead className="bg-[#F3F5FA] border-b border-[#E2E6F0] text-[11px] font-bold text-[#070B75] uppercase tracking-wider">
                    <tr>
                      <th className="py-3.5 px-4">Fecha y Hora</th>
                      <th className="py-3.5 px-4">Actor</th>
                      <th className="py-3.5 px-4">Acción</th>
                      <th className="py-3.5 px-4">Entidad</th>
                      <th className="py-3.5 px-4">Descripción</th>
                      <th className="py-3.5 px-4 text-right">Detalle</th>
                    </tr>
                  </thead>
                  <tbody className="divide-y divide-[#E2E6F0]">
                    {logs.map((log) => (
                      <tr
                        key={log.id}
                        data-testid={`audit-log-row-${log.id}`}
                        className="hover:bg-[#F7F8FC] transition-colors"
                      >
                        <td className="py-3.5 px-4 text-[#6B7280] whitespace-nowrap font-mono text-[11px]">
                          {formatLogDateTimeElSalvador(log.created_at)}
                        </td>

                        <td className="py-3.5 px-4 text-[#1F2937]">
                          <div className="flex flex-col gap-1">
                            <div className="flex items-center gap-1.5 font-semibold text-[#1F2937]">
                              <span>{log.actor_name || log.admin_name || 'Administrador'}</span>
                              {renderActorBadge(log.actor_type)}
                            </div>
                            {log.actor_email && log.actor_email !== 'SISTEMA' && log.actor_email !== log.actor_name && (
                              <span className="text-[11px] text-[#6B7280] font-mono">{log.actor_email}</span>
                            )}
                          </div>
                        </td>

                        <td className="py-3.5 px-4">
                          <div className="font-semibold text-[#070B75]">
                            {log.action_label || formatActivityActionLabel(log.action)}
                          </div>
                          <span
                            className={`inline-block mt-1 px-2 py-0.5 rounded border font-mono text-[10px] ${getActionBadgeStyle(
                              log.action
                            )}`}
                          >
                            {log.action}
                          </span>
                        </td>

                        <td className="py-3.5 px-4 text-[#1F2937]">
                          <div className="font-semibold text-[#1F2937]">
                            {log.entity_label || formatActivityEntityLabel(log.entity)}
                          </div>
                          <div className="text-[10px] text-[#6B7280] font-mono">
                            {log.entity}
                            {log.entity_id ? ` • ID: #${String(log.entity_id).slice(0, 8)}` : ''}
                          </div>
                        </td>

                        <td className="py-3.5 px-4 text-xs text-[#1F2937] max-w-md">
                          {log.description}
                        </td>

                        <td className="py-3.5 px-4 text-right whitespace-nowrap">
                          <button
                            type="button"
                            data-testid={`btn-view-audit-log-${log.id}`}
                            onClick={() => {
                              setSelectedLog(log);
                              setShowTechnicalJson(false);
                            }}
                            className="inline-flex items-center gap-1.5 px-2.5 py-1.5 rounded-lg bg-[#FFFFFF] hover:bg-[#EEF1F8] text-[#070B75] border border-[#D9DEEA] text-xs font-semibold transition-colors"
                          >
                            <Eye className="w-3.5 h-3.5 text-[#1C22CF]" />
                            <span>Ver detalle</span>
                          </button>
                        </td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              </div>

              {/* Controles de paginación (HU043.11) */}
              <div className="px-4 py-3 bg-[#F3F5FA] border-t border-[#E2E6F0] flex items-center justify-between text-xs text-[#6B7280]">
                <span className="font-medium text-[#070B75]">
                  Página {Math.floor(pagination.offset / pagination.limit) + 1} de{' '}
                  {Math.max(1, Math.ceil(summary.total / pagination.limit))}
                </span>

                <div className="flex items-center gap-2">
                  <button
                    type="button"
                    data-testid="audit-prev-page-btn"
                    disabled={pagination.offset <= 0}
                    onClick={() => setOffset(Math.max(0, pagination.offset - pagination.limit))}
                    className="inline-flex items-center gap-1 px-3 py-1.5 rounded-lg bg-[#FFFFFF] hover:bg-[#EEF1F8] text-[#070B75] font-semibold border border-[#D9DEEA] disabled:opacity-40"
                  >
                    <ChevronLeft className="w-3.5 h-3.5" />
                    <span>Anterior</span>
                  </button>

                  <button
                    type="button"
                    data-testid="audit-next-page-btn"
                    disabled={!pagination.has_more}
                    onClick={() => setOffset(pagination.offset + pagination.limit)}
                    className="inline-flex items-center gap-1 px-3 py-1.5 rounded-lg bg-[#FFFFFF] hover:bg-[#EEF1F8] text-[#070B75] font-semibold border border-[#D9DEEA] disabled:opacity-40"
                  >
                    <span>Siguiente</span>
                    <ChevronRight className="w-3.5 h-3.5" />
                  </button>
                </div>
              </div>
            </>
          )}
        </div>
      )}

      {/* Modal de Detalle del Evento de Auditoría (HU043.18) */}
      {selectedLog && (
        <div
          data-testid="audit-log-detail-modal"
          className="fixed inset-0 z-50 bg-[#070B75]/35 backdrop-blur-xs flex items-center justify-center p-4"
        >
          <div className="bg-[#FFFFFF] border border-[#E2E6F0] rounded-2xl max-w-2xl w-full p-6 space-y-4 shadow-xl text-xs max-h-[90vh] overflow-y-auto">
            <div className="flex items-center justify-between border-b border-[#E2E6F0] pb-3">
              <div>
                <h3 className="text-base font-bold text-[#070B75] flex items-center gap-2">
                  <ScrollText className="w-5 h-5 text-[#1C22CF]" />
                  <span>{selectedLog.action_label || formatActivityActionLabel(selectedLog.action)}</span>
                </h3>
                <span className="font-mono text-[11px] text-[#6B7280]">{selectedLog.action}</span>
              </div>

              <button
                type="button"
                data-testid="close-audit-detail-modal-btn"
                onClick={() => setSelectedLog(null)}
                className="p-1.5 rounded-lg bg-[#EEF1F8] text-[#6B7280] hover:text-[#070B75]"
              >
                <X className="w-4 h-4" />
              </button>
            </div>

            {/* Resumen de Identidad, Entidad y Fecha */}
            <div className="grid grid-cols-1 sm:grid-cols-2 gap-3 bg-[#F7F8FC] p-4 rounded-xl border border-[#E2E6F0] text-[#1F2937]">
              <div>
                <span className="text-[#6B7280] block text-[11px]">Actor:</span>
                <div className="flex items-center gap-2 mt-0.5">
                  <strong className="text-[#070B75]">{selectedLog.actor_name}</strong>
                  {renderActorBadge(selectedLog.actor_type)}
                </div>
                {selectedLog.actor_email && selectedLog.actor_email !== 'SISTEMA' && (
                  <span className="text-[11px] text-[#6B7280] font-mono block mt-0.5">
                    {selectedLog.actor_email}
                  </span>
                )}
              </div>

              <div>
                <span className="text-[#6B7280] block text-[11px]">Fecha y hora (El Salvador):</span>
                <strong className="text-[#1F2937] font-mono block mt-0.5">
                  {formatLogDateTimeElSalvador(selectedLog.created_at)}
                </strong>
              </div>

              <div>
                <span className="text-[#6B7280] block text-[11px]">Entidad afectada:</span>
                <strong className="text-[#1F2937] block mt-0.5">
                  {selectedLog.entity_label || formatActivityEntityLabel(selectedLog.entity)} ({selectedLog.entity})
                </strong>
              </div>

              <div>
                <span className="text-[#6B7280] block text-[11px]">ID de entidad:</span>
                <strong className="text-[#1F2937] font-mono block mt-0.5 break-all">
                  {selectedLog.entity_id || 'N/A'}
                </strong>
              </div>
            </div>

            {/* Descripción Humana */}
            <div className="bg-[#F7F8FC] p-4 rounded-xl border border-[#E2E6F0]">
              <span className="text-[#070B75] font-semibold block text-[11px] mb-1">
                Descripción del evento:
              </span>
              <p className="text-[#1F2937] text-xs leading-relaxed">{selectedLog.description}</p>
            </div>

            {/* Cambios Aplicados (old_value -> new_value) (HU043.8, HU043.18) */}
            {selectedLog.changes?.hasChanges && (
              <div
                data-testid="audit-detail-changes-section"
                className="bg-[#F7F8FC] p-4 rounded-xl border border-[#1C22CF]/25 space-y-2"
              >
                <span className="text-[#1C22CF] font-bold block text-[11px] uppercase tracking-wider">
                  Cambios aplicados (Valor anterior → Valor nuevo)
                </span>
                <div className="divide-y divide-[#E2E6F0]">
                  {selectedLog.changes.items.map((item) => (
                    <div
                      key={item.field}
                      className="py-2 flex flex-col sm:flex-row sm:items-center justify-between gap-2"
                    >
                      <span className="font-semibold text-[#1F2937]">
                        {DETAIL_FIELD_LABELS[item.field] || item.field}
                      </span>
                      <div className="flex items-center gap-2 font-mono text-[11px]">
                        <span className="px-2 py-0.5 rounded bg-[#DC2626]/10 text-[#DC2626] border border-[#DC2626]/25">
                          {formatDetailVal(item.oldValue)}
                        </span>
                        <ArrowRight className="w-3.5 h-3.5 text-[#6B7280]" />
                        <span className="px-2 py-0.5 rounded bg-[#16A34A]/10 text-[#16A34A] border border-[#16A34A]/25">
                          {formatDetailVal(item.newValue)}
                        </span>
                      </div>
                    </div>
                  ))}
                </div>
              </div>
            )}

            {/* Detalles Relevantes Legibles */}
            {selectedLog.details &&
              Object.keys(selectedLog.details).filter((k) => !HIDDEN_PRIMARY_DETAIL_KEYS.has(k)).length > 0 && (
                <div className="bg-[#F7F8FC] p-4 rounded-xl border border-[#E2E6F0] space-y-2">
                  <span className="text-[#070B75] font-semibold block text-[11px]">
                    Contexto adicional del evento:
                  </span>
                  <div className="grid grid-cols-1 sm:grid-cols-2 gap-2">
                    {Object.entries(selectedLog.details)
                      .filter(([key]) => !HIDDEN_PRIMARY_DETAIL_KEYS.has(key))
                      .map(([key, val]) => (
                        <div key={key} className="bg-[#FFFFFF] p-2.5 rounded-lg border border-[#E2E6F0]">
                          <span className="text-[10px] text-[#6B7280] block">
                            {DETAIL_FIELD_LABELS[key] || key}
                          </span>
                          <span className="text-[#1F2937] font-mono text-[11px] break-all">
                            {formatDetailVal(val)}
                          </span>
                        </div>
                      ))}
                  </div>
                </div>
              )}

            {/* Sección Técnica Secundaria */}
            <div className="pt-2 border-t border-[#E2E6F0]">
              <button
                type="button"
                data-testid="toggle-technical-json-btn"
                onClick={() => setShowTechnicalJson((prev) => !prev)}
                className="inline-flex items-center gap-1.5 text-[11px] text-[#1C22CF] hover:text-[#161BB0] font-semibold"
              >
                <Code className="w-3.5 h-3.5" />
                <span>{showTechnicalJson ? 'Ocultar metadatos técnicos' : 'Ver metadatos técnicos (JSON)'}</span>
              </button>

              {showTechnicalJson && (
                <pre
                  data-testid="audit-technical-json-block"
                  className="mt-2 p-3 rounded-lg bg-[#EEF1F8] border border-[#D9DEEA] text-[11px] text-[#1F2937] font-mono overflow-x-auto"
                >
                  {JSON.stringify(selectedLog.details || {}, null, 2)}
                </pre>
              )}
            </div>
          </div>
        </div>
      )}
    </div>
  );
}
