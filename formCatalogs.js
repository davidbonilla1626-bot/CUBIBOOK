import {
  INCIDENT_TYPES,
  INCIDENT_PRIORITIES,
  INCIDENT_STATUSES,
  VALID_INCIDENT_TRANSITIONS,
} from '../services/incidentsService';
import {
  STUDENT_CANCELLATION_REASONS,
  ADMIN_CANCELLATION_REASONS,
} from '../services/cancellationService';
import {
  SANCTION_TYPES,
  MANUAL_SANCTION_TYPES,
} from '../services/sanctionsService';
import { LOCKER_STATUSES } from '../services/lockersService';
import {
  LOCKER_MAINTENANCE_TYPES,
  LOCKER_MAINTENANCE_TYPE_OPTIONS,
} from '../services/lockerMaintenanceService';

/**
 * Catálogos visuales centralizados para formularios y filtros de CubiBook.
 * - Preserva 100% los códigos internos enviados a Supabase / RPCs / servicios.
 * - Evita duplicar listas cerradas o traducir valores de forma inconsistente entre vistas.
 */

export const SELECT_PLACEHOLDER_LABEL = 'Seleccione una opción';

/**
 * Genera dinámicamente las opciones de cantidad de estudiantes según `cubiculo.capacidad`:
 *   1 <= cantidad_estudiantes <= capacidad
 */
export function buildStudentCountOptions(capacidad) {
  const parsed = Number.parseInt(capacidad, 10);
  const safeMax = Number.isFinite(parsed) && parsed >= 1 ? parsed : 6;
  return Array.from({ length: safeMax }, (_, idx) => {
    const count = idx + 1;
    return {
      value: String(count),
      count,
      label: count === 1 ? '1 estudiante' : `${count} estudiantes`,
    };
  });
}

// HU039: Tipos, prioridades y transiciones válidas de estado de incidencia
export const INCIDENT_TYPE_UI_OPTIONS = INCIDENT_TYPES;
export const INCIDENT_PRIORITY_UI_OPTIONS = INCIDENT_PRIORITIES;
export const INCIDENT_STATUS_UI_OPTIONS = INCIDENT_STATUSES;

/**
 * Devuelve las opciones del selector administrativo de estado de incidencia (HU039),
 * habilitando ÚNICAMENTE el estado actual y las transiciones válidas permitidas por backend:
 *   open -> in_progress | resolved
 *   in_progress -> resolved
 *   resolved -> closed
 *   closed -> []
 */
export function getIncidentStatusSelectOptions(currentStatus) {
  const cleanCurrent = String(currentStatus || 'open').toLowerCase().trim();
  const validNext = new Set(VALID_INCIDENT_TRANSITIONS[cleanCurrent] || []);

  return INCIDENT_STATUSES.map((opt) => ({
    ...opt,
    isCurrent: opt.value === cleanCurrent,
    disabled: opt.value !== cleanCurrent && !validNext.has(opt.value),
  }));
}

// HU037: Motivos de cancelación (preservando códigos exactos del servicio)
const STUDENT_CANCELLATION_DISPLAY_MAP = {
  change_of_plans: 'Cambio de planes',
  schedule_conflict: 'Conflicto de horario',
  no_longer_needed: 'Ya no necesito la reserva',
  personal_reason: 'Motivo personal',
  other: 'Otro',
};

const ADMIN_CANCELLATION_DISPLAY_MAP = {
  policy_violation: 'Incumplimiento de políticas',
  operational_reason: 'Motivo operativo',
  administrative_decision: 'Decisión administrativa',
  unconfirmed_timeout: 'Reserva no confirmada',
  other: 'Otro',
};

export const STUDENT_CANCELLATION_UI_OPTIONS = STUDENT_CANCELLATION_REASONS.map((item) => ({
  value: item.value,
  label: STUDENT_CANCELLATION_DISPLAY_MAP[item.value] || item.label,
}));

export const ADMIN_CANCELLATION_UI_OPTIONS = ADMIN_CANCELLATION_REASONS.map((item) => ({
  value: item.value,
  label: ADMIN_CANCELLATION_DISPLAY_MAP[item.value] || item.label,
}));

// HU042: Tipos de sanciones manuales (excluye estrictamente `no_show`, que es automático)
const MANUAL_SANCTION_DISPLAY_MAP = {
  [SANCTION_TYPES.MISUSE]: 'Uso indebido',
  [SANCTION_TYPES.REPEATED_CANCELLATION]: 'Cancelaciones repetidas',
  [SANCTION_TYPES.POLICY_VIOLATION]: 'Incumplimiento de políticas',
  [SANCTION_TYPES.DAMAGE]: 'Daño',
  [SANCTION_TYPES.ADMINISTRATIVE]: 'Administrativa',
};

export const MANUAL_SANCTION_UI_OPTIONS = MANUAL_SANCTION_TYPES.filter(
  (item) => item.value !== SANCTION_TYPES.NO_SHOW
).map((item) => ({
  value: item.value,
  label: MANUAL_SANCTION_DISPLAY_MAP[item.value] || item.label,
}));

// HU044 / HU045: Filtros y mantenimiento de casilleros
export const LOCKER_MAINTENANCE_UI_OPTIONS = LOCKER_MAINTENANCE_TYPE_OPTIONS;
export { LOCKER_MAINTENANCE_TYPES };

export const LOCKER_STATUS_FILTER_OPTIONS = [
  { value: 'all', label: 'Todos' },
  { value: LOCKER_STATUSES.AVAILABLE, label: 'Disponibles' },
  { value: LOCKER_STATUSES.ASSIGNED, label: 'Asignados' },
  { value: LOCKER_STATUSES.MAINTENANCE, label: 'Mantenimiento' },
  { value: LOCKER_STATUSES.OUT_OF_SERVICE, label: 'Fuera de servicio' },
];

// Filtros de estado de reservas (Estudiante e Historial / Administración)
export const RESERVATION_STATUS_FILTER_OPTIONS = [
  { value: 'all', label: 'Todos' },
  { value: 'pending', label: 'Pendientes' },
  { value: 'confirmed', label: 'Confirmadas' },
  { value: 'cancelled', label: 'Canceladas' },
  { value: 'completed', label: 'Completadas' },
];

export const ACTIVE_RESERVATION_STATUS_FILTER_OPTIONS = [
  { value: 'all', label: 'Todos' },
  { value: 'pending', label: 'Pendientes' },
  { value: 'confirmed', label: 'Confirmadas' },
];
