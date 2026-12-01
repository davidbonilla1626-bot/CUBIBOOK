import React, { useState, useEffect } from 'react';
import { Link, useLocation } from 'react-router-dom';
import { useAuth } from '../context/AuthContext';
import { getCubiculosCount } from '../services/cubiculosService';
import {
  getMyActiveReservas,
  getLibraryOperatingHoursPolicy,
  formatOperatingHoursSummary,
  DEFAULT_LIBRARY_OPERATING_HOURS,
  OPERATING_HOURS_UPDATED_EVENT,
} from '../services/reservasService';
import {

  CalendarCheck2,
  Clock,
  ArrowRight,
  CalendarPlus,
  CheckCircle2,
  ShieldAlert,
  DoorClosed,
  Info,
  X
} from 'lucide-react';

export default function HomePage() {
  const { user } = useAuth();
  const location = useLocation();
  const [cubiculosCount, setCubiculosCount] = useState(null);
  const [activeReservas, setActiveReservas] = useState([]);
  const [loadingReservas, setLoadingReservas] = useState(true);
  const [operatingHoursPolicy, setOperatingHoursPolicy] = useState(DEFAULT_LIBRARY_OPERATING_HOURS);
  const [accessWarning, setAccessWarning] = useState(
    location.state?.accessDenied ? (location.state?.message || 'No tienes permisos para acceder a esta sección.') : null
  );

  useEffect(() => {
    let mounted = true;
    async function loadData() {
      const [countResult, hoursResult] = await Promise.all([
        getCubiculosCount(),
        getLibraryOperatingHoursPolicy(),
      ]);
      if (!mounted) return;
      if (countResult.success) {
        setCubiculosCount(countResult.count);
      }
      if (hoursResult?.success && hoursResult.policy) {
        setOperatingHoursPolicy(hoursResult.policy);
      }

      // 2. Cargar reservas activas reales del usuario autenticado
      if (user?.id) {
        setLoadingReservas(true);
        const reservasResult = await getMyActiveReservas(user.id);
        if (mounted && reservasResult.success) {
          setActiveReservas(reservasResult.data || []);
        }
        if (mounted) setLoadingReservas(false);
      }
    }

    const handleHoursUpdated = (ev) => {
      if (ev?.detail) {
        setOperatingHoursPolicy(ev.detail);
      }
    };

    loadData();
    if (typeof window !== 'undefined') {
      window.addEventListener(OPERATING_HOURS_UPDATED_EVENT, handleHoursUpdated);
    }
    return () => {
      mounted = false;
      if (typeof window !== 'undefined') {
        window.removeEventListener(OPERATING_HOURS_UPDATED_EVENT, handleHoursUpdated);
      }
    };
  }, [user?.id]);

  const hoursSummary = formatOperatingHoursSummary(operatingHoursPolicy);

  // Próxima reserva más cercana (primer elemento ordenado por fecha y hora ascendente)
  const nextReserva = activeReservas.length > 0 ? activeReservas[0] : null;

  return (
    <div className="space-y-8 animate-fadeIn">
      {/* Alerta de Acceso Denegado a Ruta Administrativa */}
      {accessWarning && (
        <div className="bg-amber-50 border border-amber-200 rounded-xl p-4 sm:p-5 flex items-start justify-between gap-4 text-amber-900 shadow-sm animate-fadeIn">
          <div className="flex items-start gap-3">
            <div className="w-8 h-8 rounded-lg bg-amber-100 border border-amber-200 flex items-center justify-center flex-shrink-0 text-amber-700">
              <ShieldAlert className="w-5 h-5" />
            </div>
            <div>
              <h4 className="text-sm font-bold text-amber-900">Acceso no autorizado al panel administrativo</h4>
              <p className="text-xs text-amber-700 mt-1 leading-relaxed">{accessWarning}</p>
            </div>
          </div>
          <button
            type="button"
            onClick={() => setAccessWarning(null)}
            className="text-amber-500 hover:text-amber-800 p-1.5 rounded-lg hover:bg-amber-100 transition-colors focus:outline-none"
            aria-label="Cerrar advertencia"
          >
            <X className="w-4 h-4" />
          </button>
        </div>
      )}

      {/* Welcome Banner */}
      <div className="bg-[#FFFFFF] rounded-xl border border-[#E2E6F0] p-6 sm:p-8 shadow-sm">
        <div className="max-w-3xl">
          <div className="inline-flex items-center gap-2 px-3 py-1 rounded-full bg-[#EEF1F8] text-[#070B75] text-xs font-semibold mb-3 border border-[#D9DEEA]">
            <span className="w-2 h-2 rounded-full bg-[#1C22CF] animate-pulse"></span>
            <span>Semestre Académico 2026</span>
          </div>
          <h1 className="text-2xl sm:text-3xl font-bold text-[#070B75] tracking-tight">
            Bienvenido a CubiBook
          </h1>
          <p className="mt-2 text-sm sm:text-base text-[#6B7280] leading-relaxed">
            Sistema de reserva y gestión de cubículos universitarios. Consulta la disponibilidad de espacios de estudio individuales o grupales y planifica tus sesiones académicas fácilmente.
          </p>

          <div className="mt-6 flex flex-wrap gap-3">
            <Link
              to="/cubiculos"
              className="inline-flex items-center gap-2 bg-[#1C22CF] hover:bg-[#161BB0] text-[#FFFFFF] text-sm font-semibold px-4 py-2.5 rounded-lg transition-colors shadow-sm"
            >
              <CalendarPlus className="w-4 h-4 text-[#DDE2FF]" />
              <span>Solicitar Cubículo</span>
              <ArrowRight className="w-4 h-4 ml-1" />
            </Link>
            <Link
              to="/mis-reservas"
              className="inline-flex items-center gap-2 bg-[#FFFFFF] hover:bg-[#EEF1F8] text-[#070B75] border border-[#D9DEEA] text-sm font-semibold px-4 py-2.5 rounded-lg transition-colors"
            >
              <CalendarCheck2 className="w-4 h-4 text-[#1C22CF]" />
              <span>Mis Reservas Activas</span>
            </Link>
          </div>
        </div>
      </div>

      {/* Resumen del Sistema (Datos reales de Supabase) */}
      <div>
        <div className="flex items-center justify-between mb-4">
          <h2 className="text-base font-bold text-[#070B75] tracking-tight">
            Resumen del Sistema
          </h2>
          <span className="text-xs text-[#6B7280] font-medium">
            Panel informativo en tiempo real
          </span>
        </div>

        <div className="grid grid-cols-1 md:grid-cols-3 gap-5">
          {/* Card 1: Cubículos Registrados (Datos reales de Supabase) */}
          <div className="bg-[#FFFFFF] rounded-xl border border-[#E2E6F0] p-5 shadow-sm hover:border-[#D9DEEA] transition-all">
            <div className="flex items-center justify-between">
              <span className="text-xs font-semibold text-[#6B7280] uppercase tracking-wider">
                Catálogo de Cubículos
              </span>
              <div className="w-9 h-9 rounded-lg bg-emerald-50 text-emerald-600 border border-emerald-100 flex items-center justify-center">
                <DoorClosed className="w-5 h-5" />
              </div>
            </div>
            <div className="mt-4">
              <div className="flex items-baseline gap-2">
                <span className="text-3xl font-bold text-[#070B75]">
                  {cubiculosCount !== null ? cubiculosCount : '...'}
                </span>
                <span className="text-sm font-medium text-[#6B7280]">cubículos registrados</span>
              </div>
              <p className="mt-1 text-xs text-emerald-600 font-medium flex items-center gap-1">
                <CheckCircle2 className="w-3.5 h-3.5" />
                Espacios en Biblioteca Central
              </p>
            </div>
            <div className="mt-4 pt-3 border-t border-[#EEF1F8]">
              <Link
                to="/cubiculos"
                className="text-xs font-semibold text-[#1C22CF] hover:text-[#161BB0] flex items-center gap-1"
              >
                <span>Ver catálogo de cubículos</span>
                <ArrowRight className="w-3 h-3" />
              </Link>
            </div>
          </div>

          {/* Card 2: Mis Reservas Activas (Datos reales del usuario) */}
          <div className="bg-[#FFFFFF] rounded-xl border border-[#E2E6F0] p-5 shadow-sm hover:border-[#D9DEEA] transition-all">
            <div className="flex items-center justify-between">
              <span className="text-xs font-semibold text-[#6B7280] uppercase tracking-wider">
                Mis Reservas
              </span>
              <div className="w-9 h-9 rounded-lg bg-[#EEF1F8] text-[#1C22CF] border border-[#D9DEEA] flex items-center justify-center">
                <CalendarCheck2 className="w-5 h-5" />
              </div>
            </div>
            <div className="mt-4">
              <div className="flex items-baseline gap-2">
                <span className="text-3xl font-bold text-[#070B75]">
                  {loadingReservas ? '...' : activeReservas.length}
                </span>
                <span className="text-sm font-medium text-[#6B7280]">
                  {activeReservas.length === 1 ? 'reserva activa' : 'reservas activas'}
                </span>
              </div>
              <p className="mt-1 text-xs text-[#6B7280]">
                {activeReservas.length > 0
                  ? 'Solicitudes pendientes o confirmadas'
                  : 'Sin solicitudes vigentes'}
              </p>
            </div>
            <div className="mt-4 pt-3 border-t border-[#EEF1F8]">
              <Link
                to="/mis-reservas"
                className="text-xs font-semibold text-[#1C22CF] hover:text-[#161BB0] flex items-center gap-1"
              >
                <span>Gestionar mis reservas</span>
                <ArrowRight className="w-3 h-3" />
              </Link>
            </div>
          </div>

          {/* Card 3: Próxima Reserva (Datos reales de la primera reserva) */}
          <div className="bg-[#FFFFFF] rounded-xl border border-[#E2E6F0] p-5 shadow-sm hover:border-[#D9DEEA] transition-all">
            <div className="flex items-center justify-between">
              <span className="text-xs font-semibold text-[#6B7280] uppercase tracking-wider">
                Próxima Reserva
              </span>
              <div className="w-9 h-9 rounded-lg bg-amber-50 text-amber-700 border border-amber-100 flex items-center justify-center">
                <Clock className="w-5 h-5" />
              </div>
            </div>
            <div className="mt-4">
              {nextReserva ? (
                <>
                  <div className="text-sm font-semibold text-[#1F2937] truncate">
                    {nextReserva.cubiculos?.nombre || 'Cubículo'}{' '}
                    <span className="text-xs font-normal text-[#6B7280]">
                      ({nextReserva.cantidad_estudiantes} personas)
                    </span>
                  </div>
                  <p className="mt-1 text-xs font-medium text-amber-800 bg-amber-50 rounded px-2 py-1 inline-block border border-amber-200/60">
                    {nextReserva.fecha}: {nextReserva.hora_inicio?.substring(0, 5)} - {nextReserva.hora_fin?.substring(0, 5)} hrs
                  </p>
                </>
              ) : (
                <>
                  <div className="text-sm font-semibold text-[#1F2937]">
                    Sin reservas programadas
                  </div>
                  <p className="mt-1 text-xs text-[#6B7280]">
                    No tienes turnos activos en biblioteca
                  </p>
                </>
              )}
            </div>
            <div className="mt-4 pt-3 border-t border-[#EEF1F8]">
              <Link
                to="/mis-reservas"
                className="text-xs font-semibold text-[#1C22CF] hover:text-[#161BB0] flex items-center gap-1"
              >
                <span>Ver detalles de reservas</span>
                <ArrowRight className="w-3 h-3" />
              </Link>
            </div>
          </div>
        </div>
      </div>

      {/* Information Panels */}
      <div className="grid grid-cols-1 lg:grid-cols-2 gap-6">
        {/* Normas Básicas */}
        <div className="bg-[#FFFFFF] rounded-xl border border-[#E2E6F0] p-6 shadow-sm">
          <div className="flex items-center gap-2.5 mb-4 text-[#070B75]">
            <ShieldAlert className="w-5 h-5 text-[#1C22CF]" />
            <h3 className="text-base font-bold text-[#070B75]">
              Normas de Uso de Cubículos
            </h3>
          </div>
          <ul className="space-y-3 text-sm text-[#6B7280]">
            <li className="flex items-start gap-2">
              <span className="w-1.5 h-1.5 rounded-full bg-[#1C22CF] mt-2"></span>
              <span>El tiempo máximo de reserva continuo es de <strong className="text-[#1F2937]">2 horas</strong> por grupo o estudiante.</span>
            </li>
            <li className="flex items-start gap-2">
              <span className="w-1.5 h-1.5 rounded-full bg-[#1C22CF] mt-2"></span>
              <span>Tolerancia de <strong className="text-[#1F2937]">15 minutos</strong> para presentarse en recepción de biblioteca antes de liberar el cubículo.</span>
            </li>
            <li className="flex items-start gap-2">
              <span className="w-1.5 h-1.5 rounded-full bg-[#1C22CF] mt-2"></span>
              <span>Mantener un volumen de voz moderado para preservar el ambiente de estudio.</span>
            </li>
          </ul>
        </div>

        {/* Horarios y Ubicaciones */}
        <div className="bg-[#FFFFFF] rounded-xl border border-[#E2E6F0] p-6 shadow-sm">
          <div className="flex items-center gap-2.5 mb-4 text-[#070B75]">
            <Info className="w-5 h-5 text-[#1C22CF]" />
            <h3 className="text-base font-bold text-[#070B75]">
              Horario de Atención de Biblioteca
            </h3>
          </div>
          <div className="space-y-3 text-sm text-[#6B7280]" data-testid="home-operating-hours-panel">
            <div className="flex justify-between py-1.5 border-b border-[#EEF1F8]">
              <span className="font-medium text-[#1F2937]">Lunes a Viernes</span>
              <span data-testid="home-hours-weekdays">{hoursSummary.weekdaysLabel}</span>
            </div>
            <div className="flex justify-between py-1.5 border-b border-[#EEF1F8]">
              <span className="font-medium text-[#1F2937]">Sábados</span>
              <span data-testid="home-hours-saturday">{hoursSummary.saturdayLabel}</span>
            </div>
            <div className="flex justify-between py-1.5">
              <span className="font-medium text-[#1F2937]">Domingos y Feriados</span>
              <span className="text-[#6B7280]" data-testid="home-hours-sunday-holidays">
                {hoursSummary.sundayAndHolidaysLabel}
              </span>
            </div>
            {(operatingHoursPolicy.holidays || []).length > 0 && (
              <div className="pt-2 border-t border-[#EEF1F8] text-xs text-[#6B7280]">
                <span className="font-semibold text-[#070B75]">Cierres registrados: </span>
                <span>
                  {operatingHoursPolicy.holidays
                    .slice(0, 3)
                    .map((h) => `${h.date} (${h.name})`)
                    .join(' · ')}
                </span>
              </div>
            )}
          </div>
        </div>
      </div>
    </div>
  );
}
