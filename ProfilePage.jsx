import React, { useState, useEffect, useCallback } from 'react';
import { Link } from 'react-router-dom';
import { useAuth } from '../context/AuthContext';
import {
  getAuthenticatedStudentProfile,
  getStudentReservationSummary,
  updateStudentProfile,
  updateStudentPassword,
  getProfileInitials,
  PROFILE_LOAD_ERROR_MESSAGE,
} from '../services/profileService';
import {
  getMyReservationRestriction,
  getMyActiveReservationLimit,
} from '../services/reservasService';
import { getMySanctions } from '../services/sanctionsService';
import {
  User,
  Mail,
  Hash,
  Phone,
  BookOpen,
  Calendar,
  CalendarCheck2,
  Lock,
  Save,
  CheckCircle2,
  AlertCircle,
  Loader2,
  RefreshCw,
  ShieldCheck,
} from 'lucide-react';

export default function ProfilePage({ variant = null }) {
  const { user, role, refreshUserData } = useAuth();
  const normRole = String(role || '').toLowerCase().trim();
  const isAdminProfile =
    variant === 'admin' || normRole === 'admin' || normRole === 'administrador';

  const [profileData, setProfileData] = useState(null);
  const [reservaSummary, setReservaSummary] = useState({
    total: 0,
    pending: 0,
    confirmed: 0,
    completed: 0,
  });
  const [loading, setLoading] = useState(true);
  const [loadError, setLoadError] = useState(null);
  const [restrictionStatus, setRestrictionStatus] = useState({ restricted: false, ends_date_sv: null });
  const [activeLimitStatus, setActiveLimitStatus] = useState({ limit: 2, active_count: 0 });
  const [sanctionsInfo, setSanctionsInfo] = useState(null);

  // Estado del formulario de datos personales permitidos
  const [nombres, setNombres] = useState('');
  const [apellidos, setApellidos] = useState('');
  const [telefono, setTelefono] = useState('');
  const [carrera, setCarrera] = useState('');
  const [semestre, setSemestre] = useState('');

  const [savingProfile, setSavingProfile] = useState(false);
  const [profileSuccessMsg, setProfileSuccessMsg] = useState(null);
  const [profileErrorMsg, setProfileErrorMsg] = useState(null);

  // Estado del formulario de cambio de contraseña (Supabase Auth)
  const [newPassword, setNewPassword] = useState('');
  const [confirmPassword, setConfirmPassword] = useState('');
  const [savingPassword, setSavingPassword] = useState(false);
  const [passwordSuccessMsg, setPasswordSuccessMsg] = useState(null);
  const [passwordErrorMsg, setPasswordErrorMsg] = useState(null);

  const loadProfile = useCallback(async () => {
    setLoading(true);
    setLoadError(null);

    const profileRes = await getAuthenticatedStudentProfile();
    if (!profileRes.success || !profileRes.data) {
      setLoadError(profileRes.error || PROFILE_LOAD_ERROR_MESSAGE);
      setLoading(false);
      return;
    }

    const p = profileRes.data;
    setProfileData(p);
    setNombres(p.nombres || '');
    setApellidos(p.apellidos || '');
    setTelefono(p.telefono || '');
    setCarrera(p.carrera || 'Estudiante Universitario');
    setSemestre(p.semestre || 'Ciclo Activo');

    if (isAdminProfile) {
      setLoading(false);
      return;
    }

    // Consulta ligera opcional de resumen de reservas (solo para perfil de estudiante)
    const summaryRes = await getStudentReservationSummary(p.id);
    if (summaryRes.success) {
      setReservaSummary(summaryRes.data);
    }

    // Consulta discreta de estado de restricción temporal por inasistencias (HU023 - Punto 23)
    const restrRes = await getMyReservationRestriction();
    if (restrRes?.success && restrRes.restricted) {
      setRestrictionStatus(restrRes);
    } else {
      setRestrictionStatus({ restricted: false, ends_date_sv: null });
    }

    // Consulta discreta de cupo de reservas activas (HU024 - Punto 21)
    const limitRes = await getMyActiveReservationLimit();
    if (limitRes?.success) {
      setActiveLimitStatus({
        limit: limitRes.limit ?? 2,
        active_count: limitRes.active_count ?? 0,
      });
    }

    // Consulta de sanciones propias y estado de inasistencias (HU042.14, HU042.15)
    try {
      const sancRes = await getMySanctions();
      if (sancRes?.success) {
        setSanctionsInfo(sancRes);
      }
    } catch {
      // ignore if RPC not mocked in older tests
    }

    setLoading(false);
  }, [isAdminProfile]);

  useEffect(() => {
    loadProfile();
  }, [loadProfile]);

  const handleProfileSubmit = async (e) => {
    e.preventDefault();
    setProfileSuccessMsg(null);
    setProfileErrorMsg(null);
    setSavingProfile(true);

    const payload = isAdminProfile
      ? {
          nombres,
          apellidos,
          telefono,
        }
      : {
          nombres,
          apellidos,
          telefono,
          carrera,
          semestre,
        };

    const res = await updateStudentProfile(payload);

    if (!res.success) {
      setProfileErrorMsg(res.error);
    } else {
      const updatedNombreCompleto = `${res.appliedUpdates.nombres} ${res.appliedUpdates.apellidos}`.trim();
      setProfileData((prev) => ({
        ...prev,
        ...res.appliedUpdates,
        nombre: updatedNombreCompleto,
      }));
      setNombres(res.appliedUpdates.nombres);
      setApellidos(res.appliedUpdates.apellidos);
      setProfileSuccessMsg(res.message);

      // Refrescar datos en AuthContext sin cerrar sesión
      if (typeof refreshUserData === 'function') {
        await refreshUserData();
      }
    }

    setSavingProfile(false);
  };

  const handlePasswordSubmit = async (e) => {
    e.preventDefault();
    setPasswordSuccessMsg(null);
    setPasswordErrorMsg(null);
    setSavingPassword(true);

    const res = await updateStudentPassword({
      newPassword,
      confirmPassword,
    });

    if (!res.success) {
      setPasswordErrorMsg(res.error);
    } else {
      setNewPassword('');
      setConfirmPassword('');
      setPasswordSuccessMsg(res.message);
    }

    setSavingPassword(false);
  };

  const formatJoinDate = (isoStr) => {
    if (!isoStr) return 'Ciclo Académico 2026';
    try {
      const d = new Date(isoStr);
      if (Number.isNaN(d.getTime())) return 'Ciclo Académico 2026';
      return new Intl.DateTimeFormat('es-ES', {
        day: 'numeric',
        month: 'long',
        year: 'numeric',
      }).format(d);
    } catch {
      return 'Ciclo Académico 2026';
    }
  };

  if (loading) {
    return (
      <div className="bg-[#FFFFFF] rounded-xl border border-[#E2E6F0] p-12 text-center shadow-sm max-w-xl mx-auto my-8 animate-fadeIn">
        <Loader2 className="w-8 h-8 mx-auto text-[#1C22CF] animate-spin mb-3" />
        <p className="text-sm font-semibold text-[#070B75]">Cargando tu perfil...</p>
        <p className="text-xs text-[#6B7280] mt-1">Consultando tu información de cuenta en Supabase</p>
      </div>
    );
  }

  if (loadError || !profileData) {
    return (
      <div
        data-testid="profile-load-error"
        className="bg-[#FFFFFF] rounded-xl border border-[#DC2626]/30 p-8 text-center shadow-sm max-w-lg mx-auto my-8 animate-fadeIn"
      >
        <div className="w-12 h-12 mx-auto rounded-full bg-[#DC2626]/10 text-[#DC2626] border border-[#DC2626]/25 flex items-center justify-center mb-3">
          <AlertCircle className="w-6 h-6" />
        </div>
        <h3 className="text-base font-bold text-[#070B75]">{PROFILE_LOAD_ERROR_MESSAGE}</h3>
        <p className="text-xs text-[#6B7280] mt-1 mb-5">{loadError}</p>
        <button
          type="button"
          onClick={loadProfile}
          className="inline-flex items-center gap-2 px-4 py-2 bg-[#1C22CF] text-[#FFFFFF] text-xs font-semibold rounded-lg hover:bg-[#161BB0] transition-colors shadow-sm"
        >
          <RefreshCw className="w-3.5 h-3.5" />
          <span>Reintentar</span>
        </button>
      </div>
    );
  }

  const rawFullName = `${profileData.nombres || ''} ${profileData.apellidos || ''}`.trim();
  const fallbackName =
    profileData.nombre &&
    !(isAdminProfile && profileData.nombre.trim().toLowerCase() === 'estudiante')
      ? profileData.nombre
      : '';
  const displayFullName =
    rawFullName || fallbackName || (isAdminProfile ? 'Administrador' : 'Estudiante');
  const displayEmail = profileData.email || user?.email || '';
  const initials = getProfileInitials(profileData, displayEmail);
  const roleLabel = isAdminProfile ? 'Administrador' : 'Estudiante';
  const meaningfulAdminCode =
    isAdminProfile && profileData.codigo && String(profileData.codigo).trim()
      ? String(profileData.codigo).trim()
      : null;

  return (
    <div className="space-y-6 max-w-4xl mx-auto animate-fadeIn">
      {/* Encabezado del Perfil con Avatar por Iniciales */}
      <div className="bg-[#FFFFFF] rounded-xl border border-[#E2E6F0] p-6 sm:p-8 shadow-sm">
        <div className="flex flex-col sm:flex-row sm:items-center justify-between gap-6">
          <div className="flex items-center gap-4">
            <div
              data-testid="profile-avatar-initials"
              className="w-16 h-16 rounded-2xl bg-[#070B75] text-white font-bold text-xl flex items-center justify-center shadow-sm ring-4 ring-[#1C22CF]/15 border border-[#1C22CF]/30 flex-shrink-0"
            >
              {initials}
            </div>
            <div>
              <div className="flex items-center gap-2.5 flex-wrap">
                <h1
                  data-testid="profile-display-name"
                  className="text-xl sm:text-2xl font-bold text-[#070B75] tracking-tight"
                >
                  {displayFullName}
                </h1>
                <span
                  data-testid="profile-role-badge"
                  className="inline-flex items-center gap-1 px-2.5 py-0.5 rounded-full text-xs font-semibold bg-[#EEF1F8] text-[#070B75] border border-[#D9DEEA]"
                >
                  <ShieldCheck className="w-3.5 h-3.5 text-[#1C22CF]" />
                  <span>{roleLabel}</span>
                </span>
              </div>
              <p className="text-xs sm:text-sm text-[#6B7280] mt-1">{displayEmail}</p>
              <p className="text-[11px] text-[#6B7280] mt-0.5">
                Miembro desde: {formatJoinDate(profileData.created_at)}
              </p>
              {!isAdminProfile && (
                <p
                  data-testid="profile-restriction-status"
                  className={`text-[11px] font-semibold mt-1 ${
                    restrictionStatus?.restricted ? 'text-[#DC2626]' : 'text-emerald-700'
                  }`}
                >
                  Estado de reservas:{' '}
                  {restrictionStatus?.restricted
                    ? `Restricción temporal hasta ${restrictionStatus.ends_date_sv}`
                    : 'Disponible'}{' '}
                  <span
                    data-testid="profile-active-limit-status"
                    className="text-[#6B7280] font-medium ml-1"
                  >
                    • Reservas activas: {activeLimitStatus.active_count} / {activeLimitStatus.limit}
                  </span>
                </p>
              )}
            </div>
          </div>

          {/* Accesos rápidos a Mis Reservas (HU008) y Calendario (HU014) — solo estudiante */}
          {!isAdminProfile && (
            <div className="flex flex-wrap items-center gap-2.5">
              <Link
                to="/calendario"
                className="inline-flex items-center gap-1.5 px-3.5 py-2 rounded-lg bg-[#1C22CF] hover:bg-[#161BB0] text-[#FFFFFF] text-xs font-semibold transition-colors shadow-xs"
              >
                <Calendar className="w-3.5 h-3.5 text-[#DDE2FF]" />
                <span>Ver mi calendario</span>
              </Link>
              <Link
                to="/mis-reservas"
                className="inline-flex items-center gap-1.5 px-3.5 py-2 rounded-lg bg-[#FFFFFF] hover:bg-[#EEF1F8] text-[#070B75] border border-[#D9DEEA] text-xs font-semibold transition-colors"
              >
                <CalendarCheck2 className="w-3.5 h-3.5 text-[#1C22CF]" />
                <span>Ver mis reservas</span>
              </Link>
            </div>
          )}
        </div>

        {/* Información de cuenta para Administrador vs Resumen de actividad de reservas para Estudiante */}
        {isAdminProfile ? (
          <div
            data-testid="admin-account-info-section"
            className="mt-6 pt-5 border-t border-[#EEF1F8] grid grid-cols-1 sm:grid-cols-3 gap-3"
          >
            <div className="p-3 rounded-lg bg-[#F7F8FC] border border-[#E2E6F0]">
              <span className="text-[11px] font-semibold text-[#6B7280] uppercase">Rol de cuenta</span>
              <p className="text-sm font-bold text-[#070B75] mt-0.5">Administrador</p>
            </div>
            <div className="p-3 rounded-lg bg-[#F7F8FC] border border-[#E2E6F0]">
              <span className="text-[11px] font-semibold text-[#6B7280] uppercase">Miembro desde</span>
              <p className="text-sm font-bold text-[#070B75] mt-0.5">
                {formatJoinDate(profileData.created_at)}
              </p>
            </div>
            <div className="p-3 rounded-lg bg-emerald-50/60 border border-emerald-200/70">
              <span className="text-[11px] font-semibold text-emerald-800 uppercase">Estado de cuenta</span>
              <p className="text-sm font-bold text-emerald-900 mt-0.5">Activo</p>
            </div>
          </div>
        ) : (
          <div className="mt-6 pt-5 border-t border-[#EEF1F8] grid grid-cols-2 sm:grid-cols-4 gap-3">
            <div className="p-3 rounded-lg bg-[#F7F8FC] border border-[#E2E6F0]">
              <span className="text-[11px] font-semibold text-[#6B7280] uppercase">Total reservas</span>
              <p className="text-lg font-bold text-[#070B75] mt-0.5">{reservaSummary.total}</p>
            </div>
            <div className="p-3 rounded-lg bg-amber-50/60 border border-amber-200/70">
              <span className="text-[11px] font-semibold text-amber-800 uppercase">Pendientes</span>
              <p className="text-lg font-bold text-amber-900 mt-0.5">{reservaSummary.pending}</p>
            </div>
            <div className="p-3 rounded-lg bg-emerald-50/60 border border-emerald-200/70">
              <span className="text-[11px] font-semibold text-emerald-800 uppercase">Confirmadas</span>
              <p className="text-lg font-bold text-emerald-900 mt-0.5">{reservaSummary.confirmed}</p>
            </div>
            <div className="p-3 rounded-lg bg-[#EEF1F8] border border-[#D9DEEA]">
              <span className="text-[11px] font-semibold text-[#070B75] uppercase">Completadas</span>
              <p className="text-lg font-bold text-[#070B75] mt-0.5">{reservaSummary.completed}</p>
            </div>
          </div>
        )}
      </div>

      <div className="grid grid-cols-1 lg:grid-cols-3 gap-6">
        {/* Formulario de Información Personal (2 columnas) */}
        <div className="lg:col-span-2 bg-[#FFFFFF] rounded-xl border border-[#E2E6F0] p-6 sm:p-8 shadow-sm">
          <div className="border-b border-[#EEF1F8] pb-4 mb-5">
            <h2 className="text-base font-bold text-[#070B75] flex items-center gap-2">
              <User className="w-4 h-4 text-[#1C22CF]" />
              <span>
                {isAdminProfile ? 'Información personal' : 'Información Personal y Académica'}
              </span>
            </h2>
            <p className="text-xs text-[#6B7280] mt-0.5">
              {isAdminProfile
                ? 'Actualiza tus datos personales y de contacto. El correo institucional es de solo lectura.'
                : 'Actualiza tus datos de contacto. El correo institucional y código de estudiante son de solo lectura.'}
            </p>
          </div>

          {profileSuccessMsg && (
            <div
              data-testid="profile-update-success"
              className="mb-5 p-3.5 rounded-lg bg-emerald-50 border border-emerald-200 text-emerald-800 text-xs flex items-center gap-2"
            >
              <CheckCircle2 className="w-4 h-4 text-emerald-600 flex-shrink-0" />
              <span className="font-semibold">{profileSuccessMsg}</span>
            </div>
          )}

          {profileErrorMsg && (
            <div
              data-testid="profile-update-error"
              className="mb-5 p-3.5 rounded-lg bg-[#DC2626]/10 border border-[#DC2626]/25 text-[#DC2626] text-xs flex items-center gap-2"
            >
              <AlertCircle className="w-4 h-4 text-[#DC2626] flex-shrink-0" />
              <span className="font-semibold">{profileErrorMsg}</span>
            </div>
          )}

          <form onSubmit={handleProfileSubmit} className="space-y-4">
            <div className="grid grid-cols-1 sm:grid-cols-2 gap-4">
              <div>
                <label
                  htmlFor="profile-nombres"
                  className="block text-xs font-semibold text-[#1F2937] uppercase tracking-wider mb-1.5"
                >
                  Nombres *
                </label>
                <input
                  id="profile-nombres"
                  name="nombres"
                  type="text"
                  required
                  value={nombres}
                  onChange={(e) => setNombres(e.target.value)}
                  className="block w-full px-3 py-2.5 bg-[#FFFFFF] border border-[#D9DEEA] rounded-lg text-sm text-[#1F2937] focus:outline-none focus:border-[#1C22CF] focus:ring-2 focus:ring-[#1C22CF]/20"
                />
              </div>

              <div>
                <label
                  htmlFor="profile-apellidos"
                  className="block text-xs font-semibold text-[#1F2937] uppercase tracking-wider mb-1.5"
                >
                  Apellidos *
                </label>
                <input
                  id="profile-apellidos"
                  name="apellidos"
                  type="text"
                  required
                  value={apellidos}
                  onChange={(e) => setApellidos(e.target.value)}
                  className="block w-full px-3 py-2.5 bg-[#FFFFFF] border border-[#D9DEEA] rounded-lg text-sm text-[#1F2937] focus:outline-none focus:border-[#1C22CF] focus:ring-2 focus:ring-[#1C22CF]/20"
                />
              </div>
            </div>

            {isAdminProfile ? (
              <div className="grid grid-cols-1 sm:grid-cols-2 gap-4">
                <div>
                  <label
                    htmlFor="profile-email-readonly"
                    className="block text-xs font-semibold text-[#6B7280] uppercase tracking-wider mb-1.5"
                  >
                    Correo institucional (Solo lectura)
                  </label>
                  <div className="relative">
                    <div className="absolute inset-y-0 left-0 pl-3 flex items-center pointer-events-none text-[#6B7280]">
                      <Mail className="w-4 h-4" />
                    </div>
                    <input
                      id="profile-email-readonly"
                      data-testid="profile-email-input"
                      type="email"
                      value={displayEmail}
                      readOnly
                      disabled
                      className="block w-full pl-9 pr-3 py-2.5 bg-[#EEF1F8] border border-[#D9DEEA] rounded-lg text-sm text-[#6B7280] cursor-not-allowed"
                    />
                  </div>
                </div>

                <div>
                  <label
                    htmlFor="profile-telefono"
                    className="block text-xs font-semibold text-[#1F2937] uppercase tracking-wider mb-1.5"
                  >
                    Teléfono de contacto
                  </label>
                  <div className="relative">
                    <div className="absolute inset-y-0 left-0 pl-3 flex items-center pointer-events-none text-[#6B7280]">
                      <Phone className="w-4 h-4" />
                    </div>
                    <input
                      id="profile-telefono"
                      name="telefono"
                      type="text"
                      placeholder="Ej: 7000-0000"
                      value={telefono}
                      onChange={(e) => setTelefono(e.target.value)}
                      className="block w-full pl-9 pr-3 py-2.5 bg-[#FFFFFF] border border-[#D9DEEA] rounded-lg text-sm text-[#1F2937] placeholder-[#6B7280] focus:outline-none focus:border-[#1C22CF] focus:ring-2 focus:ring-[#1C22CF]/20"
                    />
                  </div>
                </div>

                {meaningfulAdminCode && (
                  <div className="sm:col-span-2">
                    <label
                      htmlFor="profile-codigo-readonly"
                      className="block text-xs font-semibold text-[#6B7280] uppercase tracking-wider mb-1.5"
                    >
                      Código institucional (Solo lectura)
                    </label>
                    <div className="relative">
                      <div className="absolute inset-y-0 left-0 pl-3 flex items-center pointer-events-none text-[#6B7280]">
                        <Hash className="w-4 h-4" />
                      </div>
                      <input
                        id="profile-codigo-readonly"
                        type="text"
                        value={meaningfulAdminCode}
                        readOnly
                        disabled
                        className="block w-full pl-9 pr-3 py-2.5 bg-[#EEF1F8] border border-[#D9DEEA] rounded-lg text-sm text-[#6B7280] cursor-not-allowed"
                      />
                    </div>
                  </div>
                )}
              </div>
            ) : (
              <>
                {/* Campos protegidos de Solo Lectura: Correo y Código/Carnet */}
                <div className="grid grid-cols-1 sm:grid-cols-2 gap-4">
                  <div>
                    <label
                      htmlFor="profile-email-readonly"
                      className="block text-xs font-semibold text-[#6B7280] uppercase tracking-wider mb-1.5"
                    >
                      Correo institucional (Solo lectura)
                    </label>
                    <div className="relative">
                      <div className="absolute inset-y-0 left-0 pl-3 flex items-center pointer-events-none text-[#6B7280]">
                        <Mail className="w-4 h-4" />
                      </div>
                      <input
                        id="profile-email-readonly"
                        data-testid="profile-email-input"
                        type="email"
                        value={displayEmail}
                        readOnly
                        disabled
                        className="block w-full pl-9 pr-3 py-2.5 bg-[#EEF1F8] border border-[#D9DEEA] rounded-lg text-sm text-[#6B7280] cursor-not-allowed"
                      />
                    </div>
                  </div>

                  <div>
                    <label
                      htmlFor="profile-codigo-readonly"
                      className="block text-xs font-semibold text-[#6B7280] uppercase tracking-wider mb-1.5"
                    >
                      Código / Carnet (Solo lectura)
                    </label>
                    <div className="relative">
                      <div className="absolute inset-y-0 left-0 pl-3 flex items-center pointer-events-none text-[#6B7280]">
                        <Hash className="w-4 h-4" />
                      </div>
                      <input
                        id="profile-codigo-readonly"
                        type="text"
                        value={profileData.codigo || 'Sin código asignado'}
                        readOnly
                        disabled
                        className="block w-full pl-9 pr-3 py-2.5 bg-[#EEF1F8] border border-[#D9DEEA] rounded-lg text-sm text-[#6B7280] cursor-not-allowed"
                      />
                    </div>
                  </div>
                </div>

                <div className="grid grid-cols-1 sm:grid-cols-2 gap-4">
                  <div>
                    <label
                      htmlFor="profile-telefono"
                      className="block text-xs font-semibold text-[#1F2937] uppercase tracking-wider mb-1.5"
                    >
                      Teléfono de contacto
                    </label>
                    <div className="relative">
                      <div className="absolute inset-y-0 left-0 pl-3 flex items-center pointer-events-none text-[#6B7280]">
                        <Phone className="w-4 h-4" />
                      </div>
                      <input
                        id="profile-telefono"
                        name="telefono"
                        type="text"
                        placeholder="Ej: 7000-0000"
                        value={telefono}
                        onChange={(e) => setTelefono(e.target.value)}
                        className="block w-full pl-9 pr-3 py-2.5 bg-[#FFFFFF] border border-[#D9DEEA] rounded-lg text-sm text-[#1F2937] placeholder-[#6B7280] focus:outline-none focus:border-[#1C22CF] focus:ring-2 focus:ring-[#1C22CF]/20"
                      />
                    </div>
                  </div>

                  <div>
                    <label
                      htmlFor="profile-carrera"
                      className="block text-xs font-semibold text-[#1F2937] uppercase tracking-wider mb-1.5"
                    >
                      Carrera
                    </label>
                    <div className="relative">
                      <div className="absolute inset-y-0 left-0 pl-3 flex items-center pointer-events-none text-[#6B7280]">
                        <BookOpen className="w-4 h-4" />
                      </div>
                      <input
                        id="profile-carrera"
                        name="carrera"
                        type="text"
                        value={carrera}
                        onChange={(e) => setCarrera(e.target.value)}
                        className="block w-full pl-9 pr-3 py-2.5 bg-[#FFFFFF] border border-[#D9DEEA] rounded-lg text-sm text-[#1F2937] focus:outline-none focus:border-[#1C22CF] focus:ring-2 focus:ring-[#1C22CF]/20"
                      />
                    </div>
                  </div>
                </div>
              </>
            )}

            <div className="pt-3 border-t border-[#EEF1F8] flex justify-end">
              <button
                type="submit"
                disabled={savingProfile}
                data-testid="save-profile-button"
                className="inline-flex items-center gap-2 px-5 py-2.5 bg-[#1C22CF] hover:bg-[#161BB0] text-[#FFFFFF] text-xs font-semibold rounded-lg transition-colors shadow-sm disabled:opacity-60"
              >
                {savingProfile ? (
                  <>
                    <Loader2 className="w-4 h-4 animate-spin" />
                    <span>Guardando...</span>
                  </>
                ) : (
                  <>
                    <Save className="w-4 h-4 text-[#DDE2FF]" />
                    <span>Guardar cambios</span>
                  </>
                )}
              </button>
            </div>
          </form>
        </div>

        {/* Sección de Seguridad: Cambio de Contraseña con Supabase Auth (1 columna) */}
        <div className="bg-[#FFFFFF] rounded-xl border border-[#E2E6F0] p-6 sm:p-8 shadow-sm flex flex-col justify-between">
          <div>
            <div className="border-b border-[#EEF1F8] pb-4 mb-5">
              <h2 className="text-base font-bold text-[#070B75] flex items-center gap-2">
                <Lock className="w-4 h-4 text-[#1C22CF]" />
                <span>Seguridad y Contraseña</span>
              </h2>
              <p className="text-xs text-[#6B7280] mt-0.5">
                Actualiza tu contraseña de acceso de forma segura mediante Supabase Auth.
              </p>
            </div>

            {passwordSuccessMsg && (
              <div
                data-testid="password-update-success"
                className="mb-4 p-3 rounded-lg bg-emerald-50 border border-emerald-200 text-emerald-800 text-xs flex items-center gap-2"
              >
                <CheckCircle2 className="w-4 h-4 text-emerald-600 flex-shrink-0" />
                <span className="font-semibold">{passwordSuccessMsg}</span>
              </div>
            )}

            {passwordErrorMsg && (
              <div
                data-testid="password-update-error"
                className="mb-4 p-3 rounded-lg bg-[#DC2626]/10 border border-[#DC2626]/25 text-[#DC2626] text-xs flex items-center gap-2"
              >
                <AlertCircle className="w-4 h-4 text-[#DC2626] flex-shrink-0" />
                <span className="font-semibold">{passwordErrorMsg}</span>
              </div>
            )}

            <form onSubmit={handlePasswordSubmit} className="space-y-4">
              <div>
                <label
                  htmlFor="new-password"
                  className="block text-xs font-semibold text-[#1F2937] uppercase tracking-wider mb-1.5"
                >
                  Nueva contraseña *
                </label>
                <input
                  id="new-password"
                  type="password"
                  placeholder="Mínimo 6 caracteres"
                  value={newPassword}
                  onChange={(e) => setNewPassword(e.target.value)}
                  className="block w-full px-3 py-2.5 bg-[#FFFFFF] border border-[#D9DEEA] rounded-lg text-sm text-[#1F2937] placeholder-[#6B7280] focus:outline-none focus:border-[#1C22CF] focus:ring-2 focus:ring-[#1C22CF]/20"
                />
              </div>

              <div>
                <label
                  htmlFor="confirm-password"
                  className="block text-xs font-semibold text-[#1F2937] uppercase tracking-wider mb-1.5"
                >
                  Confirmar contraseña *
                </label>
                <input
                  id="confirm-password"
                  type="password"
                  placeholder="Repite la nueva contraseña"
                  value={confirmPassword}
                  onChange={(e) => setConfirmPassword(e.target.value)}
                  className="block w-full px-3 py-2.5 bg-[#FFFFFF] border border-[#D9DEEA] rounded-lg text-sm text-[#1F2937] placeholder-[#6B7280] focus:outline-none focus:border-[#1C22CF] focus:ring-2 focus:ring-[#1C22CF]/20"
                />
              </div>

              <button
                type="submit"
                disabled={savingPassword}
                data-testid="save-password-button"
                className="w-full inline-flex items-center justify-center gap-2 px-4 py-2.5 bg-[#1C22CF] hover:bg-[#161BB0] text-[#FFFFFF] text-xs font-semibold rounded-lg transition-colors shadow-sm disabled:opacity-60"
              >
                {savingPassword ? (
                  <>
                    <Loader2 className="w-4 h-4 animate-spin" />
                    <span>Actualizando...</span>
                  </>
                ) : (
                  <>
                    <Lock className="w-3.5 h-3.5 text-[#DDE2FF]" />
                    <span>Actualizar contraseña</span>
                  </>
                )}
              </button>
            </form>
          </div>

          <div className="mt-6 pt-4 border-t border-[#EEF1F8] text-[11px] text-[#6B7280]">
            Tu contraseña está cifrada y protegida directamente por Supabase Auth.
          </div>
        </div>
      </div>

      {/* Sección HU042.14 y HU042.15: Mis Sanciones e Inasistencias Acumuladas (solo estudiante) */}
      {!isAdminProfile && sanctionsInfo && (
        <div
          data-testid="profile-sanctions-section"
          className="bg-[#FFFFFF] rounded-xl border border-[#E2E6F0] p-6 sm:p-8 shadow-sm space-y-4"
        >
          <div className="flex flex-col sm:flex-row sm:items-center justify-between gap-3 border-b border-[#EEF1F8] pb-4">
            <div>
              <h2 className="text-base font-bold text-[#070B75] flex items-center gap-2">
                <ShieldCheck className="w-4 h-4 text-[#1C22CF]" />
                <span>Estado de Sanciones e Inasistencias</span>
              </h2>
              <p className="text-xs text-[#6B7280] mt-0.5">
                Consulta tus inasistencias registradas en los últimos 30 días y el historial de sanciones asociadas a tu cuenta.
              </p>
            </div>
            {sanctionsInfo.no_show_status?.counter_label && (
              <span
                data-testid="profile-noshow-counter-badge"
                className="inline-flex items-center px-3 py-1 rounded-full text-xs font-semibold bg-[#EEF1F8] text-[#070B75] border border-[#D9DEEA]"
              >
                {sanctionsInfo.no_show_status.counter_label}
              </span>
            )}
          </div>

          {sanctionsInfo.no_show_status?.has_warning && sanctionsInfo.no_show_status?.warning_message && (
            <div
              data-testid="profile-noshow-warning-banner"
              className="p-3.5 rounded-lg bg-amber-50 border border-amber-200 text-amber-900 text-xs flex items-center gap-2.5"
            >
              <AlertCircle className="w-4 h-4 text-amber-600 flex-shrink-0" />
              <span className="font-semibold">{sanctionsInfo.no_show_status.warning_message}</span>
            </div>
          )}

          {sanctionsInfo.sanctions?.length === 0 ? (
            <p className="text-xs text-[#6B7280]">
              No registras sanciones activas ni históricas en tu expediente estudiantil.
            </p>
          ) : (
            <div className="space-y-2.5">
              {sanctionsInfo.sanctions.map((s) => (
                <div
                  key={s.id}
                  data-testid={`profile-sanction-item-${s.id}`}
                  className="p-3.5 rounded-lg bg-[#F7F8FC] border border-[#E2E6F0] flex flex-col sm:flex-row sm:items-center justify-between gap-2 text-xs"
                >
                  <div className="space-y-0.5">
                    <div className="font-bold text-[#070B75]">
                      {s.type_label} • <span className="text-[#6B7280]">Origen: {s.source_label}</span>
                    </div>
                    <p className="text-[#1F2937]">{s.reason}</p>
                    <p className="text-[11px] text-[#6B7280]">
                      Vigencia: {s.starts_at_sv || s.starts_at} → {s.ends_at_sv || s.ends_date_sv}
                    </p>
                  </div>
                  <span
                    className={`px-2.5 py-0.5 rounded-full text-[11px] font-semibold self-start sm:self-center ${
                      s.status === 'active'
                        ? 'bg-rose-50 text-rose-700 border border-rose-200'
                        : s.status === 'revoked'
                        ? 'bg-amber-50 text-amber-700 border border-amber-200'
                        : 'bg-[#EEF1F8] text-[#6B7280] border border-[#D9DEEA]'
                    }`}
                  >
                    {s.status_label}
                  </span>
                </div>
              ))}
            </div>
          )}
        </div>
      )}
    </div>
  );
}
