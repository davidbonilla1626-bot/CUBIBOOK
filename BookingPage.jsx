import React, { useState, useEffect } from 'react';
import { useParams, useSearchParams, Link } from 'react-router-dom';
import { useAuth } from '../context/AuthContext';
import {
  getCubiculoById,
  createReserva,
  checkCubiculoDisponibilidad,
  getMyReservationRestriction,
  getMyActiveReservationLimit,
  getReservationDurationPolicy,
  getReservationAdvancePolicy,
  validateReservationDuration,
  validateReservationAdvance,
  getLibraryOperatingHoursPolicy,
  validateLibraryOperatingHours,
  getDayOperatingSchedule,
  formatOperatingHoursSummary,
  DEFAULT_LIBRARY_OPERATING_HOURS,
  OPERATING_HOURS_UPDATED_EVENT,
  getElSalvadorDateISO,
  ACTIVE_RESERVATION_LIMIT_MESSAGE,
  RESERVATION_OVERLAP_CODE,
  INSUFFICIENT_LOCKERS_CODE,
  buildInsufficientLockersMessage,
} from '../services/reservasService';
import { getSlotAvailableLockers } from '../services/lockersService';
import {
  joinReservationWaitlist,
  getMyWaitlistEntries,
} from '../services/waitlistService';
import { isCubiculoAvailable } from '../services/cubiculosService';
import {
  buildStudentCountOptions,
  SELECT_PLACEHOLDER_LABEL,
} from '../constants/formCatalogs';
import {
  CalendarPlus,
  DoorClosed,
  MapPin,
  Users,
  Clock,
  Calendar,
  AlertCircle,
  CheckCircle2,
  CalendarCheck2,
  Loader2,
  ArrowLeft,
  AlertTriangle,
  Send,
  Lock,
} from 'lucide-react';

/**
 * Sanea los parámetros de URL de la reserva asistida (HU046 Fase 5). Valores inválidos se descartan
 * y el formulario sigue operativo; nunca se crea una reserva por el simple acceso a una URL.
 */
export function sanitizeAssistedBookingParams(searchParams) {
  const get = (k) => String(searchParams?.get?.(k) || '').trim();
  const rawFecha = get('fecha');
  const rawInicio = get('horaInicio');
  const rawFin = get('horaFin');
  const rawCount = get('cantidadEstudiantes');
  const timeRe = /^([01]\d|2[0-3]):[0-5]\d$/;

  let fecha = '';
  if (/^\d{4}-\d{2}-\d{2}$/.test(rawFecha)) {
    const [y, m, d] = rawFecha.split('-').map(Number);
    const dt = new Date(Date.UTC(y, m - 1, d));
    if (dt.getUTCFullYear() === y && dt.getUTCMonth() === m - 1 && dt.getUTCDate() === d) {
      fecha = rawFecha;
    }
  }
  const horaInicio = timeRe.test(rawInicio) ? rawInicio : '';
  const horaFin = timeRe.test(rawFin) ? rawFin : '';
  let cantidadEstudiantes = '';
  if (/^\d{1,2}$/.test(rawCount)) {
    const n = Number.parseInt(rawCount, 10);
    if (n >= 1 && n <= 50) cantidadEstudiantes = String(n);
  }
  const hadParams = Boolean(rawFecha || rawInicio || rawFin || rawCount);
  const hasInvalid =
    (rawFecha && !fecha) ||
    (rawInicio && !horaInicio) ||
    (rawFin && !horaFin) ||
    (rawCount && !cantidadEstudiantes);
  return { fecha, horaInicio, horaFin, cantidadEstudiantes, hadParams, hasInvalid: Boolean(hasInvalid) };
}

export default function BookingPage() {
  const { cubiculoId } = useParams();
  const [searchParams] = useSearchParams();
  const { user } = useAuth();

  // Estados del cubículo
  const [cubiculo, setCubiculo] = useState(null);
  const [loadingCubiculo, setLoadingCubiculo] = useState(true);
  const [cubiculoError, setCubiculoError] = useState(null);

  // Estados del formulario con valores pre-rellenados si vienen de filtros o de la reserva asistida de CubiBook AI.
  // Los parámetros de URL son únicamente sugerencias: se validan aquí y la reserva se valida de nuevo al confirmar.
  const [assistedParams] = useState(() => sanitizeAssistedBookingParams(searchParams));
  const [fecha, setFecha] = useState(assistedParams.fecha);
  const [horaInicio, setHoraInicio] = useState(assistedParams.horaInicio);
  const [horaFin, setHoraFin] = useState(assistedParams.horaFin);
  const [cantidadEstudiantes, setCantidadEstudiantes] = useState(
    assistedParams.cantidadEstudiantes || '3'
  );
  const [motivo, setMotivo] = useState('');

  // Estados de envío y validación
  const [formError, setFormError] = useState(null);
  const [isSubmitting, setIsSubmitting] = useState(false);
  const [isSuccess, setIsSuccess] = useState(false);

  // Estado de restricción temporal por inasistencias / sanciones (HU023 & HU042)
  const [restrictionInfo, setRestrictionInfo] = useState(null);
  const [noShowWarningInfo, setNoShowWarningInfo] = useState(null);

  // Estado del límite de reservas activas por estudiante (HU024)
  const [activeLimitInfo, setActiveLimitInfo] = useState({
    limit: 2,
    active_count: 0,
    remaining: 2,
    limit_reached: false,
  });

  // Política de duración mínima y máxima de reserva (HU025)
  const [durationPolicy, setDurationPolicy] = useState({
    min_minutes: 30,
    max_minutes: 120,
  });

  // Política de anticipación mínima y máxima de reserva (HU026)
  const [advancePolicy, setAdvancePolicy] = useState({
    min_minutes: 30,
    max_days: 30,
  });

  // Política de horario operativo de biblioteca y feriados (Mejora HU040)
  const [operatingHoursPolicy, setOperatingHoursPolicy] = useState(
    DEFAULT_LIBRARY_OPERATING_HOURS
  );

  // Estados de Lista de Espera cuando el horario está ocupado (HU027)
  const [slotOccupiedForWaitlist, setSlotOccupiedForWaitlist] = useState(false);
  const [myWaitlistEntries, setMyWaitlistEntries] = useState([]);
  const [isJoiningWaitlist, setIsJoiningWaitlist] = useState(false);
  const [waitlistFeedback, setWaitlistFeedback] = useState(null);

  // Estado de disponibilidad de casilleros operativos en el horario seleccionado (HU044)
  const [slotLockersInfo, setSlotLockersInfo] = useState(null);

  // Fecha mínima (hoy) y máxima (hoy + 30 días) en zona horaria America/El_Salvador (HU026 - Punto 15)
  const todayISO = getElSalvadorDateISO(new Date());
  const maxDateISO = getElSalvadorDateISO(
    new Date(Date.now() + (advancePolicy?.max_days ?? 30) * 24 * 60 * 60 * 1000)
  );

  useEffect(() => {
    let mounted = true;
    async function checkStudentPolicies() {
      const [restrRes, limitRes, durationRes, advanceRes, waitlistRes, hoursRes] = await Promise.all([
        getMyReservationRestriction(),
        getMyActiveReservationLimit(),
        getReservationDurationPolicy(),
        getReservationAdvancePolicy(),
        getMyWaitlistEntries(),
        getLibraryOperatingHoursPolicy(),
      ]);

      if (!mounted) return;

      if (restrRes?.success && restrRes.restricted) {
        setRestrictionInfo(restrRes);
        setNoShowWarningInfo(null);
      } else {
        setRestrictionInfo(null);
        if (restrRes?.has_warning && restrRes?.warning_message) {
          setNoShowWarningInfo({
            count: restrRes.no_show_count_current_window,
            threshold: restrRes.no_show_threshold ?? 3,
            restrictionDays: restrRes.no_show_restriction_days ?? 7,
            message: restrRes.warning_message,
          });
        } else {
          setNoShowWarningInfo(null);
        }
      }

      if (limitRes?.success) {
        setActiveLimitInfo({
          limit: limitRes.limit ?? 2,
          active_count: limitRes.active_count ?? 0,
          remaining: limitRes.remaining ?? 2,
          limit_reached: Boolean(limitRes.limit_reached),
        });
      }

      if (durationRes?.success) {
        setDurationPolicy({
          min_minutes: durationRes.min_minutes ?? 30,
          max_minutes: durationRes.max_minutes ?? 120,
        });
      }

      if (advanceRes?.success) {
        setAdvancePolicy({
          min_minutes: advanceRes.min_minutes ?? 30,
          max_days: advanceRes.max_days ?? 30,
        });
      }

      if (waitlistRes?.success && Array.isArray(waitlistRes.data)) {
        setMyWaitlistEntries(waitlistRes.data);
      }

      if (hoursRes?.success && hoursRes.policy) {
        setOperatingHoursPolicy(hoursRes.policy);
      }
    }
    const handleHoursUpdated = (ev) => {
      if (ev?.detail) {
        setOperatingHoursPolicy(ev.detail);
      }
    };
    checkStudentPolicies();
    if (typeof window !== 'undefined') {
      window.addEventListener(OPERATING_HOURS_UPDATED_EVENT, handleHoursUpdated);
    }
    return () => {
      mounted = false;
      if (typeof window !== 'undefined') {
        window.removeEventListener(OPERATING_HOURS_UPDATED_EVENT, handleHoursUpdated);
      }
    };
  }, [user?.id, isSuccess]);

  useEffect(() => {
    async function loadCubiculoData() {
      if (!cubiculoId) {
        setLoadingCubiculo(false);
        return;
      }

      setLoadingCubiculo(true);
      setCubiculoError(null);

      const result = await getCubiculoById(cubiculoId);
      if (!result.success) {
        setCubiculoError(result.error);
      } else {
        setCubiculo(result.data);
        const cap = Number.parseInt(result.data?.capacidad, 10);
        if (Number.isFinite(cap) && cap >= 1) {
          setCantidadEstudiantes((prev) => {
            const parsedPrev = Number.parseInt(prev, 10);
            if (!Number.isFinite(parsedPrev) || parsedPrev < 1) {
              return String(Math.min(3, cap));
            }
            return String(Math.min(parsedPrev, cap));
          });
        }
      }
      setLoadingCubiculo(false);
    }

    loadCubiculoData();
  }, [cubiculoId]);

  useEffect(() => {
    let active = true;
    async function loadSlotLockers() {
      if (!fecha || !horaInicio || !horaFin || horaFin <= horaInicio) {
        setSlotLockersInfo(null);
        return;
      }
      const res = await getSlotAvailableLockers({
        fecha,
        horaInicio,
        horaFin,
        operatingHoursPolicy,
      });
      if (!active) return;
      if (res?.success) {
        setSlotLockersInfo(res);
      }
    }
    loadSlotLockers();
    return () => {
      active = false;
    };
  }, [fecha, horaInicio, horaFin, operatingHoursPolicy]);

  // Manejo del envío del formulario
  const handleSubmit = async (e) => {
    e.preventDefault();
    setFormError(null);

    if (restrictionInfo?.restricted) {
      setFormError(
        restrictionInfo.message ||
        `Tu cuenta tiene una restricción temporal para realizar nuevas reservas debido a inasistencias recientes. Podrás volver a reservar a partir del ${restrictionInfo.ends_at_sv}.`
      );
      return;
    }

    if (activeLimitInfo?.limit_reached) {
      setFormError(ACTIVE_RESERVATION_LIMIT_MESSAGE);
      return;
    }

    // 1. Validaciones en Frontend
    if (!fecha) {
      setFormError('Por favor selecciona la fecha de la reserva.');
      return;
    }

    if (fecha < todayISO) {
      setFormError('La fecha de reserva no puede ser anterior al día de hoy.');
      return;
    }

    if (!horaInicio) {
      setFormError('Por favor indica la hora de inicio.');
      return;
    }

    if (!horaFin) {
      setFormError('Por favor indica la hora de finalización.');
      return;
    }

    const durationCheck = validateReservationDuration(horaInicio, horaFin, durationPolicy);
    if (!durationCheck.valid) {
      setFormError(durationCheck.error);
      return;
    }

    const hoursCheck = validateLibraryOperatingHours(
      fecha,
      horaInicio,
      horaFin,
      operatingHoursPolicy
    );
    if (!hoursCheck.valid) {
      setSlotOccupiedForWaitlist(false);
      setFormError(hoursCheck.error);
      return;
    }

    const advanceCheck = validateReservationAdvance(fecha, horaInicio, advancePolicy);
    if (!advanceCheck.valid) {
      setFormError(advanceCheck.error);
      return;
    }

    const numEstudiantes = Number.parseInt(cantidadEstudiantes, 10);
    const maxCap = Number.parseInt(cubiculo?.capacidad, 10) || 10;
    if (!String(cantidadEstudiantes || '').trim() || Number.isNaN(numEstudiantes) || numEstudiantes < 1) {
      setFormError('La reserva debe incluir al menos 1 estudiante.');
      return;
    }

    if (numEstudiantes > maxCap) {
      setFormError(`La cantidad de estudiantes no puede superar la capacidad del cubículo (${maxCap} personas).`);
      return;
    }

    if (slotLockersInfo && slotLockersInfo.available_lockers < numEstudiantes) {
      setSlotOccupiedForWaitlist(false);
      setFormError(
        buildInsufficientLockersMessage(numEstudiantes, slotLockersInfo.available_lockers)
      );
      return;
    }

    if (!motivo.trim()) {
      setFormError('Por favor ingresa el motivo o propósito de la sesión de estudio.');
      return;
    }

    if (!user?.id) {
      setFormError('No se encontró una sesión activa de usuario. Por favor inicia sesión.');
      return;
    }

    if (!isCubiculoAvailable(cubiculo?.estado)) {
      setFormError('Este cubículo no se encuentra disponible para reservas.');
      return;
    }

    setIsSubmitting(true);

    try {
      // 2. Comprobación de disponibilidad previa contra Supabase (cubículo + casilleros HU041/HU044)
      const availCheck = await checkCubiculoDisponibilidad({
        cubiculoId: cubiculo.id,
        fecha,
        horaInicio,
        horaFin,
        cantidadEstudiantes: numEstudiantes,
      });

      if (!availCheck.available) {
        const canOfferWaitlist =
          availCheck.code === INSUFFICIENT_LOCKERS_CODE
            ? false
            : availCheck.allowWaitlist !== undefined
              ? Boolean(availCheck.allowWaitlist)
              : availCheck.code === RESERVATION_OVERLAP_CODE;
        setSlotOccupiedForWaitlist(canOfferWaitlist);
        setFormError(availCheck.error || 'El cubículo ya está reservado en ese rango de horas.');
        setIsSubmitting(false);
        return;
      }

      // 3. Envío seguro a Supabase
      const response = await createReserva({
        user_id: user.id,
        cubiculo_id: cubiculo.id,
        fecha,
        hora_inicio: horaInicio,
        hora_fin: horaFin,
        cantidad_estudiantes: numEstudiantes,
        motivo,
      });

      if (!response.success) {
        const canOfferWaitlist =
          response.allowWaitlist !== undefined
            ? Boolean(response.allowWaitlist)
            : response.code === RESERVATION_OVERLAP_CODE;
        setSlotOccupiedForWaitlist(canOfferWaitlist);
        setFormError(response.error);
      } else {
        setSlotOccupiedForWaitlist(false);
        setIsSuccess(true);
      }
    } catch (err) {
      console.error('Error al registrar la reserva:', err);
      setFormError('No fue posible registrar la reserva. Intenta nuevamente.');
    } finally {
      setIsSubmitting(false);
    }
  };

  // 1. Caso: Sin ID de cubículo seleccionado
  if (!cubiculoId) {
    return (
      <div className="space-y-6 animate-fadeIn">
        <div className="bg-[#FFFFFF] rounded-xl border border-[#E2E6F0] p-8 text-center max-w-xl mx-auto my-8 shadow-sm">
          <div className="w-14 h-14 mx-auto rounded-xl bg-[#EEF1F8] text-[#1C22CF] border border-[#D9DEEA] flex items-center justify-center mb-4">
            <DoorClosed className="w-7 h-7" />
          </div>
          <h2 className="text-xl font-bold text-[#070B75]">Selecciona un Cubículo</h2>
          <p className="mt-2 text-sm text-[#6B7280]">
            Para realizar una reserva, primero debes elegir un cubículo activo del catálogo universitario.
          </p>
          <div className="mt-6">
            <Link
              to="/cubiculos"
              className="inline-flex items-center gap-2 bg-[#1C22CF] hover:bg-[#161BB0] text-[#FFFFFF] text-xs font-semibold px-5 py-2.5 rounded-lg transition-colors shadow-sm"
            >
              <ArrowLeft className="w-4 h-4" />
              <span>Ir al Catálogo de Cubículos</span>
            </Link>
          </div>
        </div>
      </div>
    );
  }

  // 2. Caso: Cargando cubículo
  if (loadingCubiculo) {
    return (
      <div className="bg-[#FFFFFF] rounded-xl border border-[#E2E6F0] p-12 text-center shadow-sm max-w-xl mx-auto my-8 animate-fadeIn">
        <Loader2 className="w-8 h-8 mx-auto text-[#1C22CF] animate-spin mb-3" />
        <p className="text-sm font-semibold text-[#070B75]">Cargando información del cubículo...</p>
        <p className="text-xs text-[#6B7280] mt-1">Verificando disponibilidad en biblioteca</p>
      </div>
    );
  }

  // 3. Caso: Error cargando cubículo
  if (cubiculoError || !cubiculo) {
    return (
      <div className="bg-[#FFFFFF] rounded-xl border border-[#DC2626]/30 p-8 text-center shadow-sm max-w-xl mx-auto my-8 animate-fadeIn">
        <div className="w-12 h-12 mx-auto rounded-full bg-[#DC2626]/10 text-[#DC2626] border border-[#DC2626]/25 flex items-center justify-center mb-3">
          <AlertCircle className="w-6 h-6" />
        </div>
        <h3 className="text-base font-bold text-[#070B75]">Cubículo no encontrado</h3>
        <p className="text-xs text-[#6B7280] mt-1 mb-6">
          {cubiculoError || 'No se pudo obtener la información del espacio solicitado.'}
        </p>
        <Link
          to="/cubiculos"
          className="inline-flex items-center gap-2 bg-[#1C22CF] hover:bg-[#161BB0] text-[#FFFFFF] text-xs font-semibold px-4 py-2.5 rounded-lg transition-colors shadow-sm"
        >
          <ArrowLeft className="w-4 h-4" />
          <span>Volver al Catálogo</span>
        </Link>
      </div>
    );
  }

  const isCubiculoActivo = isCubiculoAvailable(cubiculo.estado);
  const maxCapacidadPermitida = Math.max(1, Number.parseInt(cubiculo.capacidad, 10) || 6);
  const studentCountOptions = buildStudentCountOptions(maxCapacidadPermitida);

  // Validación inmediata en tiempo real de la duración seleccionada (HU025 - Punto 11)
  const liveDurationValidation =
    horaInicio && horaFin ? validateReservationDuration(horaInicio, horaFin, durationPolicy) : null;
  const hasInvalidDuration = Boolean(liveDurationValidation && !liveDurationValidation.valid);

  // Validación inmediata en tiempo real de la anticipación seleccionada (HU026 - Punto 14)
  const liveAdvanceValidation =
    fecha && horaInicio ? validateReservationAdvance(fecha, horaInicio, advancePolicy) : null;
  const hasInvalidAdvance = Boolean(liveAdvanceValidation && !liveAdvanceValidation.valid);

  // Validación inmediata en tiempo real del horario operativo de biblioteca y feriados (HU040)
  const dayOperatingInfo = fecha ? getDayOperatingSchedule(fecha, operatingHoursPolicy) : null;
  const liveOperatingHoursValidation = fecha
    ? validateLibraryOperatingHours(fecha, horaInicio, horaFin, operatingHoursPolicy)
    : null;
  const hasInvalidOperatingHours = Boolean(
    liveOperatingHoursValidation &&
      !liveOperatingHoursValidation.valid &&
      liveOperatingHoursValidation.code !== 'invalid_schedule'
  );
  const operatingHoursSummary = formatOperatingHoursSummary(operatingHoursPolicy);

  // Verificar si el estudiante ya está inscrito en la lista de espera para el horario actual (HU027.14)
  const normShort = (t) => (t ? String(t).substring(0, 5) : '');
  const existingWaitlistEntry = (myWaitlistEntries || []).find(
    (entry) =>
      entry &&
      entry.cubiculo_id === cubiculo.id &&
      String(entry.fecha).substring(0, 10) === String(fecha).substring(0, 10) &&
      normShort(entry.hora_inicio) === normShort(horaInicio) &&
      normShort(entry.hora_fin) === normShort(horaFin) &&
      ['waiting', 'notified'].includes(entry.status)
  );

  const handleJoinWaitlist = async () => {
    if (!cubiculo?.id || !fecha || !horaInicio || !horaFin) return;
    setIsJoiningWaitlist(true);
    setWaitlistFeedback(null);

    const res = await joinReservationWaitlist({
      cubiculoId: cubiculo.id,
      fecha,
      horaInicio,
      horaFin,
      cantidadEstudiantes,
      motivo: motivo.trim() || 'Sesión desde lista de espera',
    });

    if (!res.success) {
      setFormError(res.error);
    } else {
      setWaitlistFeedback({
        position: res.position || 1,
        entry: res.data,
      });
      const updatedList = await getMyWaitlistEntries();
      if (updatedList?.success && Array.isArray(updatedList.data)) {
        setMyWaitlistEntries(updatedList.data);
      } else if (res.data) {
        setMyWaitlistEntries((prev) => [...prev, res.data]);
      }
    }
    setIsJoiningWaitlist(false);
  };

  return (
    <div className="space-y-6 max-w-3xl mx-auto animate-fadeIn">
      {/* Barra de Navegación de Regreso */}
      <div className="flex items-center justify-between">
        <Link
          to="/cubiculos"
          className="inline-flex items-center gap-2 text-xs font-semibold text-[#070B75] hover:text-[#1C22CF] transition-colors bg-[#FFFFFF] hover:bg-[#EEF1F8] px-3 py-1.5 rounded-lg border border-[#D9DEEA] shadow-xs"
        >
          <ArrowLeft className="w-4 h-4 text-[#1C22CF]" />
          <span>Volver al Catálogo</span>
        </Link>

        <span className="text-xs text-[#6B7280] font-medium">
          Módulo de Reserva (HU003)
        </span>
      </div>

      {/* Tarjeta de Información del Cubículo Seleccionado */}
      <div className="bg-[#FFFFFF] rounded-xl border border-[#E2E6F0] p-5 sm:p-6 shadow-sm">
        <div className="flex flex-col sm:flex-row sm:items-start justify-between gap-3 sm:gap-4 border-b border-[#EEF1F8] pb-4 mb-4">
          <div className="flex items-center gap-3.5">
            <div className="w-12 h-12 rounded-xl bg-[#EEF1F8] text-[#1C22CF] border border-[#D9DEEA] flex items-center justify-center flex-shrink-0">
              <DoorClosed className="w-6 h-6 text-[#1C22CF]" />
            </div>
            <div>
              <div className="flex items-center gap-2">
                <h1 className="text-xl font-bold text-[#070B75]">
                  {cubiculo.nombre || `Cubículo #${cubiculo.id}`}
                </h1>
                {isCubiculoActivo ? (
                  <span className="inline-flex items-center gap-1 px-2.5 py-0.5 rounded-full text-[11px] font-semibold bg-emerald-50 text-emerald-700 border border-emerald-200">
                    <span className="w-1.5 h-1.5 rounded-full bg-emerald-500"></span>
                    <span>Disponible</span>
                  </span>
                ) : (
                  <span className="inline-flex items-center gap-1 px-2.5 py-0.5 rounded-full text-[11px] font-semibold bg-amber-50 text-amber-700 border border-amber-200">
                    <AlertTriangle className="w-3 h-3 text-amber-600" />
                    {cubiculo.estado || 'No disponible'}
                  </span>
                )}
              </div>
              <div className="flex items-center gap-1.5 text-xs text-[#6B7280] mt-1">
                <MapPin className="w-3.5 h-3.5 text-[#6B7280]" />
                <span>{cubiculo.ubicacion || 'Biblioteca Central'}</span>
              </div>
            </div>
          </div>

          <div className="sm:text-right">
            <span className="text-[11px] text-[#6B7280] font-medium block">Capacidad máxima</span>
            <span className="text-sm font-bold text-[#070B75]">
              {cubiculo.capacidad ? `${cubiculo.capacidad} estudiantes` : 'No especificada'}
            </span>
          </div>
        </div>

        {cubiculo.descripcion && (
          <p className="text-xs text-[#6B7280] bg-[#F7F8FC] p-3 rounded-lg border border-[#E2E6F0] leading-relaxed">
            {cubiculo.descripcion}
          </p>
        )}
      </div>

      {/* Mensaje de cubículo no habilitado */}
      {!isCubiculoActivo && (
        <div className="bg-amber-50 border border-amber-200 rounded-xl p-6 text-center space-y-3">
          <div className="w-10 h-10 mx-auto rounded-full bg-amber-100 text-amber-700 flex items-center justify-center">
            <AlertTriangle className="w-5 h-5" />
          </div>
          <h3 className="text-sm font-bold text-amber-900">
            Este cubículo no está habilitado para reservas.
          </h3>
          <p className="text-xs text-amber-800 max-w-md mx-auto">
            El espacio se encuentra actualmente en estado de <strong>{cubiculo.estado}</strong> y no admite nuevas solicitudes. Por favor selecciona otro cubículo activo.
          </p>
          <div className="pt-2">
            <Link
              to="/cubiculos"
              className="inline-flex items-center gap-2 bg-[#1C22CF] text-[#FFFFFF] text-xs font-semibold px-4 py-2 rounded-lg hover:bg-[#161BB0] transition-colors"
            >
              <ArrowLeft className="w-3.5 h-3.5" />
              <span>Ver otros cubículos</span>
            </Link>
          </div>
        </div>
      )}

      {/* Mensaje de Confirmación de Éxito */}
      {isSuccess && (
        <div className="bg-emerald-50 border border-emerald-200 rounded-xl p-6 sm:p-8 text-center space-y-4 shadow-sm animate-fadeIn">
          <div className="w-14 h-14 mx-auto rounded-full bg-emerald-100 text-emerald-700 flex items-center justify-center border border-emerald-200 shadow-sm">
            <CheckCircle2 className="w-8 h-8" />
          </div>
          <div>
            <h2 className="text-xl font-bold text-emerald-900">
              Reserva registrada correctamente.
            </h2>
            <p className="text-xs sm:text-sm text-emerald-700 mt-1 max-w-md mx-auto">
              Tu solicitud para <strong>{cubiculo.nombre}</strong> el día <strong>{fecha}</strong> de <strong>{horaInicio}</strong> a <strong>{horaFin}</strong> ha sido guardada en el sistema.
            </p>
          </div>

          <div className="pt-3 flex flex-wrap items-center justify-center gap-3">
            <Link
              to="/mis-reservas"
              className="inline-flex items-center gap-2 bg-[#1C22CF] hover:bg-[#161BB0] text-[#FFFFFF] text-xs font-semibold px-5 py-2.5 rounded-lg transition-colors shadow-sm"
            >
              <CalendarCheck2 className="w-4 h-4 text-[#DDE2FF]" />
              <span>Ver mis reservas activas</span>
            </Link>
            <Link
              to="/cubiculos"
              className="inline-flex items-center gap-2 bg-[#FFFFFF] hover:bg-[#EEF1F8] text-[#070B75] border border-[#D9DEEA] text-xs font-semibold px-4 py-2.5 rounded-lg transition-colors"
            >
              <ArrowLeft className="w-4 h-4 text-[#1C22CF]" />
              <span>Volver al Catálogo</span>
            </Link>
            <button
              type="button"
              onClick={() => {
                setIsSuccess(false);
                setFecha('');
                setHoraInicio('');
                setHoraFin('');
                setCantidadEstudiantes(String(Math.min(3, maxCapacidadPermitida)));
                setMotivo('');
              }}
              className="inline-flex items-center gap-2 bg-[#FFFFFF] hover:bg-[#EEF1F8] text-[#070B75] border border-[#D9DEEA] text-xs font-semibold px-4 py-2.5 rounded-lg transition-colors"
            >
              <CalendarPlus className="w-4 h-4 text-[#1C22CF]" />
              <span>Hacer otra reserva</span>
            </button>
          </div>
        </div>
      )}

      {/* Formulario de Reserva (Solo si cubículo está activo y no se ha completado éxito) */}
      {isCubiculoActivo && !isSuccess && (
        <div className="bg-[#FFFFFF] rounded-xl border border-[#D9DEEA] p-6 sm:p-8 shadow-sm">
          <div className="mb-6 flex flex-col sm:flex-row sm:items-center sm:justify-between gap-2">
            <div>
              <h2 className="text-base sm:text-lg font-bold text-[#070B75] tracking-tight flex items-center gap-2">
                <CalendarPlus className="w-5 h-5 text-[#1C22CF]" />
                <span>Detalles de la Reserva</span>
              </h2>
              <p className="text-xs text-[#6B7280] mt-1">
                Completa los datos de tu sesión de estudio y selecciona los participantes (1 casillero obligatorio por estudiante)
              </p>
            </div>
            <div className="flex flex-wrap items-center gap-2 self-start sm:self-auto">
              <div
                data-testid="booking-operating-hours-badge"
                className="inline-flex items-center gap-1.5 px-3 py-1 rounded-full text-xs font-semibold border bg-[#F7F8FC] text-[#1F2937] border-[#D9DEEA]"
              >
                <Clock className="w-3.5 h-3.5 text-[#1C22CF]" />
                <span>Horario: {operatingHoursSummary.compactBadgeLabel}</span>
              </div>
              <div
                data-testid="booking-advance-policy-badge"
                className="inline-flex items-center gap-1.5 px-3 py-1 rounded-full text-xs font-semibold border bg-[#F7F8FC] text-[#1F2937] border-[#D9DEEA]"
              >
                <Calendar className="w-3.5 h-3.5 text-[#1C22CF]" />
                <span>Anticipación permitida: mínimo 30 min • máximo 30 días</span>
              </div>
              <div
                data-testid="booking-duration-policy-badge"
                className="inline-flex items-center gap-1.5 px-3 py-1 rounded-full text-xs font-semibold border bg-[#F7F8FC] text-[#1F2937] border-[#D9DEEA]"
              >
                <Clock className="w-3.5 h-3.5 text-[#1C22CF]" />
                <span>Duración permitida: 30 min – 2 horas</span>
              </div>
              <div
                data-testid="booking-active-limit-counter"
                className={`inline-flex items-center gap-1.5 px-3 py-1 rounded-full text-xs font-semibold border ${activeLimitInfo?.limit_reached
                  ? 'bg-amber-50 text-amber-800 border-amber-200'
                  : 'bg-[#EEF1F8] text-[#070B75] border-[#D9DEEA]'
                  }`}
              >
                <CalendarCheck2 className="w-3.5 h-3.5 text-[#1C22CF]" />
                <span>
                  Reservas activas: {activeLimitInfo?.active_count ?? 0} de {activeLimitInfo?.limit ?? 2}
                </span>
              </div>
            </div>
          </div>

          {/* Aviso de datos sugeridos por CubiBook AI (HU046 Fase 5) */}
          {assistedParams.hadParams && (
            <div
              data-testid={assistedParams.hasInvalid ? 'booking-assisted-invalid' : 'booking-assisted-notice'}
              className="mb-6 p-3.5 rounded-xl bg-[#EEF1F8] border border-[#D9DEEA] flex items-start gap-2.5 text-xs text-[#070B75]"
            >
              <AlertCircle className="w-4 h-4 text-[#1C22CF] mt-0.5 flex-shrink-0" />
              <span className="font-medium">
                {assistedParams.hasInvalid
                  ? 'Algunos datos sugeridos no eran válidos y fueron ignorados. Revisa y completa el formulario manualmente.'
                  : 'Datos sugeridos por CubiBook AI. Revísalos y confirma tu reserva; la disponibilidad se verificará nuevamente al confirmar.'}
              </span>
            </div>
          )}

          {/* Aviso de restricción temporal por inasistencias o sanción activa (HU023 & HU042.13: Prioritario) */}
          {restrictionInfo?.restricted && (
            <div
              data-testid="booking-restriction-banner"
              className="mb-6 p-4 rounded-xl bg-rose-50 border border-rose-200 flex items-start gap-3 text-rose-900 text-xs animate-fadeIn"
            >
              <AlertTriangle className="w-5 h-5 text-rose-600 mt-0.5 flex-shrink-0" />
              <div className="flex-1 space-y-1">
                <h3 className="text-sm font-bold text-rose-900">
                  Reservas temporalmente restringidas
                </h3>
                <p className="text-xs text-rose-800">
                  {restrictionInfo.type && restrictionInfo.type !== 'no_show' ? (
                    <>
                      No puedes realizar nuevas reservas porque tienes una sanción activa hasta{' '}
                      <strong>{restrictionInfo.ends_date_sv}</strong>.
                    </>
                  ) : (
                    <>
                      Has alcanzado el límite de inasistencias permitido. Podrás volver a reservar a partir del{' '}
                      <strong>{restrictionInfo.ends_date_sv}</strong>.
                    </>
                  )}
                </p>
                <p className="text-[11px] text-rose-700 font-medium">
                  Podrás volver a reservar a partir del {restrictionInfo.ends_at_sv}.
                </p>
              </div>
            </div>
          )}

          {/* Advertencia preventiva de inasistencias acumuladas 1 o 2 de 3 (HU042.15) */}
          {!restrictionInfo?.restricted && noShowWarningInfo?.message && (
            <div
              data-testid="booking-noshow-warning-banner"
              className="mb-6 p-3.5 rounded-xl bg-amber-50 border border-amber-200 flex items-start gap-2.5 text-amber-900 text-xs animate-fadeIn"
            >
              <AlertTriangle className="w-4 h-4 text-amber-600 mt-0.5 flex-shrink-0" />
              <div className="flex-1">
                <span className="font-semibold">{noShowWarningInfo.message}</span>
              </div>
            </div>
          )}

          {/* Aviso de límite de reservas activas alcanzado (HU024 - Puntos 20 y 31: solo si no hay bloqueo HU023 prioritario) */}
          {!restrictionInfo?.restricted && activeLimitInfo?.limit_reached && (
            <div
              data-testid="booking-active-limit-banner"
              className="mb-6 p-4 rounded-xl bg-amber-50 border border-amber-200 flex items-start gap-3 text-amber-900 text-xs animate-fadeIn"
            >
              <AlertTriangle className="w-5 h-5 text-amber-600 mt-0.5 flex-shrink-0" />
              <div className="flex-1 space-y-1">
                <h3 className="text-sm font-bold text-amber-900">
                  Has alcanzado el máximo de reservas activas.
                </h3>
                <p className="text-xs text-amber-800">
                  {ACTIVE_RESERVATION_LIMIT_MESSAGE} Podrás realizar una nueva solicitud cuando una de tus reservas actuales finalice o sea cancelada.
                </p>
              </div>
            </div>
          )}

          {/* Banner de Error en el Formulario */}
          {formError && (
            <div className="mb-6 p-4 rounded-lg bg-rose-50 border border-rose-200 flex items-start gap-3 text-rose-800 text-xs animate-fadeIn">
              <AlertCircle className="w-4 h-4 text-rose-600 mt-0.5 flex-shrink-0" />
              <div className="flex-1">
                <span className="font-semibold block mb-0.5">Atención:</span>
                <span>{formError}</span>
              </div>
            </div>
          )}

          {/* Panel de Lista de Espera cuando el horario está ocupado (HU027.14) */}
          {!restrictionInfo?.restricted &&
            !hasInvalidDuration &&
            !hasInvalidOperatingHours &&
            !hasInvalidAdvance &&
            (slotOccupiedForWaitlist || Boolean(existingWaitlistEntry) || Boolean(waitlistFeedback)) && (
              <div
                data-testid="booking-slot-occupied-waitlist"
                className="mb-6 p-4 rounded-xl bg-[#EEF1F8] border border-[#D9DEEA] flex flex-col sm:flex-row sm:items-center justify-between gap-3 text-xs animate-fadeIn"
              >
                <div className="space-y-1">
                  <span className="inline-flex items-center gap-1.5 font-bold text-[#070B75] text-sm">
                    <Clock className="w-4 h-4 text-[#1C22CF]" />
                    <span>Horario ocupado</span>
                  </span>
                  {existingWaitlistEntry || waitlistFeedback ? (
                    <div
                      data-testid="booking-waitlist-enrolled-badge"
                      className="text-[#1F2937] space-y-0.5"
                    >
                      <p className="font-semibold text-emerald-700">
                        Ya estás en la lista de espera
                      </p>
                      <p className="text-xs font-bold text-[#070B75]">
                        Posición: {existingWaitlistEntry?.position ?? waitlistFeedback?.position ?? 1}
                      </p>
                    </div>
                  ) : (
                    <p className="text-[#6B7280]">
                      Este horario está reservado actualmente. Puedes unirte a la lista de espera por si se libera.
                    </p>
                  )}
                </div>

                {!existingWaitlistEntry && !waitlistFeedback && (
                  <button
                    type="button"
                    data-testid="join-waitlist-btn"
                    disabled={isJoiningWaitlist}
                    onClick={handleJoinWaitlist}
                    className="inline-flex items-center justify-center gap-2 px-4 py-2 rounded-lg bg-[#1C22CF] hover:bg-[#161BB0] text-[#FFFFFF] text-xs font-semibold transition-colors shadow-sm disabled:opacity-60 flex-shrink-0"
                  >
                    {isJoiningWaitlist && <Loader2 className="w-3.5 h-3.5 animate-spin" />}
                    <span>Unirme a lista de espera</span>
                  </button>
                )}
              </div>
            )}

          <form onSubmit={handleSubmit} className="space-y-5">
            {/* Campo: Fecha */}
            <div>
              <label
                htmlFor="fecha"
                className="block text-xs font-semibold text-[#1F2937] uppercase tracking-wider mb-1.5"
              >
                Fecha de la sesión *
              </label>
              <div className="relative rounded-lg shadow-xs">
                <div className="absolute inset-y-0 left-0 pl-3 flex items-center pointer-events-none text-[#6B7280]">
                  <Calendar className="w-4 h-4" />
                </div>
                <input
                  id="fecha"
                  name="fecha"
                  type="date"
                  required
                  min={todayISO}
                  max={maxDateISO}
                  value={fecha}
                  onChange={(e) => setFecha(e.target.value)}
                  className="block w-full pl-9 pr-3 py-2.5 bg-[#FFFFFF] border border-[#D9DEEA] rounded-lg text-sm text-[#1F2937] focus:outline-none focus:border-[#1C22CF] focus:ring-2 focus:ring-[#1C22CF]/20 transition-all"
                />
              </div>
            </div>

            {/* Fila: Horario de Inicio y Horario de Fin */}
            <div className="grid grid-cols-1 sm:grid-cols-2 gap-4">
              <div>
                <label
                  htmlFor="hora_inicio"
                  className="block text-xs font-semibold text-[#1F2937] uppercase tracking-wider mb-1.5"
                >
                  Hora de inicio *
                </label>
                <div className="relative rounded-lg shadow-xs">
                  <div className="absolute inset-y-0 left-0 pl-3 flex items-center pointer-events-none text-[#6B7280]">
                    <Clock className="w-4 h-4" />
                  </div>
                  <input
                    id="hora_inicio"
                    name="hora_inicio"
                    type="time"
                    required
                    min={dayOperatingInfo?.isOpenDay ? dayOperatingInfo.open : undefined}
                    max={dayOperatingInfo?.isOpenDay ? dayOperatingInfo.close : undefined}
                    value={horaInicio}
                    onChange={(e) => setHoraInicio(e.target.value)}
                    className="block w-full pl-9 pr-3 py-2.5 bg-[#FFFFFF] border border-[#D9DEEA] rounded-lg text-sm text-[#1F2937] focus:outline-none focus:border-[#1C22CF] focus:ring-2 focus:ring-[#1C22CF]/20 transition-all"
                  />
                </div>
              </div>

              <div>
                <label
                  htmlFor="hora_fin"
                  className="block text-xs font-semibold text-[#1F2937] uppercase tracking-wider mb-1.5"
                >
                  Hora de finalización *
                </label>
                <div className="relative rounded-lg shadow-xs">
                  <div className="absolute inset-y-0 left-0 pl-3 flex items-center pointer-events-none text-[#6B7280]">
                    <Clock className="w-4 h-4" />
                  </div>
                  <input
                    id="hora_fin"
                    name="hora_fin"
                    type="time"
                    required
                    min={dayOperatingInfo?.isOpenDay ? dayOperatingInfo.open : undefined}
                    max={dayOperatingInfo?.isOpenDay ? dayOperatingInfo.close : undefined}
                    value={horaFin}
                    onChange={(e) => setHoraFin(e.target.value)}
                    className="block w-full pl-9 pr-3 py-2.5 bg-[#FFFFFF] border border-[#D9DEEA] rounded-lg text-sm text-[#1F2937] focus:outline-none focus:border-[#1C22CF] focus:ring-2 focus:ring-[#1C22CF]/20 transition-all"
                  />
                </div>
              </div>
            </div>

            {dayOperatingInfo?.isOpenDay && (
              <p
                data-testid="booking-day-schedule-hint"
                className="text-[11px] text-[#6B7280] -mt-2"
              >
                Horario habilitado para el día seleccionado ({dayOperatingInfo.dayLabel}):{' '}
                <strong className="text-[#070B75]">
                  {dayOperatingInfo.open} – {dayOperatingInfo.close}
                </strong>
                .
              </p>
            )}

            {/* Mensaje inmediato de horario operativo / feriado inválido (HU040) */}
            {!hasInvalidDuration && hasInvalidOperatingHours && (
              <div
                data-testid="booking-operating-hours-error"
                className="p-3 rounded-lg bg-rose-50 border border-rose-200 flex items-center gap-2 text-rose-800 text-xs animate-fadeIn"
              >
                <AlertCircle className="w-4 h-4 text-rose-600 flex-shrink-0" />
                <span className="font-medium">{liveOperatingHoursValidation.error}</span>
              </div>
            )}

            {/* Mensaje inmediato de duración inválida (HU025 - Punto 11) */}
            {hasInvalidDuration && (
              <div
                data-testid="booking-duration-error"
                className="p-3 rounded-lg bg-rose-50 border border-rose-200 flex items-center gap-2 text-rose-800 text-xs animate-fadeIn"
              >
                <AlertCircle className="w-4 h-4 text-rose-600 flex-shrink-0" />
                <span className="font-medium">{liveDurationValidation.error}</span>
              </div>
            )}

            {/* Mensaje inmediato de anticipación inválida (HU026 - Punto 14) */}
            {!hasInvalidDuration && hasInvalidAdvance && (
              <div
                data-testid="booking-advance-error"
                className="p-3 rounded-lg bg-rose-50 border border-rose-200 flex items-center gap-2 text-rose-800 text-xs animate-fadeIn"
              >
                <AlertCircle className="w-4 h-4 text-rose-600 flex-shrink-0" />
                <span className="font-medium">{liveAdvanceValidation.error}</span>
              </div>
            )}

            {/* Campo: Cantidad de Estudiantes y Casilleros Vinculados (HU044) */}
            <div>
              <label
                htmlFor="cantidad_estudiantes"
                className="block text-xs font-semibold text-[#1F2937] uppercase tracking-wider mb-1.5"
              >
                Cantidad de estudiantes *
              </label>
              <div className="relative rounded-lg shadow-xs">
                <div className="absolute inset-y-0 left-0 pl-3 flex items-center pointer-events-none text-[#6B7280]">
                  <Users className="w-4 h-4" />
                </div>
                <select
                  id="cantidad_estudiantes"
                  name="cantidad_estudiantes"
                  data-testid="booking-student-count-select"
                  required
                  min="1"
                  max={maxCapacidadPermitida}
                  value={String(cantidadEstudiantes ?? '')}
                  onChange={(e) => {
                    setCantidadEstudiantes(e.target.value);
                    setFormError(null);
                  }}
                  aria-describedby="cantidad-estudiantes-hint"
                  className="cbk-select block w-full pl-9 py-2.5 text-sm"
                >
                  <option value="">{SELECT_PLACEHOLDER_LABEL}</option>
                  {studentCountOptions.map((opt) => (
                    <option key={opt.value} value={opt.value}>
                      {opt.label}
                    </option>
                  ))}
                </select>
              </div>
              <p id="cantidad-estudiantes-hint" className="text-[11px] text-[#6B7280] mt-1">
                Capacidad del cubículo: <strong className="text-[#1F2937]">1 a {maxCapacidadPermitida} {maxCapacidadPermitida === 1 ? 'estudiante' : 'estudiantes'}</strong> (1 casillero obligatorio por estudiante).
              </p>

              {/* Resumen de casilleros obligatorios vinculados (HU044) */}
              <div
                data-testid="booking-lockers-info"
                className={`mt-2.5 p-3 rounded-lg border text-xs flex flex-col sm:flex-row sm:items-center justify-between gap-2 ${slotLockersInfo &&
                  slotLockersInfo.available_lockers < (Number.parseInt(cantidadEstudiantes, 10) || 1)
                  ? 'bg-rose-50 border-rose-200 text-rose-900'
                  : 'bg-[#F7F8FC] border-[#E2E6F0] text-[#1F2937]'
                  }`}
              >
                <div className="flex items-center gap-2">
                  <Lock className="w-4 h-4 text-[#1C22CF] flex-shrink-0" />
                  <span>
                    Casilleros requeridos:{' '}
                    <strong className="text-[#070B75]">
                      {Math.max(1, Number.parseInt(cantidadEstudiantes, 10) || 1)}
                    </strong>{' '}
                    (asignación automática sin ingreso de mochilas)
                  </span>
                </div>
                {slotLockersInfo && (
                  <span
                    data-testid="booking-available-lockers-badge"
                    className="font-semibold text-[11px] px-2.5 py-0.5 rounded-full bg-[#EEF1F8] text-[#070B75] border border-[#D9DEEA] self-start sm:self-auto"
                  >
                    {slotLockersInfo.within_operating_hours === false
                      ? 'Casilleros reservables: 0 (fuera de horario)'
                      : `Casilleros disponibles: ${slotLockersInfo.available_lockers}`}
                  </span>
                )}
              </div>

              {slotLockersInfo &&
                slotLockersInfo.within_operating_hours !== false &&
                slotLockersInfo.available_lockers < (Number.parseInt(cantidadEstudiantes, 10) || 1) && (
                  <div
                    data-testid="booking-insufficient-lockers-warning"
                    className="mt-2 p-3 rounded-lg bg-rose-50 border border-rose-200 flex items-start gap-2 text-rose-800 text-xs"
                  >
                    <AlertCircle className="w-4 h-4 text-rose-600 mt-0.5 flex-shrink-0" />
                    <span className="font-medium">
                      {buildInsufficientLockersMessage(
                        Math.max(1, Number.parseInt(cantidadEstudiantes, 10) || 1),
                        slotLockersInfo.available_lockers
                      )}{' '}
                      Puedes reducir la cantidad de estudiantes o elegir otro horario.
                    </span>
                  </div>
                )}
            </div>

            {/* Campo: Motivo */}
            <div>
              <label
                htmlFor="motivo"
                className="block text-xs font-semibold text-[#1F2937] uppercase tracking-wider mb-1.5"
              >
                Motivo o tema de estudio *
              </label>
              <textarea
                id="motivo"
                name="motivo"
                rows={3}
                required
                value={motivo}
                onChange={(e) => setMotivo(e.target.value)}
                placeholder="Describe brevemente la actividad académica o proyecto a realizar..."
                className="block w-full p-3 bg-[#FFFFFF] border border-[#D9DEEA] rounded-lg text-sm text-[#1F2937] placeholder-[#6B7280] focus:outline-none focus:border-[#1C22CF] focus:ring-2 focus:ring-[#1C22CF]/20 transition-all resize-none"
              />
            </div>

            {/* Botón de Envío con estado de carga */}
            <div className="pt-3 border-t border-[#EEF1F8]">
              <button
                type="submit"
                data-testid="submit-booking-btn"
                disabled={
                  isSubmitting ||
                  Boolean(restrictionInfo?.restricted) ||
                  Boolean(activeLimitInfo?.limit_reached) ||
                  hasInvalidDuration ||
                  hasInvalidOperatingHours ||
                  hasInvalidAdvance
                }
                className="w-full flex items-center justify-center gap-2 py-3 px-4 border border-transparent rounded-lg shadow-sm text-sm font-semibold text-[#FFFFFF] bg-[#1C22CF] hover:bg-[#161BB0] focus:outline-none focus:ring-2 focus:ring-offset-2 focus:ring-[#1C22CF] transition-colors disabled:opacity-70 disabled:cursor-not-allowed"
              >
                {isSubmitting ? (
                  <>
                    <Loader2 className="w-4 h-4 animate-spin text-[#DDE2FF]" />
                    <span>Registrando reserva...</span>
                  </>
                ) : (
                  <>
                    <Send className="w-4 h-4 text-[#DDE2FF]" />
                    <span>Confirmar Reserva</span>
                  </>
                )}
              </button>
            </div>
          </form>
        </div>
      )}
    </div>
  );
}
