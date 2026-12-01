import React, { useState, useEffect, useCallback } from 'react';
import { getAllUsersAdmin } from '../../services/adminService';
import {
  getAdminSanctions,
  adminCreateUserSanction,
  adminRevokeUserSanction,
  SANCTION_TYPE_LABELS,
  SANCTION_STATUSES,
  SANCTION_STATUS_LABELS,
} from '../../services/sanctionsService';
import {
  MANUAL_SANCTION_UI_OPTIONS,
  SELECT_PLACEHOLDER_LABEL,
} from '../../constants/formCatalogs';
import {
  ShieldAlert,
  Search,
  RefreshCw,
  Loader2,
  PlusCircle,
  AlertTriangle,
  CheckCircle2,
  XCircle,
  Clock,
  Ban,
  Eye,
  X,
  RotateCcw,
} from 'lucide-react';

export default function AdminSanctionsPage() {
  const [sanctions, setSanctions] = useState([]);
  const [summary, setSummary] = useState({ total: 0, active: 0, expired: 0, revoked: 0 });
  const [students, setStudents] = useState([]);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState(null);

  // Filtros (HU042.16)
  const [statusFilter, setStatusFilter] = useState('all');
  const [typeFilter, setTypeFilter] = useState('all');
  const [sourceFilter, setSourceFilter] = useState('all');
  const [searchTerm, setSearchTerm] = useState('');

  // Formulario para crear sanción manual (HU042.10, HU042.16)
  const [studentSearch, setStudentSearch] = useState('');
  const [createForm, setCreateForm] = useState({
    userId: '',
    type: '',
    durationDays: 7,
    reason: '',
  });
  const [creating, setCreating] = useState(false);
  const [createError, setCreateError] = useState(null);
  const [createSuccess, setCreateSuccess] = useState(null);

  // Modal de detalle y revocación (HU042.11, HU042.16)
  const [selectedSanction, setSelectedSanction] = useState(null);
  const [revocationReason, setRevocationReason] = useState('');
  const [revoking, setRevoking] = useState(false);
  const [revokeError, setRevokeError] = useState(null);
  const [revokeSuccess, setRevokeSuccess] = useState(null);

  const loadSanctionsData = useCallback(async () => {
    setLoading(true);
    setError(null);

    const [sanctionsRes, usersRes] = await Promise.all([
      getAdminSanctions({
        status: statusFilter,
        type: typeFilter,
        source: sourceFilter,
      }),
      getAllUsersAdmin().catch(() => ({ success: false, data: [] })),
    ]);

    if (!sanctionsRes.success) {
      setError(sanctionsRes.error || 'No fue posible cargar el listado de sanciones.');
    } else {
      setSanctions(sanctionsRes.data || []);
      setSummary(sanctionsRes.summary || { total: 0, active: 0, expired: 0, revoked: 0 });
    }

    if (usersRes?.success && Array.isArray(usersRes.data)) {
      const onlyStudents = usersRes.data.filter((u) => {
        const r = String(u.role || 'student').toLowerCase().trim();
        return r === 'student' || r === 'estudiante';
      });
      setStudents(onlyStudents);
    }

    setLoading(false);
  }, [statusFilter, typeFilter, sourceFilter]);

  useEffect(() => {
    loadSanctionsData();
  }, [loadSanctionsData]);

  const handleCreateManualSanction = async (e) => {
    e.preventDefault();
    setCreateError(null);
    setCreateSuccess(null);
    setCreating(true);

    const res = await adminCreateUserSanction({
      userId: createForm.userId,
      type: createForm.type,
      durationDays: Number.parseInt(createForm.durationDays, 10),
      reason: createForm.reason,
    });

    if (!res.success) {
      setCreateError(res.error);
    } else {
      setCreateSuccess('Sanción aplicada correctamente al estudiante.');
      setStudentSearch('');
      setCreateForm({
        userId: '',
        type: '',
        durationDays: 7,
        reason: '',
      });
      await loadSanctionsData();
    }

    setCreating(false);
  };

  const handleRevokeSanction = async (e) => {
    e.preventDefault();
    if (!selectedSanction?.id) return;
    setRevokeError(null);
    setRevokeSuccess(null);
    setRevoking(true);

    const res = await adminRevokeUserSanction({
      sanctionId: selectedSanction.id,
      reason: revocationReason,
    });

    if (!res.success) {
      setRevokeError(res.error);
    } else {
      setRevokeSuccess('Sanción revocada correctamente. El estudiante puede volver a reservar.');
      setSelectedSanction(null);
      setRevocationReason('');
      await loadSanctionsData();
    }

    setRevoking(false);
  };

  const filteredSanctions = sanctions.filter((s) => {
    if (!searchTerm.trim()) return true;
    const term = searchTerm.toLowerCase().trim();
    const name = String(s.student_name || '').toLowerCase();
    const code = String(s.student_codigo || '').toLowerCase();
    const email = String(s.student_email || '').toLowerCase();
    const reason = String(s.reason || '').toLowerCase();
    return (
      name.includes(term) ||
      code.includes(term) ||
      email.includes(term) ||
      reason.includes(term)
    );
  });

  const renderStatusBadge = (status) => {
    if (status === SANCTION_STATUSES.ACTIVE) {
      return (
        <span className="inline-flex items-center gap-1 px-2.5 py-0.5 rounded-full text-xs font-semibold bg-[#DC2626]/10 text-[#DC2626] border border-[#DC2626]/25">
          <Ban className="w-3 h-3 text-[#DC2626]" />
          <span>{SANCTION_STATUS_LABELS.active}</span>
        </span>
      );
    }
    if (status === SANCTION_STATUSES.REVOKED) {
      return (
        <span className="inline-flex items-center gap-1 px-2.5 py-0.5 rounded-full text-xs font-semibold bg-[#D97706]/10 text-[#D97706] border border-[#D97706]/25">
          <RotateCcw className="w-3 h-3 text-[#D97706]" />
          <span>{SANCTION_STATUS_LABELS.revoked}</span>
        </span>
      );
    }
    return (
      <span className="inline-flex items-center gap-1 px-2.5 py-0.5 rounded-full text-xs font-semibold bg-[#EEF1F8] text-[#6B7280] border border-[#D9DEEA]">
        <Clock className="w-3 h-3 text-[#6B7280]" />
        <span>{SANCTION_STATUS_LABELS.expired}</span>
      </span>
    );
  };

  return (
    <div className="space-y-6 animate-fadeIn">
      {/* Encabezado */}
      <div className="bg-[#FFFFFF] rounded-2xl border border-[#E2E6F0] p-6 flex flex-col sm:flex-row sm:items-center justify-between gap-4 shadow-sm">
        <div>
          <h1 className="text-xl sm:text-2xl font-bold text-[#070B75] tracking-tight flex items-center gap-2.5">
            <ShieldAlert className="w-6 h-6 text-[#DC2626]" />
            <span>Sistema de Sanciones y Restricciones (HU042)</span>
          </h1>
          <p className="text-[#6B7280] text-xs sm:text-sm mt-1">
            Supervisa las sanciones automáticas por inasistencia (No-Show), aplica sanciones manuales trazables y gestiona revocaciones.
          </p>
        </div>

        <button
          type="button"
          onClick={loadSanctionsData}
          className="inline-flex items-center gap-2 px-3.5 py-2 rounded-lg bg-[#FFFFFF] hover:bg-[#EEF1F8] text-[#070B75] text-xs font-semibold border border-[#D9DEEA] transition-colors self-start sm:self-auto"
        >
          <RefreshCw className="w-3.5 h-3.5 text-[#1C22CF]" />
          <span>Actualizar</span>
        </button>
      </div>

      {/* KPIs Resumen */}
      <div className="grid grid-cols-2 sm:grid-cols-4 gap-4">
        <div className="bg-[#FFFFFF] rounded-xl border border-[#E2E6F0] p-4 shadow-2xs">
          <span className="text-[11px] font-bold text-[#6B7280] uppercase">Total sanciones</span>
          <p data-testid="sanctions-kpi-total" className="text-2xl font-extrabold text-[#070B75] mt-1">
            {summary.total}
          </p>
        </div>
        <div className="bg-[#FFFFFF] rounded-xl border border-[#DC2626]/30 p-4 shadow-2xs">
          <span className="text-[11px] font-bold text-[#DC2626] uppercase">Activas</span>
          <p data-testid="sanctions-kpi-active" className="text-2xl font-extrabold text-[#DC2626] mt-1">
            {summary.active}
          </p>
        </div>
        <div className="bg-[#FFFFFF] rounded-xl border border-[#E2E6F0] p-4 shadow-2xs">
          <span className="text-[11px] font-bold text-[#6B7280] uppercase">Expiradas</span>
          <p data-testid="sanctions-kpi-expired" className="text-2xl font-extrabold text-[#070B75] mt-1">
            {summary.expired}
          </p>
        </div>
        <div className="bg-[#FFFFFF] rounded-xl border border-[#D97706]/30 p-4 shadow-2xs">
          <span className="text-[11px] font-bold text-[#D97706] uppercase">Revocadas</span>
          <p data-testid="sanctions-kpi-revoked" className="text-2xl font-extrabold text-[#D97706] mt-1">
            {summary.revoked}
          </p>
        </div>
      </div>

      {/* Formulario para Aplicar Sanción Manual (HU042.10, HU042.16) */}
      <div
        data-testid="admin-create-sanction-section"
        className="bg-[#FFFFFF] rounded-2xl border border-[#E2E6F0] p-6 shadow-sm space-y-4"
      >
        <div className="border-b border-[#E2E6F0] pb-3">
          <h2 className="text-base font-bold text-[#070B75] flex items-center gap-2">
            <PlusCircle className="w-4 h-4 text-[#1C22CF]" />
            <span>Aplicar sanción manual a estudiante</span>
          </h2>
          <p className="text-xs text-[#6B7280] mt-0.5">
            Registra una sanción administrativa con motivo obligatorio y duración en días. Los usuarios administradores no son sancionables.
          </p>
        </div>

        {createError && (
          <div
            data-testid="create-sanction-error"
            className="p-3 rounded-lg bg-[#DC2626]/10 border border-[#DC2626]/25 text-[#DC2626] text-xs font-semibold flex items-center gap-2"
          >
            <AlertTriangle className="w-4 h-4 flex-shrink-0" />
            <span>{createError}</span>
          </div>
        )}

        {createSuccess && (
          <div
            data-testid="create-sanction-success"
            className="p-3 rounded-lg bg-[#16A34A]/10 border border-[#16A34A]/25 text-[#16A34A] text-xs font-semibold flex items-center gap-2"
          >
            <CheckCircle2 className="w-4 h-4 flex-shrink-0" />
            <span>{createSuccess}</span>
          </div>
        )}

        <form
          onSubmit={handleCreateManualSanction}
          className="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-5 gap-3 bg-[#EEF1F8] p-4 rounded-xl border border-[#D9DEEA] text-xs"
        >
          <div className="space-y-1.5">
            <label htmlFor="sanction-student" className="block text-[11px] font-semibold text-[#070B75]">
              Estudiante *
            </label>
            {students.length > 5 && (
              <div className="relative">
                <Search className="w-3.5 h-3.5 absolute left-2.5 top-2 text-[#6B7280] pointer-events-none" />
                <input
                  id="sanction-student-search"
                  name="studentSearch"
                  type="text"
                  aria-label="Filtrar estudiante por nombre o carnet"
                  data-testid="sanction-student-search"
                  placeholder="Filtrar nombre o carnet..."
                  value={studentSearch}
                  onChange={(e) => setStudentSearch(e.target.value)}
                  className="w-full pl-8 pr-2.5 py-1.5 rounded-lg bg-[#FFFFFF] border border-[#D9DEEA] text-[11px] text-[#1F2937] placeholder-[#6B7280] focus:outline-none focus:border-[#1C22CF]"
                />
              </div>
            )}
            <select
              id="sanction-student"
              name="userId"
              data-testid="sanction-student-select"
              required
              value={createForm.userId}
              onChange={(e) => setCreateForm({ ...createForm, userId: e.target.value })}
              className="cbk-select w-full pl-3 py-2"
            >
              <option value="">{SELECT_PLACEHOLDER_LABEL}</option>
              {students
                .filter((st) => {
                  if (!studentSearch.trim()) return true;
                  const q = studentSearch.toLowerCase().trim();
                  const full = `${st.nombres || ''} ${st.apellidos || ''} ${st.nombre || ''} ${st.codigo || ''} ${st.email || ''}`.toLowerCase();
                  return full.includes(q) || st.id === createForm.userId;
                })
                .map((st) => {
                  const fullName =
                    st.nombres && st.apellidos ? `${st.nombres} ${st.apellidos}` : st.nombre || 'Estudiante';
                  return (
                    <option key={st.id} value={st.id}>
                      {fullName} {st.codigo ? `(${st.codigo})` : ''}
                    </option>
                  );
                })}
            </select>
          </div>

          <div>
            <label htmlFor="sanction-type" className="block text-[11px] font-semibold text-[#070B75] mb-1.5">
              Tipo de sanción *
            </label>
            <select
              id="sanction-type"
              name="type"
              data-testid="sanction-type-select"
              required
              value={createForm.type}
              onChange={(e) => setCreateForm({ ...createForm, type: e.target.value })}
              className="cbk-select w-full pl-3 py-2"
            >
              <option value="">{SELECT_PLACEHOLDER_LABEL}</option>
              {MANUAL_SANCTION_UI_OPTIONS.map((t) => (
                <option key={t.value} value={t.value}>
                  {t.label}
                </option>
              ))}
            </select>
          </div>

          <div>
            <label htmlFor="sanction-duration" className="block text-[11px] font-semibold text-[#070B75] mb-1">
              Duración (días) *
            </label>
            <input
              id="sanction-duration"
              data-testid="sanction-duration-input"
              type="number"
              min="1"
              max="365"
              required
              value={createForm.durationDays}
              onChange={(e) => setCreateForm({ ...createForm, durationDays: e.target.value })}
              className="w-full px-3 py-2 rounded-lg bg-[#FFFFFF] border border-[#D9DEEA] text-[#1F2937] focus:outline-none focus:ring-2 focus:ring-[#1C22CF]/30 focus:border-[#1C22CF]"
            />
          </div>

          <div>
            <label htmlFor="sanction-reason" className="block text-[11px] font-semibold text-[#070B75] mb-1">
              Motivo público *
            </label>
            <input
              id="sanction-reason"
              data-testid="sanction-reason-input"
              type="text"
              required
              placeholder="Ej: Uso indebido del mobiliario del cubículo"
              value={createForm.reason}
              onChange={(e) => setCreateForm({ ...createForm, reason: e.target.value })}
              className="w-full px-3 py-2 rounded-lg bg-[#FFFFFF] border border-[#D9DEEA] text-[#1F2937] placeholder-[#6B7280] focus:outline-none focus:ring-2 focus:ring-[#1C22CF]/30 focus:border-[#1C22CF]"
            />
          </div>

          <div className="flex items-end">
            <button
              type="submit"
              data-testid="btn-create-sanction"
              disabled={creating}
              className="w-full px-4 py-2 rounded-lg bg-[#DC2626] hover:opacity-90 text-white font-semibold inline-flex items-center justify-center gap-1.5 disabled:opacity-50"
            >
              {creating && <Loader2 className="w-3.5 h-3.5 animate-spin" />}
              <span>Aplicar sanción</span>
            </button>
          </div>
        </form>
      </div>

      {revokeSuccess && (
        <div
          data-testid="revoke-sanction-success"
          className="p-3.5 rounded-xl bg-[#16A34A]/10 border border-[#16A34A]/25 text-[#16A34A] text-xs font-semibold flex items-center gap-2"
        >
          <CheckCircle2 className="w-4 h-4 flex-shrink-0" />
          <span>{revokeSuccess}</span>
        </div>
      )}

      {/* Barra de Filtros y Búsqueda (HU042.16) */}
      <div className="bg-[#FFFFFF] rounded-xl border border-[#E2E6F0] p-4 grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-4 gap-3 text-xs shadow-2xs">
        <div>
          <label
            htmlFor="sanctions-search-input"
            className="block text-[11px] font-semibold text-[#070B75] uppercase tracking-wider mb-1"
          >
            Buscar
          </label>
          <div className="relative">
            <Search className="w-4 h-4 absolute left-3 top-2.5 text-[#6B7280] pointer-events-none" />
            <input
              id="sanctions-search-input"
              name="searchTerm"
              type="text"
              data-testid="sanctions-search-input"
              placeholder="Estudiante, carnet, correo o motivo..."
              value={searchTerm}
              onChange={(e) => setSearchTerm(e.target.value)}
              className="w-full pl-9 pr-3 py-2 bg-[#FFFFFF] border border-[#D9DEEA] rounded-lg text-[#1F2937] placeholder-[#6B7280] focus:outline-none focus:ring-2 focus:ring-[#1C22CF]/30 focus:border-[#1C22CF]"
            />
          </div>
        </div>

        <div>
          <label
            htmlFor="sanctions-filter-status"
            className="block text-[11px] font-semibold text-[#070B75] uppercase tracking-wider mb-1"
          >
            Estado
          </label>
          <select
            id="sanctions-filter-status"
            name="statusFilter"
            data-testid="sanctions-filter-status"
            value={statusFilter}
            onChange={(e) => setStatusFilter(e.target.value)}
            className="cbk-select w-full py-2 pl-3"
          >
            <option value="all">Todos los estados</option>
            <option value="active">Activas</option>
            <option value="expired">Expiradas</option>
            <option value="revoked">Revocadas</option>
          </select>
        </div>

        <div>
          <label
            htmlFor="sanctions-filter-type"
            className="block text-[11px] font-semibold text-[#070B75] uppercase tracking-wider mb-1"
          >
            Tipo de sanción
          </label>
          <select
            id="sanctions-filter-type"
            name="typeFilter"
            data-testid="sanctions-filter-type"
            value={typeFilter}
            onChange={(e) => setTypeFilter(e.target.value)}
            className="cbk-select w-full py-2 pl-3"
          >
            <option value="all">Todos los tipos</option>
            {Object.entries(SANCTION_TYPE_LABELS).map(([key, label]) => (
              <option key={key} value={key}>
                {label}
              </option>
            ))}
          </select>
        </div>

        <div>
          <label
            htmlFor="sanctions-filter-source"
            className="block text-[11px] font-semibold text-[#070B75] uppercase tracking-wider mb-1"
          >
            Origen
          </label>
          <select
            id="sanctions-filter-source"
            name="sourceFilter"
            data-testid="sanctions-filter-source"
            value={sourceFilter}
            onChange={(e) => setSourceFilter(e.target.value)}
            className="cbk-select w-full py-2 pl-3"
          >
            <option value="all">Todos los orígenes</option>
            <option value="automatic">Origen: Automática</option>
            <option value="admin">Origen: Administrativa</option>
          </select>
        </div>
      </div>

      {/* Tabla de Sanciones */}
      {loading ? (
        <div className="text-center py-12 text-[#6B7280]">
          <Loader2 className="w-8 h-8 animate-spin mx-auto text-[#1C22CF] mb-2" />
          <p className="text-xs">Cargando sanciones...</p>
        </div>
      ) : error ? (
        <div className="bg-[#DC2626]/10 border border-[#DC2626]/25 p-6 rounded-xl text-center text-[#DC2626] text-xs font-semibold">
          <p>{error}</p>
        </div>
      ) : (
        <div className="bg-[#FFFFFF] rounded-2xl border border-[#E2E6F0] overflow-hidden shadow-sm">
          {filteredSanctions.length === 0 ? (
            <div data-testid="sanctions-empty-state" className="p-10 text-center text-[#6B7280] text-xs">
              No se encontraron sanciones registradas con los filtros seleccionados.
            </div>
          ) : (
            <div className="overflow-x-auto">
              <table className="w-full text-left text-xs text-[#1F2937]">
                <thead className="bg-[#F3F5FA] border-b border-[#E2E6F0] text-[11px] font-bold text-[#070B75] uppercase tracking-wider">
                  <tr>
                    <th className="py-3.5 px-4">Estudiante</th>
                    <th className="py-3.5 px-4">Tipo y Origen</th>
                    <th className="py-3.5 px-4">Motivo</th>
                    <th className="py-3.5 px-4">Vigencia (El Salvador)</th>
                    <th className="py-3.5 px-4">Estado</th>
                    <th className="py-3.5 px-4 text-right">Acciones</th>
                  </tr>
                </thead>
                <tbody className="divide-y divide-[#E2E6F0]">
                  {filteredSanctions.map((s) => (
                    <tr key={s.id} data-testid={`sanction-row-${s.id}`} className="hover:bg-[#F7F8FC] transition-colors">
                      <td className="py-3.5 px-4">
                        <div className="font-bold text-[#1F2937]">{s.student_name}</div>
                        {(s.student_codigo || s.student_email) && (
                          <div className="text-[11px] text-[#6B7280] font-mono">
                            {s.student_codigo || s.student_email}
                          </div>
                        )}
                      </td>

                      <td className="py-3.5 px-4">
                        <div className="font-semibold text-[#1F2937]">Tipo: {s.type_label}</div>
                        <div className="text-[11px] text-[#1C22CF] font-medium">
                          Origen: {s.source_label}
                          {s.no_show_count ? ` (${s.no_show_count} No-Shows)` : ''}
                        </div>
                      </td>

                      <td className="py-3.5 px-4 max-w-xs">
                        <p className="text-[#1F2937]">{s.reason}</p>
                        {s.status === SANCTION_STATUSES.REVOKED && s.revocation_reason && (
                          <p className="text-[11px] text-[#D97706] mt-1 font-medium">
                            Revocada: "{s.revocation_reason}"
                          </p>
                        )}
                      </td>

                      <td className="py-3.5 px-4 font-mono text-[11px] text-[#6B7280]">
                        <div>Inicio: {s.starts_at_sv || s.starts_at}</div>
                        <div>Fin: {s.ends_at_sv || s.ends_date_sv}</div>
                      </td>

                      <td className="py-3.5 px-4">{renderStatusBadge(s.status)}</td>

                      <td className="py-3.5 px-4 text-right">
                        <button
                          type="button"
                          data-testid={`btn-manage-sanction-${s.id}`}
                          onClick={() => {
                            setSelectedSanction(s);
                            setRevocationReason('');
                            setRevokeError(null);
                          }}
                          className="inline-flex items-center gap-1.5 px-3 py-1.5 rounded-lg bg-[#FFFFFF] hover:bg-[#EEF1F8] text-[#070B75] border border-[#D9DEEA] text-xs font-semibold transition-colors"
                        >
                          <Eye className="w-3.5 h-3.5 text-[#1C22CF]" />
                          <span>{s.status === SANCTION_STATUSES.ACTIVE ? 'Ver / Revocar' : 'Ver detalle'}</span>
                        </button>
                      </td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
          )}
        </div>
      )}

      {/* Modal de Detalle y Revocación de Sanción (HU042.11, HU042.16) */}
      {selectedSanction && (
        <div
          data-testid="admin-sanction-detail-modal"
          className="fixed inset-0 z-50 bg-[#070B75]/35 backdrop-blur-xs flex items-center justify-center p-4"
        >
          <div className="bg-[#FFFFFF] border border-[#E2E6F0] rounded-2xl max-w-lg w-full p-6 space-y-4 shadow-xl text-xs">
            <div className="flex items-center justify-between border-b border-[#E2E6F0] pb-3">
              <h3 className="text-base font-bold text-[#070B75] flex items-center gap-2">
                <ShieldAlert className="w-5 h-5 text-[#DC2626]" />
                <span>Detalle de Sanción</span>
              </h3>
              <button
                type="button"
                onClick={() => setSelectedSanction(null)}
                className="p-1.5 rounded-lg bg-[#EEF1F8] text-[#6B7280] hover:text-[#070B75]"
              >
                <X className="w-4 h-4" />
              </button>
            </div>

            <div className="space-y-2 bg-[#F7F8FC] p-4 rounded-xl border border-[#E2E6F0] text-[#1F2937]">
              <div>
                <span className="text-[#6B7280]">Estudiante:</span>{' '}
                <strong className="text-[#070B75]">{selectedSanction.student_name}</strong>{' '}
                {selectedSanction.student_codigo ? `(${selectedSanction.student_codigo})` : ''}
              </div>
              <div>
                <span className="text-[#6B7280]">Tipo:</span>{' '}
                <strong className="text-[#1F2937]">{selectedSanction.type_label}</strong>
              </div>
              <div>
                <span className="text-[#6B7280]">Origen:</span>{' '}
                <strong className="text-[#1C22CF]">{selectedSanction.source_label}</strong>
              </div>
              <div>
                <span className="text-[#6B7280]">Motivo:</span>{' '}
                <span className="text-[#1F2937]">{selectedSanction.reason}</span>
              </div>
              <div>
                <span className="text-[#6B7280]">Vigencia:</span>{' '}
                <span className="font-mono">
                  {selectedSanction.starts_at_sv} → {selectedSanction.ends_at_sv}
                </span>
              </div>
              <div>
                <span className="text-[#6B7280]">Estado actual:</span>{' '}
                {renderStatusBadge(selectedSanction.status)}
              </div>
              {selectedSanction.status === SANCTION_STATUSES.REVOKED && (
                <div className="pt-2 border-t border-[#E2E6F0] text-[#D97706]">
                  <strong>Motivo de revocación:</strong> {selectedSanction.revocation_reason}
                  {selectedSanction.revoked_at_sv && (
                    <span className="block text-[11px] text-[#6B7280]">
                      Revocada el: {selectedSanction.revoked_at_sv}
                    </span>
                  )}
                </div>
              )}
            </div>

            {selectedSanction.status === SANCTION_STATUSES.ACTIVE && (
              <form onSubmit={handleRevokeSanction} className="space-y-3 pt-2 border-t border-[#E2E6F0]">
                <h4 className="font-bold text-[#070B75]">Revocar sanción activa</h4>
                <p className="text-[11px] text-[#6B7280]">
                  La sanción no se eliminará físicamente; quedará registrada como revocada con trazabilidad en auditoría.
                </p>

                {revokeError && (
                  <div
                    data-testid="revoke-sanction-error"
                    className="p-2.5 rounded-lg bg-[#DC2626]/10 border border-[#DC2626]/25 text-[#DC2626] font-semibold"
                  >
                    {revokeError}
                  </div>
                )}

                <div>
                  <label htmlFor="revoke-reason" className="block text-[11px] font-semibold text-[#070B75] mb-1">
                    Motivo de revocación *
                  </label>
                  <textarea
                    id="revoke-reason"
                    data-testid="revoke-reason-input"
                    rows={2}
                    required
                    placeholder="Indica el motivo por el cual se levanta anticipadamente esta sanción..."
                    value={revocationReason}
                    onChange={(e) => setRevocationReason(e.target.value)}
                    className="w-full px-3 py-2 rounded-lg bg-[#FFFFFF] border border-[#D9DEEA] text-[#1F2937] focus:outline-none focus:ring-2 focus:ring-[#1C22CF]/30 focus:border-[#1C22CF]"
                  />
                </div>

                <div className="flex items-center justify-end gap-2">
                  <button
                    type="button"
                    onClick={() => setSelectedSanction(null)}
                    className="px-3.5 py-2 rounded-lg bg-[#FFFFFF] hover:bg-[#EEF1F8] text-[#070B75] border border-[#D9DEEA] font-semibold"
                  >
                    Cerrar
                  </button>
                  <button
                    type="submit"
                    data-testid="btn-confirm-revoke-sanction"
                    disabled={revoking}
                    className="px-4 py-2 rounded-lg bg-[#D97706] hover:opacity-90 text-white font-semibold inline-flex items-center gap-1.5 disabled:opacity-50"
                  >
                    {revoking && <Loader2 className="w-3.5 h-3.5 animate-spin" />}
                    <span>Confirmar revocación</span>
                  </button>
                </div>
              </form>
            )}
          </div>
        </div>
      )}
    </div>
  );
}
