import React, { useState, useEffect } from 'react';
import { AlertTriangle, AlertCircle, CheckCircle2, Loader2, X, DoorClosed, Calendar } from 'lucide-react';
import {
  validateCreateIncidentPayload,
} from '../services/incidentsService';
import {
  INCIDENT_TYPE_UI_OPTIONS,
  SELECT_PLACEHOLDER_LABEL,
} from '../constants/formCatalogs';

/**
 * Modal reutilizable para que el estudiante reporte una incidencia sobre un cubículo o reserva (HU039.16)
 * - Campos: Tipo, Título, Descripción.
 * - El estudiante no asigna prioridad crítica (el backend asigna 'medium' por defecto - HU039.3).
 * - Reportar incidencia no altera automáticamente el estado del cubículo (HU039.18).
 */
export default function IncidentReportModal({
  isOpen = false,
  cubiculo = null,
  reserva = null,
  isSubmitting = false,
  externalError = null,
  onClose,
  onSubmit,
}) {
  const [tipo, setTipo] = useState('');
  const [titulo, setTitulo] = useState('');
  const [descripcion, setDescripcion] = useState('');
  const [localError, setLocalError] = useState(null);

  const cubiculoId = cubiculo?.id || reserva?.cubiculo_id || reserva?.cubiculos?.id || null;
  const reservaId = reserva?.id || null;
  const cubiculoNombre =
    cubiculo?.nombre ||
    reserva?.cubiculos?.nombre ||
    reserva?.cubiculo_nombre ||
    'Cubículo';
  const cubiculoCodigo =
    cubiculo?.codigo ||
    reserva?.cubiculos?.codigo ||
    reserva?.cubiculo_codigo ||
    null;

  useEffect(() => {
    if (isOpen) {
      setTipo('');
      setTitulo('');
      setDescripcion('');
      setLocalError(null);
    }
  }, [isOpen, cubiculoId, reservaId]);

  if (!isOpen) return null;

  const handleSubmit = (e) => {
    e.preventDefault();
    setLocalError(null);

    const validation = validateCreateIncidentPayload({
      cubiculoId,
      reservaId,
      tipo,
      titulo,
      descripcion,
    });

    if (!validation.valid) {
      setLocalError(validation.error);
      return;
    }

    if (onSubmit) {
      onSubmit({
        cubiculoId: validation.cleanCubiculoId,
        reservaId: validation.cleanReservaId,
        tipo: validation.cleanTipo,
        titulo: validation.cleanTitulo,
        descripcion: validation.cleanDescripcion,
      });
    }
  };

  const displayError = localError || externalError;

  return (
    <div
      data-testid="incident-report-modal"
      className="fixed inset-0 z-50 flex items-center justify-center p-4 bg-[#070B75]/30 backdrop-blur-xs animate-fadeIn"
    >
      <div className="bg-[#FFFFFF] border border-[#D9DEEA] rounded-2xl shadow-2xl max-w-md w-full max-h-[90vh] overflow-y-auto p-5 sm:p-6 space-y-4 text-[#1F2937]">
        <div className="flex items-start justify-between">
          <div className="w-10 h-10 rounded-full bg-amber-50 text-amber-600 border border-amber-200 flex items-center justify-center flex-shrink-0">
            <AlertTriangle className="w-5 h-5" />
          </div>
          <button
            type="button"
            disabled={isSubmitting}
            onClick={onClose}
            aria-label="Cerrar modal de incidencia"
            className="text-[#6B7280] hover:text-[#070B75] p-1 rounded-lg focus:outline-none"
          >
            <X className="w-5 h-5" />
          </button>
        </div>

        <div>
          <h3 className="text-base font-bold text-[#070B75]">
            Reportar incidencia
          </h3>
          <p className="text-xs text-[#6B7280] mt-1 leading-relaxed">
            Informa cualquier inconveniente con el cubículo o tu reserva para que administración pueda revisarlo y darle seguimiento.
          </p>
        </div>

        {/* Contexto del cubículo / reserva asociada */}
        <div className="p-3 rounded-xl bg-[#F7F8FC] border border-[#E2E6F0] text-xs space-y-1">
          <div className="flex items-center gap-2 font-semibold text-[#1F2937]">
            <DoorClosed className="w-3.5 h-3.5 text-[#1C22CF] flex-shrink-0" />
            <span>
              {cubiculoNombre} {cubiculoCodigo ? `(${cubiculoCodigo})` : ''}
            </span>
          </div>
          {reserva && (
            <div className="flex items-center gap-2 text-[#6B7280]">
              <Calendar className="w-3.5 h-3.5 text-[#6B7280] flex-shrink-0" />
              <span>
                Reserva vinculada: {reserva.fecha}{' '}
                {reserva.hora_inicio
                  ? `(${String(reserva.hora_inicio).slice(0, 5)} - ${String(reserva.hora_fin || '').slice(0, 5)})`
                  : ''}
              </span>
            </div>
          )}
        </div>

        <form onSubmit={handleSubmit} noValidate className="space-y-3.5 text-xs">
          <div>
            <label
              htmlFor="incident-type-select"
              className="block font-semibold text-[#1F2937] mb-1.5"
            >
              Tipo de incidencia *
            </label>
            <select
              id="incident-type-select"
              name="tipo"
              data-testid="incident-type-select"
              required
              aria-invalid={Boolean(displayError && !tipo)}
              value={tipo}
              onChange={(e) => {
                setTipo(e.target.value);
                setLocalError(null);
              }}
              className="cbk-select w-full px-3 py-2"
            >
              <option value="">{SELECT_PLACEHOLDER_LABEL}</option>
              {INCIDENT_TYPE_UI_OPTIONS.map((item) => (
                <option key={item.value} value={item.value}>
                  {item.label}
                </option>
              ))}
            </select>
          </div>

          <div>
            <label
              htmlFor="incident-title-input"
              className="block font-semibold text-[#1F2937] mb-1.5"
            >
              Título breve *
            </label>
            <input
              id="incident-title-input"
              name="titulo"
              data-testid="incident-title-input"
              type="text"
              required
              maxLength={120}
              placeholder="Ej: Monitor no enciende / Silla dañada / Limpieza pendiente"
              value={titulo}
              onChange={(e) => {
                setTitulo(e.target.value);
                setLocalError(null);
              }}
              className="w-full px-3 py-2 rounded-lg bg-[#FFFFFF] border border-[#D9DEEA] text-[#1F2937] placeholder-[#6B7280] focus:outline-none focus:border-[#1C22CF] focus:ring-2 focus:ring-[#1C22CF]/20"
            />
          </div>

          <div>
            <label
              htmlFor="incident-description-input"
              className="block font-semibold text-[#1F2937] mb-1.5"
            >
              {tipo === 'other'
                ? 'Especifique el motivo / Descripción detallada (obligatoria para "Otro") *'
                : 'Descripción del problema *'}
            </label>
            <textarea
              id="incident-description-input"
              name="descripcion"
              data-testid="incident-description-input"
              rows={3}
              required
              maxLength={500}
              placeholder={
                tipo === 'other'
                  ? 'Describe con claridad la situación observada (mínimo 10 caracteres)...'
                  : 'Detalla qué ocurrió para facilitar su revisión...'
              }
              value={descripcion}
              onChange={(e) => {
                setDescripcion(e.target.value);
                setLocalError(null);
              }}
              className="w-full px-3 py-2 rounded-lg bg-[#FFFFFF] border border-[#D9DEEA] text-[#1F2937] placeholder-[#6B7280] focus:outline-none focus:border-[#1C22CF] focus:ring-2 focus:ring-[#1C22CF]/20"
            />
          </div>

          {displayError && (
            <div
              data-testid="incident-modal-error"
              className="p-3 rounded-lg bg-[#DC2626]/10 border border-[#DC2626]/25 text-[#DC2626] text-xs flex items-center gap-2"
            >
              <AlertCircle className="w-4 h-4 flex-shrink-0 text-[#DC2626]" />
              <span>{displayError}</span>
            </div>
          )}

          <div className="flex flex-wrap items-center justify-end gap-2.5 pt-2">
            <button
              type="button"
              disabled={isSubmitting}
              onClick={onClose}
              className="px-4 py-2 rounded-lg text-xs font-semibold bg-[#FFFFFF] hover:bg-[#EEF1F8] text-[#070B75] border border-[#D9DEEA] transition-colors disabled:opacity-50"
            >
              Cancelar
            </button>
            <button
              type="submit"
              data-testid="submit-incident-btn"
              disabled={isSubmitting}
              className="inline-flex items-center gap-2 px-4 py-2 rounded-lg text-xs font-semibold text-[#FFFFFF] bg-[#1C22CF] hover:bg-[#161BB0] transition-colors shadow-sm disabled:opacity-50"
            >
              {isSubmitting ? (
                <Loader2 className="w-3.5 h-3.5 animate-spin" />
              ) : (
                <CheckCircle2 className="w-3.5 h-3.5 text-[#DDE2FF]" />
              )}
              <span>Enviar reporte</span>
            </button>
          </div>
        </form>
      </div>
    </div>
  );
}
