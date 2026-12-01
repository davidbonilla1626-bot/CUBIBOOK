import React, { useState, useEffect } from 'react';
import {
  AlertTriangle,
  Search,
  RefreshCw,
  Loader2,
  CheckCircle2,
  Clock,
  Lock,
  UserCheck,
  Play,
  AlertCircle,
  X,
} from 'lucide-react';
import {
  INCIDENT_TYPES,
  INCIDENT_PRIORITIES,
  INCIDENT_STATUSES,
  VALID_INCIDENT_TRANSITIONS,
  getAdminIncidents,
  adminManageIncident,
} from '../../services/incidentsService';
import { getIncidentStatusSelectOptions } from '../../constants/formCatalogs';

/**
 * Vista Administrativa: Gestión de Incidencias (/admin/incidents) (HU039.8, HU039.9, HU039.17)
 * - Resumen de KPIs (total, abiertas, en progreso, resueltas, cerradas, críticas).
 * - Filtros por estado, prioridad, tipo y búsqueda por estudiante/cubículo/título.
 * - Gestión trazable: asignarse, cambiar prioridad, iniciar atención (in_progress),
 *   resolver con nota obligatoria (resolution_note) y cerrar incidencia resuelta (closed).
 * - Sin DELETE físico.
 */
export default function AdminIncidentsPage() {
  const [incidents, setIncidents] = useState([]);
  const [summary, setSummary] = useState({
    total: 0,
    open: 0,
    in_progress: 0,
    resolved: 0,
    closed: 0,
    critical: 0,
    high: 0,
  });
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState(null);

  // Filtros
  const [statusFilter, setStatusFilter] = useState('all');
  const [priorityFilter, setPriorityFilter] = useState('all');
  const [typeFilter, setTypeFilter] = useState('all');
  const [searchTerm, setSearchTerm] = useState('');

  // Detalle y acciones administrativas
  const [selectedIncident, setSelectedIncident] = useState(null);
  const [resolutionNote, setResolutionNote] = useState('');
  const [actionLoading, setActionLoading] = useState(false);
  const [actionError, setActionError] = useState(null);
  const [actionSuccess, setActionSuccess] = useState(null);

  const loadIncidents = async () => {
    setLoading(true);
    setError(null);
    const res = await getAdminIncidents({
      status: statusFilter,
      prioridad: priorityFilter,
      tipo: typeFilter,
    });

    if (!res.success) {
      setError(res.error || 'No fue posible consultar las incidencias.');
    } else {
      setIncidents(res.data || []);
      setSummary(res.summary);
      if (selectedIncident) {
        const refreshed = (res.data || []).find((i) => i.id === selectedIncident.id);
        if (refreshed) setSelectedIncident(refreshed);
      }
    }
    setLoading(false);
  };

  useEffect(() => {
    loadIncidents();
  }, [statusFilter, priorityFilter, typeFilter]);

  const handleAdminAction = async (incident, action, extra = {}) => {
    if (!incident?.id) return;
    setActionLoading(true);
    setActionError(null);
    setActionSuccess(null);

    const res = await adminManageIncident({
      incidentId: incident.id,
      action,
      currentStatus: incident.status,
      prioridad: extra.prioridad || null,
      assignedTo: extra.assignedTo || null,
      resolutionNote: extra.resolutionNote ?? resolutionNote,
    });

    if (!res.success) {
      setActionError(res.error || 'No fue posible actualizar la incidencia.');
    } else {
      setActionSuccess('Incidencia actualizada correctamente.');
      if (action === 'resolve') {
        setResolutionNote('');
      }
      await loadIncidents();
    }
    setActionLoading(false);
  };

  const handleStatusSelectChange = async (incident, targetStatus) => {
    if (!incident || !targetStatus || targetStatus === incident.status) return;
    const allowed = VALID_INCIDENT_TRANSITIONS[incident.status] || [];
    if (!allowed.includes(targetStatus)) {
      setActionError('Transición de estado no permitida para esta incidencia.');
      return;
    }

    if (targetStatus === 'in_progress') {
      await handleAdminAction(incident, 'start');
    } else if (targetStatus === 'resolved') {
      if (!resolutionNote.trim()) {
        setActionError('Debes ingresar la nota de resolución antes de marcar la incidencia como "Resuelta".');
        return;
      }
      await handleAdminAction(incident, 'resolve', { resolutionNote });
    } else if (targetStatus === 'closed') {
      await handleAdminAction(incident, 'close');
    }
  };
  const filteredIncidents = incidents.filter((inc) => {
    if (!searchTerm.trim()) return true;
    const term = searchTerm.toLowerCase().trim();
    return (
      (inc.titulo || '').toLowerCase().includes(term) ||
      (inc.descripcion || '').toLowerCase().includes(term) ||
      (inc.reporter_name || '').toLowerCase().includes(term) ||
      (inc.reporter_codigo || '').toLowerCase().includes(term) ||
      (inc.cubiculo_nombre || '').toLowerCase().includes(term) ||
      (inc.cubiculo_codigo || '').toLowerCase().includes(term)
    );
  });

  const getPriorityBadgeClass = (prio) => {
    switch (prio) {
      case 'critical':
        return 'bg-[#DC2626]/10 text-[#DC2626] border-[#DC2626]/25';
      case 'high':
        return 'bg-[#D97706]/10 text-[#D97706] border-[#D97706]/25';
      case 'medium':
        return 'bg-[#2563EB]/10 text-[#2563EB] border-[#2563EB]/25';
      case 'low':
      default:
        return 'bg-[#EEF1F8] text-[#6B7280] border-[#D9DEEA]';
    }
  };

  const getStatusBadgeClass = (status) => {
    switch (status) {
      case 'open':
        return 'bg-[#D97706]/10 text-[#D97706] border-[#D97706]/25';
      case 'in_progress':
        return 'bg-[#2563EB]/10 text-[#2563EB] border-[#2563EB]/25';
      case 'resolved':
        return 'bg-[#16A34A]/10 text-[#16A34A] border-[#16A34A]/25';
      case 'closed':
      default:
        return 'bg-[#EEF1F8] text-[#6B7280] border-[#D9DEEA]';
    }
  };

  return (
    <div className="space-y-6 animate-fadeIn">
      {/* Encabezado */}
      <div className="bg-[#FFFFFF] rounded-2xl border border-[#E2E6F0] p-6 flex flex-col sm:flex-row sm:items-center justify-between gap-4 shadow-sm">
        <div>
          <h1 className="text-xl sm:text-2xl font-bold text-[#070B75] tracking-tight flex items-center gap-2.5">
            <AlertTriangle className="w-6 h-6 text-[#D97706]" />
            <span>Gestión de Incidencias</span>
          </h1>
          <p className="text-[#6B7280] text-xs sm:text-sm mt-1">
            Seguimiento y resolución trazable de problemas operativos reportados en cubículos y reservas.
          </p>
        </div>

        <button
          type="button"
          onClick={loadIncidents}
          className="inline-flex items-center gap-2 px-3.5 py-2 rounded-lg bg-[#FFFFFF] hover:bg-[#EEF1F8] text-[#070B75] text-xs font-semibold border border-[#D9DEEA] transition-colors self-start sm:self-auto"
        >
          <RefreshCw className="w-3.5 h-3.5 text-[#1C22CF]" />
          <span>Actualizar</span>
        </button>
      </div>

      {/* KPIs de Resumen */}
      <div className="grid grid-cols-2 sm:grid-cols-3 lg:grid-cols-6 gap-3 text-xs">
        <div className="p-4 rounded-xl bg-[#FFFFFF] border border-[#E2E6F0] shadow-2xs">
          <span className="text-[#6B7280] font-semibold block">Total incidencias</span>
          <strong data-testid="inc-kpi-total" className="text-xl text-[#070B75]">
            {summary.total}
          </strong>
        </div>
        <div className="p-4 rounded-xl bg-[#FFFFFF] border border-[#D97706]/25 shadow-2xs">
          <span className="text-[#D97706] font-semibold block">Abiertas</span>
          <strong data-testid="inc-kpi-open" className="text-xl text-[#070B75]">
            {summary.open}
          </strong>
        </div>
        <div className="p-4 rounded-xl bg-[#FFFFFF] border border-[#2563EB]/25 shadow-2xs">
          <span className="text-[#2563EB] font-semibold block">En progreso</span>
          <strong data-testid="inc-kpi-progress" className="text-xl text-[#070B75]">
            {summary.in_progress}
          </strong>
        </div>
        <div className="p-4 rounded-xl bg-[#FFFFFF] border border-[#16A34A]/25 shadow-2xs">
          <span className="text-[#16A34A] font-semibold block">Resueltas</span>
          <strong data-testid="inc-kpi-resolved" className="text-xl text-[#070B75]">
            {summary.resolved}
          </strong>
        </div>
        <div className="p-4 rounded-xl bg-[#FFFFFF] border border-[#E2E6F0] shadow-2xs">
          <span className="text-[#6B7280] font-semibold block">Cerradas</span>
          <strong data-testid="inc-kpi-closed" className="text-xl text-[#070B75]">
            {summary.closed}
          </strong>
        </div>
        <div className="p-4 rounded-xl bg-[#FFFFFF] border border-[#DC2626]/30 shadow-2xs">
          <span className="text-[#DC2626] font-semibold block">Críticas activas</span>
          <strong data-testid="inc-kpi-critical" className="text-xl text-[#DC2626]">
            {summary.critical}
          </strong>
        </div>
      </div>

      {/* Barra de Filtros */}
      <div className="bg-[#FFFFFF] rounded-xl border border-[#E2E6F0] p-4 grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-4 gap-3 text-xs shadow-2xs">
        <div>
          <label
            htmlFor="admin-incidents-search"
            className="block text-[11px] font-semibold text-[#070B75] uppercase tracking-wider mb-1"
          >
            Búsqueda
          </label>
          <div className="relative">
            <Search className="w-4 h-4 absolute left-3 top-2.5 text-[#6B7280] pointer-events-none" />
            <input
              id="admin-incidents-search"
              name="searchTerm"
              type="text"
              data-testid="admin-incidents-search"
              placeholder="Estudiante, cubículo o título..."
              value={searchTerm}
              onChange={(e) => setSearchTerm(e.target.value)}
              className="w-full pl-9 pr-3 py-2 bg-[#FFFFFF] border border-[#D9DEEA] rounded-lg text-[#1F2937] placeholder-[#6B7280] focus:outline-none focus:ring-2 focus:ring-[#1C22CF]/30 focus:border-[#1C22CF]"
            />
          </div>
        </div>

        <div>
          <label
            htmlFor="admin-incidents-status-filter"
            className="block text-[11px] font-semibold text-[#070B75] uppercase tracking-wider mb-1"
          >
            Estado
          </label>
          <select
            id="admin-incidents-status-filter"
            name="statusFilter"
            data-testid="admin-incidents-status-filter"
            aria-label="Filtrar por estado"
            value={statusFilter}
            onChange={(e) => setStatusFilter(e.target.value)}
            className="cbk-select w-full py-2 pl-3"
          >
            <option value="all">Todos los estados</option>
            {INCIDENT_STATUSES.map((s) => (
              <option key={s.value} value={s.value}>
                {s.label}
              </option>
            ))}
          </select>
        </div>

        <div>
          <label
            htmlFor="admin-incidents-priority-filter"
            className="block text-[11px] font-semibold text-[#070B75] uppercase tracking-wider mb-1"
          >
            Prioridad
          </label>
          <select
            id="admin-incidents-priority-filter"
            name="priorityFilter"
            data-testid="admin-incidents-priority-filter"
            aria-label="Filtrar por prioridad"
            value={priorityFilter}
            onChange={(e) => setPriorityFilter(e.target.value)}
            className="cbk-select w-full py-2 pl-3"
          >
            <option value="all">Todas las prioridades</option>
            {INCIDENT_PRIORITIES.map((p) => (
              <option key={p.value} value={p.value}>
                {p.label}
              </option>
            ))}
          </select>
        </div>

        <div>
          <label
            htmlFor="admin-incidents-type-filter"
            className="block text-[11px] font-semibold text-[#070B75] uppercase tracking-wider mb-1"
          >
            Tipo de incidencia
          </label>
          <select
            id="admin-incidents-type-filter"
            name="typeFilter"
            data-testid="admin-incidents-type-filter"
            aria-label="Filtrar por tipo"
            value={typeFilter}
            onChange={(e) => setTypeFilter(e.target.value)}
            className="cbk-select w-full py-2 pl-3"
          >
            <option value="all">Todos los tipos</option>
            {INCIDENT_TYPES.map((t) => (
              <option key={t.value} value={t.value}>
                {t.label}
              </option>
            ))}
          </select>
        </div>
      </div>

      {actionError && (
        <div
          data-testid="admin-incident-action-error"
          className="p-3 rounded-xl bg-[#DC2626]/10 border border-[#DC2626]/25 text-[#DC2626] text-xs font-semibold flex items-center gap-2"
        >
          <AlertCircle className="w-4 h-4 flex-shrink-0" />
          <span>{actionError}</span>
        </div>
      )}

      {actionSuccess && (
        <div
          data-testid="admin-incident-action-success"
          className="p-3 rounded-xl bg-[#16A34A]/10 border border-[#16A34A]/25 text-[#16A34A] text-xs font-semibold flex items-center gap-2"
        >
          <CheckCircle2 className="w-4 h-4 flex-shrink-0" />
          <span>{actionSuccess}</span>
        </div>
      )}

      {/* Tabla de Incidencias */}
      {loading ? (
        <div className="py-12 text-center text-[#6B7280] text-xs">
          <Loader2 className="w-8 h-8 animate-spin mx-auto text-[#1C22CF] mb-2" />
          <p>Cargando incidencias reportadas...</p>
        </div>
      ) : error ? (
        <div className="bg-[#DC2626]/10 border border-[#DC2626]/25 p-6 rounded-xl text-center text-[#DC2626] text-xs font-semibold">
          {error}
        </div>
      ) : filteredIncidents.length === 0 ? (
        <div
          data-testid="admin-incidents-empty"
          className="bg-[#FFFFFF] rounded-2xl border border-[#E2E6F0] p-10 text-center text-[#6B7280] text-xs"
        >
          No se encontraron incidencias con los filtros actuales.
        </div>
      ) : (
        <div className="bg-[#FFFFFF] rounded-2xl border border-[#E2E6F0] overflow-hidden shadow-sm">
          <div className="overflow-x-auto">
            <table className="w-full text-left text-xs text-[#1F2937]">
              <thead className="bg-[#F3F5FA] border-b border-[#E2E6F0] text-[11px] font-bold text-[#070B75] uppercase">
                <tr>
                  <th className="py-3.5 px-4">Incidencia / Tipo</th>
                  <th className="py-3.5 px-4">Cubículo / Reserva</th>
                  <th className="py-3.5 px-4">Estudiante</th>
                  <th className="py-3.5 px-4">Prioridad</th>
                  <th className="py-3.5 px-4">Estado</th>
                  <th className="py-3.5 px-4">Acciones</th>
                </tr>
              </thead>
              <tbody className="divide-y divide-[#E2E6F0]">
                {filteredIncidents.map((inc) => (
                  <tr
                    key={inc.id}
                    data-testid={`admin-incident-row-${inc.id}`}
                    className="hover:bg-[#F7F8FC] transition-colors"
                  >
                    <td className="py-3.5 px-4">
                      <span className="inline-block px-2 py-0.5 rounded bg-[#EEF1F8] border border-[#D9DEEA] text-[10px] font-semibold text-[#070B75] mb-1">
                        {inc.tipo_label}
                      </span>
                      <div className="font-bold text-[#1F2937]">{inc.titulo}</div>
                      <div className="text-[11px] text-[#6B7280] line-clamp-1">{inc.descripcion}</div>
                    </td>

                    <td className="py-3.5 px-4">
                      <div className="font-semibold text-[#1F2937]">
                        {inc.cubiculo_nombre}
                        {inc.cubiculo_codigo ? ` (${inc.cubiculo_codigo})` : ''}
                      </div>
                      {inc.reserva_fecha && (
                        <div className="text-[11px] text-[#6B7280]">
                          Reserva: {inc.reserva_fecha} ({inc.reserva_hora_inicio} - {inc.reserva_hora_fin})
                        </div>
                      )}
                    </td>

                    <td className="py-3.5 px-4">
                      <div className="font-medium text-[#1F2937]">{inc.reporter_name}</div>
                      {inc.reporter_codigo && (
                        <div className="text-[11px] text-[#6B7280] font-mono">{inc.reporter_codigo}</div>
                      )}
                    </td>

                    <td className="py-3.5 px-4">
                      {['open', 'in_progress'].includes(inc.status) ? (
                        <select
                          id={`incident-priority-select-${inc.id}`}
                          name={`prioridad-${inc.id}`}
                          data-testid={`incident-priority-select-${inc.id}`}
                          aria-label={`Cambiar prioridad de ${inc.titulo}`}
                          disabled={actionLoading}
                          value={inc.prioridad}
                          onChange={(e) =>
                            handleAdminAction(inc, 'change_priority', { prioridad: e.target.value })
                          }
                          className={`cbk-select pl-2.5 py-1 text-xs font-semibold ${getPriorityBadgeClass(
                            inc.prioridad
                          )}`}
                        >
                          {INCIDENT_PRIORITIES.map((p) => (
                            <option key={p.value} value={p.value}>
                              {p.label}
                            </option>
                          ))}
                        </select>
                      ) : (
                        <span
                          className={`inline-block px-2.5 py-1 rounded-full border text-[11px] font-semibold ${getPriorityBadgeClass(
                            inc.prioridad
                          )}`}
                        >
                          {inc.prioridad_label}
                        </span>
                      )}
                    </td>

                    <td className="py-3.5 px-4">
                      <span
                        className={`inline-flex items-center gap-1 px-2.5 py-1 rounded-full border text-[11px] font-semibold ${getStatusBadgeClass(
                          inc.status
                        )}`}
                      >
                        {inc.status === 'closed' ? (
                          <Lock className="w-3 h-3" />
                        ) : inc.status === 'resolved' ? (
                          <CheckCircle2 className="w-3 h-3" />
                        ) : (
                          <Clock className="w-3 h-3" />
                        )}
                        <span>{inc.status_label}</span>
                      </span>
                    </td>

                    <td className="py-3.5 px-4">
                      <div className="flex flex-wrap items-center gap-2">
                        {inc.status === 'open' && (
                          <button
                            type="button"
                            data-testid={`btn-start-incident-${inc.id}`}
                            disabled={actionLoading}
                            onClick={() => handleAdminAction(inc, 'start')}
                            className="inline-flex items-center gap-1 px-2.5 py-1.5 rounded-lg bg-[#1C22CF]/10 hover:bg-[#1C22CF]/20 text-[#1C22CF] border border-[#1C22CF]/20 font-semibold"
                          >
                            <Play className="w-3 h-3" />
                            <span>Iniciar gestión</span>
                          </button>
                        )}

                        <button
                          type="button"
                          data-testid={`btn-detail-incident-${inc.id}`}
                          onClick={() => {
                            setSelectedIncident(inc);
                            setResolutionNote(inc.resolution_note || '');
                            setActionError(null);
                            setActionSuccess(null);
                          }}
                          className="inline-flex items-center gap-1 px-2.5 py-1.5 rounded-lg bg-[#FFFFFF] hover:bg-[#EEF1F8] text-[#070B75] border border-[#D9DEEA] font-semibold"
                        >
                          <span>Gestionar / Detalle</span>
                        </button>
                      </div>
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        </div>
      )}

      {/* Panel de Detalle y Resolución de la Incidencia Seleccionada */}
      {selectedIncident && (
        <div
          data-testid="admin-incident-detail-panel"
          className="bg-[#FFFFFF] rounded-2xl border border-[#E2E6F0] p-6 space-y-4 text-xs shadow-md"
        >
          <div className="flex items-start justify-between border-b border-[#E2E6F0] pb-3">
            <div>
              <span className="text-[11px] font-bold uppercase text-[#D97706]">
                Detalle de Incidencia • {selectedIncident.tipo_label}
              </span>
              <h2 className="text-base font-bold text-[#070B75] mt-0.5">{selectedIncident.titulo}</h2>
              <p className="text-[#6B7280] mt-0.5">
                Cubículo: {selectedIncident.cubiculo_nombre}
                {selectedIncident.cubiculo_codigo ? ` (${selectedIncident.cubiculo_codigo})` : ''} • Reportada por:{' '}
                {selectedIncident.reporter_name} • Fecha: {selectedIncident.created_at_sv || selectedIncident.created_at}
              </p>
            </div>
            <button
              type="button"
              onClick={() => setSelectedIncident(null)}
              className="p-1.5 rounded-lg bg-[#EEF1F8] text-[#6B7280] hover:text-[#070B75]"
            >
              <X className="w-4 h-4" />
            </button>
          </div>

          <div className="p-3.5 rounded-xl bg-[#F7F8FC] border border-[#E2E6F0] text-[#1F2937]">
            <strong className="block text-[#070B75] mb-1">Descripción reportada:</strong>
            <p>{selectedIncident.descripcion}</p>
          </div>

          <div className="grid grid-cols-1 sm:grid-cols-2 gap-3 p-3.5 rounded-xl bg-[#EEF1F8]/60 border border-[#D9DEEA]">
            <div>
              <label
                htmlFor="admin-incident-status-select"
                className="block text-[11px] font-bold text-[#070B75] uppercase tracking-wider mb-1"
              >
                Estado de la incidencia (transiciones permitidas)
              </label>
              <select
                id="admin-incident-status-select"
                name="incidentStatus"
                data-testid="admin-incident-status-select"
                disabled={actionLoading || selectedIncident.status === 'closed'}
                value={selectedIncident.status}
                onChange={(e) => handleStatusSelectChange(selectedIncident, e.target.value)}
                className="cbk-select w-full py-2 pl-3 text-xs font-semibold"
              >
                {getIncidentStatusSelectOptions(selectedIncident.status).map((opt) => (
                  <option key={opt.value} value={opt.value} disabled={opt.disabled}>
                    {opt.label}
                    {opt.isCurrent ? ' (Actual)' : opt.disabled ? ' (No disponible)' : ''}
                  </option>
                ))}
              </select>
            </div>
            <div className="flex items-end text-[11px] text-[#6B7280]">
              <span>
                Flujo controlado HU039: <strong>Abierta → En progreso / Resuelta → Cerrada</strong>.
              </span>
            </div>
          </div>

          {['open', 'in_progress'].includes(selectedIncident.status) && (
            <div className="space-y-3 pt-2">
              <div className="flex flex-wrap items-center gap-2">
                <button
                  type="button"
                  data-testid="btn-assign-self-incident"
                  disabled={actionLoading}
                  onClick={() => handleAdminAction(selectedIncident, 'assign')}
                  className="inline-flex items-center gap-1.5 px-3 py-1.5 rounded-lg bg-[#FFFFFF] hover:bg-[#EEF1F8] text-[#070B75] border border-[#D9DEEA] font-semibold"
                >
                  <UserCheck className="w-3.5 h-3.5 text-[#1C22CF]" />
                  <span>Asignarme incidencia</span>
                </button>

                {selectedIncident.status === 'open' && (
                  <button
                    type="button"
                    data-testid="btn-panel-start-incident"
                    disabled={actionLoading}
                    onClick={() => handleAdminAction(selectedIncident, 'start')}
                    className="inline-flex items-center gap-1.5 px-3 py-1.5 rounded-lg bg-[#1C22CF] hover:bg-[#161BB0] text-white font-semibold"
                  >
                    <Play className="w-3.5 h-3.5" />
                    <span>Pasar a En progreso</span>
                  </button>
                )}
              </div>

              <div className="space-y-2 pt-2 border-t border-[#E2E6F0]">
                <label
                  htmlFor="incident-resolution-note"
                  className="block font-semibold text-[#070B75]"
                >
                  Nota de resolución (obligatoria para marcar como resuelta) *
                </label>
                <textarea
                  id="incident-resolution-note"
                  data-testid="incident-resolution-note-input"
                  rows={3}
                  placeholder="Describe la acción correctiva aplicada para resolver la incidencia..."
                  value={resolutionNote}
                  onChange={(e) => setResolutionNote(e.target.value)}
                  className="w-full px-3 py-2 rounded-lg bg-[#FFFFFF] border border-[#D9DEEA] text-[#1F2937] placeholder-[#6B7280] focus:outline-none focus:ring-2 focus:ring-[#1C22CF]/30 focus:border-[#1C22CF]"
                />
                <div className="flex justify-end">
                  <button
                    type="button"
                    data-testid="btn-resolve-incident"
                    disabled={actionLoading}
                    onClick={() =>
                      handleAdminAction(selectedIncident, 'resolve', {
                        resolutionNote,
                      })
                    }
                    className="inline-flex items-center gap-1.5 px-4 py-2 rounded-lg bg-[#16A34A] hover:opacity-90 text-white font-semibold"
                  >
                    <CheckCircle2 className="w-4 h-4" />
                    <span>Marcar como resuelta</span>
                  </button>
                </div>
              </div>
            </div>
          )}

          {selectedIncident.status === 'resolved' && (
            <div className="space-y-3 pt-2 border-t border-[#E2E6F0]">
              <div className="p-3.5 rounded-xl bg-[#16A34A]/10 border border-[#16A34A]/25 text-[#1F2937]">
                <strong className="block text-[#16A34A] mb-1">Nota de resolución registrada:</strong>
                <p>{selectedIncident.resolution_note}</p>
                {selectedIncident.resolved_at_sv && (
                  <span className="block text-[11px] text-[#16A34A] mt-1 font-medium">
                    Resuelta el: {selectedIncident.resolved_at_sv}
                  </span>
                )}
              </div>

              <div className="flex justify-end">
                <button
                  type="button"
                  data-testid="btn-close-incident"
                  disabled={actionLoading}
                  onClick={() => handleAdminAction(selectedIncident, 'close')}
                  className="inline-flex items-center gap-1.5 px-4 py-2 rounded-lg bg-[#1C22CF] hover:bg-[#161BB0] text-white font-semibold"
                >
                  <Lock className="w-4 h-4" />
                  <span>Cerrar incidencia definitivamente</span>
                </button>
              </div>
            </div>
          )}

          {selectedIncident.status === 'closed' && (
            <div className="p-3.5 rounded-xl bg-[#EEF1F8] border border-[#D9DEEA] text-[#1F2937] space-y-1">
              <strong className="block text-[#070B75]">Incidencia cerrada (inmutable)</strong>
              <p>Resolución: {selectedIncident.resolution_note}</p>
            </div>
          )}
        </div>
      )}
    </div>
  );
}
