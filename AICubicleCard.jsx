import React from 'react';
import {
  CheckCircle2,
  Users,
  Clock,
  Calendar,
  Lock,
  MapPin,
  Cpu,
  Sparkles,
  ArrowRight,
} from 'lucide-react';
import {
  normalizeCubicleLocation,
  buildAssistedBookingUrl,
} from '../../services/aiService';

/**
 * HU046 – Fases 3, 4 y 5: Tarjeta reutilizable de cubículo disponible dentro del chat (`AICubicleCard.jsx`)
 * - Recibe exclusivamente objetos estructurados y validados desde los servicios autorizados de CubiBook.
 * - Normaliza la ubicación sin duplicaciones ("Biblioteca Central · Piso 1 · Ala Este").
 * - Muestra: Nombre, Código, Fecha exacta consultada, Horario, Capacidad, Tamaño del grupo,
 *   Casilleros requeridos y disponibles, Ubicación, Equipamiento, Distintivo de recomendación (cuando aplica)
 *   y botón "Continuar con la reserva".
 * - No crea reservas automáticamente: transfiere los parámetros sugeridos al formulario oficial `/reservar/:cubiculoId`.
 */
export default function AICubicleCard({ cubicle, onContinueBooking }) {
  if (!cubicle || typeof cubicle !== 'object' || !cubicle.id) {
    return null;
  }

  const displayTitle = cubicle.name || cubicle.code || 'Cubículo';
  const showCodeBadge =
    cubicle.code &&
    cubicle.name &&
    !String(cubicle.name).toLowerCase().includes(String(cubicle.code).toLowerCase());

  const capacityNum = Number.parseInt(cubicle.capacity, 10);
  const studentCountNum = Number.parseInt(cubicle.studentCount, 10);
  const requiredLockersNum = Number.parseInt(
    cubicle.requiredLockers ?? cubicle.studentCount,
    10
  );
  const availableLockersNum =
    cubicle.availableLockers !== null && cubicle.availableLockers !== undefined
      ? Number.parseInt(cubicle.availableLockers, 10)
      : null;

  const resourcesList = Array.isArray(cubicle.resources)
    ? cubicle.resources.filter((r) => typeof r === 'string' && r.trim().length > 0)
    : [];

  const normalizedLocation = cubicle.location
    ? normalizeCubicleLocation({ rawLocation: cubicle.location })
    : '';

  const bookingUrl =
    cubicle.bookingUrl ||
    buildAssistedBookingUrl({
      cubicleId: cubicle.id,
      dateISO: cubicle.dateISO || '',
      startTime: cubicle.startTime || '',
      endTime: cubicle.endTime || '',
      studentCount: !Number.isNaN(studentCountNum) ? studentCountNum : null,
    });

  const handleContinueClick = () => {
    if (typeof onContinueBooking === 'function') {
      onContinueBooking(cubicle, bookingUrl);
    }
  };

  return (
    <article
      data-testid="ai-cubicle-card"
      data-cubicle-id={cubicle.id}
      className={`bg-[#FFFFFF] border rounded-xl p-3 shadow-2xs space-y-2 text-xs text-[#1F2937] transition-colors ${
        cubicle.isRecommended
          ? 'border-[#1C22CF] ring-1 ring-[#1C22CF]/20'
          : 'border-[#D9DEEA]'
      }`}
    >
      {/* Encabezado del cubículo y distintivo de recomendación */}
      <div className="flex items-start justify-between gap-2 border-b border-[#E2E6F0] pb-2">
        <div className="min-w-0">
          <div className="flex items-center gap-1.5 flex-wrap">
            <h4
              data-testid="ai-cubicle-card-title"
              className="font-bold text-[#070B75] text-xs tracking-tight"
            >
              {displayTitle}
            </h4>
            {showCodeBadge && (
              <span
                data-testid="ai-cubicle-card-code"
                className="px-1.5 py-0.5 rounded bg-[#EEF1F8] text-[#070B75] font-semibold text-[10px] border border-[#D9DEEA]"
              >
                {cubicle.code}
              </span>
            )}
            {cubicle.isRecommended && (
              <span
                data-testid="ai-cubicle-recommended-badge"
                className="inline-flex items-center gap-1 px-2 py-0.5 rounded-full bg-[#070B75] text-[#FFFFFF] font-semibold text-[10px]"
              >
                <Sparkles className="w-2.5 h-2.5 text-[#DDE2FF]" />
                <span>Recomendado</span>
              </span>
            )}
          </div>
          <p className="text-[11px] text-emerald-700 font-medium flex items-center gap-1 mt-0.5">
            <CheckCircle2 className="w-3.5 h-3.5 text-emerald-600 flex-shrink-0" />
            <span>Disponible para el horario consultado.</span>
          </p>
          {cubicle.isRecommended && cubicle.recommendationReason && (
            <p
              data-testid="ai-cubicle-recommendation-reason"
              className="text-[10px] text-[#1C22CF] font-medium mt-0.5"
            >
              {cubicle.recommendationReason}
            </p>
          )}
        </div>
      </div>

      {/* Detalles estructurados comprobados */}
      <ul className="space-y-1 text-[11px] text-[#1F2937]">
        {(cubicle.dateLabel || cubicle.dateISO) && (
          <li data-testid="ai-cubicle-card-date" className="flex items-center gap-2">
            <Calendar className="w-3.5 h-3.5 text-[#1C22CF] flex-shrink-0" />
            <span>
              <strong className="font-semibold text-[#070B75]">Fecha:</strong>{' '}
              {cubicle.dateLabel || cubicle.dateISO}
            </span>
          </li>
        )}

        {cubicle.scheduleLabel && (
          <li data-testid="ai-cubicle-card-schedule" className="flex items-center gap-2">
            <Clock className="w-3.5 h-3.5 text-[#1C22CF] flex-shrink-0" />
            <span>
              <strong className="font-semibold text-[#070B75]">Horario:</strong>{' '}
              {cubicle.scheduleLabel}
            </span>
          </li>
        )}

        {!Number.isNaN(capacityNum) && capacityNum > 0 && (
          <li data-testid="ai-cubicle-card-capacity" className="flex items-center gap-2">
            <Users className="w-3.5 h-3.5 text-[#1C22CF] flex-shrink-0" />
            <span>
              <strong className="font-semibold text-[#070B75]">Capacidad:</strong>{' '}
              {capacityNum} {capacityNum === 1 ? 'persona' : 'personas'}
            </span>
          </li>
        )}

        {!Number.isNaN(studentCountNum) && studentCountNum > 0 && (
          <li data-testid="ai-cubicle-card-group" className="flex items-center gap-2">
            <Users className="w-3.5 h-3.5 text-[#070B75] flex-shrink-0" />
            <span>
              <strong className="font-semibold text-[#070B75]">Grupo:</strong>{' '}
              {studentCountNum} {studentCountNum === 1 ? 'persona' : 'personas'}
            </span>
          </li>
        )}

        <li data-testid="ai-cubicle-card-lockers" className="flex items-start gap-2">
          <Lock className="w-3.5 h-3.5 text-[#1C22CF] flex-shrink-0 mt-0.5" />
          <span>
            <strong className="font-semibold text-[#070B75]">Casilleros:</strong>{' '}
            {!Number.isNaN(requiredLockersNum) &&
            requiredLockersNum > 0 &&
            availableLockersNum !== null &&
            !Number.isNaN(availableLockersNum) ? (
              <>
                {requiredLockersNum} requeridos · {availableLockersNum} disponibles{' '}
                <span className="text-[#6B7280]">(Disponibilidad verificada)</span>
              </>
            ) : (
              cubicle.lockersLabel ||
              (cubicle.lockersVerified ? 'Disponibilidad verificada' : 'Sujeto a verificación')
            )}
          </span>
        </li>

        {normalizedLocation && (
          <li data-testid="ai-cubicle-card-location" className="flex items-start gap-2">
            <MapPin className="w-3.5 h-3.5 text-[#1C22CF] flex-shrink-0 mt-0.5" />
            <span>
              <strong className="font-semibold text-[#070B75]">Ubicación:</strong>{' '}
              {normalizedLocation}
            </span>
          </li>
        )}

        {resourcesList.length > 0 && (
          <li className="flex items-start gap-2 pt-0.5">
            <Cpu className="w-3.5 h-3.5 text-[#1C22CF] flex-shrink-0 mt-0.5" />
            <div className="flex flex-wrap items-center gap-1">
              <strong className="font-semibold text-[#070B75]">Equipamiento:</strong>
              {resourcesList.map((resName) => (
                <span
                  key={resName}
                  data-testid="ai-cubicle-card-resource"
                  className="px-1.5 py-0.5 rounded bg-[#F7F8FC] text-[#070B75] border border-[#D9DEEA] text-[10px] font-medium"
                >
                  {resName}
                </span>
              ))}
            </div>
          </li>
        )}
      </ul>

      {/* Acción de reserva asistida hacia el formulario oficial */}
      <div className="pt-1.5 border-t border-[#E2E6F0]">
        <button
          type="button"
          data-testid="ai-continue-booking-button"
          onClick={handleContinueClick}
          className="w-full inline-flex items-center justify-center gap-1.5 px-3 py-2 rounded-lg bg-[#1C22CF] hover:bg-[#161BB0] text-[#FFFFFF] text-xs font-semibold transition-colors shadow-2xs focus:outline-none focus:ring-2 focus:ring-[#1C22CF]/30 cursor-pointer"
        >
          <span>Continuar con la reserva</span>
          <ArrowRight className="w-3.5 h-3.5 text-[#DDE2FF]" />
        </button>
      </div>
    </article>
  );
}
