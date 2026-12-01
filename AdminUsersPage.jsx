import React, { useState, useEffect } from 'react';
import { getAllUsersAdmin } from '../../services/adminService';
import {
  getAdminStudentRecord,
  STUDENT_RECORD_EMPTY_RESERVATIONS_MESSAGE,
} from '../../services/studentRecordService';
import {
  Users,
  Search,
  Shield,
  GraduationCap,
  RefreshCw,
  Loader2,
  Calendar,
  Mail,
  IdCard,
  AlertTriangle,
  FileText,
  X,
  CheckCircle2,
  Clock,
} from 'lucide-react';

export default function AdminUsersPage() {
  const [users, setUsers] = useState([]);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState(null);
  const [searchTerm, setSearchTerm] = useState('');
  const [roleFilter, setRoleFilter] = useState('all');

  // HU036: Expediente / Resumen del estudiante para administrador (Modal)
  const [selectedStudent, setSelectedStudent] = useState(null);
  const [selectedUserId, setSelectedUserId] = useState(null);
  const [recordModalOpen, setRecordModalOpen] = useState(false);
  const [studentRecord, setStudentRecord] = useState(null);
  const [recordLoading, setRecordLoading] = useState(false);
  const [recordError, setRecordError] = useState(null);
  const [recordStartDate, setRecordStartDate] = useState('');
  const [recordEndDate, setRecordEndDate] = useState('');
  const [recordActiveTab, setRecordActiveTab] = useState('resumen');

  const handleCloseStudentRecord = () => {
    setRecordModalOpen(false);
    setSelectedUserId(null);
    setSelectedStudent(null);
    setStudentRecord(null);
    setRecordError(null);
  };

  const handleOpenStudentRecord = async (userId, overrides = {}) => {
    const rawTargetId = userId ?? selectedUserId;
    const targetId = rawTargetId ? String(rawTargetId).trim() : null;
    if (!targetId) return;

    const studentCandidate =
      overrides.student ||
      users.find((item) => String(item?.id || item?.user_id || '').trim() === targetId) ||
      selectedStudent ||
      { id: targetId, user_id: targetId };

    if (targetId !== selectedUserId) {
      setRecordActiveTab('resumen');
      setStudentRecord(null);
    }

    // Establecer primero el estudiante y luego abrir el modal inmediatamente
    setSelectedStudent(studentCandidate);
    setSelectedUserId(targetId);
    setRecordModalOpen(true);
    setRecordLoading(true);
    setRecordError(null);

    const res = await getAdminStudentRecord({
      userId: targetId,
      startDate: (overrides.startDate ?? recordStartDate) || null,
      endDate: (overrides.endDate ?? recordEndDate) || null,
    });

    if (!res.success) {
      setRecordError(res.error);
      setStudentRecord(null);
    } else {
      setStudentRecord(res.data);
    }
    setRecordLoading(false);
  };

  useEffect(() => {
    if (!recordModalOpen) return undefined;
    const onKeyDown = (e) => {
      if (e.key === 'Escape') {
        handleCloseStudentRecord();
      }
    };
    window.addEventListener('keydown', onKeyDown);
    return () => window.removeEventListener('keydown', onKeyDown);
  }, [recordModalOpen]);

  const loadUsers = async () => {
    setLoading(true);
    setError(null);
    const res = await getAllUsersAdmin();
    if (res.success) {
      setUsers(res.data);
    } else {
      setError(res.error || 'Error al consultar usuarios.');
    }
    setLoading(false);
  };

  useEffect(() => {
    loadUsers();
  }, []);

  const filteredUsers = users.filter((u) => {
    const term = searchTerm.toLowerCase();
    const fullName = `${u.nombres || ''} ${u.apellidos || ''} ${u.nombre || ''}`.toLowerCase();
    const code = (u.codigo || '').toLowerCase();
    const email = (u.email || u.correo || '').toLowerCase();
    const matchesSearch = fullName.includes(term) || code.includes(term) || email.includes(term);

    const matchesRole =
      roleFilter === 'all' ||
      (roleFilter === 'admin' && (u.role === 'admin' || u.role === 'administrador')) ||
      (roleFilter === 'student' && (u.role === 'student' || u.role === 'estudiante'));

    return matchesSearch && matchesRole;
  });

  return (
    <div className="space-y-6 animate-fadeIn">
      {/* Banner */}
      <div className="bg-[#FFFFFF] rounded-2xl border border-[#E2E6F0] p-6 flex flex-col sm:flex-row sm:items-center justify-between gap-4 shadow-sm">
        <div>
          <h1 className="text-xl sm:text-2xl font-bold text-[#070B75] tracking-tight flex items-center gap-2.5">
            <Users className="w-6 h-6 text-[#1C22CF]" />
            <span>Directorio de Usuarios Universitarios</span>
          </h1>
          <p className="text-[#6B7280] text-xs sm:text-sm mt-1">
            Consulta los estudiantes y administradores registrados con autenticación institucional.
          </p>
        </div>

        <button
          onClick={loadUsers}
          className="inline-flex items-center gap-2 px-3.5 py-2 rounded-lg bg-[#FFFFFF] hover:bg-[#EEF1F8] text-[#070B75] text-xs font-semibold border border-[#D9DEEA] transition-colors self-start sm:self-auto"
        >
          <RefreshCw className="w-3.5 h-3.5 text-[#1C22CF]" />
          <span>Actualizar</span>
        </button>
      </div>

      {/* Barra de Filtros */}
      <div className="bg-[#FFFFFF] rounded-xl border border-[#E2E6F0] p-4 flex flex-col sm:flex-row sm:items-end gap-3 shadow-2xs text-xs">
        <div className="flex-1 min-w-0">
          <label
            htmlFor="admin-users-search"
            className="block text-[11px] font-semibold text-[#070B75] uppercase tracking-wider mb-1"
          >
            Buscar usuario
          </label>
          <div className="relative">
            <Search className="w-4 h-4 absolute left-3 top-2.5 text-[#6B7280] pointer-events-none" />
            <input
              id="admin-users-search"
              name="searchTerm"
              type="text"
              placeholder="Buscar por nombre, código estudiantil o correo..."
              value={searchTerm}
              onChange={(e) => setSearchTerm(e.target.value)}
              className="w-full pl-9 pr-3 py-2 bg-[#FFFFFF] border border-[#D9DEEA] rounded-lg text-[#1F2937] placeholder-[#6B7280] focus:outline-none focus:ring-2 focus:ring-[#1C22CF]/30 focus:border-[#1C22CF]"
            />
          </div>
        </div>

        <div className="sm:w-52">
          <label
            htmlFor="admin-users-role-filter"
            className="block text-[11px] font-semibold text-[#070B75] uppercase tracking-wider mb-1"
          >
            Rol asignado
          </label>
          <select
            id="admin-users-role-filter"
            name="roleFilter"
            data-testid="admin-users-role-filter"
            value={roleFilter}
            onChange={(e) => setRoleFilter(e.target.value)}
            className="cbk-select w-full py-2 pl-3"
          >
            <option value="all">Todos los roles</option>
            <option value="student">Estudiantes</option>
            <option value="admin">Administradores</option>
          </select>
        </div>
      </div>

      {loading && (
        <div className="text-center py-12 text-[#6B7280]">
          <Loader2 className="w-8 h-8 animate-spin mx-auto text-[#1C22CF] mb-2" />
          <p className="text-xs">Cargando directorio de usuarios...</p>
        </div>
      )}

      {!loading && error && (
        <div className="bg-[#DC2626]/10 border border-[#DC2626]/25 p-6 rounded-xl text-center text-[#DC2626] text-xs font-semibold">
          <p>{error}</p>
        </div>
      )}

      {/* Tabla de Usuarios */}
      {!loading && !error && (
        <div className="bg-[#FFFFFF] rounded-2xl border border-[#E2E6F0] overflow-hidden shadow-sm">
          <div className="overflow-x-auto">
            <table className="w-full text-left text-xs text-[#1F2937]">
              <thead className="bg-[#F3F5FA] border-b border-[#E2E6F0] text-[11px] font-bold text-[#070B75] uppercase tracking-wider">
                <tr>
                  <th className="py-3.5 px-4">Usuario</th>
                  <th className="py-3.5 px-4">Código / Carnet</th>
                  <th className="py-3.5 px-4">Correo Institucional</th>
                  <th className="py-3.5 px-4">Rol Asignado</th>
                  <th className="py-3.5 px-4">Estado de Reservas</th>
                  <th className="py-3.5 px-4">Fecha de Registro</th>
                  <th className="py-3.5 px-4 text-right">Expediente</th>
                </tr>
              </thead>
              <tbody className="divide-y divide-[#E2E6F0]">
                {filteredUsers.map((u) => {
                  const userId = u.id || u.user_id;
                  const fullName =
                    (u.nombres && u.apellidos)
                      ? `${u.nombres} ${u.apellidos}`
                      : u.nombre || 'Usuario';
                  const isAdmin = u.role === 'admin' || u.role === 'administrador';

                  return (
                    <tr key={userId} className="hover:bg-[#F7F8FC] transition-colors">
                      <td className="py-3.5 px-4">
                        <div className="font-bold text-[#1F2937] text-sm">{fullName}</div>
                        <div className="text-[10px] text-[#6B7280] font-mono">ID: {userId?.slice(0, 8)}</div>
                      </td>

                      <td className="py-3.5 px-4">
                        {u.codigo ? (
                          <span className="font-mono font-semibold text-[#070B75] bg-[#EEF1F8] px-2 py-0.5 rounded border border-[#D9DEEA]">
                            {u.codigo}
                          </span>
                        ) : (
                          <span className="text-[#6B7280] italic">No asignado</span>
                        )}
                      </td>

                      <td className="py-3.5 px-4 font-mono text-[#1F2937]">
                        {u.email || u.correo || '--'}
                      </td>

                      <td className="py-3.5 px-4">
                        {isAdmin ? (
                          <span className="inline-flex items-center gap-1.5 px-2.5 py-0.5 rounded-full text-xs font-semibold bg-[#D97706]/10 text-[#D97706] border border-[#D97706]/25">
                            <Shield className="w-3 h-3 text-[#D97706]" />
                            <span>Administrador</span>
                          </span>
                        ) : (
                          <span className="inline-flex items-center gap-1.5 px-2.5 py-0.5 rounded-full text-xs font-semibold bg-[#1C22CF]/10 text-[#1C22CF] border border-[#1C22CF]/20">
                            <GraduationCap className="w-3.5 h-3.5 text-[#1C22CF]" />
                            <span>Estudiante</span>
                          </span>
                        )}
                      </td>

                      <td className="py-3.5 px-4">
                        {u.activeRestriction?.restricted ? (
                          <div
                            data-testid={`user-restriction-badge-${userId}`}
                            className="flex flex-col items-start gap-0.5"
                          >
                            <span className="inline-flex items-center gap-1 px-2.5 py-0.5 rounded-full text-[11px] font-bold bg-[#DC2626]/10 text-[#DC2626] border border-[#DC2626]/25">
                              <AlertTriangle className="w-3 h-3 text-[#DC2626]" />
                              <span>Restricción activa</span>
                            </span>
                            <span className="text-[10px] text-[#DC2626] font-mono">
                              Hasta: {u.activeRestriction.ends_at_sv}
                            </span>
                          </div>
                        ) : (
                          <span
                            data-testid={`user-restriction-ok-${userId}`}
                            className="inline-flex items-center px-2 py-0.5 rounded-full text-[11px] font-semibold bg-[#16A34A]/10 text-[#16A34A] border border-[#16A34A]/25"
                          >
                            Habilitado
                          </span>
                        )}
                      </td>

                      <td className="py-3.5 px-4 text-[#6B7280]">
                        {u.created_at ? new Date(u.created_at).toLocaleDateString() : '--'}
                      </td>

                      <td className="py-3.5 px-4 text-right">
                        {isAdmin ? (
                          <span
                            data-testid={`student-record-not-applicable-${userId}`}
                            className="text-[11px] text-[#6B7280] italic"
                          >
                            Solo estudiantes
                          </span>
                        ) : (
                          <button
                            type="button"
                            disabled={!userId}
                            data-testid={`btn-open-student-record-${userId}`}
                            onClick={(e) => {
                              e.stopPropagation();
                              handleOpenStudentRecord(userId, { student: u });
                            }}
                            className="inline-flex items-center gap-1.5 px-3 py-1.5 rounded-lg bg-[#1C22CF] hover:bg-[#161BB0] text-white text-xs font-semibold transition-colors cursor-pointer disabled:opacity-50 shadow-2xs"
                          >
                            <FileText className="w-3.5 h-3.5" />
                            <span>Ver expediente</span>
                          </button>
                        )}
                      </td>
                    </tr>
                  );
                })}
              </tbody>
            </table>
          </div>
        </div>
      )}

      {/* MODAL HU036: EXPEDIENTE DEL ESTUDIANTE */}
      {recordModalOpen && selectedUserId && (
        <div
          role="dialog"
          aria-modal="true"
          aria-label="Expediente del estudiante"
          data-testid="admin-student-record-modal"
          onClick={handleCloseStudentRecord}
          className="fixed inset-0 z-50 flex items-center justify-center p-3 sm:p-6 bg-[#070B75]/35 backdrop-blur-xs animate-fadeIn"
        >
          <div
            data-testid="admin-student-record-section"
            onClick={(e) => e.stopPropagation()}
            className="bg-[#FFFFFF] rounded-2xl border border-[#E2E6F0] max-w-5xl w-full max-h-[90vh] overflow-y-auto p-5 sm:p-6 shadow-2xl space-y-5"
          >
            <div className="flex items-center justify-between border-b border-[#E2E6F0] pb-4 sticky top-0 bg-[#FFFFFF] z-10">
              <div>
                <h2 className="text-base font-bold text-[#070B75] flex items-center gap-2">
                  <FileText className="w-4 h-4 text-[#1C22CF]" />
                  <span>Expediente del estudiante</span>
                </h2>
                <p className="text-xs text-[#6B7280] mt-0.5">
                  Resumen integral de identidad institucional, reservas, asistencia, No-Show y restricciones temporales.
                </p>
              </div>
              <button
                type="button"
                data-testid="btn-close-student-record"
                onClick={handleCloseStudentRecord}
                className="p-1.5 rounded-lg bg-[#EEF1F8] hover:bg-[#D9DEEA]/60 text-[#070B75] border border-[#D9DEEA] transition-colors"
                title="Cerrar expediente"
              >
                <X className="w-4 h-4" />
              </button>
            </div>

            {recordError && (
              <div
                data-testid="student-record-error"
                className="p-3 rounded-lg bg-[#DC2626]/10 border border-[#DC2626]/25 text-[#DC2626] text-xs font-semibold"
              >
                {recordError}
              </div>
            )}

            {recordLoading ? (
              <div
                data-testid="student-record-loading"
                className="py-10 text-center text-[#6B7280] text-xs flex items-center justify-center gap-2"
              >
                <Loader2 className="w-4 h-4 animate-spin text-[#1C22CF]" />
                <span>Consultando expediente del estudiante...</span>
              </div>
            ) : studentRecord ? (
              <div className="space-y-5 text-xs">
                {/* 1. Información general (HU036.1) */}
                <div
                  data-testid="student-record-identity"
                  className="p-4 rounded-xl bg-[#F7F8FC] border border-[#E2E6F0] flex flex-col sm:flex-row sm:items-center justify-between gap-4"
                >
                  <div className="space-y-1">
                    <div className="flex items-center gap-2 flex-wrap">
                      <span className="text-base font-bold text-[#070B75]">
                        {studentRecord.student?.nombre || 'Estudiante'}
                      </span>
                      {studentRecord.student?.codigo && (
                        <span className="px-2 py-0.5 rounded bg-[#EEF1F8] border border-[#D9DEEA] font-mono text-[#070B75] font-semibold">
                          {studentRecord.student.codigo}
                        </span>
                      )}
                      <span className="px-2 py-0.5 rounded bg-[#1C22CF]/10 border border-[#1C22CF]/20 text-[#1C22CF] font-semibold">
                        Rol: {studentRecord.student?.role || 'student'}
                      </span>
                    </div>
                    <p className="text-[#6B7280] font-mono">
                      Correo: {studentRecord.student?.email || 'No registrado'} • ID: {studentRecord.student?.user_id}
                    </p>
                  </div>

                  {studentRecord.summary?.has_active_restriction &&
                    studentRecord.summary?.active_restriction && (
                      <div
                        data-testid="student-record-active-restriction-banner"
                        className="px-3.5 py-2 rounded-lg bg-[#DC2626]/10 border border-[#DC2626]/25 text-[#DC2626]"
                      >
                        <strong className="block text-[#DC2626]">Restricción activa actual</strong>
                        <span>
                          Hasta:{' '}
                          {studentRecord.summary.active_restriction.ends_at_sv ||
                            studentRecord.summary.active_restriction.ends_at}
                        </span>
                      </div>
                    )}
                </div>

                {/* 2. Resumen KPIs (HU036.2 & HU036.6) */}
                <div className="grid grid-cols-2 sm:grid-cols-5 lg:grid-cols-10 gap-2.5">
                  <div className="p-3 rounded-xl bg-[#F7F8FC] border border-[#E2E6F0]">
                    <span className="text-[11px] text-[#6B7280] block">Total</span>
                    <strong data-testid="stu-kpi-total" className="text-base text-[#070B75]">
                      {studentRecord.summary?.total_reservations ?? 0}
                    </strong>
                  </div>
                  <div className="p-3 rounded-xl bg-[#F7F8FC] border border-[#D97706]/25">
                    <span className="text-[11px] text-[#D97706] block">Pendientes</span>
                    <strong data-testid="stu-kpi-pending" className="text-base text-[#070B75]">
                      {studentRecord.summary?.pending ?? 0}
                    </strong>
                  </div>
                  <div className="p-3 rounded-xl bg-[#F7F8FC] border border-[#16A34A]/25">
                    <span className="text-[11px] text-[#16A34A] block">Confirmadas</span>
                    <strong data-testid="stu-kpi-confirmed" className="text-base text-[#070B75]">
                      {studentRecord.summary?.confirmed ?? 0}
                    </strong>
                  </div>
                  <div className="p-3 rounded-xl bg-[#F7F8FC] border border-[#E2E6F0]">
                    <span className="text-[11px] text-[#6B7280] block">Completadas</span>
                    <strong data-testid="stu-kpi-completed" className="text-base text-[#070B75]">
                      {studentRecord.summary?.completed ?? 0}
                    </strong>
                  </div>
                  <div className="p-3 rounded-xl bg-[#F7F8FC] border border-[#DC2626]/25">
                    <span className="text-[11px] text-[#DC2626] block">Canceladas</span>
                    <strong data-testid="stu-kpi-cancelled" className="text-base text-[#070B75]">
                      {studentRecord.summary?.cancelled ?? 0}
                    </strong>
                  </div>
                  <div className="p-3 rounded-xl bg-[#F7F8FC] border border-[#D97706]/25">
                    <span className="text-[11px] text-[#D97706] block">No-Show</span>
                    <strong data-testid="stu-kpi-noshow" className="text-base text-[#070B75]">
                      {studentRecord.summary?.no_show ?? 0}
                    </strong>
                  </div>
                  <div className="p-3 rounded-xl bg-[#F7F8FC] border border-[#2563EB]/25">
                    <span className="text-[11px] text-[#2563EB] block">Check-in</span>
                    <strong data-testid="stu-kpi-checkin" className="text-base text-[#070B75]">
                      {studentRecord.summary?.checked_in_count ?? 0}
                    </strong>
                  </div>
                  <div className="p-3 rounded-xl bg-[#F7F8FC] border border-[#2563EB]/25">
                    <span className="text-[11px] text-[#2563EB] block">Check-out</span>
                    <strong data-testid="stu-kpi-checkout" className="text-base text-[#070B75]">
                      {studentRecord.summary?.checked_out_count ?? 0}
                    </strong>
                  </div>
                  <div className="p-3 rounded-xl bg-[#F7F8FC] border border-[#16A34A]/25">
                    <span className="text-[11px] text-[#16A34A] block">Activas (HU024)</span>
                    <strong data-testid="stu-kpi-active-res" className="text-base text-[#070B75]">
                      {studentRecord.summary?.active_reservations_count ?? 0}
                    </strong>
                  </div>
                  <div className="p-3 rounded-xl bg-[#F7F8FC] border border-[#1C22CF]/20">
                    <span className="text-[11px] text-[#1C22CF] block">Restricciones</span>
                    <strong data-testid="stu-kpi-restrictions" className="text-base text-[#070B75]">
                      {studentRecord.summary?.restrictions_count ?? 0}
                    </strong>
                  </div>
                </div>

                {/* Resumen de Sanciones del Estudiante (HU036 + HU042.17) */}
                {studentRecord.sanctions_summary && (
                  <div
                    data-testid="student-record-sanctions-summary"
                    className="p-3.5 rounded-xl bg-[#EEF1F8] border border-[#D9DEEA] flex flex-wrap items-center justify-between gap-3 text-xs"
                  >
                    <span className="font-bold text-[#070B75]">
                      Sanciones y No-Show (HU042):
                    </span>
                    <div className="flex flex-wrap items-center gap-3 text-[#6B7280]">
                      <span>
                        Inasistencias ventana actual:{' '}
                        <strong className="text-[#D97706]">
                          {studentRecord.sanctions_summary.no_show_count_current_window ?? 0} de{' '}
                          {studentRecord.sanctions_summary.no_show_threshold ?? 3}
                        </strong>
                      </span>
                      <span>
                        Total sanciones:{' '}
                        <strong className="text-[#070B75]">{studentRecord.sanctions_summary.total ?? 0}</strong>
                      </span>
                      <span>
                        Activas:{' '}
                        <strong className="text-[#DC2626]">{studentRecord.sanctions_summary.active ?? 0}</strong>
                      </span>
                      <span>
                        Expiradas:{' '}
                        <strong className="text-[#1F2937]">{studentRecord.sanctions_summary.expired ?? 0}</strong>
                      </span>
                      <span>
                        Revocadas:{' '}
                        <strong className="text-[#D97706]">{studentRecord.sanctions_summary.revoked ?? 0}</strong>
                      </span>
                    </div>
                  </div>
                )}

                {/* Resumen de Incidencias del Estudiante (HU039.15) */}
                {studentRecord.incidents_summary && (
                  <div
                    data-testid="student-record-incidents-summary"
                    className="p-3.5 rounded-xl bg-[#EEF1F8] border border-[#D9DEEA] flex flex-wrap items-center justify-between gap-3 text-xs"
                  >
                    <span className="font-bold text-[#070B75]">
                      Incidencias reportadas (HU039):
                    </span>
                    <div className="flex flex-wrap items-center gap-3 text-[#6B7280]">
                      <span>
                        Total: <strong className="text-[#070B75]">{studentRecord.incidents_summary.total ?? 0}</strong>
                      </span>
                      <span>
                        Abiertas: <strong className="text-[#D97706]">{studentRecord.incidents_summary.open ?? 0}</strong>
                      </span>
                      <span>
                        En progreso: <strong className="text-[#2563EB]">{studentRecord.incidents_summary.in_progress ?? 0}</strong>
                      </span>
                      <span>
                        Resueltas: <strong className="text-[#16A34A]">{studentRecord.incidents_summary.resolved ?? 0}</strong>
                      </span>
                      <span>
                        Cerradas: <strong className="text-[#6B7280]">{studentRecord.incidents_summary.closed ?? 0}</strong>
                      </span>
                    </div>
                  </div>
                )}

                {/* Pestañas de secciones del expediente (HU036.11) */}
                <div className="flex flex-wrap gap-2 border-b border-[#E2E6F0] pb-2">
                  {[
                    { id: 'resumen', label: 'Resumen y Reservas' },
                    { id: 'asistencia', label: 'Asistencia' },
                    {
                      id: 'restricciones',
                      label: `Restricciones (${Array.isArray(studentRecord.restrictions) ? studentRecord.restrictions.length : 0})`,
                    },
                  ].map((tab) => (
                    <button
                      key={tab.id}
                      type="button"
                      data-testid={`student-record-tab-${tab.id}`}
                      onClick={() => setRecordActiveTab(tab.id)}
                      className={`px-3 py-1.5 rounded-lg text-xs font-semibold transition-colors ${
                        recordActiveTab === tab.id
                          ? 'bg-[#1C22CF] text-white'
                          : 'bg-[#FFFFFF] text-[#070B75] hover:bg-[#EEF1F8] border border-[#D9DEEA]'
                      }`}
                    >
                      {tab.label}
                    </button>
                  ))}
                </div>

                {/* Contenido de Reservas / Asistencia */}
                {(recordActiveTab === 'resumen' || recordActiveTab === 'asistencia') && (
                  <>
                    {Array.isArray(studentRecord.active_reservations) &&
                      studentRecord.active_reservations.length > 0 && (
                        <div
                          data-testid="student-record-active-reservations"
                          className="p-3.5 rounded-xl bg-[#16A34A]/5 border border-[#16A34A]/25 space-y-2"
                        >
                          <strong className="text-[#16A34A] block text-[11px] uppercase tracking-wider">
                            Reservas activas vigentes ({studentRecord.active_reservations.length})
                          </strong>
                          <div className="grid grid-cols-1 sm:grid-cols-2 gap-2">
                            {studentRecord.active_reservations.map((ar) => (
                              <div
                                key={ar.id}
                                className="p-2.5 rounded-lg bg-[#FFFFFF] border border-[#E2E6F0] flex items-center justify-between gap-2"
                              >
                                <div>
                                  <span className="font-semibold text-[#1F2937] block">
                                    {ar.cubiculo_nombre} ({ar.cubiculo_codigo})
                                  </span>
                                  <span className="text-[11px] text-[#6B7280]">
                                    {ar.fecha} • {ar.hora_inicio} - {ar.hora_fin}
                                  </span>
                                </div>
                                <span className="px-2 py-0.5 rounded bg-[#16A34A]/10 text-[#16A34A] border border-[#16A34A]/25 font-semibold">
                                  {ar.estado}
                                </span>
                              </div>
                            ))}
                          </div>
                        </div>
                      )}

                    {studentRecord.isEmpty ||
                    !Array.isArray(studentRecord.reservations) ||
                    studentRecord.reservations.length === 0 ? (
                      <div
                        data-testid="student-record-empty"
                        className="p-6 text-center text-[#6B7280] bg-[#F7F8FC] rounded-xl border border-[#E2E6F0]"
                      >
                        {STUDENT_RECORD_EMPTY_RESERVATIONS_MESSAGE}
                      </div>
                    ) : (
                      <div className="overflow-x-auto rounded-xl border border-[#E2E6F0]">
                        <table className="w-full text-left text-xs text-[#1F2937]">
                          <thead className="bg-[#F3F5FA] border-b border-[#E2E6F0] text-[11px] font-bold text-[#070B75] uppercase">
                            <tr>
                              <th className="py-2.5 px-3">Cubículo / Ubicación</th>
                              <th className="py-2.5 px-3">Fecha y Horario</th>
                              <th className="py-2.5 px-3">Estado</th>
                              <th className="py-2.5 px-3">Check-in / Check-out / No-Show</th>
                            </tr>
                          </thead>
                          <tbody className="divide-y divide-[#E2E6F0]">
                            {studentRecord.reservations.map((r) => (
                              <tr key={r.id} className="hover:bg-[#F7F8FC]">
                                <td className="py-2.5 px-3 font-semibold text-[#1F2937]">
                                  {r.cubiculo_nombre} ({r.cubiculo_codigo}) • {r.edificio} / {r.piso}
                                </td>
                                <td className="py-2.5 px-3 text-[#6B7280]">
                                  {r.fecha} ({r.hora_inicio} - {r.hora_fin})
                                </td>
                                <td className="py-2.5 px-3">
                                  <div className="font-medium text-[#070B75]">{r.estado}</div>
                                  {r.estado === 'cancelled' && (
                                    <div className="text-[11px] text-[#DC2626] mt-0.5">
                                      <span>{r.cancelled_by_label || 'Cancelada'}</span>
                                      {r.cancellation_reason_label && (
                                        <span className="block text-[#1F2937]">
                                          Motivo: {r.cancellation_reason_label}
                                        </span>
                                      )}
                                      {r.cancellation_note && (
                                        <span className="block text-[#6B7280] italic">
                                          Nota: "{r.cancellation_note}"
                                        </span>
                                      )}
                                    </div>
                                  )}
                                </td>
                                <td className="py-2.5 px-3 text-[#6B7280]">
                                  {r.is_no_show
                                    ? `No-Show (${r.no_show_at_sv || r.no_show_at})`
                                    : r.checked_out_at
                                    ? `In: ${r.checked_in_at_sv || 'Sí'} | Out: ${r.checked_out_at_sv || 'Sí'}`
                                    : r.checked_in_at
                                    ? `In: ${r.checked_in_at_sv || 'Sí'}`
                                    : 'Sin marca'}
                                </td>
                              </tr>
                            ))}
                          </tbody>
                        </table>
                      </div>
                    )}
                  </>
                )}

                {/* Contenido de Restricciones (HU036.5) */}
                {recordActiveTab === 'restricciones' && (
                  <div className="space-y-2">
                    {!Array.isArray(studentRecord.restrictions) ||
                    studentRecord.restrictions.length === 0 ? (
                      <p className="text-[#6B7280] text-center py-4">
                        El estudiante no tiene restricciones temporales registradas.
                      </p>
                    ) : (
                      studentRecord.restrictions.map((ur) => (
                        <div
                          key={ur.id}
                          className="p-3 rounded-lg bg-[#F7F8FC] border border-[#E2E6F0] flex items-center justify-between"
                        >
                          <div>
                            <strong className="text-[#070B75]">
                              Tipo: {ur.type_label || 'Inasistencia'} • Origen: {ur.source_label || 'Automática'}
                            </strong>
                            <span className="block text-[#1F2937] mt-0.5">
                              Motivo: {ur.reason} {ur.no_show_count ? `(${ur.no_show_count} No-Shows)` : ''}
                            </span>
                            <span className="block text-[11px] text-[#6B7280]">
                              Vigencia: {ur.starts_at_sv || ur.starts_at} → {ur.ends_at_sv || ur.ends_at}
                            </span>
                            {ur.status === 'revoked' && ur.revocation_reason && (
                              <span className="block text-[11px] text-[#D97706] mt-0.5 font-medium">
                                Revocada: "{ur.revocation_reason}"
                              </span>
                            )}
                          </div>
                          <span
                            className={`px-2 py-0.5 rounded font-semibold ${
                              ur.status === 'revoked'
                                ? 'bg-[#D97706]/10 text-[#D97706] border border-[#D97706]/25'
                                : ur.is_active
                                ? 'bg-[#DC2626]/10 text-[#DC2626] border border-[#DC2626]/25'
                                : 'bg-[#EEF1F8] text-[#6B7280] border border-[#D9DEEA]'
                            }`}
                          >
                            {ur.status === 'revoked' ? 'Revocada' : ur.is_active ? 'Activa' : 'Histórica'}
                          </span>
                        </div>
                      ))
                    )}
                  </div>
                )}
              </div>
            ) : null}
          </div>
        </div>
      )}
    </div>
  );
}
